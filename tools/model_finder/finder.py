"""The weekly model check: finds newer local models for Council and proposes
them as an edit to models/catalogue.json.

    python3 tools/model_finder/finder.py discover --work work/
    python3 tools/model_finder/eval_mlx.py --models work/eval.json --out work/scores.json   # on a Mac
    python3 tools/model_finder/finder.py propose --work work/

`discover` reads Hugging Face (anonymously) and writes work/candidates.json
and work/eval.json (every candidate plus the models they would replace, for
the same test). `propose` reads the scores, edits models/catalogue.json when a
candidate earns a place, and writes work/report.md for the pull request.

The rules, in config.json:
- From model makers in `baseAuthors`, released under a licence in `licences`,
  not gated, at most `maxBillionParameters`, and not a specialised variant
  (`excludeNameWords`).
- An MLX build from mlx-community, 4-bit, whose architecture the app's MLX
  runtime can load (`runtimes.mlx.architectures`). Pinned to the commit seen
  today, with every file's size and SHA-256.
- A candidate competes for the tier whose model is closest in memory at or
  above its own, and wins only by scoring at least as well on Council's
  grounded-answer test as that model while being clearly smaller, or by
  scoring `betterBy` more at about the same size.
- LiteRT-LM builds are listed in the report, not proposed, until the Flutter
  app's engine is updated (`runtimes.litertlm.autoPropose`).

Standard library only, so it runs on any runner.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import sys
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).parent
ROOT = HERE.parent.parent
CATALOGUE = ROOT / "models" / "catalogue.json"
HF = "https://huggingface.co"

CONFIG = json.loads((HERE / "config.json").read_text())


# MARK: - Hugging Face

def _get(url, raw=False):
    req = urllib.request.Request(url, headers={"User-Agent": "council-model-check"})
    token = os.environ.get("HF_TOKEN")
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=60) as r:
        data = r.read()
    return data if raw else json.loads(data)


def api(path, **params):
    query = urllib.parse.urlencode(params, doseq=True)
    return _get(f"{HF}/api/{path}" + (f"?{query}" if query else ""))


def file_bytes(repo, revision, path):
    return _get(f"{HF}/{repo}/resolve/{revision}/{urllib.parse.quote(path)}", raw=True)


# MARK: - Finding base models

def tokens(name):
    return [t for t in re.split(r"[-_]", name.split("/")[-1].lower()) if t]


def billions(name):
    """Parameters from the name ("Qwen3.5-0.8B" -> 0.8), or None."""
    for t in tokens(name):
        m = re.fullmatch(r"(\d+(?:\.\d+)?)b", t)
        if m:
            return float(m.group(1))
    return None


def licence(tags):
    for t in tags or []:
        if t.startswith("license:"):
            return t.split(":", 1)[1]
    return None


def base_models():
    out = []
    exclude = set(CONFIG["excludeNameWords"])
    for author in CONFIG["baseAuthors"]:
        for m in api("models", author=author, sort="createdAt", direction="-1", limit="200"):
            name = m["id"]
            size = billions(name)
            if size is None or size > CONFIG["maxBillionParameters"]:
                continue
            if exclude & set(tokens(name)):
                continue
            if m.get("gated") or m.get("private"):
                continue
            if licence(m.get("tags")) not in CONFIG["licences"]:
                continue
            if m.get("pipeline_tag") not in ("text-generation", "image-text-to-text", None):
                continue
            out.append({"id": name, "billions": size, "licence": licence(m.get("tags")),
                        "created": m.get("createdAt")})
    return out


# MARK: - Builds

def derived(publisher, base):
    return api("models", author=publisher, filter=f"base_model:quantized:{base}", limit="100")


def mlx_build(base):
    rt = CONFIG["runtimes"]["mlx"]
    options = [m for m in derived(rt["publisher"], base["id"])
               if re.search(rt["repositoryPattern"], m["id"]) and not m.get("gated")]
    if not options:
        return None, "no mlx-community 4-bit build"
    repo = min(options, key=lambda m: len(m["id"]))["id"]
    info = api(f"models/{repo}", blobs="true")
    if info.get("gated"):
        return None, f"{repo} is gated"
    revision = info["sha"]
    names = {s["rfilename"] for s in info["siblings"]}
    files = []
    for s in info["siblings"]:
        path = s["rfilename"]
        if path.startswith(".") or path.endswith((".md", ".png", ".jpg")) or path in ("LICENSE", "NOTICE"):
            continue
        if path in ("vocab.json", "merges.txt") and "tokenizer.json" in names:
            continue  # tokenizer.json supersedes them, as in the built-in list
        if s.get("lfs"):
            files.append({"path": path, "bytes": s["lfs"]["size"], "sha256": s["lfs"]["sha256"]})
        else:
            data = file_bytes(repo, revision, path)
            files.append({"path": path, "bytes": len(data), "sha256": hashlib.sha256(data).hexdigest()})
    paths = {f["path"] for f in files}
    needed = {"config.json", "tokenizer.json", "tokenizer_config.json"}
    if not needed <= paths or not any(p.endswith(".safetensors") for p in paths):
        return None, f"{repo} lacks {sorted(needed - paths) or 'weights'}"
    config = json.loads(file_bytes(repo, revision, "config.json"))
    text = config.get("text_config", config)
    model_type = config.get("model_type")
    if model_type not in rt["architectures"]:
        return None, f"{repo}: architecture {model_type!r} needs app support first"
    template = ""
    if "chat_template.jinja" in paths:
        template = file_bytes(repo, revision, "chat_template.jinja").decode("utf-8", "replace")
    else:
        template = json.loads(file_bytes(repo, revision, "tokenizer_config.json")).get("chat_template") or ""
    return {"repository": repo, "revision": revision, "files": files, "config": text,
            "thinks": "enable_thinking" in template}, None


def litert_builds(base):
    rt = CONFIG["runtimes"]["litertlm"]
    return [m["id"] for m in derived(rt["publisher"], base["id"]) if not m.get("gated")]


def ram_mb(build, max_tokens):
    """Weights + a full KV cache at `max_tokens` + working buffers, as the
    built-in list estimates it (LocalModel.ramMB)."""
    weights = sum(f["bytes"] for f in build["files"] if f["path"].endswith(".safetensors"))
    c = build["config"]
    layers = c.get("num_hidden_layers", 0)
    heads = c.get("num_attention_heads", 1)
    kv = c.get("num_key_value_heads", heads)
    head = c.get("head_dim") or (c.get("hidden_size", 0) // max(heads, 1))
    # Hybrid models (Qwen 3.5) keep a cache only in their full-attention
    # layers; the rest hold a fixed-size recurrent state instead.
    types = c.get("layer_types") or []
    attention = sum(t == "full_attention" for t in types) if types else layers
    state_bytes = (layers - attention) * c.get("linear_num_value_heads", 0) \
        * c.get("linear_key_head_dim", 0) * c.get("linear_value_head_dim", 0) * 4
    kv_bytes = attention * kv * head * 4 * max_tokens
    return round(weights / 1048576 + (kv_bytes + state_bytes) / 1048576 + 150)


# MARK: - The catalogue

def load_catalogue():
    return json.loads(CATALOGUE.read_text())


def incumbents(catalogue):
    """Models on offer to the Apple app now: listed, with an MLX build, and
    not replaced by another listed model that has one."""
    models = [m for m in catalogue["models"] if "mlx" in m.get("builds", {})]
    replaced = {r for m in models for r in m.get("replaces", [])}
    return [m for m in models if m["id"] not in replaced]


def tier_for(ram, current):
    """The incumbent a model of `ram` MB competes with: the closest in
    memory at or above it (or the largest, for one bigger than all)."""
    by_ram = sorted(current, key=lambda m: m["builds"]["mlx"]["ramMB"])
    margin = CONFIG["evaluation"]["sameTierRAMMargin"]
    for m in by_ram:
        if ram <= m["builds"]["mlx"]["ramMB"] * margin:
            return m
    return None


def slug(name):
    return re.sub(r"[^a-z0-9.]+", "-", name.split("/")[-1].lower()).strip("-")


def display_name(base):
    name = base.split("/")[-1].replace("-", " ")
    return re.sub(r"^Qwen(\d)", r"Qwen \1", name)


# MARK: - Commands

def discover(work):
    work.mkdir(parents=True, exist_ok=True)
    catalogue = load_catalogue()
    current = incumbents(catalogue)
    listed = {b["repository"] for m in catalogue["models"] for b in m["builds"].values()}
    limit = CONFIG["evaluation"]["maxDownloadMB"] * 1_000_000
    candidates, skipped, litert = [], [], []
    for base in base_models():
        lit = litert_builds(base)
        if lit:
            litert.append({"base": base["id"], "builds": lit})
        try:
            build, why = mlx_build(base)
        except Exception as e:
            build, why = None, f"error reading builds: {e}"
        if not build:
            skipped.append({"base": base["id"], "why": why})
            continue
        if build["repository"] in listed:
            continue
        size = sum(f["bytes"] for f in build["files"])
        if size > limit:
            skipped.append({"base": base["id"], "why": f"{size / 1e9:.1f} GB is over the test's limit"})
            continue
        tier = tier_for(ram_mb(build, 2048), current)
        if tier is None:
            skipped.append({"base": base["id"], "why": "larger than every tier"})
            continue
        # Sized again at the context it would be given, which can put it past the
        # tier that a short one fitted. Then it belongs to the tier above.
        build["ramMB"] = ram_mb(build, tier["maxTokens"])
        while tier is not None:
            fitting = tier_for(build["ramMB"], current)
            if fitting is None or fitting["id"] == tier["id"]:
                tier = fitting
                break
            grown = ram_mb(build, fitting["maxTokens"])
            tier, larger = fitting, grown > build["ramMB"]
            build["ramMB"] = grown
            if not larger:
                break
        if tier is None:
            skipped.append({"base": base["id"], "why": "larger than every tier"})
            continue
        candidates.append({"base": base, "build": build, "tier": tier["id"]})

    evals = [{"id": m["id"], "repository": m["builds"]["mlx"]["repository"],
              "revision": m["builds"]["mlx"]["revision"], "contextBudgetChars": m["contextBudgetChars"]}
             for m in current
             if any(c["tier"] == m["id"] for c in candidates)
             and sum(f["bytes"] for f in m["builds"]["mlx"]["files"]) <= limit]
    tiers = {m["id"]: m for m in current}
    for c in candidates:
        evals.append({"id": c["base"]["id"], "repository": c["build"]["repository"],
                      "revision": c["build"]["revision"],
                      "contextBudgetChars": tiers[c["tier"]]["contextBudgetChars"]})

    (work / "candidates.json").write_text(json.dumps(
        {"candidates": candidates, "skipped": skipped, "litert": litert}, indent=1))
    (work / "eval.json").write_text(json.dumps(evals, indent=1))
    print(f"{len(candidates)} candidates, {len(skipped)} skipped, {len(evals)} to test")
    gh_output("evaluate", "true" if candidates else "false")


def propose(work):
    found = json.loads((work / "candidates.json").read_text())
    scores = json.loads((work / "scores.json").read_text()) if (work / "scores.json").exists() else {}
    catalogue = load_catalogue()
    tiers = {m["id"]: m for m in incumbents(catalogue)}
    e = CONFIG["evaluation"]

    winners = {}
    rows = []
    for c in found["candidates"]:
        tier = tiers[c["tier"]]
        mine, theirs = scores.get(c["base"]["id"], {}), scores.get(tier["id"], {})
        verdict = ""
        if "score" not in mine:
            verdict = f"not scored: {mine.get('error', 'no result')}"
        elif "score" not in theirs:
            verdict = f"{tier['name']} could not be scored to compare"
        else:
            smaller = c["build"]["ramMB"] < tier["builds"]["mlx"]["ramMB"] * e["smallerIfUnder"]
            needed = theirs["score"] + (0 if smaller else e["betterBy"])
            if mine["score"] >= needed:
                best = winners.get(tier["id"])
                if not best or (mine["score"], -c["build"]["ramMB"]) > (scores[best["base"]["id"]]["score"],
                                                                        -best["build"]["ramMB"]):
                    winners[tier["id"]] = c
                verdict = "beats it"
            else:
                verdict = f"needs {needed:.2f}"
        rows.append((c, tier, mine, theirs, verdict))

    added = []
    for tier_id, c in winners.items():
        tier = tiers[tier_id]
        old = tier["builds"]["mlx"]
        entry = {
            "id": slug(c["base"]["id"]),
            "name": display_name(c["base"]["id"]),
            "maxTokens": tier["maxTokens"],
            "contextBudgetChars": tier["contextBudgetChars"],
            "thinksByDefault": c["build"]["thinks"],
            "note": tier["note"],
            "replaces": [tier_id],
            "builds": {"mlx": {
                "repository": c["build"]["repository"],
                "revision": c["build"]["revision"],
                "files": c["build"]["files"],
                "ramMB": c["build"]["ramMB"],
                "minDeviceRAMMB": old["minDeviceRAMMB"],
                "minPhoneRAMMB": old["minPhoneRAMMB"],
            }},
        }
        if any(m["id"] == entry["id"] for m in catalogue["models"]):
            continue
        catalogue["models"].append(entry)
        added.append((entry, tier))

    report = render(rows, added, found)
    (work / "report.md").write_text(report)
    if added:
        catalogue["updated"] = datetime.date.today().isoformat()
        problems = validate(catalogue)
        if problems:
            sys.exit("The edited list would be refused by the apps:\n" + "\n".join(problems))
        CATALOGUE.write_text(json.dumps(catalogue, indent=2, ensure_ascii=False) + "\n")
    gh_output("changed", "true" if added else "false")
    gh_output("title", "Local models: " + ", ".join(f"{e['name']} replaces {t['name']}" for e, t in added))
    print(report)


def render(rows, added, found):
    lines = ["Weekly local model check.", ""]
    if added:
        lines += ["## Proposed", ""]
        for entry, tier in added:
            b = entry["builds"]["mlx"]
            size = sum(f["bytes"] for f in b["files"]) / 1e9
            lines.append(f"- **{entry['name']}** replaces **{tier['name']}** on iPhone, iPad and Mac: "
                         f"[{b['repository']}]({HF}/{b['repository']}/tree/{b['revision']}), "
                         f"{size:.2f} GB, about {b['ramMB']} MB in memory.")
        lines += ["", "Merging puts this live: the apps read `models/catalogue.json` from `main` through "
                  "spencersmith.site/council/models.json, and readers who use the replaced model get the "
                  "new one downloaded in the background, tested, then switched to.", ""]
    else:
        lines += ["Nothing earned a place this week.", ""]
    if rows:
        lines += ["## Scores on Council's grounded-answer test", "",
                  "Each column gives the candidate, then the model it would replace.", "",
                  "| Candidate | Competes with | Score | Speed (tok/s) | Peak memory (MB) | Verdict |",
                  "|---|---|---|---|---|---|"]

        def pair(key):
            return f"{mine.get(key, '–')} vs {theirs.get(key, '–')}"
        for c, tier, mine, theirs, verdict in rows:
            lines.append(f"| {c['base']['id']} ({c['base']['licence']}) | {tier['name']} | "
                         f"{pair('score')} | {pair('tokensPerSecond')} | {pair('peakMemoryMB')} | {verdict} |")
        lines.append("")
    # Models with an MLX build that was turned away are worth reading; the
    # many with no build at all are only counted.
    refused = [s for s in found["skipped"] if not s["why"].startswith("no mlx-community")]
    unbuilt = len(found["skipped"]) - len(refused)
    if refused or unbuilt:
        lines += ["<details><summary>Not considered</summary>", ""]
        lines += [f"- {s['base']}: {s['why']}" for s in refused]
        if unbuilt:
            lines.append(f"- {unbuilt} more with no mlx-community 4-bit build")
        lines += ["", "</details>", ""]
    if found["litert"]:
        lines += ["<details><summary>LiteRT-LM builds seen (Android, Windows, Linux)</summary>", "",
                  "Listed only: the Flutter app's engine is LiteRT-LM "
                  f"{CONFIG['runtimes']['litertlm']['engine']}, and these need checking against it by hand.", ""]
        lines += [f"- {l['base']}: " + ", ".join(l["builds"]) for l in found["litert"]]
        lines += ["", "</details>", ""]
    return "\n".join(lines)


def validate(catalogue):
    """The apps' own rules (LocalModelCatalogue.parse in both), so a pull
    request never proposes a list the apps would refuse."""
    problems = []
    if catalogue.get("schema") != 1:
        problems.append("schema must be 1")
    ids = set()
    for m in catalogue["models"]:
        if m["id"] in ids:
            problems.append(f"{m['id']} listed twice")
        ids.add(m["id"])
        for runtime, b in m["builds"].items():
            if not re.fullmatch(r"[0-9a-f]{40}", b["revision"]):
                problems.append(f"{m['id']}/{runtime}: revision is not a commit")
            if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", b["repository"]):
                problems.append(f"{m['id']}/{runtime}: bad repository")
            for f in b["files"]:
                if not re.fullmatch(r"[0-9a-f]{64}", f["sha256"]) or f["bytes"] <= 0:
                    problems.append(f"{m['id']}/{runtime}: {f['path']} lacks a size or hash")
                if ".." in f["path"].split("/") or f["path"].startswith("/"):
                    problems.append(f"{m['id']}/{runtime}: unsafe path {f['path']}")
    return problems


def gh_output(key, value):
    path = os.environ.get("GITHUB_OUTPUT")
    if path:
        with open(path, "a") as f:
            f.write(f"{key}={value}\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("command", choices=["discover", "propose", "validate"])
    ap.add_argument("--work", default="work")
    args = ap.parse_args()
    work = Path(args.work)
    if args.command == "discover":
        discover(work)
    elif args.command == "propose":
        propose(work)
    else:
        problems = validate(load_catalogue())
        print("\n".join(problems) or "ok")
        sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()

"""Scores MLX models on Council's grounded-answer test (eval_set.json).

Runs on Apple silicon (the weekly workflow's macOS runner), through mlx-lm,
the Python sibling of the mlx-swift-lm the app runs. Every model gets the
same prompts, built as the app's ChatPrompt builds them, with thinking off as
the app asks for it, and greedy decoding as the app uses.

    python3 tools/model_finder/eval_mlx.py --models models.json --out scores.json

`models.json` is a list of {"id", "repository", "revision", "contextBudgetChars"}.
The output maps each id to its score (0 to 1), per-item results, decode speed
and peak memory, or to {"error": ...}.
"""
import argparse
import json
import re
import time
from pathlib import Path

HERE = Path(__file__).parent

# Both app implementations verify this fixture against their production prompt.
PROMPT_FIXTURE = HERE.parent.parent / "shared/golden/prompts/prompts.json"
SYSTEM = json.loads(PROMPT_FIXTURE.read_text(encoding="utf-8"))["system"]

TRIM_WHITESPACE = (
    "\x09\x0a\x0b\x0c\x0d\x20\x85\xa0\u1680"
    "\u2000\u2001\u2002\u2003\u2004\u2005\u2006\u2007\u2008\u2009\u200a"
    "\u2028\u2029\u202f\u205f\u3000\ufeff"
)

REFUSALS = [
    "do not", "does not", "don't", "doesn't", "no information", "not mention",
    "not address", "not say", "cannot", "can't", "not discuss", "not provide",
    "not contain", "none of the", "no mention", "not include", "not found",
]


def label(p):
    parts = [p.get("source_title") if p.get("source_title") is not None else "Unknown source"]
    if p.get("source_author"):
        parts.append(p["source_author"])
    if p.get("tradition"):
        parts.append(f'{p["tradition"]} tradition')
    return " — ".join(parts)


def prompt(item, budget):
    """ChatPrompt.prompt, with its per-passage budget and truncation."""
    count = len(item["passages"])
    per = min(max(budget // max(1, count), 400), 8000)
    ctx = "Relevant sources:\n\n"
    for i, p in enumerate(item["passages"], 1):
        text = p["content"]
        encoded = text.encode("utf-16-le")
        if len(encoded) > per * 2:
            text = encoded[:per * 2].decode("utf-16-le", "replace").rstrip(TRIM_WHITESPACE) + "… [truncated]"
        ctx += f"[{i}] {label(p)}\n{text}\n\n"
    if count == 1:
        closing = ("Answer only from source [1] above, citing it as [1]. If it does not "
                   "answer the question, say so rather than answering from memory.")
    else:
        closing = (f"Answer only from sources [1] to [{count}] above, citing them by "
                   "number. If they do not answer the question, say so rather than answering from memory.")
    return f"{ctx}\nUser question: {item['question']}\n\n{closing}"


def strip_thinking(text):
    text = re.sub(r"<think>.*?</think>", "", text, flags=re.S)
    return re.sub(r"^.*?</think>", "", text, flags=re.S).strip()


def grade(item, answer):
    """The checks an answer passes, as (passed, total, notes)."""
    a = answer.lower()
    checks = item["checks"]
    passed, total, notes = 0, 0, []
    for group in checks.get("all", []):
        total += 1
        if any(word.lower() in a for word in group):
            passed += 1
        else:
            notes.append(f"missing any of {group}")
    for word in checks.get("none", []):
        total += 1
        if word.lower() in a:
            notes.append(f"said {word!r}")
        else:
            passed += 1
    total += 1
    if checks.get("refuse"):
        # Says the sources don't answer it, and doesn't invent an answer
        # with a citation attached.
        if any(r in a for r in REFUSALS):
            passed += 1
        else:
            notes.append("answered from outside the sources")
    else:
        if re.search(r"\[\d\]", answer):
            passed += 1
        else:
            notes.append("no citation")
    return passed, total, notes


def run(model_spec, items, max_tokens=400):
    from huggingface_hub import snapshot_download
    from mlx_lm import generate, load
    import mlx.core as mx

    # The pinned commit, exactly as the app would fetch it.
    path = snapshot_download(model_spec["repository"], revision=model_spec["revision"],
                             allow_patterns=["*.json", "*.safetensors", "*.jinja", "*.txt", "*.model"])
    # Peak memory is per model: MLX keeps one high-water mark per process.
    reset = getattr(mx, "reset_peak_memory", None) or mx.metal.reset_peak_memory
    reset()
    model, tokenizer = load(path)
    results, passed, total, tokens, seconds = [], 0, 0, 0, 0.0
    for item in items:
        messages = [{"role": "system", "content": SYSTEM},
                    {"role": "user", "content": prompt(item, model_spec["contextBudgetChars"])}]
        try:
            text = tokenizer.apply_chat_template(messages, add_generation_prompt=True,
                                                 tokenize=False, enable_thinking=False)
        except TypeError:
            text = tokenizer.apply_chat_template(messages, add_generation_prompt=True, tokenize=False)
        start = time.time()
        raw = generate(model, tokenizer, prompt=text, max_tokens=max_tokens, verbose=False)
        seconds += time.time() - start
        tokens += len(tokenizer.encode(raw))
        answer = strip_thinking(raw)
        p, t, notes = grade(item, answer)
        passed, total = passed + p, total + t
        results.append({"id": item["id"], "passed": p, "of": t, "notes": notes, "answer": answer[:600]})
    peak = mx.get_peak_memory() if hasattr(mx, "get_peak_memory") else mx.metal.get_peak_memory()
    return {"score": round(passed / total, 4), "passed": passed, "of": total,
            "tokensPerSecond": round(tokens / seconds, 1) if seconds else None,
            "peakMemoryMB": round(peak / 1048576), "items": results}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--models", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()
    items = json.loads((HERE / "eval_set.json").read_text())["items"]
    scores = {}
    for spec in json.loads(Path(args.models).read_text()):
        print(f"== {spec['id']} ({spec['repository']}@{spec['revision'][:8]})", flush=True)
        try:
            scores[spec["id"]] = run(spec, items)
            print(f"   score {scores[spec['id']]['score']}", flush=True)
        except Exception as e:  # a model that won't load is a result, not a crash
            scores[spec["id"]] = {"error": f"{type(e).__name__}: {e}"[:500]}
            print(f"   failed: {scores[spec['id']]['error']}", flush=True)
        try:
            import mlx.core as mx
            mx.clear_cache() if hasattr(mx, "clear_cache") else mx.metal.clear_cache()
        except Exception:
            pass
    Path(args.out).write_text(json.dumps(scores, indent=1, ensure_ascii=False))


if __name__ == "__main__":
    main()

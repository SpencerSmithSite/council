#!/usr/bin/env bash
# The corrections to published texts of 2026-12-22, one stage at a time. What
# they are, and what to look for between the stages, is in
# docs/handoff-2026-12-22-text-corrections.md.
#
#     tools/correct_published_texts.sh parse       # units files only
#     tools/correct_published_texts.sh check
#     tools/correct_published_texts.sh report      # then read the changes
#     tools/correct_published_texts.sh write
#     tools/correct_published_texts.sh session-22
#     tools/correct_published_texts.sh rest        # then read the pack report
#     tools/correct_published_texts.sh packs
#     tools/correct_published_texts.sh index
#
# A stage stops at its first failure and returns it, and each of the ones that
# touch the corpus refuses to start until the one before it has finished. Run
# again, a stage puts the ones after it back to be done.
#
# LIVE is the corpus the live packs were built from. It is only read.
# REFORMATION is the units file with Spurgeon's sermons and Calvin on the Psalms.
# It is too big for git, so it is on the Mac only, and has to be the repaired one.
set -euo pipefail
cd "$(dirname "$0")/.."

LIVE="${LIVE:-$HOME/Programming/council/more-bibles/assets/theology.db}"
DB=assets/theology.db
WORK=.cache/text-corrections
STAGES="check report write session-22 rest packs index"
UNITS=()
for name in trent schaff catechisms gutenberg brethren standards scots summa \
    adventist_holiness; do
  UNITS+=(--units "tools/data/${name}_units.json")
done
REFORMATION="${REFORMATION:-tools/data/reformation_units.json}"
UNITS+=(--units "$REFORMATION")

# The works whose recorded terms are known to be wrong; the handoff says how.
TERMS=()
for title in "Summa Theologiae: Prima Pars" "Summa Theologiae: Prima Secundae" \
    "Summa Theologiae: Secunda Secundae" "Summa Theologiae: Tertia Pars" \
    "Summa Theologiae: Supplementum" "Luther's Small Catechism" \
    "The Canons and Decrees of the Council of Trent" "The Augsburg Confession" \
    "The Apology of the Augsburg Confession" "The Smalcald Articles" \
    "The Westminster Shorter Catechism" "The Westminster Larger Catechism" \
    "The Thirty-Nine Articles of Religion"; do
  TERMS+=(--terms-of "$title")
done

stop() { echo "STOP: $*" >&2; exit 1; }

# last id|passages|works
count() {
  sqlite3 "$1" "SELECT MAX(id), COUNT(*), (SELECT COUNT(*) FROM sources) FROM content_units"
}

# Refuses unless the stage before $1 has finished, and forgets $1 and the rest.
begin() {
  mkdir -p "$WORK"
  local before="" seen="" stage
  for stage in $STAGES; do
    if [ "$stage" = "$1" ]; then
      seen=1
      [ -z "$before" ] || [ -e "$WORK/$before.done" ] || stop "run \"$before\" first"
    fi
    [ -z "$seen" ] || rm -f "$WORK/$stage.done"
    before="$stage"
  done
}
finish() { touch "$WORK/$1.done"; echo "$1: done"; }

live_numbers() {
  [ -f "$LIVE" ] || stop "no corpus at $LIVE; set LIVE to the one the live packs were built from"
  local numbers
  numbers="$(count "$LIVE")"
  IFS='|' read -r LAST PASSAGES WORKS <<< "$numbers"
}

# Every units file is here, holds no control character where punctuation belongs
# (nor the florin sign that one was once taken for), and has the errata. A fresh parse of some of them has neither.
repaired_units() {
  [ -f "$REFORMATION" ] \
    || stop "no $REFORMATION; set REFORMATION to the repaired copy, which is not in git"
  python3 - "${UNITS[@]}" <<'PY' || stop "repair the units files named above first"
import json, re, sys
bad = False
for path in sys.argv[2::2]:
    for work in json.load(open(path, encoding="utf-8")):
        found = sum(len(re.findall("[\x80-\x9f\u0192]", f"{unit['title']} {unit['content']}"))
                    for unit in work["units"])
        if found:
            bad = True
            print(f"{path}: {work['title']} has {found} characters that stand for others", file=sys.stderr)
sys.exit(bad)
PY
  python3 tools/apply_errata.py "${UNITS[@]}" --check \
    || stop "a units file is missing the corrections named above; run apply_errata.py on it with --write"
}

unchanged_corpus() {
  live_numbers
  echo "live: last id $LAST, $PASSAGES passages, $WORKS works"
  [ "$(count "$DB")" = "$LAST|$PASSAGES|$WORKS" ] || stop "$DB is not a copy of the live corpus"
  local ledger
  ledger="$(python3 -c "import json; print(json.load(open('tools/data/id_ledger.json'))['maxUnitId'])")"
  [ "$ledger" = "$LAST" ] \
    || stop "the ledger ends at $ledger, not $LAST: merge main, or find the right corpus"
}

case "${1:-}" in
  parse)
    for name in gutenberg brethren standards scots summa; do
      python3 "tools/ingest_$name.py" fetch
      python3 "tools/ingest_$name.py" parse
    done
    # A fresh parse brings back the typos the errata correct.
    python3 tools/apply_errata.py --units tools/data/gutenberg_units.json --write
    python3 tools/apply_errata.py --units tools/data/standards_units.json --write
    git diff --stat tools/data
    ;;

  check)
    begin check
    repaired_units
    unchanged_corpus
    finish check
    ;;

  report)
    begin report
    repaired_units
    unchanged_corpus
    python3 tools/correct_in_place.py --db "$DB" "${UNITS[@]}" "${TERMS[@]}" \
      --changes "$WORK/changes.json"
    echo "Read the report above and $WORK/changes.json before \"write\"."
    finish report
    ;;

  write)
    begin write
    unchanged_corpus
    # Only what was read is written, terms and numbers too. The tool compares and
    # writes in one go, from one reading of the units files.
    python3 tools/correct_in_place.py --db "$DB" "${UNITS[@]}" "${TERMS[@]}" --remove --rights \
      --approved "$WORK/changes.json" --write \
      || stop "see above; if the changes are not the ones reported, run \"report\" again and read them"
    finish write
    ;;

  session-22)
    begin session-22
    live_numbers
    IFS='|' read -r last after works <<< "$(count "$DB")"
    [ "$last|$works" = "$LAST|$WORKS" ] || stop "$DB has other works than the live corpus"
    [ $((PASSAGES - after)) -ge 28 ] || stop "only $((PASSAGES - after)) passages went, not Trent's 28"
    echo "$((PASSAGES - after)) passages went: Trent's 28, and what the report named"
    python3 tools/load_ccel.py --units tools/data/trent_session_22_units.json --write
    [ "$(count "$DB")" = "$((LAST + 6))|$((after + 6))|$((WORKS + 1))" ] \
      || stop "expected 6 new passages after id $LAST, in one new work"
    finish session-22
    ;;

  rest)
    begin rest
    python3 tools/tag_units.py --write
    python3 tools/build_chunks.py --write
    .venv/bin/python tools/build_embeddings.py --incremental --write
    python3 tools/audit_corpus.py
    python3 tools/audit_completeness.py
    python3 tools/prune_unprovenanced.py
    python3 tools/build_daily_catechism.py
    python3 tools/build_packs.py
    echo "Read the pack report above before \"packs\"."
    finish rest
    ;;

  packs)
    begin packs
    live_numbers
    # The build writes the bundled core too, which nothing here changes, so the
    # committed one goes back whether or not the build succeeds.
    git diff --quiet -- assets/theology.db.gz || stop "assets/theology.db.gz has changes of its own"
    built=0
    python3 tools/build_packs.py --write --previous-db "$LIVE" || built=$?
    git checkout -- assets/theology.db.gz
    [ "$built" -eq 0 ] || stop "the pack build failed ($built)"
    # What the apps will be told. Passages only go; none may move.
    python3 - <<'PY'
import json, sys
last = json.load(open("assets/unit_id_migrations.json"))["transitions"][-1]
print(last["fromIdSpace"], "->", last["toIdSpace"], len(last["units"]), "passages")
for unit in last["units"]:
    print(unit["oldId"], unit["newId"], unit["work"])
if any(unit["newId"] is not None for unit in last["units"]):
    sys.exit("STOP: a passage would move, and none should")
trent = {unit["oldId"] for unit in last["units"]} & set(range(23188, 23216))
if len(trent) != 28:
    sys.exit(f"STOP: {len(trent)} of Trent's 28 passages are in the list")
PY
    finish packs
    ;;

  index)
    begin index
    python3 tools/build_scripture_index.py --db "$DB"
    python3 tools/build_scripture_index.py --db "$DB" --write
    finish index
    ;;

  *)
    sed -n '2,20p' "$0" >&2
    exit 2
    ;;
esac

"""Build the bundled annotation migration from the previous and next corpora."""

from collections import defaultdict


def replacement_sources(before, after):
    """Return old source ids and their successors, identified by source URL."""
    def by_url(sources):
        grouped = defaultdict(list)
        for key, source in sources.items():
            if source["url"]:
                grouped[source["url"]].append(key)
        return grouped

    old_urls, new_urls = by_url(before), by_url(after)
    replacements = {}
    for key, old in before.items():
        current = after.get(key)
        footprint = ("min", "max", "count")
        if current and all(old[field] == current[field] for field in footprint) and (
            current["url"] == old["url"] or current["hash"] == old["hash"]
        ):
            continue
        url = old["url"]
        candidates = new_urls.get(url, [])
        if len(old_urls[url]) == len(candidates) == 1:
            successor = candidates[0]
        else:
            # The Summa and some collections share their source URL.
            titled = [candidate for candidate in candidates
                      if after[candidate]["title"] == old["title"]]
            unique_old_title = sum(before[k]["title"] == old["title"]
                                   for k in old_urls[url]) == 1
            successor = titled[0] if len(titled) == 1 and unique_old_title else None
        # Pure withdrawals do not force an id-space release. A changed range,
        # even without a safe successor, needs a migration.
        if current or candidates:
            replacements[key] = successor
    return replacements


def migration_entries(previous, current, old_sources, replacements, published_mark):
    """Match unique unit text within the work; archive anything ambiguous."""
    def units(conn, source):
        if source is None:
            return {}
        return dict(conn.execute(
            "SELECT id, content FROM content_units WHERE source_id = ?", (source,)
        ))

    def index(rows):
        by_text = defaultdict(list)
        for uid, text in rows.items():
            key = " ".join(text.split())
            if key:
                by_text[key].append(uid)
        return by_text

    entries = []
    for source, successor in replacements.items():
        old, new = units(previous, source), units(current, successor)
        if any(uid <= published_mark and uid not in old for uid in new):
            raise ValueError(f"Replacement for source {source} reuses ids below the published mark")
        title = (current.execute("SELECT title FROM sources WHERE id = ?", (successor,)).fetchone()[0]
                 if successor is not None else None)
        old_text, new_text = index(old), index(new)
        for uid, text in old.items():
            if uid in new:
                # This row is staying under its id, possibly with an in-place
                # correction. A known move onto another old id is unsafe.
                key = " ".join(text.split())
                matches = new_text.get(key, [])
                if len(old_text.get(key, [])) == len(matches) == 1 and matches[0] != uid:
                    raise ValueError(f"Unit {uid} moved while its published id was reused")
                continue
            if current.execute("SELECT 1 FROM content_units WHERE id = ?", (uid,)).fetchone():
                raise ValueError(f"Published unit id {uid} was reused")
            key = " ".join(text.split())
            matches = new_text.get(key, [])
            target = matches[0] if len(old_text.get(key, [])) == len(matches) == 1 else None
            if target is not None and target <= published_mark:
                # A surviving copy is not a fresh destination for this unit.
                target = None
            entry = {"oldId": uid, "newId": target, "work": old_sources[source]["title"]}
            if target is not None:
                entry["newWork"] = title
            entries.append(entry)
    return sorted(entries, key=lambda row: row["oldId"])

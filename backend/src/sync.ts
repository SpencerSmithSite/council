import { entitlementsFor, isAnonymous, requireSession } from "./accounts";
import { SYNC_KINDS, SYNC_MAX_CHANGES, SYNC_MAX_ITEM_BYTES, SYNC_MAX_PULL } from "./config";
import type { Deps, Env } from "./env";
import { HttpError, byteLength, json, readJson } from "./http";

interface Change {
  kind: string;
  id: string;
  updated_at: number;
  deleted?: boolean;
  data?: unknown;
}

/** A device clock this far ahead is treated as now, so one bad clock can't win every edit forever. */
const MAX_CLOCK_LEAD_MS = 10 * 60 * 1000;

/**
 * POST /v1/sync. The device sends the rows it changed since its last sync
 * and the cursor it last received; it gets back every row changed since
 * that cursor (its own included) and a new cursor. The newest edit of a row
 * wins; a tie keeps what the server has. A row the server kept against the
 * device's edit comes back as well, whatever the cursor, so the device can take
 * it: it may have been sent long ago. Call again while `more` is true.
 */
export async function sync(request: Request, env: Env, deps: Deps): Promise<Response> {
  const now = deps.now();
  const session = await requireSession(request, env, now);
  const db = env.DB;
  if (await isAnonymous(db, session.userId)) {
    throw new HttpError(403, "sign_in_required", "Sign in with Apple or Google to sync.");
  }
  const plan = await entitlementsFor(db, session.userId, now);
  if (!plan.sync) throw new HttpError(402, "subscription_required", "Sync needs a Council Sync subscription.");

  const body = await readJson<{ since?: unknown; changes?: unknown }>(request, 8 * 1024 * 1024);
  const since = typeof body.since === "number" && Number.isFinite(body.since) && body.since >= 0 ? Math.floor(body.since) : 0;
  const changes = validate(body.changes ?? [], now);

  let refused: ReturnType<typeof validate> = [];
  if (changes.length > 0) {
    const n = changes.length;
    const statements: D1PreparedStatement[] = [
      db.prepare("INSERT OR IGNORE INTO sync_counters (user_id, seq) VALUES (?, 0)").bind(session.userId),
      db.prepare("UPDATE sync_counters SET seq = seq + ? WHERE user_id = ?").bind(n, session.userId),
    ];
    // D1 runs a batch as one transaction, so the counter and the rows that
    // take its numbers land together and no other device sees a gap.
    changes.forEach((change, i) => {
      statements.push(
        db
          .prepare(
            // An edit from a fast clock is taken as now, so sent again later it
            // would look newer than what came between. `clamped_from` keeps the
            // time the device gave, which a retry repeats and a new edit doesn't.
            `INSERT INTO sync_items (user_id, kind, id, updated_at, deleted, data, seq, clamped_from)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, (SELECT seq FROM sync_counters WHERE user_id = ?1) - ?7, ?8)
             ON CONFLICT (user_id, kind, id) DO UPDATE SET
               updated_at = excluded.updated_at, deleted = excluded.deleted,
               data = excluded.data, seq = excluded.seq,
               clamped_from = MAX(excluded.clamped_from, sync_items.clamped_from)
             WHERE excluded.updated_at > sync_items.updated_at
               AND ?9 <> sync_items.clamped_from
               AND (excluded.clamped_from = 0 OR excluded.clamped_from > sync_items.clamped_from)`,
          )
          .bind(
            session.userId,
            change.kind,
            change.id,
            change.updated_at,
            change.deleted ? 1 : 0,
            change.data,
            n - 1 - i,
            change.sent_at > change.updated_at ? change.sent_at : 0,
            change.sent_at,
          ),
      );
    });
    const outcomes = await db.batch(statements);
    refused = changes.filter((_, i) => outcomes[i + 2].meta.changes === 0);
  }

  const { results } = await db
    .prepare(
      `SELECT kind, id, updated_at, deleted, data, seq FROM sync_items
       WHERE user_id = ? AND seq > ? ORDER BY seq LIMIT ?`,
    )
    .bind(session.userId, since, SYNC_MAX_PULL)
    .all<Row>();
  const kept = refused.length ? await rowsFor(db, session.userId, refused, results) : [];
  const items = [...results, ...kept].map((row) => ({
    kind: row.kind,
    id: row.id,
    updated_at: row.updated_at,
    deleted: row.deleted === 1,
    data: row.data === null ? null : JSON.parse(row.data),
  }));
  return json({
    items,
    cursor: results.length ? results[results.length - 1].seq : since,
    more: results.length === SYNC_MAX_PULL,
  });
}

interface Row {
  kind: string;
  id: string;
  updated_at: number;
  deleted: number;
  data: string | null;
  seq: number;
}

/** The stored rows for `wanted`, less those already in `sent`. */
async function rowsFor(db: D1Database, userId: string, wanted: { kind: string; id: string }[], sent: Row[]): Promise<Row[]> {
  const already = new Set(sent.map((row) => `${row.kind}/${row.id}`));
  const missing = wanted.filter((row) => !already.has(`${row.kind}/${row.id}`)).map((row) => [row.kind, row.id]);
  if (missing.length === 0) return [];
  const { results } = await db
    .prepare(
      `SELECT s.kind, s.id, s.updated_at, s.deleted, s.data, s.seq FROM json_each(?2) AS w
       JOIN sync_items s ON s.user_id = ?1 AND s.kind = w.value ->> 0 AND s.id = w.value ->> 1`,
    )
    .bind(userId, JSON.stringify(missing))
    .all<Row>();
  return results;
}

/** `sent_at` is the time the device gave; `updated_at` what the server takes it as. */
function validate(
  raw: unknown,
  now: number,
): { kind: string; id: string; updated_at: number; sent_at: number; deleted: boolean; data: string | null }[] {
  if (!Array.isArray(raw)) throw new HttpError(400, "bad_request", "changes must be a list.");
  if (raw.length > SYNC_MAX_CHANGES) throw new HttpError(413, "too_many_changes", `Send at most ${SYNC_MAX_CHANGES} changes at a time.`);
  const seen = new Set<string>();
  const out = [];
  for (const item of raw as Change[]) {
    if (!item || typeof item !== "object") throw new HttpError(400, "bad_request", "Each change must be an object.");
    if (!SYNC_KINDS.has(item.kind)) throw new HttpError(400, "bad_kind", `Unknown kind: ${String(item.kind).slice(0, 40)}.`);
    if (typeof item.id !== "string" || !/^[A-Za-z0-9_.:-]{1,64}$/.test(item.id)) {
      throw new HttpError(400, "bad_request", "Each change needs an id of up to 64 letters, digits or - _ . :");
    }
    if (typeof item.updated_at !== "number" || !(item.updated_at >= 0 && item.updated_at <= Number.MAX_SAFE_INTEGER)) {
      throw new HttpError(400, "bad_request", "Each change needs updated_at in milliseconds.");
    }
    const key = `${item.kind}/${item.id}`;
    if (seen.has(key)) throw new HttpError(400, "bad_request", `${key} appears twice.`);
    seen.add(key);
    const deleted = item.deleted === true;
    const data = deleted || item.data === undefined || item.data === null ? null : JSON.stringify(item.data);
    if (!deleted && data === null) throw new HttpError(400, "bad_request", `${key} has no data.`);
    if (data && byteLength(data) > SYNC_MAX_ITEM_BYTES) throw new HttpError(413, "too_large", `${key} is too large to sync.`);
    const sentAt = Math.floor(item.updated_at);
    out.push({
      kind: item.kind,
      id: item.id,
      updated_at: Math.min(sentAt, now + MAX_CLOCK_LEAD_MS),
      sent_at: sentAt,
      deleted,
      data,
    });
  }
  return out;
}

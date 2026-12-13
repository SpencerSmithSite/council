import { entitlementsFor, isAnonymous, requireSession } from "./accounts";
import { SYNC_KINDS, SYNC_MAX_CHANGES, SYNC_MAX_ITEM_BYTES, SYNC_MAX_PULL } from "./config";
import type { Deps, Env } from "./env";
import { HttpError, json, readJson } from "./http";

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
 * wins; a tie keeps what the server has. Call again while `more` is true.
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
            `INSERT INTO sync_items (user_id, kind, id, updated_at, deleted, data, seq)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, (SELECT seq FROM sync_counters WHERE user_id = ?1) - ?7)
             ON CONFLICT (user_id, kind, id) DO UPDATE SET
               updated_at = excluded.updated_at, deleted = excluded.deleted,
               data = excluded.data, seq = excluded.seq
             WHERE excluded.updated_at > sync_items.updated_at`,
          )
          .bind(session.userId, change.kind, change.id, change.updated_at, change.deleted ? 1 : 0, change.data, n - 1 - i),
      );
    });
    await db.batch(statements);
  }

  const { results } = await db
    .prepare(
      `SELECT kind, id, updated_at, deleted, data, seq FROM sync_items
       WHERE user_id = ? AND seq > ? ORDER BY seq LIMIT ?`,
    )
    .bind(session.userId, since, SYNC_MAX_PULL)
    .all<{ kind: string; id: string; updated_at: number; deleted: number; data: string | null; seq: number }>();
  const items = results.map((row) => ({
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

function validate(raw: unknown, now: number): { kind: string; id: string; updated_at: number; deleted: boolean; data: string | null }[] {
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
    if (typeof item.updated_at !== "number" || !Number.isFinite(item.updated_at) || item.updated_at < 0) {
      throw new HttpError(400, "bad_request", "Each change needs updated_at in milliseconds.");
    }
    const key = `${item.kind}/${item.id}`;
    if (seen.has(key)) throw new HttpError(400, "bad_request", `${key} appears twice.`);
    seen.add(key);
    const deleted = item.deleted === true;
    const data = deleted || item.data === undefined || item.data === null ? null : JSON.stringify(item.data);
    if (!deleted && data === null) throw new HttpError(400, "bad_request", `${key} has no data.`);
    if (data && data.length > SYNC_MAX_ITEM_BYTES) throw new HttpError(413, "too_large", `${key} is too large to sync.`);
    out.push({
      kind: item.kind,
      id: item.id,
      updated_at: Math.min(Math.floor(item.updated_at), now + MAX_CLOCK_LEAD_MS),
      deleted,
      data,
    });
  }
  return out;
}

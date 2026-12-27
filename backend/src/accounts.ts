import { list, reviewBuild, type Deps, type Env, type IdClaims } from "./env";
import { featuresFor } from "./config";
import { HttpError, base64Url, sha256Hex } from "./http";

export type Provider = "apple" | "google";

/** Devices one App Store purchase can be signed in on before the least used is dropped. */
export const MAX_ANONYMOUS_SESSIONS = 10;

/** True in SQL while the account bound to it has no Apple or Google sign-in. */
const STILL_ANONYMOUS = "NOT EXISTS (SELECT 1 FROM identities i WHERE i.user_id = ? AND i.provider IN ('apple', 'google'))";

export interface Session {
  userId: string;
  tokenHash: string;
}

/** Refresh a session's last-used time at most once a day, to spare writes. */
const TOUCH_INTERVAL_MS = 24 * 60 * 60 * 1000;

/**
 * A new account that `subject` signs in to, or the account it already signs in
 * to: two first sign-ins at once must both end up in the same one.
 */
export async function createUser(
  db: D1Database,
  provider: Provider | "appstore",
  subject: string,
  now: number,
  claims?: Partial<IdClaims>,
): Promise<{ userId: string; created: boolean }> {
  const id = crypto.randomUUID();
  await db.batch([
    db
      .prepare("INSERT INTO users (id, created_at, email, name) VALUES (?, ?, ?, ?)")
      .bind(id, now, claims?.email ?? null, claims?.name ?? null),
    db
      .prepare(
        `INSERT INTO identities (provider, subject, user_id, created_at) VALUES (?, ?, ?, ?)
         ON CONFLICT (provider, subject) DO NOTHING`,
      )
      .bind(provider, subject, id, now),
    db.prepare("DELETE FROM users WHERE id = ?1 AND NOT EXISTS (SELECT 1 FROM identities WHERE user_id = ?1)").bind(id),
  ]);
  const userId = (await accountOf(db, provider, subject)) ?? id;
  return { userId, created: userId === id };
}

export async function accountOf(db: D1Database, provider: string, subject: string): Promise<string | null> {
  const row = await db
    .prepare("SELECT user_id FROM identities WHERE provider = ? AND subject = ?")
    .bind(provider, subject)
    .first<{ user_id: string }>();
  return row?.user_id ?? null;
}

function newToken(): string {
  return "cs_" + base64Url(crypto.getRandomValues(new Uint8Array(32)));
}

export async function issueSession(db: D1Database, userId: string, now: number): Promise<string> {
  const token = newToken();
  await db
    .prepare("INSERT INTO sessions (token_hash, user_id, created_at, last_used_at) VALUES (?, ?, ?, ?)")
    .bind(await sha256Hex(token), userId, now, now)
    .run();
  return token;
}

/**
 * A session for an account opened by its purchase alone, or null if it has
 * become a full one. Every call makes another, so only the most recent stay.
 */
export async function issueAnonymousSession(db: D1Database, userId: string, now: number): Promise<string | null> {
  const token = newToken();
  const made = await db
    .prepare(
      `INSERT INTO sessions (token_hash, user_id, created_at, last_used_at)
       SELECT ?, id, ?, ? FROM users WHERE id = ? AND ${STILL_ANONYMOUS}`,
    )
    .bind(await sha256Hex(token), now, now, userId, userId)
    .run();
  if (made.meta.changes === 0) return null;
  await db
    .prepare(
      `DELETE FROM sessions WHERE user_id = ?1 AND token_hash NOT IN
         (SELECT token_hash FROM sessions WHERE user_id = ?1 ORDER BY last_used_at DESC, rowid DESC LIMIT ?2)`,
    )
    .bind(userId, MAX_ANONYMOUS_SESSIONS)
    .run();
  return token;
}

export async function authenticate(request: Request, env: Env, now: number): Promise<Session | null> {
  const header = request.headers.get("authorization") ?? "";
  const match = /^Bearer\s+(cs_[A-Za-z0-9_-]{20,})$/.exec(header);
  if (!match) return null;
  const tokenHash = await sha256Hex(match[1]);
  const row = await env.DB.prepare("SELECT user_id, last_used_at FROM sessions WHERE token_hash = ?")
    .bind(tokenHash)
    .first<{ user_id: string; last_used_at: number }>();
  if (!row) return null;
  if (now - row.last_used_at > TOUCH_INTERVAL_MS) {
    await env.DB.prepare("UPDATE sessions SET last_used_at = ? WHERE token_hash = ?").bind(now, tokenHash).run();
  }
  return { userId: row.user_id, tokenHash };
}

export async function requireSession(request: Request, env: Env, now: number): Promise<Session> {
  const session = await authenticate(request, env, now);
  if (!session) throw new HttpError(401, "not_signed_in", "Sign in to Council first.");
  return session;
}

/** An account with no Apple or Google sign-in, made from an App Store purchase alone. */
export async function isAnonymous(db: D1Database, userId: string): Promise<boolean> {
  const row = await db
    .prepare("SELECT 1 AS one FROM identities WHERE user_id = ? AND provider IN ('apple', 'google') LIMIT 1")
    .bind(userId)
    .first();
  return row === null;
}

/**
 * Sign in with Apple or Google. A device that bought a plan before signing
 * in carries an anonymous session; its purchases move into the account it
 * signs in to. Signing in with a new identity while in another full account
 * switches accounts rather than joining the two.
 *
 * Any device with the same purchase can hold a session on the anonymous
 * account. When it becomes someone's full account all of those end, and the
 * device that signed in goes on with the one made here; the others are asked to
 * sign in too. The session a device signs in with always ends, so that signing
 * out afterwards leaves nothing behind that still opens the account.
 */
export async function signIn(
  env: Env,
  deps: Deps,
  provider: Provider,
  token: string,
  current: Session | null,
  name?: string,
): Promise<{ token: string; userId: string; created: boolean }> {
  const audiences = list(provider === "apple" ? env.APPLE_AUDIENCES : env.GOOGLE_AUDIENCES);
  if (audiences.length === 0) throw new HttpError(503, "not_configured", `${provider} sign-in is not set up yet.`);
  let claims: IdClaims;
  try {
    claims =
      provider === "apple"
        ? await deps.verifyAppleIdToken(token, audiences)
        : await deps.verifyGoogleIdToken(token, audiences);
  } catch {
    throw new HttpError(401, "bad_sign_in", "That sign-in could not be checked. Please try again.");
  }
  // Apple sends the person's name only to the app, on the first sign-in.
  if (!claims.name && name) claims = { ...claims, name: name.slice(0, 200) };

  const db = env.DB;
  const now = deps.now();
  let account = await accountOf(db, provider, claims.sub);
  let created = false;
  if (!account && current) {
    await promote(db, provider, claims.sub, current, now);
    account = await accountOf(db, provider, claims.sub);
  }
  if (!account) ({ userId: account, created } = await createUser(db, provider, claims.sub, now, claims));
  const userId = account;
  if (current && current.userId !== userId) await mergeInto(db, current.userId, userId);
  await db
    .prepare("UPDATE users SET email = COALESCE(email, ?), name = COALESCE(name, ?) WHERE id = ?")
    .bind(claims.email ?? null, claims.name ?? null, userId)
    .run();
  if (current) await db.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(current.tokenHash).run();
  return { token: await issueSession(db, userId, now), userId, created };
}

/**
 * Make the current anonymous account the full account of `subject`. Does
 * nothing when it is already someone's, or when another sign-in gets there
 * first: each statement checks again, inside the one transaction.
 */
async function promote(db: D1Database, provider: Provider, subject: string, current: Session, now: number) {
  const from = current.userId;
  await db.batch([
    db.prepare(`DELETE FROM sessions WHERE user_id = ? AND ${STILL_ANONYMOUS}`).bind(from, from),
    // The purchase alone no longer opens this account.
    db.prepare(`DELETE FROM identities WHERE user_id = ? AND provider = 'appstore' AND ${STILL_ANONYMOUS}`).bind(from, from),
    db
      .prepare(
        `INSERT INTO identities (provider, subject, user_id, created_at)
         SELECT ?, ?, id, ? FROM users WHERE id = ? AND ${STILL_ANONYMOUS}
         ON CONFLICT (provider, subject) DO NOTHING`,
      )
      .bind(provider, subject, now, from, from),
  ]);
}

/**
 * Move an anonymous account's purchases and AI use into a full account, then
 * remove it. Does nothing to an account that is, or has just become, full.
 */
async function mergeInto(db: D1Database, from: string, to: string) {
  await db.batch([
    db.prepare(`UPDATE subscriptions SET user_id = ? WHERE user_id = ? AND ${STILL_ANONYMOUS}`).bind(to, from, from),
    db
      .prepare(
        `INSERT INTO ai_usage (user_id, period, micro_usd, questions)
         SELECT ?, period, micro_usd, questions FROM ai_usage WHERE user_id = ? AND ${STILL_ANONYMOUS}
         ON CONFLICT (user_id, period) DO UPDATE SET
           micro_usd = ai_usage.micro_usd + excluded.micro_usd,
           questions = ai_usage.questions + excluded.questions`,
      )
      .bind(to, from, from),
    // Its sessions, identities and usage go with it.
    db.prepare(`DELETE FROM users WHERE id = ? AND ${STILL_ANONYMOUS}`).bind(from, from),
  ]);
}

/**
 * Everything stored about a person, removed. Subscriptions are kept but
 * unlinked: Apple keeps billing until the person cancels in Settings, and a
 * later purchase restore or sign-in links the row again. What it keeps is the
 * plan's own record: its dates, and how much of its trial and of this month's
 * Council AI is used.
 */
export function deleteUserStatements(db: D1Database, userId: string): D1PreparedStatement[] {
  return [
    db.prepare("UPDATE subscriptions SET user_id = NULL WHERE user_id = ?").bind(userId),
    db.prepare("DELETE FROM sync_items WHERE user_id = ?").bind(userId),
    db.prepare("DELETE FROM sync_ahead WHERE user_id = ?").bind(userId),
    db.prepare("DELETE FROM sync_counters WHERE user_id = ?").bind(userId),
    db.prepare("DELETE FROM ai_usage WHERE user_id = ?").bind(userId),
    db.prepare("DELETE FROM sessions WHERE user_id = ?").bind(userId),
    db.prepare("DELETE FROM identities WHERE user_id = ?").bind(userId),
    db.prepare("DELETE FROM users WHERE id = ?").bind(userId),
  ];
}

export interface Entitlements {
  ai: boolean;
  sync: boolean;
  supporter: boolean;
  /** True when Council AI comes only from free trials. */
  aiTrialOnly: boolean;
  /** The subscription Council AI is counted against: a paid one if there is one. */
  aiSubscription?: {
    source: string;
    originalId: string;
    productId: string;
    environment: string | null;
    period: string | null;
    microUsd: number;
  };
  expiresAt: number | null;
}

/**
 * What an account's plans give it. An App Store plan counts only while its
 * environment is one the Worker accepts: a practice purchase taken before
 * Sandbox was refused gives nothing now. One made by Apple's reviewers counts
 * only while the build it came from is still the one under review.
 */
export async function entitlementsFor(env: Env, userId: string, now: number): Promise<Entitlements> {
  const { results } = await env.DB
    .prepare(
      `SELECT source, original_id, product_id, environment, expires_at, is_trial, ai_period, ai_micro_usd
       FROM subscriptions WHERE user_id = ?1 AND revoked = 0 AND expires_at > ?2
         AND (source <> 'appstore' OR environment IN (SELECT value FROM json_each(?3))
              OR (environment = 'Sandbox' AND review_build = ?4))
       ORDER BY is_trial, source, original_id`,
    )
    .bind(userId, now, JSON.stringify(list(env.APPSTORE_ENVIRONMENTS)), reviewBuild(env, now))
    .all<{
      source: string;
      original_id: string;
      product_id: string;
      environment: string | null;
      expires_at: number;
      is_trial: number;
      ai_period: string | null;
      ai_micro_usd: number;
    }>();
  const out: Entitlements = { ai: false, sync: false, supporter: false, aiTrialOnly: false, expiresAt: null };
  for (const row of results) {
    const features = featuresFor(row.product_id);
    if (!features) continue;
    out.ai ||= features.ai;
    out.sync ||= features.sync;
    out.supporter ||= features.supporter;
    out.expiresAt = Math.max(out.expiresAt ?? 0, row.expires_at);
    if (features.ai && !out.aiSubscription) {
      // Paid ones come first, so a trial here means there is nothing else.
      out.aiTrialOnly = row.is_trial === 1;
      out.aiSubscription = {
        source: row.source,
        originalId: row.original_id,
        productId: row.product_id,
        environment: row.environment,
        period: row.ai_period,
        microUsd: row.ai_micro_usd,
      };
    }
  }
  return out;
}

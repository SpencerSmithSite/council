import { list, type Deps, type Env, type IdClaims } from "./env";
import { featuresFor } from "./config";
import { HttpError, base64Url, sha256Hex } from "./http";

export type Provider = "apple" | "google";

export interface Session {
  userId: string;
  tokenHash: string;
}

/** Refresh a session's last-used time at most once a day, to spare writes. */
const TOUCH_INTERVAL_MS = 24 * 60 * 60 * 1000;

export async function createUser(db: D1Database, now: number, claims?: Partial<IdClaims>): Promise<string> {
  const id = crypto.randomUUID();
  await db
    .prepare("INSERT INTO users (id, created_at, email, name) VALUES (?, ?, ?, ?)")
    .bind(id, now, claims?.email ?? null, claims?.name ?? null)
    .run();
  return id;
}

export async function issueSession(db: D1Database, userId: string, now: number): Promise<string> {
  const token = "cs_" + base64Url(crypto.getRandomValues(new Uint8Array(32)));
  await db
    .prepare("INSERT INTO sessions (token_hash, user_id, created_at, last_used_at) VALUES (?, ?, ?, ?)")
    .bind(await sha256Hex(token), userId, now, now)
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
  const existing = await db
    .prepare("SELECT user_id FROM identities WHERE provider = ? AND subject = ?")
    .bind(provider, claims.sub)
    .first<{ user_id: string }>();
  const anonymous = current ? await isAnonymous(db, current.userId) : false;

  let userId: string;
  let created = false;
  if (existing) {
    userId = existing.user_id;
    if (current && anonymous && current.userId !== userId) await mergeInto(db, current.userId, userId);
  } else if (current && anonymous) {
    userId = current.userId;
    await addIdentity(db, provider, claims.sub, userId, now);
  } else {
    userId = await createUser(db, now, claims);
    await addIdentity(db, provider, claims.sub, userId, now);
    created = true;
  }
  await db
    .prepare("UPDATE users SET email = COALESCE(email, ?), name = COALESCE(name, ?) WHERE id = ?")
    .bind(claims.email ?? null, claims.name ?? null, userId)
    .run();
  if (current && current.userId !== userId) {
    await db.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(current.tokenHash).run();
  }
  return { token: await issueSession(db, userId, now), userId, created };
}

async function addIdentity(db: D1Database, provider: string, subject: string, userId: string, now: number) {
  await db
    .prepare("INSERT INTO identities (provider, subject, user_id, created_at) VALUES (?, ?, ?, ?)")
    .bind(provider, subject, userId, now)
    .run();
}

/** Move an anonymous account's purchases and AI use into a full account, then remove it. */
async function mergeInto(db: D1Database, from: string, to: string) {
  await db.batch([
    db.prepare("UPDATE subscriptions SET user_id = ? WHERE user_id = ?").bind(to, from),
    db.prepare("UPDATE identities SET user_id = ? WHERE user_id = ?").bind(to, from),
    db
      .prepare(
        `INSERT INTO ai_usage (user_id, period, micro_usd, questions)
         SELECT ?, period, micro_usd, questions FROM ai_usage WHERE user_id = ?
         ON CONFLICT (user_id, period) DO UPDATE SET
           micro_usd = ai_usage.micro_usd + excluded.micro_usd,
           questions = ai_usage.questions + excluded.questions`,
      )
      .bind(to, from),
    ...deleteUserStatements(db, from),
  ]);
}

/**
 * Everything stored about a person, removed. Subscriptions are kept but
 * unlinked: Apple keeps billing until the person cancels in Settings, and a
 * later purchase restore or sign-in links the row again.
 */
export function deleteUserStatements(db: D1Database, userId: string): D1PreparedStatement[] {
  return [
    db.prepare("UPDATE subscriptions SET user_id = NULL WHERE user_id = ?").bind(userId),
    db.prepare("DELETE FROM sync_items WHERE user_id = ?").bind(userId),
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
  /** The trial subscription whose question count applies, when aiTrialOnly. */
  trialSubscription?: { source: string; originalId: string; questions: number };
  expiresAt: number | null;
}

export async function entitlementsFor(db: D1Database, userId: string, now: number): Promise<Entitlements> {
  const { results } = await db
    .prepare(
      `SELECT source, original_id, product_id, expires_at, is_trial, trial_questions
       FROM subscriptions WHERE user_id = ? AND revoked = 0 AND expires_at > ?`,
    )
    .bind(userId, now)
    .all<{
      source: string;
      original_id: string;
      product_id: string;
      expires_at: number;
      is_trial: number;
      trial_questions: number;
    }>();
  const out: Entitlements = { ai: false, sync: false, supporter: false, aiTrialOnly: false, expiresAt: null };
  let paidAi = false;
  for (const row of results) {
    const features = featuresFor(row.product_id);
    if (!features) continue;
    out.ai ||= features.ai;
    out.sync ||= features.sync;
    out.supporter ||= features.supporter;
    out.expiresAt = Math.max(out.expiresAt ?? 0, row.expires_at);
    if (features.ai && !row.is_trial) paidAi = true;
    if (features.ai && row.is_trial && !out.trialSubscription) {
      out.trialSubscription = { source: row.source, originalId: row.original_id, questions: row.trial_questions };
    }
  }
  out.aiTrialOnly = out.ai && !paidAi;
  if (!out.aiTrialOnly) delete out.trialSubscription;
  return out;
}

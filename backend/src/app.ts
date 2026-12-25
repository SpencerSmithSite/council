import { authenticate, deleteUserStatements, entitlementsFor, isAnonymous, requireSession, signIn } from "./accounts";
import { chatCompletions, usageFor } from "./ai";
import { handleNotification, postTransaction } from "./appstore";
import { PLANS } from "./config";
import type { Deps, Env } from "./env";
import { HttpError, errorResponse, json, readJson, requireString } from "./http";
import { sync } from "./sync";

type Handler = (request: Request, env: Env, deps: Deps, ctx: ExecutionContext) => Promise<Response>;

/** The account a session belongs to, its plan and this month's Council AI use. */
async function me(request: Request, env: Env, deps: Deps): Promise<Response> {
  const now = deps.now();
  const session = await requireSession(request, env, now);
  return json(await accountSummary(env, session.userId, now));
}

async function accountSummary(env: Env, userId: string, now: number) {
  const db = env.DB;
  const user = await db.prepare("SELECT id, email, name FROM users WHERE id = ?").bind(userId).first<{ id: string; email: string | null; name: string | null }>();
  if (!user) throw new HttpError(401, "not_signed_in", "Sign in to Council first.");
  const plan = await entitlementsFor(env, userId, now);
  return {
    user: { ...user, anonymous: await isAnonymous(db, userId) },
    plan: {
      ai: plan.ai,
      sync: plan.sync,
      supporter: plan.supporter,
      ai_trial: plan.aiTrialOnly,
      expires_at: plan.expiresAt ? new Date(plan.expiresAt).toISOString() : null,
    },
    ai_usage: plan.ai ? await usageFor(db, userId, now, plan.aiSubscription) : null,
  };
}

const routes: Record<string, Handler> = {
  "GET /v1/plans": async () =>
    json({ plans: Object.entries(PLANS).map(([key, p]) => ({ key, name: p.name, monthly_usd: p.monthlyUsd, yearly_usd: p.yearlyUsd, ...p.features })) }),

  "POST /v1/auth/apple": async (request, env, deps) => {
    const body = await readJson<{ identity_token?: unknown; name?: unknown }>(request);
    const current = await authenticate(request, env, deps.now());
    const result = await signIn(env, deps, "apple", requireString(body.identity_token, "identity_token"), current,
      typeof body.name === "string" ? body.name : undefined);
    return json({ token: result.token, created: result.created, ...(await accountSummary(env, result.userId, deps.now())) });
  },

  "POST /v1/auth/google": async (request, env, deps) => {
    const body = await readJson<{ id_token?: unknown }>(request);
    const current = await authenticate(request, env, deps.now());
    const result = await signIn(env, deps, "google", requireString(body.id_token, "id_token"), current);
    return json({ token: result.token, created: result.created, ...(await accountSummary(env, result.userId, deps.now())) });
  },

  "POST /v1/auth/sign-out": async (request, env, deps) => {
    const session = await requireSession(request, env, deps.now());
    await env.DB.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(session.tokenHash).run();
    return json({ ok: true });
  },

  "GET /v1/me": me,

  // App Review rule 5.1.1(v): accounts can be deleted from inside the app.
  "DELETE /v1/me": async (request, env, deps) => {
    const session = await requireSession(request, env, deps.now());
    await env.DB.batch(deleteUserStatements(env.DB, session.userId));
    return json({ deleted: true });
  },

  "POST /v1/appstore/transactions": async (request, env, deps) => {
    const body = await readJson<{ signed_transaction?: unknown; signed_app_transaction?: unknown }>(request);
    const session = await authenticate(request, env, deps.now());
    const signedApp = body.signed_app_transaction == null ? undefined : requireString(body.signed_app_transaction, "signed_app_transaction", 64_000);
    const result = await postTransaction(env, deps, requireString(body.signed_transaction, "signed_transaction", 64_000), session, signedApp);
    if ("signInRequired" in result) {
      throw new HttpError(409, "sign_in_required", "This subscription belongs to a Council account. Sign in to use it.");
    }
    return json({ ...(result.token ? { token: result.token } : {}), ...(await accountSummary(env, result.userId, deps.now())) });
  },

  // Set this URL as the App Store Server Notifications V2 URL in App Store Connect.
  "POST /v1/appstore/notifications": async (request, env, deps) => {
    const body = await readJson<{ signedPayload?: unknown }>(request);
    await handleNotification(env, deps, requireString(body.signedPayload, "signedPayload", 200_000));
    return json({ ok: true });
  },

  "POST /v1/ai/chat/completions": chatCompletions,
  "POST /v1/sync": (request, env, deps) => sync(request, env, deps),
};

/**
 * The calls anyone can make without a session, each of which writes to the
 * database or has a signature checked. Apple's notices are left out: many come
 * at once from few addresses, and a lost one is a renewal missed.
 */
const LIMITED = new Set(["POST /v1/auth/apple", "POST /v1/auth/google", "POST /v1/appstore/transactions"]);

async function checkRate(route: string, request: Request, env: Env): Promise<void> {
  const address = request.headers.get("cf-connecting-ip");
  if (!env.SIGN_IN_LIMITER || !address || !LIMITED.has(route)) return;
  const { success } = await env.SIGN_IN_LIMITER.limit({ key: `${route} ${address}` });
  if (!success) throw new HttpError(429, "too_many_requests", "Too many tries. Please wait a minute and try again.");
}

export function createApp(deps: Deps) {
  return {
    async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
      const url = new URL(request.url);
      const route = `${request.method} ${url.pathname}`;
      const handler = routes[route];
      try {
        if (!handler) throw new HttpError(404, "not_found", "No such endpoint.");
        await checkRate(route, request, env);
        return await handler(request, env, deps, ctx);
      } catch (error) {
        if (error instanceof HttpError) return errorResponse(error);
        console.error("unhandled", error);
        return errorResponse(new HttpError(500, "server_error", "Something went wrong on Council's server."));
      }
    },
  };
}

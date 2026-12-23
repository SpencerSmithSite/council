import { entitlementsFor, requireSession, type Entitlements, type Session } from "./accounts";
import { AI_MAX_INPUT_CHARS, AI_MODEL, AI_MONTHLY_CAP_MICRO_USD, TRIAL_QUESTION_CAP } from "./config";
import type { ChatRequest, ChatStream, Deps, Env } from "./env";
import { HttpError, byteLength, monthOf, readJson, startOfNextMonth } from "./http";

interface OpenAiMessage {
  role: string;
  content: unknown;
}

/** The apps send the OpenAI chat shape their Custom provider already speaks. */
export function toChatRequest(body: { messages?: unknown; max_tokens?: unknown }): ChatRequest {
  if (!Array.isArray(body.messages) || body.messages.length === 0) {
    throw new HttpError(400, "bad_request", "messages is missing.");
  }
  const system: string[] = [];
  const messages: ChatRequest["messages"] = [];
  let chars = 0;
  for (const raw of body.messages as OpenAiMessage[]) {
    const text = textOf(raw?.content);
    chars += text.length;
    if (text.trim() === "") {
      // An answer that was stopped before it began. Nothing else may be blank.
      if (raw?.role === "assistant") continue;
      throw new HttpError(400, "bad_request", "A message has no text.");
    }
    if (raw?.role === "system" || raw?.role === "developer") system.push(text);
    else if (raw?.role === "user" || raw?.role === "assistant") {
      const last = messages.at(-1);
      // Anthropic wants turns to alternate; join neighbours from one side.
      if (last && last.role === raw.role) last.content += "\n\n" + text;
      else messages.push({ role: raw.role, content: text });
    } else throw new HttpError(400, "bad_request", "Each message needs a role of system, user or assistant.");
  }
  if (chars > AI_MAX_INPUT_CHARS) throw new HttpError(413, "too_large", "That question carries too much text.");
  if (messages.length === 0 || messages[0].role !== "user") {
    throw new HttpError(400, "bad_request", "The conversation must start with a user message.");
  }
  const asked = typeof body.max_tokens === "number" ? Math.floor(body.max_tokens) : AI_MODEL.maxOutputTokens;
  return {
    system: system.length ? system.join("\n\n") : undefined,
    messages,
    maxTokens: Math.max(256, Math.min(asked, AI_MODEL.maxOutputTokens)),
  };
}

function textOf(content: unknown): string {
  if (typeof content === "string") return content;
  if (Array.isArray(content)) {
    // Left out unsaid, a picture would be answered as if it had been seen.
    return content
      .map((part: { type?: unknown; text?: unknown } | null) => {
        if (part?.type === "text" && typeof part.text === "string") return part.text;
        throw new HttpError(400, "bad_request", "Message content must be text.");
      })
      .join("");
  }
  throw new HttpError(400, "bad_request", "Message content must be text.");
}

export function costMicroUsd(inputTokens: number, outputTokens: number): number {
  return Math.ceil(inputTokens * AI_MODEL.inputMicroUsdPerToken + outputTokens * AI_MODEL.outputMicroUsdPerToken);
}

type AiSubscription = NonNullable<Entitlements["aiSubscription"]>;

/**
 * What the person has used this month, and their cap, for Settings. The cap is
 * counted for the account and for the plan, and whichever has more used holds:
 * a plan can come from an account since deleted.
 */
export async function usageFor(db: D1Database, userId: string, now: number, plan?: AiSubscription) {
  const row = await db
    .prepare("SELECT micro_usd, questions FROM ai_usage WHERE user_id = ? AND period = ?")
    .bind(userId, monthOf(now))
    .first<{ micro_usd: number; questions: number }>();
  const used = Math.max(row?.micro_usd ?? 0, plan?.period === monthOf(now) ? plan.microUsd : 0);
  return {
    period: monthOf(now),
    questions: row?.questions ?? 0,
    used_fraction: Math.min(1, used / AI_MONTHLY_CAP_MICRO_USD),
    resets_at: new Date(startOfNextMonth(now)).toISOString(),
  };
}

/** One question's place under the month's cap (and the trial's), taken before it is asked. */
interface Hold {
  userId: string;
  /** The session it was asked with, which has to be there still. */
  tokenHash: string;
  now: number;
  period: string;
  plan: AiSubscription;
  trial: boolean;
  microUsd: number;
}

/**
 * Takes the question's likely cost off the month before asking it, so that
 * questions sent at the same moment can't all pass on the same total. Returns
 * which limit is reached, if one is, or "gone" when the plan is no longer this
 * account's as it was read: a question can take a while to arrive, and the plan
 * can end or pass to someone else meanwhile.
 */
async function takeHold(db: D1Database, hold: Hold): Promise<"month" | "trial" | "gone" | null> {
  const { userId, tokenHash, now, period, plan, trial, microUsd } = hold;
  const stillTheirs = `source = ?1 AND original_id = ?2 AND user_id = ?3 AND revoked = 0 AND expires_at > ?4 AND is_trial = ?5
         AND EXISTS (SELECT 1 FROM sessions WHERE token_hash = ?6 AND user_id = ?3)`;
  const asked = [plan.source, plan.originalId, userId, now, trial ? 1 : 0, tokenHash];
  const onPlan = await db
    .prepare(
      `UPDATE subscriptions SET
         trial_questions = trial_questions + ?5,
         ai_micro_usd = CASE WHEN ai_period = ?7 THEN ai_micro_usd ELSE 0 END + ?8,
         ai_period = ?7
       WHERE ${stillTheirs}
         AND (?5 = 0 OR trial_questions < ?9)
         AND (ai_period IS NULL OR ai_period < ?7 OR (ai_period = ?7 AND ai_micro_usd + ?8 <= ?10))`,
    )
    .bind(...asked, period, microUsd, TRIAL_QUESTION_CAP, AI_MONTHLY_CAP_MICRO_USD)
    .run();
  if (onPlan.meta.changes === 0) {
    const row = await db
      .prepare(`SELECT trial_questions FROM subscriptions WHERE ${stillTheirs}`)
      .bind(...asked)
      .first<{ trial_questions: number }>();
    if (!row) return "gone";
    return trial && row.trial_questions >= TRIAL_QUESTION_CAP ? "trial" : "month";
  }
  const giveBack = () => planAdjustment(db, hold, -microUsd, trial ? -1 : 0).run();
  const onAccount = await db
    .prepare(
      `INSERT INTO ai_usage (user_id, period, micro_usd, questions) VALUES (?1, ?2, ?3, 1)
       ON CONFLICT (user_id, period) DO UPDATE SET
         micro_usd = ai_usage.micro_usd + excluded.micro_usd, questions = ai_usage.questions + 1
       WHERE ai_usage.micro_usd + excluded.micro_usd <= ?4`,
    )
    .bind(userId, period, microUsd, AI_MONTHLY_CAP_MICRO_USD)
    .run()
    .catch(async (error) => {
      // The account can be deleted between the two.
      await giveBack();
      throw error;
    });
  if (onAccount.meta.changes === 0) {
    await giveBack();
    return "month";
  }
  return null;
}

async function requirePlan(env: Env, userId: string, now: number) {
  const plan = await entitlementsFor(env, userId, now);
  if (!plan.ai || !plan.aiSubscription) throw new HttpError(402, "subscription_required", "Council AI needs a Council AI subscription.");
  return { subscription: plan.aiSubscription, trial: plan.aiTrialOnly };
}

/** The hold for a question, and the limit that kept it from being taken, if one did. */
async function holdFor(env: Env, deps: Deps, session: Session, chat: ChatRequest) {
  for (let tries = 0; ; tries++) {
    const now = deps.now();
    const { subscription: plan, trial } = await requirePlan(env, session.userId, now);
    const hold: Hold = { ...session, now, period: monthOf(now), plan, trial, microUsd: highestCost(chat) };
    const reached = await takeHold(env.DB, hold);
    if (reached !== "gone") return { hold, reached };
    const signedIn = await env.DB.prepare("SELECT 1 FROM sessions WHERE token_hash = ?").bind(session.tokenHash).first();
    if (!signedIn) throw new HttpError(401, "not_signed_in", "Sign in to Council first.");
    // The plan changed in between, and the account may have another.
    if (tries >= 2) throw new HttpError(409, "plan_changed", "Your plan has just changed. Please ask again.");
  }
}

/** Replaces the held cost with the real one; null gives the question back. */
async function settle(db: D1Database, hold: Hold, microUsd: number | null): Promise<void> {
  const change = (microUsd ?? 0) - hold.microUsd;
  const questions = microUsd === null ? -1 : 0;
  await db.batch([
    db
      .prepare("UPDATE ai_usage SET micro_usd = MAX(0, micro_usd + ?), questions = MAX(0, questions + ?) WHERE user_id = ? AND period = ?")
      .bind(change, questions, hold.userId, hold.period),
    planAdjustment(db, hold, change, hold.trial ? questions : 0),
  ]);
}

function planAdjustment(db: D1Database, hold: Hold, microUsd: number, questions: number): D1PreparedStatement {
  return db
    .prepare(
      `UPDATE subscriptions SET
         trial_questions = MAX(0, trial_questions + ?1),
         ai_micro_usd = CASE WHEN ai_period = ?2 THEN MAX(0, ai_micro_usd + ?3) ELSE ai_micro_usd END
       WHERE source = ?4 AND original_id = ?5`,
    )
    .bind(questions, hold.period, microUsd, hold.plan.source, hold.plan.originalId);
}

/** Tokens the model's own formatting can add, for the request and for each message. */
const REQUEST_OVERHEAD_TOKENS = 64;
const MESSAGE_OVERHEAD_TOKENS = 16;

/**
 * The most the question can cost. A token is at least one byte of the text,
 * whatever the script, and the answer is at most as long as was allowed. For
 * English this is three or four times what the text comes to, but the longest
 * question allowed still holds only about a hundredth of the month.
 */
export function highestCost(chat: ChatRequest): number {
  const bytes = byteLength(chat.system ?? "") + chat.messages.reduce((sum, m) => sum + byteLength(m.content), 0);
  const overhead = REQUEST_OVERHEAD_TOKENS + MESSAGE_OVERHEAD_TOKENS * chat.messages.length;
  return costMicroUsd(bytes + overhead, chat.maxTokens);
}

/** What it likely cost, for one that broke off: more tokens than English takes, and the longest answer. */
function likelyCost(chat: ChatRequest): number {
  const chars = (chat.system?.length ?? 0) + chat.messages.reduce((sum, m) => sum + m.content.length, 0);
  return Math.min(highestCost(chat), costMicroUsd(Math.ceil(chars / 3), chat.maxTokens));
}

/**
 * POST /v1/ai/chat/completions. Checks the plan, holds the most the question
 * can cost against this month's cap, passes the question to Claude, streams the
 * answer back as OpenAI-style Server-Sent Events, then puts what it really cost
 * in place of the hold: a fair guess if that can't be told, and nothing if there
 * was no answer at all.
 */
export async function chatCompletions(request: Request, env: Env, deps: Deps, ctx: ExecutionContext): Promise<Response> {
  const now = deps.now();
  const session = await requireSession(request, env, now);
  const db = env.DB;
  // Before the question is read, so that nobody sends one for nothing.
  await requirePlan(env, session.userId, now);
  if (!env.ANTHROPIC_API_KEY) throw new HttpError(503, "not_configured", "Council AI is not set up yet.");

  const body = await readJson<{ messages?: unknown; max_tokens?: unknown; stream?: unknown }>(request);
  const chat = toChatRequest(body);

  // Asked again now the question is read. That can take it into a new month, or
  // past the end of the plan, and the plan can change once more before the hold.
  const { hold, reached } = await holdFor(env, deps, session, chat);
  if (reached === "trial") {
    throw new HttpError(429, "trial_limit_reached", "You've used the free trial's questions. Subscribe to keep asking.");
  }
  if (reached === "month") {
    throw new HttpError(429, "monthly_limit_reached", "You've reached this month's Council AI limit.", {
      resets_at: new Date(startOfNextMonth(deps.now())).toISOString(),
    });
  }

  /** `answered`: whether any of the answer came, so that it cost something. */
  const record = async (stream: ChatStream | null, answered: boolean) => {
    let cost: number | null = null;
    try {
      if (stream) {
        const { inputTokens, outputTokens } = await stream.done();
        cost = costMicroUsd(inputTokens, outputTokens);
      }
    } catch {
      // It broke off, so what it cost isn't known.
      if (answered) cost = likelyCost(chat);
    }
    await settle(db, hold, cost).catch((error) => console.error("Council AI use not settled; the hold stands", error));
  };

  let stream: ChatStream;
  try {
    stream = await deps.chat(env, chat);
  } catch (error) {
    await record(null, false);
    console.error("Council AI could not start", error);
    throw upstreamError();
  }

  const id = "chatcmpl-" + crypto.randomUUID();
  const created = Math.floor(now / 1000);
  const chunk = (delta: Record<string, unknown>, finish: string | null = null) =>
    JSON.stringify({ id, object: "chat.completion.chunk", created, model: "council-ai", choices: [{ index: 0, delta, finish_reason: finish }] });

  if (body.stream === false) {
    let text = "";
    let stopReason: string | null;
    try {
      for await (const piece of stream.text()) text += piece;
      ({ stopReason } = await stream.done());
    } catch {
      ctx.waitUntil(record(stream, text !== ""));
      throw upstreamError();
    }
    ctx.waitUntil(record(stream, true));
    return Response.json({
      id,
      object: "chat.completion",
      created,
      model: "council-ai",
      choices: [{ index: 0, message: { role: "assistant", content: text || refusalText(stopReason) }, finish_reason: finishReason(stopReason) }],
    });
  }

  const encoder = new TextEncoder();
  const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>();
  const writer = writable.getWriter();
  // The reader can leave before the end. The answer is still paid for, so it is
  // read to its end all the same, and only the sending stops.
  let reading = true;
  const send = async (data: string) => {
    if (!reading) return;
    try {
      await writer.write(encoder.encode(`data: ${data}\n\n`));
    } catch {
      reading = false;
    }
  };
  const pump = (async () => {
    let wrote = false;
    try {
      await send(chunk({ role: "assistant" }));
      for await (const piece of stream.text()) {
        wrote = true;
        await send(chunk({ content: piece }));
      }
      const { stopReason } = await stream.done();
      if (!wrote) await send(chunk({ content: refusalText(stopReason) }));
      await send(chunk({}, finishReason(stopReason)));
      await send("[DONE]");
    } catch {
      await send(JSON.stringify({ error: { message: upstreamError().message, code: "upstream_error" } }));
    }
    await writer.close().catch(() => {});
    await record(stream, wrote);
  })();
  ctx.waitUntil(pump);
  return new Response(readable, {
    headers: { "content-type": "text/event-stream; charset=utf-8", "cache-control": "no-cache" },
  });
}

function upstreamError(): HttpError {
  return new HttpError(502, "upstream_error", "Council AI stopped unexpectedly. Please try again.");
}

function finishReason(stopReason: string | null): string {
  return stopReason === "max_tokens" ? "length" : stopReason === "refusal" ? "content_filter" : "stop";
}

function refusalText(stopReason: string | null): string {
  return stopReason === "refusal"
    ? "Council AI can't help with that question. Try asking it another way."
    : "Council AI didn't return an answer. Please try again.";
}


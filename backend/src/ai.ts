import { entitlementsFor, requireSession } from "./accounts";
import { AI_MAX_INPUT_CHARS, AI_MODEL, AI_MONTHLY_CAP_MICRO_USD, TRIAL_QUESTION_CAP } from "./config";
import type { ChatRequest, Deps, Env } from "./env";
import { HttpError, monthOf, readJson, startOfNextMonth } from "./http";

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
    return content
      .map((part) => (part && typeof part === "object" && (part as { type?: string }).type === "text" ? String((part as { text?: unknown }).text ?? "") : ""))
      .join("");
  }
  throw new HttpError(400, "bad_request", "Message content must be text.");
}

export function costMicroUsd(inputTokens: number, outputTokens: number): number {
  return Math.ceil(inputTokens * AI_MODEL.inputMicroUsdPerToken + outputTokens * AI_MODEL.outputMicroUsdPerToken);
}

/** What the person has used this month, and their cap, for Settings. */
export async function usageFor(db: D1Database, userId: string, now: number) {
  const row = await db
    .prepare("SELECT micro_usd, questions FROM ai_usage WHERE user_id = ? AND period = ?")
    .bind(userId, monthOf(now))
    .first<{ micro_usd: number; questions: number }>();
  const used = row?.micro_usd ?? 0;
  return {
    period: monthOf(now),
    questions: row?.questions ?? 0,
    used_fraction: Math.min(1, used / AI_MONTHLY_CAP_MICRO_USD),
    resets_at: new Date(startOfNextMonth(now)).toISOString(),
  };
}

/**
 * POST /v1/ai/chat/completions. Checks the plan and this month's spend,
 * passes the question to Claude, streams the answer back as OpenAI-style
 * Server-Sent Events, then adds what it cost to the month's total.
 */
export async function chatCompletions(request: Request, env: Env, deps: Deps, ctx: ExecutionContext): Promise<Response> {
  const now = deps.now();
  const session = await requireSession(request, env, now);
  const db = env.DB;
  const plan = await entitlementsFor(db, session.userId, now);
  if (!plan.ai) throw new HttpError(402, "subscription_required", "Council AI needs a Council AI subscription.");

  if (!env.ANTHROPIC_API_KEY) throw new HttpError(503, "not_configured", "Council AI is not set up yet.");
  const body = await readJson<{ messages?: unknown; max_tokens?: unknown; stream?: unknown }>(request);
  const chat = toChatRequest(body);
  const period = monthOf(now);
  const id = "chatcmpl-" + crypto.randomUUID();
  const timeoutMs = 4 * 60_000;
  const leaseNow = deps.now();

  // Serialize the spend check through accounting across Worker isolates.
  // The lease outlasts the provider deadline and recovers after a terminated Worker.
  const acquired = await db.prepare(
    `INSERT INTO ai_in_flight (user_id, request_id, expires_at) VALUES (?, ?, ?)
     ON CONFLICT(user_id) DO UPDATE SET request_id = excluded.request_id, expires_at = excluded.expires_at
     WHERE ai_in_flight.expires_at <= ?`,
  ).bind(session.userId, id, leaseNow + timeoutMs + 60_000, leaseNow).run();
  if (acquired.meta.changes === 0) {
    throw new HttpError(429, "question_in_progress", "A Council AI question is already running. Try again when it finishes.");
  }
  const release = db.prepare("DELETE FROM ai_in_flight WHERE user_id = ? AND request_id = ?").bind(session.userId, id);

  const start = async () => {
    const usage = await db.prepare("SELECT micro_usd FROM ai_usage WHERE user_id = ? AND period = ?")
      .bind(session.userId, period).first<{ micro_usd: number }>();
    if ((usage?.micro_usd ?? 0) >= AI_MONTHLY_CAP_MICRO_USD) {
      const resetsAt = new Date(startOfNextMonth(now)).toISOString();
      throw new HttpError(429, "monthly_limit_reached", "You've reached this month's Council AI limit.", { resets_at: resetsAt });
    }
    const trial = plan.aiTrialOnly ? plan.trialSubscription : undefined;
    if (trial) {
      // Count an accepted request before contacting the provider. A stopped
      // answer can still cost tokens, and ownership can move on sign-in.
      const reserved = await db.prepare(
        `UPDATE subscriptions SET trial_questions = trial_questions + 1
         WHERE source = ? AND original_id = ? AND user_id = ? AND trial_questions < ?`,
      ).bind(trial.source, trial.originalId, session.userId, TRIAL_QUESTION_CAP).run();
      if (reserved.meta.changes === 0) {
        throw new HttpError(429, "trial_limit_reached", "You've used the free trial's questions. Subscribe to keep asking.");
      }
    }
    return deps.chat(env, chat, AbortSignal.timeout(timeoutMs));
  };

  let stream: Awaited<ReturnType<Deps["chat"]>>;
  try {
    stream = await start();
  } catch (error) {
    await release.run();
    throw error;
  }

  const recordAndRelease = async () => {
    try {
      const { inputTokens, outputTokens } = await stream.done();
      const cost = costMicroUsd(inputTokens, outputTokens);
      await db.batch([
        db.prepare(
          `INSERT INTO ai_usage (user_id, period, micro_usd, questions) VALUES (?, ?, ?, 1)
           ON CONFLICT (user_id, period) DO UPDATE SET
             micro_usd = ai_usage.micro_usd + excluded.micro_usd, questions = ai_usage.questions + 1`,
        ).bind(session.userId, period, cost),
        release,
      ]);
    } catch (error) {
      try {
        await release.run();
      } finally {
        console.error("Could not record Council AI usage", error);
      }
    }
  };

  const created = Math.floor(now / 1000);
  const chunk = (delta: Record<string, unknown>, finish: string | null = null) =>
    JSON.stringify({ id, object: "chat.completion.chunk", created, model: "council-ai", choices: [{ index: 0, delta, finish_reason: finish }] });

  if (body.stream === false) {
    try {
      let text = "";
      for await (const piece of stream.text()) text += piece;
      const { stopReason } = await stream.done();
      return Response.json({
        id,
        object: "chat.completion",
        created,
        model: "council-ai",
        choices: [{ index: 0, message: { role: "assistant", content: text || refusalText(stopReason) }, finish_reason: finishReason(stopReason) }],
      });
    } finally {
      await recordAndRelease();
    }
  }

  const encoder = new TextEncoder();
  const { readable, writable } = new TransformStream<Uint8Array, Uint8Array>();
  const writer = writable.getWriter();
  let connected = true;
  const send = async (data: string) => {
    if (!connected) return;
    try {
      await writer.write(encoder.encode(`data: ${data}\n\n`));
    } catch {
      connected = false;
    }
  };
  const pump = (async () => {
    try {
      await send(chunk({ role: "assistant" }));
      let wrote = false;
      for await (const piece of stream.text()) {
        wrote = true;
        await send(chunk({ content: piece }));
      }
      const { stopReason } = await stream.done();
      if (!wrote) await send(chunk({ content: refusalText(stopReason) }));
      await send(chunk({}, finishReason(stopReason)));
      await send("[DONE]");
    } catch {
      await send(JSON.stringify({ error: { message: "Council AI stopped unexpectedly. Please try again.", code: "upstream_error" } }));
    } finally {
      try {
        await recordAndRelease();
      } finally {
        await writer.close().catch(() => {});
      }
    }
  })();
  ctx.waitUntil(pump);
  return new Response(readable, {
    headers: { "content-type": "text/event-stream; charset=utf-8", "cache-control": "no-cache" },
  });
}

function finishReason(stopReason: string | null): string {
  return stopReason === "max_tokens" ? "length" : stopReason === "refusal" ? "content_filter" : "stop";
}

function refusalText(stopReason: string | null): string {
  return stopReason === "refusal"
    ? "Council AI can't help with that question. Try asking it another way."
    : "Council AI didn't return an answer. Please try again.";
}


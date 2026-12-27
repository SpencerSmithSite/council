import { env } from "cloudflare:test";
import { beforeAll, describe, expect, it } from "vitest";
import { toChatRequest } from "../src/ai";
import { AI_MONTHLY_CAP_MICRO_USD } from "../src/config";
import { call, makeAppStoreSigner, makeDeps, testEnvWith, transaction, uid } from "./helpers";

const clock = { now: Date.parse("2026-12-13T12:00:00Z") };
let signer: Awaited<ReturnType<typeof makeAppStoreSigner>>;
beforeAll(async () => {
  signer = await makeAppStoreSigner();
});

async function subscriber(tx: object = transaction(), chat = {}) {
  const made = makeDeps(signer.fingerprint, clock, chat);
  const r = await call(made.deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await signer.sign(tx) } });
  return { ...made, token: r.body.token as string, userId: r.body.user.id as string };
}

const question = { messages: [{ role: "system", content: "Quote only." }, { role: "user", content: "Who wrote Confessions?" }], stream: true };

function chunks(text: string) {
  return text
    .split("\n\n")
    .filter((l) => l.startsWith("data: "))
    .map((l) => l.slice(6))
    .filter((d) => d !== "[DONE]")
    .map((d) => JSON.parse(d));
}

describe("Council AI", () => {
  it("needs a session and a Council AI plan", async () => {
    const { deps } = makeDeps(signer.fingerprint, clock);
    expect((await call(deps, "POST", "/v1/ai/chat/completions", { body: question })).status).toBe(401);
    const account = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${uid("a")}|x@example.com` } });
    const r = await call(deps, "POST", "/v1/ai/chat/completions", { body: question, token: account.body.token });
    expect(r.status).toBe(402);
    const sync = await subscriber(transaction({ productId: "site.spencersmith.council.sync.monthly" }));
    expect((await call(sync.deps, "POST", "/v1/ai/chat/completions", { body: question, token: sync.token })).status).toBe(402);
  });

  it("streams the answer in the OpenAI shape and records what it cost", async () => {
    const s = await subscriber();
    const r = await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
    expect(r.status).toBe(200);
    expect(r.text.trim().endsWith("data: [DONE]")).toBe(true);
    const parsed = chunks(r.text);
    expect(parsed.map((c) => c.choices[0].delta.content ?? "").join("")).toBe("In the beginning was the Word.");
    expect(parsed.at(-1).choices[0].finish_reason).toBe("stop");
    expect(s.chat.requests[0]).toEqual({ system: "Quote only.", messages: [{ role: "user", content: "Who wrote Confessions?" }], maxTokens: 4096 });
    const usage = await env.DB.prepare("SELECT micro_usd, questions FROM ai_usage WHERE user_id = ?").bind(s.userId).first();
    expect(usage).toEqual({ micro_usd: 1_900, questions: 1 });
    const me = await call(s.deps, "GET", "/v1/me", { token: s.token });
    expect(me.body.ai_usage).toMatchObject({ period: "2026-12", questions: 1, resets_at: "2027-01-01T00:00:00.000Z" });
  });

  it("answers without streaming when asked", async () => {
    const s = await subscriber();
    const r = await call(s.deps, "POST", "/v1/ai/chat/completions", { body: { ...question, stream: false }, token: s.token });
    expect(r.body.choices[0].message.content).toBe("In the beginning was the Word.");
  });

  it("stops at the monthly cap and says when it resets", async () => {
    const s = await subscriber();
    await env.DB.prepare("INSERT INTO ai_usage (user_id, period, micro_usd, questions) VALUES (?, '2026-12', ?, 600)")
      .bind(s.userId, AI_MONTHLY_CAP_MICRO_USD)
      .run();
    const r = await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
    expect(r.status).toBe(429);
    expect(r.body.error).toMatchObject({ code: "monthly_limit_reached", resets_at: "2027-01-01T00:00:00.000Z" });
    expect(s.chat.requests).toHaveLength(0);
  });

  it("caps a free trial at 50 questions and counts each one", async () => {
    const tx = transaction({ offerType: 1, offerDiscountType: "FREE_TRIAL", expiresDate: clock.now + 7 * 864e5 });
    const s = await subscriber(tx);
    await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
    const row = await env.DB.prepare("SELECT trial_questions FROM subscriptions WHERE original_id = ?").bind(tx.originalTransactionId).first();
    expect(row).toEqual({ trial_questions: 1 });
    await env.DB.prepare("UPDATE subscriptions SET trial_questions = 50 WHERE original_id = ?").bind(tx.originalTransactionId).run();
    const r = await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
    expect(r.status).toBe(429);
    expect(r.body.error.code).toBe("trial_limit_reached");
  });

  it("admits only one concurrent question when the trial has one remaining", async () => {
    const tx = transaction({ offerType: 1, offerDiscountType: "FREE_TRIAL", expiresDate: clock.now + 7 * 864e5 });
    const s = await subscriber(tx);
    await env.DB.prepare("UPDATE subscriptions SET trial_questions = 49 WHERE original_id = ?")
      .bind(tx.originalTransactionId).run();
    let markStarted!: () => void;
    let markFinished!: () => void;
    const started = new Promise<void>((resolve) => { markStarted = resolve; });
    const finished = new Promise<void>((resolve) => { markFinished = resolve; });
    const chat = s.deps.chat;
    s.deps.chat = async (...args) => {
      markStarted();
      await finished;
      return chat(...args);
    };

    const ask = () => call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
    const first = ask();
    await started;
    try {
      const second = await ask();
      expect(second.status).toBe(429);
      expect(second.body.error.code).toBe("question_in_progress");
    } finally {
      markFinished();
    }
    expect((await first).status).toBe(200);
    const third = await ask();
    expect(third.body.error.code).toBe("trial_limit_reached");
    expect(s.chat.requests).toHaveLength(1);
  });

  it("explains a refusal instead of returning nothing", async () => {
    const s = await subscriber(transaction(), { pieces: [], stopReason: "refusal" });
    const r = await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
    const parsed = chunks(r.text);
    expect(parsed.map((c) => c.choices[0].delta.content ?? "").join("")).toContain("can't help");
    expect(parsed.at(-1).choices[0].finish_reason).toBe("content_filter");
  });

  it("says when the Anthropic key is missing", async () => {
    const s = await subscriber();
    const r = await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token, env: testEnvWith({ ANTHROPIC_API_KEY: undefined }) });
    expect(r.status).toBe(503);
  });
});

describe("toChatRequest", () => {
  it("joins system messages, merges same-side turns and caps max_tokens", () => {
    expect(
      toChatRequest({
        messages: [
          { role: "system", content: "A" },
          { role: "user", content: [{ type: "text", text: "one" }] },
          { role: "user", content: "two" },
          { role: "assistant", content: "three" },
          { role: "developer", content: "B" },
        ],
        max_tokens: 99_999,
      }),
    ).toEqual({
      system: "A\n\nB",
      messages: [
        { role: "user", content: "one\n\ntwo" },
        { role: "assistant", content: "three" },
      ],
      maxTokens: 4096,
    });
  });

  it("refuses empty, oversized or assistant-first conversations", () => {
    expect(() => toChatRequest({ messages: [] })).toThrow();
    expect(() => toChatRequest({ messages: [{ role: "assistant", content: "hi" }] })).toThrow();
    expect(() => toChatRequest({ messages: [{ role: "user", content: "x".repeat(120_001) }] })).toThrow();
    expect(() => toChatRequest({ messages: [{ role: "tool", content: "x" }] })).toThrow();
  });
});

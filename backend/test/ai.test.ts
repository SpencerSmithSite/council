import { createExecutionContext, env, waitOnExecutionContext } from "cloudflare:test";
import { beforeAll, describe, expect, it } from "vitest";
import { costMicroUsd, highestCost, toChatRequest } from "../src/ai";
import { createApp } from "../src/app";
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

  it("holds a question's cost while it is asked, so many at once stay within the cap", async () => {
    const s = await subscriber();
    await env.DB.prepare("INSERT INTO ai_usage (user_id, period, micro_usd, questions) VALUES (?, '2026-12', ?, 600)")
      .bind(s.userId, AI_MONTHLY_CAP_MICRO_USD - 3_000)
      .run();
    const asked = await Promise.all(
      Array.from({ length: 6 }, () => call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token })),
    );
    // Each holds a little over 2,000 until its real cost of 1,900 is known, so
    // there is room for one.
    expect(asked.filter((r) => r.status === 200)).toHaveLength(1);
    expect(asked.filter((r) => r.status === 429)).toHaveLength(5);
    const used = await env.DB.prepare("SELECT micro_usd FROM ai_usage WHERE user_id = ?").bind(s.userId).first<{ micro_usd: number }>();
    expect(used?.micro_usd).toBe(AI_MONTHLY_CAP_MICRO_USD - 1_100);
  });

  it("does not ask a question that could go past the cap", async () => {
    // As many tokens as a hard text of 12,000 letters can come to.
    const s = await subscriber(transaction(), { inputTokens: 10_000, outputTokens: 256 });
    const asked = { messages: [{ role: "user", content: "x".repeat(12_000) }], max_tokens: 256 };
    const ask = async (left: number) => {
      await env.DB.prepare("INSERT OR REPLACE INTO ai_usage (user_id, period, micro_usd, questions) VALUES (?, '2026-12', ?, 600)")
        .bind(s.userId, AI_MONTHLY_CAP_MICRO_USD - left).run();
      return (await call(s.deps, "POST", "/v1/ai/chat/completions", { body: asked, token: s.token })).status;
    };
    expect(await ask(1_000)).toBe(429);
    expect(await ask(1_400)).toBe(200);
    const used = await env.DB.prepare("SELECT micro_usd FROM ai_usage WHERE user_id = ?").bind(s.userId).first<{ micro_usd: number }>();
    expect(used?.micro_usd).toBeLessThanOrEqual(AI_MONTHLY_CAP_MICRO_USD);
  });

  it("holds at least a token for every byte, in any script", () => {
    for (const text of ["Grace", "Χάρις", "恩典", "ἐν ἀρχῇ 🕊️"]) {
      const cost = highestCost({ system: text, messages: [{ role: "user", content: text }], maxTokens: 256 });
      expect(cost).toBeGreaterThanOrEqual(costMicroUsd(2 * new TextEncoder().encode(text).byteLength, 256));
    }
  });

  it("does not charge a plan that passed to someone else while the question was on its way", async () => {
    const tx = transaction();
    const s = await subscriber(tx);
    const plan = () => env.DB.prepare("SELECT ai_micro_usd, user_id FROM subscriptions WHERE original_id = ?").bind(tx.originalTransactionId).first();
    /** Asks, and lets `meanwhile` happen once the account has been looked up and half the question has come. */
    const askSlowly = async (token: string, meanwhile: () => Promise<unknown>) => {
      const bytes = new TextEncoder().encode(JSON.stringify(question));
      let half = false;
      const body = new ReadableStream<Uint8Array>({
        async pull(controller) {
          if (!half) {
            half = true;
            controller.enqueue(bytes.slice(0, 20));
            return;
          }
          await meanwhile();
          controller.enqueue(bytes.slice(20));
          controller.close();
        },
      }, { highWaterMark: 0 });
      const ctx = createExecutionContext();
      const response = await createApp(s.deps).fetch(
        new Request("https://council.test/v1/ai/chat/completions", { method: "POST", headers: { authorization: `Bearer ${token}` }, body }),
        testEnvWith(), ctx);
      await response.text();
      await waitOnExecutionContext(ctx);
      return response.status;
    };

    const buyer = await call(s.deps, "POST", "/v1/auth/google", { body: { id_token: `${uid("g")}|b@example.com` } });
    const claimed = async () => call(s.deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await signer.sign(tx) }, token: buyer.body.token });
    expect(await askSlowly(s.token, claimed)).toBe(402);
    expect(await plan()).toEqual({ ai_micro_usd: 0, user_id: buyer.body.user.id });

    const refunded = async () => env.DB.prepare("UPDATE subscriptions SET revoked = 1 WHERE original_id = ?").bind(tx.originalTransactionId).run();
    expect(await askSlowly(buyer.body.token, refunded)).toBe(402);
    await env.DB.prepare("UPDATE subscriptions SET revoked = 0 WHERE original_id = ?").bind(tx.originalTransactionId).run();
    expect(await askSlowly(buyer.body.token, async () => call(s.deps, "POST", "/v1/auth/sign-out", { token: buyer.body.token }))).toBe(401);
    expect(await plan()).toMatchObject({ ai_micro_usd: 0 });
    expect(s.chat.requests).toHaveLength(0);
  });

  it("never sets a plan back to a month that has ended", async () => {
    const tx = transaction();
    const s = await subscriber(tx);
    await env.DB.prepare("UPDATE subscriptions SET ai_period = '2027-01', ai_micro_usd = 5000 WHERE original_id = ?").bind(tx.originalTransactionId).run();
    await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
    const plan = await env.DB.prepare("SELECT ai_period, ai_micro_usd FROM subscriptions WHERE original_id = ?").bind(tx.originalTransactionId).first();
    expect(plan).toEqual({ ai_period: "2027-01", ai_micro_usd: 5000 });
  });

  it("gives the plan's share back when the account can't be charged", async () => {
    const tx = transaction();
    const s = await subscriber(tx);
    await env.DB.prepare("CREATE TRIGGER gone BEFORE INSERT ON ai_usage BEGIN SELECT RAISE(ABORT, 'no such user'); END").run();
    try {
      const r = await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
      expect(r.status).toBe(500);
    } finally {
      await env.DB.prepare("DROP TRIGGER gone").run();
    }
    expect(s.chat.requests).toHaveLength(0);
    const plan = await env.DB.prepare("SELECT ai_micro_usd FROM subscriptions WHERE original_id = ?").bind(tx.originalTransactionId).first();
    expect(plan).toEqual({ ai_micro_usd: 0 });
  });

  it("keeps this month's use with the plan when its account is deleted", async () => {
    const tx = transaction();
    const s = await subscriber(tx);
    await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
    await env.DB.prepare("UPDATE subscriptions SET ai_micro_usd = ? WHERE original_id = ?").bind(AI_MONTHLY_CAP_MICRO_USD, tx.originalTransactionId).run();
    await call(s.deps, "DELETE", "/v1/me", { token: s.token });
    const back = await call(s.deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await signer.sign(tx) } });
    expect(back.body.user.id).not.toBe(s.userId);
    expect(back.body.ai_usage.used_fraction).toBe(1);
    const r = await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: back.body.token });
    expect(r.body.error.code).toBe("monthly_limit_reached");

    const now = clock.now;
    try {
      clock.now = Date.parse("2027-01-02T00:00:00Z");
      expect((await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: back.body.token })).status).toBe(200);
    } finally {
      clock.now = now;
    }
  });

  it("gives the question back when there was no answer, and not when one broke off", async () => {
    const tx = transaction({ offerType: 1, offerDiscountType: "FREE_TRIAL", expiresDate: clock.now + 7 * 864e5 });
    const s = await subscriber(tx, { pieces: [], fails: true, refusesToBegin: true });
    const used = async () => [
      await env.DB.prepare("SELECT micro_usd, questions FROM ai_usage WHERE user_id = ?").bind(s.userId).first(),
      await env.DB.prepare("SELECT ai_micro_usd AS micro_usd, trial_questions AS questions FROM subscriptions WHERE original_id = ?").bind(tx.originalTransactionId).first(),
    ];
    for (const stream of [true, false]) {
      const r = await call(s.deps, "POST", "/v1/ai/chat/completions", { body: { ...question, stream }, token: s.token });
      expect(r.text).toContain("upstream_error");
      expect(await used()).toEqual([{ micro_usd: 0, questions: 0 }, { micro_usd: 0, questions: 0 }]);
    }
    s.chat.pieces = ["In the"];
    await call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token });
    for (const row of await used()) expect(row).toMatchObject({ questions: 1, micro_usd: expect.any(Number) });
    expect((await used())[0]?.micro_usd).toBeGreaterThan(0);
  });

  it("keeps the whole hold when what a question cost can't be told", async () => {
    const asked = { messages: [{ role: "user", content: "x".repeat(12_000) }], max_tokens: 256 };
    const most = highestCost(toChatRequest(asked));
    const s = await subscriber(transaction(), { pieces: ["In the"], fails: true });
    const used = async () => env.DB.prepare("SELECT micro_usd, questions FROM ai_usage WHERE user_id = ?").bind(s.userId).first();
    const ask = async (stream: boolean) => call(s.deps, "POST", "/v1/ai/chat/completions", { body: { ...asked, stream }, token: s.token });
    await ask(true);
    expect(await used()).toEqual({ micro_usd: most, questions: 1 });
    await ask(false);
    expect(await used()).toEqual({ micro_usd: 2 * most, questions: 2 });
    // It began, so it was paid for, but nothing of it reached the reader.
    s.chat.pieces = [];
    await ask(true);
    expect(await used()).toEqual({ micro_usd: 3 * most, questions: 2 });
  });

  it("does not charge a plan that changes just as the question is held", async () => {
    const tx = transaction();
    const s = await subscriber(tx);
    const plan = () => env.DB.prepare("SELECT ai_micro_usd, product_id FROM subscriptions WHERE original_id = ?").bind(tx.originalTransactionId).first();
    /** The database, with the plan renewed as `productId` between the last look at it and the hold. */
    const renewedAs = (productId: string) => {
      let due = true;
      const DB = new Proxy(env.DB, {
        get(db, key) {
          if (key !== "prepare") {
            const value = Reflect.get(db, key);
            return typeof value === "function" ? value.bind(db) : value;
          }
          return (sql: string) => {
            const statement = db.prepare(sql);
            if (!due || !/^UPDATE subscriptions SET\s+trial_questions = trial_questions \+ /.test(sql)) return statement;
            due = false;
            return { bind: (...values: unknown[]) => ({ run: async () => {
              await call(s.deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await signer.sign({ ...tx, productId, expiresDate: tx.expiresDate + 1000 }) } });
              return statement.bind(...values).run();
            } }) };
          };
        },
      });
      return testEnvWith({ DB });
    };
    const ask = (productId: string) => call(s.deps, "POST", "/v1/ai/chat/completions", { body: question, token: s.token, env: renewedAs(productId) });
    expect((await ask("site.spencersmith.council.sync.monthly")).status).toBe(402);
    expect(await plan()).toEqual({ ai_micro_usd: 0, product_id: "site.spencersmith.council.sync.monthly" });
    expect(s.chat.requests).toHaveLength(0);
  });

  it("counts an answer whose reader has left", async () => {
    const s = await subscriber(transaction(), { pieces: Array.from({ length: 50 }, () => "word ") });
    const ctx = createExecutionContext();
    const response = await createApp(s.deps).fetch(
      new Request("https://council.test/v1/ai/chat/completions", {
        method: "POST",
        headers: { authorization: `Bearer ${s.token}` },
        body: JSON.stringify(question),
      }),
      testEnvWith(),
      ctx,
    );
    await response.body!.cancel();
    await waitOnExecutionContext(ctx);
    const usage = await env.DB.prepare("SELECT micro_usd, questions FROM ai_usage WHERE user_id = ?").bind(s.userId).first();
    expect(usage).toEqual({ micro_usd: 1_900, questions: 1 });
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
    expect(() => toChatRequest({ messages: [{ role: "user", content: "x".repeat(100_001) }] })).toThrow();
    expect(() => toChatRequest({ messages: [{ role: "tool", content: "x" }] })).toThrow();
    // Counted as the most tokens it can be, in all its parts: the price is for no more than 100,000.
    const parts = (text: string) => ({ messages: [{ role: "system", content: text }, { role: "user", content: text }] });
    expect(() => toChatRequest(parts("x".repeat(49_900)))).not.toThrow();
    expect(() => toChatRequest(parts("x".repeat(50_000)))).toThrow();
    expect(() => toChatRequest(parts("恩".repeat(17_000)))).toThrow();
  });

  it("refuses a blank question or a picture, and passes over an answer that never began", () => {
    const image = { type: "image_url", image_url: { url: "https://example.test/a.png" } };
    expect(() => toChatRequest({ messages: [{ role: "user", content: "  " }] })).toThrow();
    expect(() => toChatRequest({ messages: [{ role: "user", content: [{ type: "text", text: "What is this?" }, image] }] })).toThrow();
    expect(
      toChatRequest({ messages: [{ role: "user", content: "one" }, { role: "assistant", content: "" }, { role: "user", content: "two" }] }).messages,
    ).toEqual([{ role: "user", content: "one\n\ntwo" }]);
  });
});

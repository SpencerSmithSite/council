import { env } from "cloudflare:test";
import { beforeAll, describe, expect, it } from "vitest";
import type { Deps } from "../src/env";
import { call, makeAppStoreSigner, makeDeps, testEnvWith, transaction, uid } from "./helpers";

const clock = { now: Date.parse("2026-12-13T12:00:00Z") };
let signer: Awaited<ReturnType<typeof makeAppStoreSigner>>;
let deps: Deps;

beforeAll(async () => {
  signer = await makeAppStoreSigner();
  deps = makeDeps(signer.fingerprint, clock).deps;
});

async function post(tx: object, token?: string) {
  return call(deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await signer.sign(tx) }, token });
}

describe("App Store purchases", () => {
  it("gives a buyer who hasn't signed in an anonymous account with Council AI", async () => {
    const r = await post(transaction());
    expect(r.status).toBe(200);
    expect(r.body.token).toMatch(/^cs_/);
    expect(r.body.user.anonymous).toBe(true);
    expect(r.body.plan).toMatchObject({ ai: true, sync: false, ai_trial: false, expires_at: "2027-01-13T00:00:00.000Z" });
  });

  it("returns the same anonymous account when the purchase is sent again", async () => {
    const tx = transaction();
    const a = await post(tx);
    const b = await post({ ...tx, transactionId: "renewal" });
    expect(b.body.user.id).toBe(a.body.user.id);
  });

  it("rejects a chain that doesn't end at Apple's root", async () => {
    const other = await makeAppStoreSigner();
    const r = await call(deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await other.sign(transaction()) } });
    expect(r.status).toBe(400);
    expect(r.body.error.code).toBe("bad_transaction");
  });

  it("rejects a leaf certificate without Apple's App Store marker", async () => {
    const noMarker = await makeAppStoreSigner({ leafOid: false });
    const strictDeps = makeDeps(noMarker.fingerprint, clock).deps;
    const r = await call(strictDeps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await noMarker.sign(transaction()) } });
    expect(r.status).toBe(400);
  });

  it("rejects an intermediate certificate without Apple's marker", async () => {
    const noMarker = await makeAppStoreSigner({ intermediateOid: false });
    const strictDeps = makeDeps(noMarker.fingerprint, clock).deps;
    const r = await call(strictDeps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await noMarker.sign(transaction()) } });
    expect(r.body.error.code).toBe("bad_transaction");
  });

  it("rejects another app's purchase, an unknown product and a tampered payload", async () => {
    expect((await post(transaction({ bundleId: "com.example.other" }))).status).toBe(400);
    expect((await post(transaction({ productId: "site.spencersmith.council.tip.small" }))).body.error.code).toBe("unknown_product");
    const jws = await signer.sign(transaction());
    const [h, , s] = jws.split(".");
    const forged = btoa(JSON.stringify(transaction({ productId: "site.spencersmith.council.both.yearly" }))).replace(/=+$/, "");
    const r = await call(deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: `${h}.${forged}.${s}` } });
    expect(r.status).toBe(400);
  });

  it("moves an anonymous purchase into the account the buyer signs in to", async () => {
    const anon = await post(transaction({ productId: "site.spencersmith.council.both.monthly" }));
    const signedIn = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${uid("apple")}|m@example.com` }, token: anon.body.token });
    expect(signedIn.body.user.anonymous).toBe(false);
    expect(signedIn.body.user.id).toBe(anon.body.user.id);
    expect(signedIn.body.plan).toMatchObject({ ai: true, sync: true });
    expect((await call(deps, "GET", "/v1/me", { token: signedIn.body.token })).body.user.anonymous).toBe(false);
  });

  it("leaves nothing that opens the account once the device that signed in signs out", async () => {
    const tx = transaction({ productId: "site.spencersmith.council.both.monthly" });
    const before = [(await post(tx)).body.token, (await post(tx)).body.token];
    const identity_token = `${uid("apple")}|out@example.com`;
    const signIn = async (token?: string) => (await call(deps, "POST", "/v1/auth/apple", { body: { identity_token }, token })).body.token;
    const status = async (token: string) => (await call(deps, "GET", "/v1/me", { token })).status;
    const first = await signIn(before[0]);
    expect(await Promise.all(before.map(status))).toEqual([401, 401]);
    // Signing in again on the same device replaces its session too; another device's stays.
    const other = await signIn();
    const again = await signIn(first);
    expect(await Promise.all([first, again, other].map(status))).toEqual([401, 200, 200]);
    await call(deps, "POST", "/v1/auth/sign-out", { token: again });
    expect(await Promise.all([...before, first, again].map(status))).toEqual([401, 401, 401, 401]);
    expect(await status(other)).toBe(200);
  });

  it("gives nothing for a practice purchase taken while Sandbox was allowed", async () => {
    const tx = transaction({ environment: "Sandbox", productId: "site.spencersmith.council.both.monthly" });
    const practice = testEnvWith({ APPSTORE_ENVIRONMENTS: "Production, Sandbox" });
    const taken = await call(deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await signer.sign(tx) }, env: practice });
    expect(taken.body.plan).toMatchObject({ ai: true, sync: true });
    const me = await call(deps, "GET", "/v1/me", { token: taken.body.token });
    expect(me.body.plan).toMatchObject({ ai: false, sync: false, supporter: false, expires_at: null });
    const question = { messages: [{ role: "user", content: "Who wrote Confessions?" }] };
    expect((await call(deps, "POST", "/v1/ai/chat/completions", { body: question, token: taken.body.token })).status).toBe(402);
  });

  it("asks the other devices with a purchase to sign in once its buyer has", async () => {
    const tx = transaction();
    const phone = await post(tx);
    const mac = await post(tx);
    await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${uid("apple")}|o@example.com` }, token: phone.body.token });
    expect((await call(deps, "GET", "/v1/me", { token: mac.body.token })).status).toBe(401);
    expect((await post(tx)).body.error.code).toBe("sign_in_required");
  });

  it("does not join two people who sign in at once with the same purchase", async () => {
    const anon = await post(transaction());
    const [a, b] = await Promise.all(
      ["a", "b"].map((name) =>
        call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${uid(name)}|${name}@example.com` }, token: anon.body.token })),
    );
    expect([a.status, b.status]).toEqual([200, 200]);
    expect(a.body.user.id).not.toBe(b.body.user.id);
    expect([a.body.plan.ai, b.body.plan.ai].sort()).toEqual([false, true]);
  });

  it("does not hand a full account's plan to a device that hasn't signed in", async () => {
    const tx = transaction();
    const account = await call(deps, "POST", "/v1/auth/google", { body: { id_token: `${uid("g")}|p@example.com` } });
    await post(tx, account.body.token);
    const other = await post(transaction({ productId: "site.spencersmith.council.sync.monthly" }));
    expect((await post(tx, other.body.token)).body.error.code).toBe("sign_in_required");
    expect((await call(deps, "GET", "/v1/me", { token: account.body.token })).body.plan.ai).toBe(true);
  });

  it("keeps a plan with the full account that has it, whoever sends the purchase", async () => {
    const tx = transaction();
    const signIn = async (n: number) => (await call(deps, "POST", "/v1/auth/google", { body: { id_token: `${uid("g")}|own${n}@example.com` } })).body.token;
    const [first, second] = [await signIn(1), await signIn(2)];
    await post(tx, first);
    const refused = await post(tx, second);
    expect(refused.status).toBe(409);
    expect(refused.body.error.code).toBe("plan_in_use");
    const ai = async (token: string) => (await call(deps, "GET", "/v1/me", { token })).body.plan.ai;
    expect([await ai(first), await ai(second)]).toEqual([true, false]);
    // The one that has it can send it again, for a renewal.
    expect((await post(tx, first)).status).toBe(200);
    // Deleting that account lets it go.
    await call(deps, "DELETE", "/v1/me", { token: first });
    expect((await post(tx, second)).body.plan.ai).toBe(true);
  });

  it("gives a plan to one of two full accounts that claim it at once", async () => {
    const tx = transaction();
    const tokens = await Promise.all([1, 2].map(async (n) =>
      (await call(deps, "POST", "/v1/auth/google", { body: { id_token: `${uid("g")}|both${n}@example.com` } })).body.token));
    const both = await Promise.all(tokens.map((token) => post(tx, token)));
    expect(both.map((r) => r.status).sort()).toEqual([200, 409]);
  });

  it("never opens a full account with a purchase alone, after its plan has moved on", async () => {
    const tx = transaction();
    const anon = await post(tx);
    const first = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${uid("apple")}|1@example.com` }, token: anon.body.token });
    const second = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${uid("apple")}|2@example.com` } });
    // Moved as an administrator might: no request can do it.
    await env.DB.prepare("UPDATE subscriptions SET user_id = ? WHERE original_id = ?").bind(second.body.user.id, tx.originalTransactionId).run();
    await call(deps, "DELETE", "/v1/me", { token: second.body.token });
    const restored = await post(tx);
    expect(restored.body.user.anonymous).toBe(true);
    expect(restored.body.user.id).not.toBe(first.body.user.id);
  });

  it("makes one account when a purchase arrives twice at once", async () => {
    const tx = transaction();
    const both = await Promise.all([post(tx), post(tx), post(tx)]);
    expect(both.map((r) => r.status)).toEqual([200, 200, 200]);
    expect(new Set(both.map((r) => r.body.user.id)).size).toBe(1);
  });

  it("keeps the ten most recent sessions a purchase has opened", async () => {
    const tx = transaction();
    const tokens: string[] = [];
    for (let i = 0; i < 12; i++) tokens.push((await post(tx)).body.token);
    const status = async (token: string) => (await call(deps, "GET", "/v1/me", { token })).status;
    expect(await status(tokens[1])).toBe(401);
    expect(await status(tokens[2])).toBe(200);
    expect(await status(tokens[11])).toBe(200);
  });

  it("gives up what an account had bought when it is deleted, and lets it be restored", async () => {
    const tx = transaction();
    const account = await call(deps, "POST", "/v1/auth/google", { body: { id_token: `${uid("g")}|r@example.com` } });
    await post(tx, account.body.token);
    await call(deps, "DELETE", "/v1/me", { token: account.body.token });
    const id = account.body.user.id;
    for (const table of ["users WHERE id", "identities WHERE user_id", "sessions WHERE user_id", "ai_usage WHERE user_id", "sync_items WHERE user_id", "subscriptions WHERE user_id"]) {
      expect(await env.DB.prepare(`SELECT COUNT(*) AS n FROM ${table} = ?`).bind(id).first("n"), table).toBe(0);
    }
    expect((await post(tx)).body.plan.ai).toBe(true);
  });

  it("merges an anonymous purchase into an account that already exists", async () => {
    const sub = uid("apple");
    const existing = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|e@example.com` } });
    const anon = await post(transaction({ productId: "site.spencersmith.council.sync.yearly" }));
    const merged = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|e@example.com` }, token: anon.body.token });
    expect(merged.body.user.id).toBe(existing.body.user.id);
    expect(merged.body.plan.sync).toBe(true);
    const gone = await env.DB.prepare("SELECT COUNT(*) AS n FROM users WHERE id = ?").bind(anon.body.user.id).first<{ n: number }>();
    expect(gone?.n).toBe(0);
  });

  it("asks for sign-in when a purchase already belongs to a full account", async () => {
    const tx = transaction();
    const account = await call(deps, "POST", "/v1/auth/google", { body: { id_token: `${uid("g")}|s@example.com` } });
    await post(tx, account.body.token);
    const r = await post(tx);
    expect(r.status).toBe(409);
    expect(r.body.error.code).toBe("sign_in_required");
  });

  it("marks a free trial", async () => {
    const r = await post(transaction({ offerType: 1, offerDiscountType: "FREE_TRIAL", expiresDate: clock.now + 7 * 864e5 }));
    expect(r.body.plan.ai_trial).toBe(true);
  });

  it("follows renewals and refunds from App Store notices", async () => {
    const tx = transaction({ expiresDate: clock.now + 864e5 });
    const anon = await post(tx);
    const notice = async (info: object) =>
      call(deps, "POST", "/v1/appstore/notifications", {
        body: { signedPayload: await signer.sign({ notificationType: "X", data: { bundleId: tx.bundleId, signedTransactionInfo: await signer.sign(info) } }) },
      });
    await notice({ ...tx, transactionId: "r1", expiresDate: clock.now + 31 * 864e5 });
    let me = await call(deps, "GET", "/v1/me", { token: anon.body.token });
    expect(Date.parse(me.body.plan.expires_at)).toBe(clock.now + 31 * 864e5);

    await notice({ ...tx, transactionId: "r1", expiresDate: clock.now + 31 * 864e5, revocationDate: clock.now });
    me = await call(deps, "GET", "/v1/me", { token: anon.body.token });
    expect(me.body.plan.ai).toBe(false);
  });

  it("keeps a paid renewal when an earlier month is refunded late", async () => {
    const tx = transaction({ expiresDate: clock.now + 864e5 });
    const anon = await post(tx);
    await post({ ...tx, transactionId: "r2", expiresDate: clock.now + 31 * 864e5 });
    const signed = await signer.sign({ ...tx, revocationDate: clock.now });
    await call(deps, "POST", "/v1/appstore/notifications", {
      body: { signedPayload: await signer.sign({ notificationType: "REFUND", data: { bundleId: tx.bundleId, signedTransactionInfo: signed } }) },
    });
    expect((await call(deps, "GET", "/v1/me", { token: anon.body.token })).body.plan.ai).toBe(true);
  });

  it("refuses a notice it cannot check", async () => {
    const other = await makeAppStoreSigner();
    const forged = await other.sign({ notificationType: "X", data: {} });
    for (const signedPayload of [forged, "not.a.jws"]) {
      const r = await call(deps, "POST", "/v1/appstore/notifications", { body: { signedPayload } });
      expect(r.body.error.code).toBe("bad_notification");
    }
  });

  it("refuses certificates that are out of date, too few, or not signed by the next", async () => {
    const attempt = async (jws: string, at = clock.now) =>
      (await call(makeDeps(signer.fingerprint, { now: at }).deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: jws } })).body.error?.code;
    expect(await attempt(await signer.sign(transaction()), Date.parse("2041-01-01T00:00:00Z"))).toBe("bad_transaction");
    expect(await attempt(await signer.sign(transaction(), (chain) => chain.slice(0, 2)))).toBe("bad_transaction");
    const other = await makeAppStoreSigner();
    // Another chain's leaf and intermediate, under the right root.
    expect(await attempt(await other.sign(transaction(), ([leaf, middle]) => [leaf, middle, signer.x5c[2]]))).toBe("bad_transaction");
    expect(await attempt(await other.sign(transaction(), ([leaf]) => [leaf, signer.x5c[1], signer.x5c[2]]))).toBe("bad_transaction");
  });

  it("gives no plan for a practice purchase, from the app or in a notice", async () => {
    // TestFlight and Apple's test accounts buy in Sandbox, which charges nobody.
    for (const environment of ["Sandbox", "Xcode", "LocalTesting", "", undefined]) {
      const tx = transaction({ environment });
      const r = await post(tx);
      expect([r.status, r.body.error?.code], String(environment)).toEqual([400, "bad_transaction"]);
      const noticed = await call(deps, "POST", "/v1/appstore/notifications", {
        body: { signedPayload: await signer.sign({ notificationType: "SUBSCRIBED", data: { bundleId: tx.bundleId, environment, signedTransactionInfo: await signer.sign(tx) } }) },
      });
      expect(noticed.status, String(environment)).toBe(400);
      const kept = await env.DB.prepare("SELECT COUNT(*) AS n FROM subscriptions WHERE original_id = ?").bind(tx.originalTransactionId).first("n");
      expect(kept, String(environment)).toBe(0);
    }
  });

  it("ignores lapsed subscriptions", async () => {
    const r = await post(transaction({ expiresDate: clock.now - 1000 }));
    expect(r.body.plan.ai).toBe(false);
  });
});

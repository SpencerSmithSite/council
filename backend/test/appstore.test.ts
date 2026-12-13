import { env } from "cloudflare:test";
import { beforeAll, describe, expect, it } from "vitest";
import type { Deps } from "../src/env";
import { call, makeAppStoreSigner, makeDeps, transaction, uid } from "./helpers";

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
    // Same account, so the device's earlier session carries on, now as a full account.
    const me = await call(deps, "GET", "/v1/me", { token: anon.body.token });
    expect(me.body.user.anonymous).toBe(false);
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

  it("ignores lapsed subscriptions", async () => {
    const r = await post(transaction({ expiresDate: clock.now - 1000 }));
    expect(r.body.plan.ai).toBe(false);
  });
});

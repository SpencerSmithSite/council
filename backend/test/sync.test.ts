import { env } from "cloudflare:test";
mport type { Deps } from "../src/env";
import { beforeAll, describe, expect, it } from "vitest";
mport type { Deps } from "../src/env";
import type { Deps } from "../src/env";
mport type { Deps } from "../src/env";
import { call, makeAppStoreSigner, makeDeps, transaction, uid } from "./helpers";
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
const clock = { now: Date.parse("2026-12-13T12:00:00Z") };
mport type { Deps } from "../src/env";
let signer: Awaited<ReturnType<typeof makeAppStoreSigner>>;
mport type { Deps } from "../src/env";
let deps: Deps;
mport type { Deps } from "../src/env";
beforeAll(async () => {
mport type { Deps } from "../src/env";
  signer = await makeAppStoreSigner();
mport type { Deps } from "../src/env";
  deps = makeDeps(signer.fingerprint, clock).deps;
mport type { Deps } from "../src/env";
});
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
/** A signed-in account with a Sync plan, and a second device signed in to it. */
mport type { Deps } from "../src/env";
async function syncAccount(product = "site.spencersmith.council.sync.monthly") {
mport type { Deps } from "../src/env";
  const sub = uid("apple");
mport type { Deps } from "../src/env";
  const a = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|s@example.com` } });
mport type { Deps } from "../src/env";
  await call(deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await signer.sign(transaction({ productId: product })) }, token: a.body.token });
mport type { Deps } from "../src/env";
  const b = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|s@example.com` } });
mport type { Deps } from "../src/env";
  return { phone: a.body.token as string, mac: b.body.token as string };
mport type { Deps } from "../src/env";
}
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
const sync = (token: string, since: number, changes: object[] = []) => call(deps, "POST", "/v1/sync", { token, body: { since, changes } });
mport type { Deps } from "../src/env";
const note = (id: string, updated_at: number, body: string) => ({ kind: "note", id, updated_at, data: { body } });
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
describe("Sync", () => {
mport type { Deps } from "../src/env";
  it("needs a full account and a Sync plan", async () => {
mport type { Deps } from "../src/env";
    const anon = await call(deps, "POST", "/v1/appstore/transactions", {
mport type { Deps } from "../src/env";
      body: { signed_transaction: await signer.sign(transaction({ productId: "site.spencersmith.council.both.monthly" })) },
mport type { Deps } from "../src/env";
    });
mport type { Deps } from "../src/env";
    expect((await sync(anon.body.token, 0)).status).toBe(403);
mport type { Deps } from "../src/env";
    const ai = await call(deps, "POST", "/v1/auth/google", { body: { id_token: `${uid("g")}|n@example.com` } });
mport type { Deps } from "../src/env";
    expect((await sync(ai.body.token, 0)).status).toBe(402);
mport type { Deps } from "../src/env";
  });
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
  it("carries changes from one device to another, Ask history included", async () => {
mport type { Deps } from "../src/env";
    const { phone, mac } = await syncAccount("site.spencersmith.council.both.yearly");
mport type { Deps } from "../src/env";
    const pushed = await sync(phone, 0, [
mport type { Deps } from "../src/env";
      note("n1", 1000, "Grace"),
mport type { Deps } from "../src/env";
      { kind: "conversation", id: "c1", updated_at: 1000, data: { title: "On grace" } },
mport type { Deps } from "../src/env";
      { kind: "conversation_message", id: "c1:1", updated_at: 1000, data: { text: "What is grace?" } },
mport type { Deps } from "../src/env";
    ]);
mport type { Deps } from "../src/env";
    expect(pushed.status).toBe(200);
mport type { Deps } from "../src/env";
    expect(pushed.body.items).toHaveLength(3);
mport type { Deps } from "../src/env";
    const pulled = await sync(mac, 0);
mport type { Deps } from "../src/env";
    expect(pulled.body.items.map((i: { kind: string }) => i.kind)).toEqual(["note", "conversation", "conversation_message"]);
mport type { Deps } from "../src/env";
    expect(pulled.body.items[0]).toEqual({ kind: "note", id: "n1", updated_at: 1000, deleted: false, data: { body: "Grace" } });
mport type { Deps } from "../src/env";
    expect(pulled.body.cursor).toBe(pushed.body.cursor);
mport type { Deps } from "../src/env";
    expect((await sync(mac, pulled.body.cursor)).body).toEqual({ items: [], cursor: pulled.body.cursor, more: false });
mport type { Deps } from "../src/env";
  });
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
  it("keeps the newest edit of a row, and deletions travel too", async () => {
mport type { Deps } from "../src/env";
    const { phone, mac } = await syncAccount();
mport type { Deps } from "../src/env";
    const start = (await sync(phone, 0, [note("n1", 2000, "second")])).body.cursor;
mport type { Deps } from "../src/env";
    const stale = await sync(mac, 0, [note("n1", 1000, "first")]);
mport type { Deps } from "../src/env";
    expect(stale.body.items).toEqual([{ kind: "note", id: "n1", updated_at: 2000, deleted: false, data: { body: "second" } }]);
mport type { Deps } from "../src/env";
    await sync(mac, stale.body.cursor, [{ kind: "note", id: "n1", updated_at: 3000, deleted: true }]);
mport type { Deps } from "../src/env";
    const seen = await sync(phone, start);
mport type { Deps } from "../src/env";
    expect(seen.body.items).toEqual([{ kind: "note", id: "n1", updated_at: 3000, deleted: true, data: null }]);
mport type { Deps } from "../src/env";
  });
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
  it("sends back the row it kept, to a device that has already seen it", async () => {
mport type { Deps } from "../src/env";
    const { phone, mac } = await syncAccount();
mport type { Deps } from "../src/env";
    await sync(phone, 0, [note("n1", 2000, "second")]);
mport type { Deps } from "../src/env";
    const cursor = (await sync(mac, 0)).body.cursor;
mport type { Deps } from "../src/env";
    // The Mac edits it with a slow clock, so its edit loses.
mport type { Deps } from "../src/env";
    const r = await sync(mac, cursor, [note("n1", 1500, "mine"), note("n2", 1500, "new")]);
mport type { Deps } from "../src/env";
    expect(r.body.items.map((i: { id: string; data: { body: string } }) => [i.id, i.data.body])).toEqual([["n2", "new"], ["n1", "second"]]);
mport type { Deps } from "../src/env";
    expect(r.body.cursor).toBeGreaterThan(cursor);
mport type { Deps } from "../src/env";
  });
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
  it("does not let a retry from a fast clock undo what came between", async () => {
mport type { Deps } from "../src/env";
    const { phone, mac } = await syncAccount();
mport type { Deps } from "../src/env";
    const start = clock.now;
mport type { Deps } from "../src/env";
    try {
mport type { Deps } from "../src/env";
      const fast = note("n1", start + 60 * 60 * 1000, "from the fast clock");
mport type { Deps } from "../src/env";
      await sync(phone, 0, [fast]);
mport type { Deps } from "../src/env";
      clock.now = start + 30 * 60 * 1000;
mport type { Deps } from "../src/env";
      await sync(mac, 0, [note("n1", clock.now, "from the Mac")]);
mport type { Deps } from "../src/env";
      for (const minutes of [31, 55, 120]) {
mport type { Deps } from "../src/env";
        clock.now = start + minutes * 60 * 1000;
mport type { Deps } from "../src/env";
        const again = await sync(phone, 0, [fast]);
mport type { Deps } from "../src/env";
        expect(again.body.items[0].data).toEqual({ body: "from the Mac" });
mport type { Deps } from "../src/env";
      }
mport type { Deps } from "../src/env";
      // A new edit on that device still counts.
mport type { Deps } from "../src/env";
      const next = await sync(phone, 0, [note("n1", start + 200 * 60 * 1000, "edited again")]);
mport type { Deps } from "../src/env";
      expect(next.body.items[0].data).toEqual({ body: "edited again" });
mport type { Deps } from "../src/env";
    } finally {
mport type { Deps } from "../src/env";
      clock.now = start;
mport type { Deps } from "../src/env";
    }
mport type { Deps } from "../src/env";
  });
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
  it("treats a clock far in the future as now", async () => {
mport type { Deps } from "../src/env";
    const { phone } = await syncAccount();
mport type { Deps } from "../src/env";
    const r = await sync(phone, 0, [note("n1", clock.now + 365 * 864e5, "future")]);
mport type { Deps } from "../src/env";
    expect(r.body.items[0].updated_at).toBe(clock.now + 10 * 60 * 1000);
mport type { Deps } from "../src/env";
  });
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
  it("checks what it is sent", async () => {
mport type { Deps } from "../src/env";
    const { phone } = await syncAccount();
mport type { Deps } from "../src/env";
    expect((await sync(phone, 0, [{ kind: "password", id: "x", updated_at: 1, data: {} }])).body.error.code).toBe("bad_kind");
mport type { Deps } from "../src/env";
    expect((await sync(phone, 0, [note("a", 1, "x"), note("a", 2, "y")])).status).toBe(400);
mport type { Deps } from "../src/env";
    expect((await sync(phone, 0, [{ kind: "note", id: "bad id!", updated_at: 1, data: {} }])).status).toBe(400);
mport type { Deps } from "../src/env";
    expect((await sync(phone, 0, [{ kind: "note", id: "n", updated_at: 1 }])).status).toBe(400);
mport type { Deps } from "../src/env";
    expect((await sync(phone, 0, [note("big", 1, "x".repeat(70_000))])).status).toBe(413);
mport type { Deps } from "../src/env";
    // 30,000 letters, but three bytes each.
mport type { Deps } from "../src/env";
    expect((await sync(phone, 0, [note("big", 1, "ἀ".repeat(30_000))])).status).toBe(413);
mport type { Deps } from "../src/env";
    expect((await sync(phone, 0, Array.from({ length: 501 }, (_, i) => note(`n${i}`, 1, "x")))).status).toBe(413);
mport type { Deps } from "../src/env";
  });
mport type { Deps } from "../src/env";

mport type { Deps } from "../src/env";
  it("removes synced rows when the account is deleted", async () => {
mport type { Deps } from "../src/env";
    const { phone, mac } = await syncAccount();
mport type { Deps } from "../src/env";
    await sync(phone, 0, [note("n1", 1, "x")]);
mport type { Deps } from "../src/env";
    const userId = (await call(deps, "GET", "/v1/me", { token: mac })).body.user.id;
mport type { Deps } from "../src/env";
    const rows = () => env.DB.prepare("SELECT COUNT(*) AS n FROM sync_items WHERE user_id = ?").bind(userId).first("n");
mport type { Deps } from "../src/env";
    expect(await rows()).toBe(1);
mport type { Deps } from "../src/env";
    await call(deps, "DELETE", "/v1/me", { token: mac });
mport type { Deps } from "../src/env";
    expect((await sync(phone, 0)).status).toBe(401);
mport type { Deps } from "../src/env";
    expect(await rows()).toBe(0);
mport type { Deps } from "../src/env";
  });
mport type { Deps } from "../src/env";
});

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

/** A signed-in account with a Sync plan, and a second device signed in to it. */
async function syncAccount(product = "site.spencersmith.council.sync.monthly") {
  const sub = uid("apple");
  const a = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|s@example.com` } });
  await call(deps, "POST", "/v1/appstore/transactions", { body: { signed_transaction: await signer.sign(transaction({ productId: product })) }, token: a.body.token });
  const b = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|s@example.com` } });
  return { phone: a.body.token as string, mac: b.body.token as string };
}

const sync = (token: string, since: number, changes: object[] = []) => call(deps, "POST", "/v1/sync", { token, body: { since, changes } });
const note = (id: string, updated_at: number, body: string) => ({ kind: "note", id, updated_at, data: { body } });

describe("Sync", () => {
  it("needs a full account and a Sync plan", async () => {
    const anon = await call(deps, "POST", "/v1/appstore/transactions", {
      body: { signed_transaction: await signer.sign(transaction({ productId: "site.spencersmith.council.both.monthly" })) },
    });
    expect((await sync(anon.body.token, 0)).status).toBe(403);
    const ai = await call(deps, "POST", "/v1/auth/google", { body: { id_token: `${uid("g")}|n@example.com` } });
    expect((await sync(ai.body.token, 0)).status).toBe(402);
  });

  it("carries changes from one device to another, Ask history included", async () => {
    const { phone, mac } = await syncAccount("site.spencersmith.council.both.yearly");
    const pushed = await sync(phone, 0, [
      note("n1", 1000, "Grace"),
      { kind: "conversation", id: "c1", updated_at: 1000, data: { title: "On grace" } },
      { kind: "conversation_message", id: "c1:1", updated_at: 1000, data: { text: "What is grace?" } },
    ]);
    expect(pushed.status).toBe(200);
    expect(pushed.body.items).toHaveLength(3);
    const pulled = await sync(mac, 0);
    expect(pulled.body.items.map((i: { kind: string }) => i.kind)).toEqual(["note", "conversation", "conversation_message"]);
    expect(pulled.body.items[0]).toEqual({ kind: "note", id: "n1", updated_at: 1000, deleted: false, data: { body: "Grace" } });
    expect(pulled.body.cursor).toBe(pushed.body.cursor);
    expect((await sync(mac, pulled.body.cursor)).body).toEqual({ items: [], cursor: pulled.body.cursor, more: false });
  });

  it("keeps the newest edit of a row, and deletions travel too", async () => {
    const { phone, mac } = await syncAccount();
    const start = (await sync(phone, 0, [note("n1", 2000, "second")])).body.cursor;
    const stale = await sync(mac, 0, [note("n1", 1000, "first")]);
    expect(stale.body.items).toEqual([{ kind: "note", id: "n1", updated_at: 2000, deleted: false, data: { body: "second" } }]);
    await sync(mac, stale.body.cursor, [{ kind: "note", id: "n1", updated_at: 3000, deleted: true }]);
    const seen = await sync(phone, start);
    expect(seen.body.items).toEqual([{ kind: "note", id: "n1", updated_at: 3000, deleted: true, data: null }]);
  });

  it("sends back the row it kept, to a device that has already seen it", async () => {
    const { phone, mac } = await syncAccount();
    await sync(phone, 0, [note("n1", 2000, "second")]);
    const cursor = (await sync(mac, 0)).body.cursor;
    // The Mac edits it with a slow clock, so its edit loses.
    const r = await sync(mac, cursor, [note("n1", 1500, "mine"), note("n2", 1500, "new")]);
    expect(r.body.items.map((i: { id: string; data: { body: string } }) => [i.id, i.data.body])).toEqual([["n2", "new"], ["n1", "second"]]);
    expect(r.body.cursor).toBeGreaterThan(cursor);
  });

  it("does not let a retry from a fast clock undo what came between", async () => {
    const { phone, mac } = await syncAccount();
    const start = clock.now;
    try {
      const fast = note("n1", start + 60 * 60 * 1000, "from the fast clock");
      await sync(phone, 0, [fast]);
      clock.now = start + 30 * 60 * 1000;
      await sync(mac, 0, [note("n1", clock.now, "from the Mac")]);
      for (const minutes of [31, 55, 120]) {
        clock.now = start + minutes * 60 * 1000;
        const again = await sync(phone, 0, [fast]);
        expect(again.body.items[0].data).toEqual({ body: "from the Mac" });
      }
      // A new edit on that device still counts.
      const next = await sync(phone, 0, [note("n1", start + 200 * 60 * 1000, "edited again")]);
      expect(next.body.items[0].data).toEqual({ body: "edited again" });
    } finally {
      clock.now = start;
    }
  });

  it("tells each retry from a fast clock from each new edit", async () => {
    const { phone, mac } = await syncAccount();
    const start = clock.now;
    const at = (minutes: number) => start + minutes * 60 * 1000;
    const body = async () => (await sync(mac, 0)).body.items[0].data?.body ?? null;
    try {
      const a = note("n1", at(60), "A");
      const b = note("n1", at(120), "B");
      await sync(phone, 0, [a]);
      clock.now = at(1);
      await sync(phone, 0, [b]);
      expect(await body()).toBe("B");
      // Newer than B by the server's clock, though it gives an earlier time.
      clock.now = at(2);
      await sync(mac, 0, [note("n1", at(45), "C")]);
      expect(await body()).toBe("C");
      for (const minutes of [3, 55, 130, 600]) {
        clock.now = at(minutes);
        for (const old of [a, b]) await sync(phone, 0, [old]);
        expect(await body()).toBe("C");
      }
    } finally {
      clock.now = start;
    }
  });

  it("does not bring a deleted note back with a retry, nor delete one twice", async () => {
    const { phone, mac } = await syncAccount();
    const start = clock.now;
    const at = (minutes: number) => start + minutes * 60 * 1000;
    const row = async () => (await sync(mac, 0)).body.items[0];
    try {
      const written = { kind: "note", id: "n1", updated_at: at(60), data: { body: "A", at: { unit: 1, start: 2 } } };
      const gone = { kind: "note", id: "n1", updated_at: at(90), deleted: true };
      await sync(phone, 0, [written]);
      clock.now = at(1);
      await sync(phone, 0, [gone]);
      clock.now = at(58);
      // The same edit, its keys written in another order.
      await sync(phone, 0, [{ ...written, data: { at: { start: 2, unit: 1 }, body: "A" } }]);
      expect((await row()).deleted).toBe(true);
      await sync(mac, 0, [note("n1", at(58) + 1, "again")]);
      clock.now = at(85);
      await sync(phone, 0, [gone]);
      expect((await row()).data).toEqual({ body: "again" });
    } finally {
      clock.now = start;
    }
  });

  it("never forgets an edit from a fast clock while it could still win", async () => {
    const { phone, mac } = await syncAccount();
    const userId = (await call(deps, "GET", "/v1/me", { token: mac })).body.user.id;
    const held = () => env.DB.prepare("SELECT COUNT(*) AS n FROM sync_ahead WHERE user_id = ?").bind(userId).first("n");
    const start = clock.now;
    try {
      for (let i = 0; i < 55; i++) {
        clock.now = start + i;
        await sync(phone, 0, [note("n1", start + 3_600_000 + i, `edit ${i}`)]);
      }
      expect(await held()).toBe(55);
      // Each of them, sent again when the last has long been taken as now.
      clock.now = start + 55;
      await sync(phone, 0, [{ kind: "note", id: "n1", updated_at: start + 3_600_000 + 55, deleted: true }]);
      clock.now = start + 60_000;
      for (let i = 0; i < 55; i++) {
        const kept = await sync(phone, 0, [note("n1", start + 3_600_000 + i, `edit ${i}`)]);
        expect(kept.body.items[0]).toMatchObject({ deleted: true, data: null });
      }
      await sync(phone, 0, [note("n2", start + 3_600_000, "another")]);
      clock.now = start + 2 * 3_600_000;
      await sync(phone, 0, [note("n1", clock.now, "later")]);
      expect(await held()).toBe(1);
    } finally {
      clock.now = start;
    }
  });

  it("tells a list from an object that holds the same words", async () => {
    const { phone } = await syncAccount();
    const start = clock.now;
    try {
      for (const [i, [first, second]] of [[{ body: "a" }, [["body", "a"]]], [{ at: {} }, { at: [] }], [{}, []]].entries()) {
        const id = `n${i}`;
        clock.now = start + i * 60_000;
        const time = clock.now + 3_600_000;
        await sync(phone, 0, [{ kind: "note", id, updated_at: time, data: first }]);
        clock.now += 1000;
        const r = await sync(phone, 0, [{ kind: "note", id, updated_at: time, data: second }]);
        expect(r.body.items.find((item: { id: string }) => item.id === id).data).toEqual(second);
      }
    } finally {
      clock.now = start;
    }
  });

  it("treats a clock far in the future as now", async () => {
    const { phone } = await syncAccount();
    const r = await sync(phone, 0, [note("n1", clock.now + 365 * 864e5, "future")]);
    expect(r.body.items[0].updated_at).toBe(clock.now + 10 * 60 * 1000);
  });

  it("checks what it is sent", async () => {
    const { phone } = await syncAccount();
    expect((await sync(phone, 0, [{ kind: "password", id: "x", updated_at: 1, data: {} }])).body.error.code).toBe("bad_kind");
    expect((await sync(phone, 0, [note("a", 1, "x"), note("a", 2, "y")])).status).toBe(400);
    expect((await sync(phone, 0, [{ kind: "note", id: "bad id!", updated_at: 1, data: {} }])).status).toBe(400);
    expect((await sync(phone, 0, [{ kind: "note", id: "n", updated_at: 1 }])).status).toBe(400);
    expect((await sync(phone, 0, [note("big", 1, "x".repeat(70_000))])).status).toBe(413);
    // 30,000 letters, but three bytes each.
    expect((await sync(phone, 0, [note("big", 1, "ἀ".repeat(30_000))])).status).toBe(413);
    expect((await sync(phone, 0, Array.from({ length: 501 }, (_, i) => note(`n${i}`, 1, "x")))).status).toBe(413);
  });

  it("removes synced rows when the account is deleted", async () => {
    const { phone, mac } = await syncAccount();
    await sync(phone, 0, [note("n1", 1, "x")]);
    const userId = (await call(deps, "GET", "/v1/me", { token: mac })).body.user.id;
    const rows = () => env.DB.prepare("SELECT COUNT(*) AS n FROM sync_items WHERE user_id = ?").bind(userId).first("n");
    expect(await rows()).toBe(1);
    await call(deps, "DELETE", "/v1/me", { token: mac });
    expect((await sync(phone, 0)).status).toBe(401);
    expect(await rows()).toBe(0);
  });
});

import { describe, expect, it } from "vitest";
import { call, makeDeps, testEnvWith, uid } from "./helpers";

const clock = { now: Date.parse("2026-12-13T12:00:00Z") };
const { deps } = makeDeps("unused", clock);

describe("sign-in and accounts", () => {
  it("creates an account on first Apple sign-in and finds it again after", async () => {
    const sub = uid("apple");
    const first = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|a@example.com`, name: "Ann" } });
    expect(first.status).toBe(200);
    expect(first.body.created).toBe(true);
    expect(first.body.token).toMatch(/^cs_/);
    expect(first.body.user).toMatchObject({ email: "a@example.com", name: "Ann", anonymous: false });
    expect(first.body.plan).toMatchObject({ ai: false, sync: false, supporter: false });

    const again = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|a@example.com` } });
    expect(again.body.created).toBe(false);
    expect(again.body.user.id).toBe(first.body.user.id);
  });

  it("rejects a JSON null sign-in body", async () => {
    const r = await call(deps, "POST", "/v1/auth/apple", { body: null });
    expect(r.status).toBe(400);
    expect(r.body.error).toMatchObject({
      code: "bad_json",
      message: "Request body must be a JSON object.",
    });
  });

  it("refuses a sign-in it cannot check", async () => {
    const r = await call(deps, "POST", "/v1/auth/google", { body: { id_token: "bad" } });
    expect(r.status).toBe(401);
    expect(r.body.error.code).toBe("bad_sign_in");
  });

  it("says when Google sign-in is not set up", async () => {
    const r = await call(deps, "POST", "/v1/auth/google", { body: { id_token: "x|y" }, env: testEnvWith({ GOOGLE_AUDIENCES: "" }) });
    expect(r.status).toBe(503);
  });

  it("needs a session for /v1/me", async () => {
    expect((await call(deps, "GET", "/v1/me")).status).toBe(401);
    expect((await call(deps, "GET", "/v1/me", { token: "cs_notarealtokennotarealtoken" })).status).toBe(401);
  });

  it("signs out one device", async () => {
    const { body } = await call(deps, "POST", "/v1/auth/google", { body: { id_token: `${uid("g")}|g@example.com` } });
    expect((await call(deps, "POST", "/v1/auth/sign-out", { token: body.token })).status).toBe(200);
    expect((await call(deps, "GET", "/v1/me", { token: body.token })).status).toBe(401);
  });

  it("deletes an account and everything synced with it", async () => {
    const sub = uid("apple");
    const { body } = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|d@example.com` } });
    const r = await call(deps, "DELETE", "/v1/me", { token: body.token });
    expect(r.body).toEqual({ deleted: true });
    expect((await call(deps, "GET", "/v1/me", { token: body.token })).status).toBe(401);
    const back = await call(deps, "POST", "/v1/auth/apple", { body: { identity_token: `${sub}|d@example.com` } });
    expect(back.body.created).toBe(true);
    expect(back.body.user.id).not.toBe(body.user.id);
  });

  it("lists the plans", async () => {
    const r = await call(deps, "GET", "/v1/plans");
    expect(r.body.plans.map((p: { key: string }) => p.key)).toEqual(["ai", "sync", "both", "supporter"]);
  });

  it("answers 404 for unknown paths", async () => {
    expect((await call(deps, "GET", "/nope")).status).toBe(404);
  });
});

import { afterEach, describe, expect, it, vi } from "vitest";
import { deps } from "../src/deps";
import { testEnvWith } from "./helpers";

const events = [
  ["message_start", { type: "message_start", message: { id: "msg_1", type: "message", role: "assistant", model: "claude-haiku-5-5", content: [], stop_reason: null, stop_sequence: null, usage: { input_tokens: 120, output_tokens: 1, cache_read_input_tokens: 30 } } }],
  ["content_block_start", { type: "content_block_start", index: 0, content_block: { type: "text", text: "" } }],
  ["content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "Grace " } }],
  ["content_block_delta", { type: "content_block_delta", index: 0, delta: { type: "text_delta", text: "upon grace." } }],
  ["content_block_stop", { type: "content_block_stop", index: 0 }],
  ["message_delta", { type: "message_delta", delta: { stop_reason: "end_turn", stop_sequence: null }, usage: { output_tokens: 42 } }],
  ["message_stop", { type: "message_stop" }],
] as const;

afterEach(() => vi.restoreAllMocks());

describe("the real Claude call", () => {
  it("asks Claude Haiku 5.5 at low effort and reads the stream and its usage", async () => {
    let sent: any;
    vi.spyOn(globalThis, "fetch").mockImplementation(async (input, init) => {
      const request = new Request(input as RequestInfo, init);
      expect(new URL(request.url).pathname).toBe("/v1/messages");
      expect(request.headers.get("authorization") ?? request.headers.get("x-api-key")).toContain("test-key");
      sent = await request.json();
      const body = events.map(([name, data]) => `event: ${name}\ndata: ${JSON.stringify(data)}\n\n`).join("");
      return new Response(body, { headers: { "content-type": "text/event-stream", "request-id": "req_1" } });
    });
    const stream = await deps.chat(testEnvWith(), { system: "Quote only.", messages: [{ role: "user", content: "Grace?" }], maxTokens: 1024 });
    let text = "";
    for await (const piece of stream.text()) text += piece;
    expect(text).toBe("Grace upon grace.");
    expect(stream.begun()).toBe(true);
    expect(await stream.done()).toEqual({ inputTokens: 150, outputTokens: 42, stopReason: "end_turn" });
    expect(sent).toMatchObject({ model: "claude-haiku-5-5", max_tokens: 1024, output_config: { effort: "low" }, system: "Quote only.", stream: true });
    expect(sent.thinking).toBeUndefined();
  });

  it("has not begun when Claude refuses the call", async () => {
    vi.spyOn(globalThis, "fetch").mockImplementation(async () =>
      Response.json({ type: "error", error: { type: "authentication_error", message: "no" } }, { status: 401 }));
    const stream = await deps.chat(testEnvWith(), { messages: [{ role: "user", content: "Grace?" }], maxTokens: 1024 });
    await expect(stream.done()).rejects.toThrow();
    expect(stream.begun()).toBe(false);
  });
});

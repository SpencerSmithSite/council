import Anthropic from "@anthropic-ai/sdk";
import { createRemoteJWKSet, jwtVerify, type JWTPayload } from "jose";
import { APPLE_ROOT_CA_G3_FINGERPRINT } from "./appstore";
import { AI_MODEL } from "./config";
import type { ChatStream, Deps, IdClaims } from "./env";

const appleKeys = createRemoteJWKSet(new URL("https://appleid.apple.com/auth/keys"));
const googleKeys = createRemoteJWKSet(new URL("https://www.googleapis.com/oauth2/v3/certs"));

function claimsOf(payload: JWTPayload): IdClaims {
  if (!payload.sub) throw new Error("token has no subject");
  const email = typeof payload.email === "string" ? payload.email : undefined;
  const name = typeof payload.name === "string" ? payload.name : undefined;
  return { sub: payload.sub, email, name };
}

/** The real outside world: Apple and Google keys, Apple's root, Anthropic. */
export const deps: Deps = {
  now: () => Date.now(),

  async verifyAppleIdToken(token, audiences) {
    const { payload } = await jwtVerify(token, appleKeys, { issuer: "https://appleid.apple.com", audience: audiences });
    return claimsOf(payload);
  },

  async verifyGoogleIdToken(token, audiences) {
    const { payload } = await jwtVerify(token, googleKeys, {
      issuer: ["https://accounts.google.com", "accounts.google.com"],
      audience: audiences,
    });
    if (payload.email_verified === false) throw new Error("email not verified");
    return claimsOf(payload);
  },

  appStoreRootFingerprint: APPLE_ROOT_CA_G3_FINGERPRINT,

  async chat(env, request): Promise<ChatStream> {
    const client = new Anthropic({ apiKey: env.ANTHROPIC_API_KEY });
    const stream = client.messages.stream({
      model: AI_MODEL.id,
      max_tokens: request.maxTokens,
      // Council's answers come from passages the app retrieved; light
      // reasoning is enough and keeps each question near $0.002.
      output_config: { effort: "low" },
      ...(request.system ? { system: request.system } : {}),
      messages: request.messages,
    });
    const final = stream.finalMessage();
    final.catch(() => {});
    let begun = false;
    stream.on("streamEvent", () => {
      begun = true;
    });
    return {
      async *text() {
        for await (const event of stream) {
          if (event.type === "content_block_delta" && event.delta.type === "text_delta") yield event.delta.text;
        }
      },
      begun: () => begun,
      async done() {
        const message = await final;
        return {
          inputTokens:
            message.usage.input_tokens + (message.usage.cache_creation_input_tokens ?? 0) + (message.usage.cache_read_input_tokens ?? 0),
          outputTokens: message.usage.output_tokens,
          stopReason: message.stop_reason,
        };
      },
    };
  },
};


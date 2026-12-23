export interface Env {
  DB: D1Database;
  ANTHROPIC_API_KEY?: string;
  APPLE_AUDIENCES: string;
  GOOGLE_AUDIENCES: string;
  APPLE_BUNDLE_ID: string;
  APPSTORE_ENVIRONMENTS: string;
  /** Limits calls that need no session, by address. Off where it isn't bound. */
  SIGN_IN_LIMITER?: RateLimit;
}

/** Claims the server needs from an Apple or Google sign-in token. */
export interface IdClaims {
  sub: string;
  email?: string;
  name?: string;
}

/** One streamed Council AI answer. */
export interface ChatStream {
  /** Text pieces as the model writes them. */
  text(): AsyncIterable<string>;
  /** Whether the model has begun, from when the question is paid for. */
  begun(): boolean;
  /** Token counts and stop reason, once the text has ended. */
  done(): Promise<{ inputTokens: number; outputTokens: number; stopReason: string | null }>;
}

export interface ChatRequest {
  system?: string;
  messages: { role: "user" | "assistant"; content: string }[];
  maxTokens: number;
}

/** Everything that reaches outside the Worker, so tests can stand in for it. */
export interface Deps {
  now(): number;
  verifyAppleIdToken(token: string, audiences: string[]): Promise<IdClaims>;
  verifyGoogleIdToken(token: string, audiences: string[]): Promise<IdClaims>;
  /** SHA-256 fingerprint (hex, no colons) of the root every App Store JWS must chain to. */
  appStoreRootFingerprint: string;
  chat(env: Env, request: ChatRequest): Promise<ChatStream>;
}

export function list(value: string | undefined): string[] {
  return (value ?? "")
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean);
}

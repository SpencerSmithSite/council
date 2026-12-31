export interface Env {
  DB: D1Database;
  ANTHROPIC_API_KEY?: string;
  APPLE_AUDIENCES: string;
  GOOGLE_AUDIENCES: string;
  APPLE_BUNDLE_ID: string;
  APPSTORE_ENVIRONMENTS: string;
  /** The app build Apple is reviewing, and the last day (YYYY-MM-DD, UTC) it is. See reviewBuild. */
  APPSTORE_REVIEW_BUILD?: string;
  APPSTORE_REVIEW_UNTIL?: string;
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

/**
 * The app build whose practice purchases count because Apple is reviewing it,
 * or null, as it is unless both settings are filled in and the last day hasn't
 * passed. Anything it can't read counts as off.
 */
export function reviewBuild(env: Env, now: number): string | null {
  const build = env.APPSTORE_REVIEW_BUILD?.trim();
  const until = env.APPSTORE_REVIEW_UNTIL?.trim() ?? "";
  if (!build || !/^\d{4}-\d{2}-\d{2}$/.test(until)) return null;
  const day = Date.parse(`${until}T00:00:00Z`);
  // 30 February is read as 2 March, so the day has to come back as it was given.
  if (Number.isNaN(day) || new Date(day).toISOString().slice(0, 10) !== until) return null;
  return now < day + 24 * 60 * 60 * 1000 ? build : null;
}

export function list(value: string | undefined): string[] {
  return (value ?? "")
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean);
}

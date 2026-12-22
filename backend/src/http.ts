/** A failure the client can act on: an HTTP status, a stable code and words. */
export class HttpError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    message: string,
    readonly extra: Record<string, unknown> = {},
  ) {
    super(message);
  }
}

export function json(body: unknown, status = 200, headers: HeadersInit = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", ...headers },
  });
}

/** Errors use the OpenAI shape, which the apps' cloud code already reads. */
export function errorResponse(error: HttpError): Response {
  return json({ error: { message: error.message, type: error.code, code: error.code, ...error.extra } }, error.status);
}

/** A request body that must be a JSON object of at most `maxBytes` bytes. */
export async function readJson<T extends object>(request: Request, maxBytes = 2 * 1024 * 1024): Promise<T> {
  const length = Number(request.headers.get("content-length") ?? "0");
  if (length > maxBytes) throw new HttpError(413, "too_large", "Request is too large.");
  // Not every request says how long it is, so stop reading at the limit too.
  const decoder = new TextDecoder();
  let text = "";
  let read = 0;
  for await (const bytes of request.body ?? []) {
    read += bytes.byteLength;
    if (read > maxBytes) throw new HttpError(413, "too_large", "Request is too large.");
    text += decoder.decode(bytes, { stream: true });
  }
  text += decoder.decode();
  let body: unknown;
  try {
    body = JSON.parse(text);
  } catch {
    throw new HttpError(400, "bad_json", "Request body is not valid JSON.");
  }
  if (typeof body !== "object" || body === null || Array.isArray(body)) {
    throw new HttpError(400, "bad_json", "Request body must be a JSON object.");
  }
  return body as T;
}

/** How many bytes `text` takes to send or store. */
export function byteLength(text: string): number {
  return new TextEncoder().encode(text).byteLength;
}

export function requireString(value: unknown, field: string, maxLength = 20_000): string {
  if (typeof value !== "string" || value.length === 0 || value.length > maxLength) {
    throw new HttpError(400, "bad_request", `${field} is missing or invalid.`);
  }
  return value;
}

export function base64Url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export async function sha256Hex(text: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** Calendar month in UTC, the period Council AI caps reset on. */
export function monthOf(ms: number): string {
  return new Date(ms).toISOString().slice(0, 7);
}

export function startOfNextMonth(ms: number): number {
  const d = new Date(ms);
  return Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 1);
}

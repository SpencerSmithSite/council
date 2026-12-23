import { createExecutionContext, env as testEnv, waitOnExecutionContext } from "cloudflare:test";
import * as x509 from "@peculiar/x509";
import { CompactSign } from "jose";
import { createApp } from "../src/app";
import type { ChatRequest, Deps, Env, IdClaims } from "../src/env";

export const BUNDLE = "site.spencersmith.council";

export function testEnvWith(overrides: Partial<Env> = {}): Env {
  return {
    ...(testEnv as unknown as Env),
    ANTHROPIC_API_KEY: "test-key",
    GOOGLE_AUDIENCES: "google-client",
    SIGN_IN_LIMITER: undefined,
    ...overrides,
  };
}

/** Sign-in tokens in tests read "<sub>|<email>"; "bad" fails. */
function fakeVerify(token: string): Promise<IdClaims> {
  if (token === "bad") return Promise.reject(new Error("bad token"));
  const [sub, email] = token.split("|");
  return Promise.resolve({ sub, email });
}

export interface FakeChat {
  pieces: string[];
  inputTokens: number;
  outputTokens: number;
  stopReason: string;
  requests: ChatRequest[];
  /** Set to have the model fail, after the pieces. */
  fails?: boolean;
  /** Set to have it fail before it begins. */
  refusesToBegin?: boolean;
}

export function makeDeps(root: string, clock: { now: number }, chat?: Partial<FakeChat>) {
  const state: FakeChat = { pieces: ["In the beginning", " was the Word."], inputTokens: 15_000, outputTokens: 800, stopReason: "end_turn", requests: [], ...chat };
  const deps: Deps = {
    now: () => clock.now,
    verifyAppleIdToken: fakeVerify,
    verifyGoogleIdToken: fakeVerify,
    appStoreRootFingerprint: root,
    async chat(_env, request) {
      state.requests.push(request);
      return {
        async *text() {
          for (const p of state.pieces) yield p;
          if (state.fails) throw new Error("overloaded");
        },
        begun: () => !state.refusesToBegin,
        async done() {
          if (state.fails) throw new Error("overloaded");
          return { inputTokens: state.inputTokens, outputTokens: state.outputTokens, stopReason: state.stopReason };
        },
      };
    },
  };
  return { deps, chat: state };
}

export async function call(
  deps: Deps,
  method: string,
  path: string,
  options: { body?: unknown; token?: string; env?: Env; address?: string } = {},
): Promise<{ status: number; body: any; text: string }> {
  const app = createApp(deps);
  const ctx = createExecutionContext();
  const headers: Record<string, string> = { "content-type": "application/json" };
  if (options.token) headers.authorization = `Bearer ${options.token}`;
  if (options.address) headers["cf-connecting-ip"] = options.address;
  const response = await app.fetch(
    new Request(`https://council.test${path}`, {
      method,
      headers,
      body: options.body === undefined ? undefined : JSON.stringify(options.body),
    }),
    options.env ?? testEnvWith(),
    ctx,
  );
  const text = await response.text();
  await waitOnExecutionContext(ctx);
  let body: any = null;
  try {
    body = JSON.parse(text);
  } catch {
    body = null;
  }
  return { status: response.status, body, text };
}

const ALG = { name: "ECDSA", namedCurve: "P-256", hash: "SHA-256" } as const;
const LEAF_OID = "1.2.840.113635.100.6.11.1";
const INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";
const ASN1_NULL = new Uint8Array([5, 0]);

/** A stand-in for Apple's App Store signing chain: root, intermediate and leaf. */
export async function makeAppStoreSigner(options: { leafOid?: boolean; intermediateOid?: boolean } = {}) {
  const keys = async () => (await crypto.subtle.generateKey(ALG, true, ["sign", "verify"])) as CryptoKeyPair;
  const rootKeys = await keys();
  const interKeys = await keys();
  const leafKeys = await keys();
  const notBefore = new Date("2020-01-01T00:00:00Z");
  const notAfter = new Date("2040-01-01T00:00:00Z");
  const root = await x509.X509CertificateGenerator.createSelfSigned({
    serialNumber: "01", name: "CN=Test Root", notBefore, notAfter, keys: rootKeys, signingAlgorithm: ALG,
    extensions: [new x509.BasicConstraintsExtension(true, undefined, true)],
  });
  const intermediate = await x509.X509CertificateGenerator.create({
    serialNumber: "02", subject: "CN=Test Intermediate", issuer: root.subject, notBefore, notAfter,
    publicKey: interKeys.publicKey, signingKey: rootKeys.privateKey, signingAlgorithm: ALG,
    extensions: [
      new x509.BasicConstraintsExtension(true, 0, true),
      ...(options.intermediateOid === false ? [] : [new x509.Extension(INTERMEDIATE_OID, false, ASN1_NULL)]),
    ],
  });
  const leaf = await x509.X509CertificateGenerator.create({
    serialNumber: "03", subject: "CN=Test Leaf", issuer: intermediate.subject, notBefore, notAfter,
    publicKey: leafKeys.publicKey, signingKey: interKeys.privateKey, signingAlgorithm: ALG,
    extensions: options.leafOid === false ? [] : [new x509.Extension(LEAF_OID, false, ASN1_NULL)],
  });
  const fingerprint = [...new Uint8Array(await root.getThumbprint("SHA-256"))].map((b) => b.toString(16).padStart(2, "0")).join("");
  const x5c = [leaf, intermediate, root].map((c) => c.toString("base64"));
  return {
    fingerprint,
    x5c,
    /** `chain` changes the certificates sent along, for a test of a bad set. */
    async sign(payload: unknown, chain = (c: string[]) => c): Promise<string> {
      return new CompactSign(new TextEncoder().encode(JSON.stringify(payload)))
        .setProtectedHeader({ alg: "ES256", x5c: chain(x5c) })
        .sign(leafKeys.privateKey);
    },
  };
}

let counter = 0;
export function transaction(overrides: Record<string, unknown> = {}) {
  counter += 1;
  return {
    bundleId: BUNDLE,
    productId: "site.spencersmith.council.ai.monthly",
    originalTransactionId: `otx-${Date.now()}-${counter}`,
    transactionId: `tx-${counter}`,
    expiresDate: Date.parse("2027-01-13T00:00:00Z"),
    environment: "Production",
    type: "Auto-Renewable Subscription",
    ...overrides,
  };
}

export function uid(prefix: string) {
  counter += 1;
  return `${prefix}-${Date.now()}-${counter}`;
}

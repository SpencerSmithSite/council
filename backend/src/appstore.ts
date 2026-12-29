// @peculiar/x509 uses tsyringe, which needs the Reflect metadata polyfill.
import "reflect-metadata";
import * as x509 from "@peculiar/x509";
import { compactVerify, importX509 } from "jose";
import { accountOf, createUser, issueAnonymousSession, isAnonymous, type Session } from "./accounts";
import { featuresFor } from "./config";
import { list, reviewBuild, type Deps, type Env } from "./env";
import { HttpError } from "./http";

/** SHA-256 fingerprint of Apple Root CA - G3, which signs every App Store JWS chain. */
export const APPLE_ROOT_CA_G3_FINGERPRINT = "63343abfb89a6a03ebb57e9b3f5fa7be7c4f5c756f3017b3a8c488c3653e9179";

// Marker extensions Apple puts on its App Store signing certificates; the
// official App Store Server Library checks the same two.
const LEAF_OID = "1.2.840.113635.100.6.11.1";
const INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";

/**
 * Check an App Store JWS (a transaction, renewal info or server notice):
 * its x5c chain must run leaf -> intermediate -> Apple's root, each
 * certificate in date and signed by the next, and the JWS signed by the leaf.
 */
export async function verifyAppStoreJws<T>(jws: string, rootFingerprint: string, now: Date): Promise<T> {
  const { payload } = await compactVerify(jws, async (header) => {
    const chain = header.x5c ?? [];
    if (chain.length !== 3) throw new Error("x5c must hold three certificates");
    const certs = chain.map((der) => new x509.X509Certificate(der));
    const [leaf, intermediate, root] = certs;
    for (const cert of certs) {
      if (now < cert.notBefore || now > cert.notAfter) throw new Error("certificate out of date");
    }
    const thumbprint = toHex(await root.getThumbprint("SHA-256"));
    if (thumbprint !== rootFingerprint) throw new Error("not Apple's root certificate");
    if (!leaf.getExtension(LEAF_OID)) throw new Error("leaf is not an App Store signing certificate");
    if (!intermediate.getExtension(INTERMEDIATE_OID)) throw new Error("intermediate is not Apple's");
    if (!(await intermediate.verify({ publicKey: root, date: now, signatureOnly: true }))) {
      throw new Error("intermediate not signed by root");
    }
    if (!(await leaf.verify({ publicKey: intermediate, date: now, signatureOnly: true }))) {
      throw new Error("leaf not signed by intermediate");
    }
    if (header.alg !== "ES256") throw new Error("unexpected algorithm");
    return importX509(leaf.toString("pem"), "ES256");
  });
  return JSON.parse(new TextDecoder().decode(payload)) as T;
}

function toHex(buffer: ArrayBuffer): string {
  return [...new Uint8Array(buffer)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

/** The fields Council reads from Apple's JWSTransactionDecodedPayload. */
export interface AppStoreTransaction {
  bundleId: string;
  productId: string;
  originalTransactionId: string;
  transactionId: string;
  expiresDate?: number;
  revocationDate?: number;
  offerType?: number;
  offerDiscountType?: string;
  environment?: string;
  type?: string;
  appTransactionId?: string;
}

/**
 * The fields Council reads from Apple's signed AppTransaction, which says which
 * build of the app a device is running and where it came from.
 */
interface AppTransaction {
  bundleId?: string;
  /** "Sandbox" for TestFlight and App Review, "Production" for the App Store. */
  receiptType?: string;
  applicationVersion?: string;
  appTransactionId?: string;
}

interface NotificationPayload {
  notificationType: string;
  subtype?: string;
  data?: { bundleId?: string; environment?: string; signedTransactionInfo?: string };
}

/** A purchase that has been checked, and the build under review if it counts only for that. */
interface CheckedTransaction {
  tx: AppStoreTransaction;
  reviewBuild: string | null;
}

/**
 * Apple's reviewers buy in Sandbox, as testers do, and nothing in the purchase
 * tells them apart. The build does: the one sent for review is never given to
 * testers. So while a build is under review, a Sandbox purchase counts if
 * Apple's signature says that the same Apple Account is running that very
 * build, from Sandbox. Returns the build, or null to refuse.
 */
async function underReview(env: Env, deps: Deps, tx: AppStoreTransaction, signedApp?: string): Promise<string | null> {
  const build = reviewBuild(env, deps.now());
  if (!build || tx.environment !== "Sandbox") return null;
  // Said in the log, with nothing about the person, so a reviewer who is
  // refused can be put right.
  const refuse = (why: string) => {
    console.warn(`Practice purchase refused while build ${JSON.stringify(build)} is under review: ${why}`);
    return null;
  };
  if (!signedApp) return refuse("no app transaction was sent");
  let app: AppTransaction;
  try {
    app = await verifyAppStoreJws<AppTransaction>(signedApp, deps.appStoreRootFingerprint, new Date(deps.now()));
  } catch {
    return refuse("the app transaction could not be checked");
  }
  if (app.bundleId !== env.APPLE_BUNDLE_ID) return refuse("the app transaction is for another app");
  if (app.receiptType !== "Sandbox") return refuse("the app transaction is not from Sandbox");
  if (app.applicationVersion !== build) return refuse(`it came from build ${JSON.stringify(app.applicationVersion)}`);
  if (!app.appTransactionId || app.appTransactionId !== tx.appTransactionId) {
    return refuse("the app transaction belongs to another Apple Account");
  }
  return build;
}

async function checkedTransaction(
  env: Env,
  deps: Deps,
  signed: string,
  { signedApp, inNotice = false }: { signedApp?: string; inNotice?: boolean } = {},
): Promise<CheckedTransaction> {
  let tx: AppStoreTransaction;
  try {
    tx = await verifyAppStoreJws<AppStoreTransaction>(signed, deps.appStoreRootFingerprint, new Date(deps.now()));
  } catch {
    throw new HttpError(400, "bad_transaction", "That purchase could not be checked with Apple.");
  }
  if (tx.bundleId !== env.APPLE_BUNDLE_ID) throw new HttpError(400, "bad_transaction", "That purchase is for another app.");
  // Apple always names the environment, so one that names none is refused too.
  if (tx.environment && list(env.APPSTORE_ENVIRONMENTS).includes(tx.environment)) return { tx, reviewBuild: null };
  // A Sandbox refund in a notice can only take a plan away, so it needs no
  // build. Kept even if the purchase hasn't come yet, so it can't come after
  // and count.
  if (inNotice && tx.environment === "Sandbox" && tx.revocationDate) return { tx, reviewBuild: null };
  const build = await underReview(env, deps, tx, signedApp);
  if (!build) throw new HttpError(400, "bad_transaction", "Purchases from that App Store environment are not accepted.");
  return { tx, reviewBuild: build };
}

/** Record or refresh one App Store subscription. Returns its current owner. */
async function upsertSubscription(db: D1Database, { tx, reviewBuild }: CheckedTransaction, now: number) {
  const isTrial = tx.offerType === 1 && tx.offerDiscountType === "FREE_TRIAL" ? 1 : 0;
  // Each renewal is a new transaction under the same original id. The one with
  // the furthest expiry speaks for the subscription: a refund of it ends the
  // plan, but one of an earlier month, which can arrive after the next has been
  // paid for, doesn't.
  await db
    .prepare(
      `INSERT INTO subscriptions
         (source, original_id, product_id, expires_at, is_trial, revoked, environment, updated_at, review_build)
       VALUES ('appstore', ?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
       ON CONFLICT (source, original_id) DO UPDATE SET
         product_id = CASE WHEN excluded.expires_at >= subscriptions.expires_at THEN excluded.product_id ELSE subscriptions.product_id END,
         is_trial = CASE WHEN excluded.expires_at >= subscriptions.expires_at THEN excluded.is_trial ELSE subscriptions.is_trial END,
         expires_at = MAX(subscriptions.expires_at, excluded.expires_at),
         revoked = CASE WHEN excluded.expires_at > subscriptions.expires_at THEN excluded.revoked
                        WHEN excluded.expires_at = subscriptions.expires_at THEN MAX(excluded.revoked, subscriptions.revoked)
                        ELSE subscriptions.revoked END,
         environment = excluded.environment,
         review_build = COALESCE(excluded.review_build, subscriptions.review_build),
         updated_at = excluded.updated_at`,
    )
    .bind(
      tx.originalTransactionId,
      tx.productId,
      tx.expiresDate ?? 0,
      isTrial,
      tx.revocationDate ? 1 : 0,
      tx.environment ?? null,
      now,
      reviewBuild,
    )
    .run();
  return ownerOf(db, tx.originalTransactionId);
}

/**
 * Give a subscription to a full account, unless another full account has it.
 * A purchase can be sent by whoever holds it, so sending one is not enough to
 * take a plan from the account it was joined to. Decided in the statement
 * itself, so two accounts that claim one at once can't both be told yes.
 */
async function claim(db: D1Database, originalId: string, userId: string): Promise<boolean> {
  await db
    .prepare(
      `UPDATE subscriptions SET user_id = ?1
       WHERE source = 'appstore' AND original_id = ?2
         AND NOT EXISTS (SELECT 1 FROM identities i
                         WHERE i.user_id = subscriptions.user_id AND i.user_id <> ?1 AND i.provider IN ('apple', 'google'))`,
    )
    .bind(userId, originalId)
    .run();
  return (await ownerOf(db, originalId)) === userId;
}

async function ownerOf(db: D1Database, originalId: string): Promise<string | null> {
  const row = await db
    .prepare("SELECT user_id FROM subscriptions WHERE source = 'appstore' AND original_id = ?")
    .bind(originalId)
    .first<{ user_id: string | null }>();
  return row?.user_id ?? null;
}

/**
 * The app sends each subscription transaction it sees (a purchase, a
 * renewal, a restore). Signed in, the subscription joins the account.
 * Not signed in, the person gets an anonymous account tied to this purchase,
 * so Council AI works without signing in. A purchase that already belongs to
 * a full account asks for that sign-in instead, from a device that isn't
 * signed in and from one that is only anonymous alike; one signed in to
 * another full account is refused. The plan stays with the first until that
 * account is deleted.
 */
export async function postTransaction(
  env: Env,
  deps: Deps,
  signedTransaction: string,
  session: Session | null,
  signedApp?: string,
): Promise<{ token?: string; userId: string } | { signInRequired: true }> {
  const checked = await checkedTransaction(env, deps, signedTransaction, { signedApp });
  const { tx } = checked;
  if (!featuresFor(tx.productId)) throw new HttpError(400, "unknown_product", "That product is not a Council plan.");
  const db = env.DB;
  const now = deps.now();

  // Recorded first, so a renewal counts whoever sends it.
  const owner = await upsertSubscription(db, checked, now);
  const anonymous = session ? await isAnonymous(db, session.userId) : true;
  if (anonymous && owner && owner !== session?.userId && !(await isAnonymous(db, owner))) return { signInRequired: true };

  if (session) {
    if (!(await claim(db, tx.originalTransactionId, session.userId))) {
      if (anonymous) return { signInRequired: true };
      throw new HttpError(409, "plan_in_use", "This subscription belongs to another Council account. Sign in to that account to use it.");
    }
    // An account made for this purchase alone has nothing left to open.
    await db
      .prepare("DELETE FROM identities WHERE provider = 'appstore' AND subject = ? AND user_id <> ?")
      .bind(tx.originalTransactionId, session.userId)
      .run();
    return { userId: session.userId };
  }

  const userId =
    owner ??
    (await accountOf(db, "appstore", tx.originalTransactionId)) ??
    (await createUser(db, "appstore", tx.originalTransactionId, now)).userId;
  if (!owner) {
    // Unless someone has signed in with it since.
    await db
      .prepare("UPDATE subscriptions SET user_id = ? WHERE source = 'appstore' AND original_id = ? AND user_id IS NULL")
      .bind(userId, tx.originalTransactionId)
      .run();
    if ((await ownerOf(db, tx.originalTransactionId)) !== userId) return { signInRequired: true };
  }
  const token = await issueAnonymousSession(db, userId, now);
  return token ? { token, userId } : { signInRequired: true };
}

/** App Store Server Notifications V2: renewals, expiries, refunds, revocations. */
export async function handleNotification(env: Env, deps: Deps, signedPayload: string): Promise<void> {
  let notice: NotificationPayload;
  try {
    notice = await verifyAppStoreJws<NotificationPayload>(signedPayload, deps.appStoreRootFingerprint, new Date(deps.now()));
  } catch {
    throw new HttpError(400, "bad_notification", "Notification could not be checked.");
  }
  const signed = notice.data?.signedTransactionInfo;
  if (!signed || notice.data?.bundleId !== env.APPLE_BUNDLE_ID) return;
  // From Sandbox only a refund counts here. A notice doesn't come from the
  // reviewer's own copy of the app, so it never gives a plan: the app sends
  // each purchase and renewal itself.
  const checked = await checkedTransaction(env, deps, signed, { inNotice: true });
  if (!featuresFor(checked.tx.productId)) return;
  await upsertSubscription(env.DB, checked, deps.now());
}

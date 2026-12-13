// Plans, prices and limits. Prices are set in App Store Connect and the web
// checkout; they are repeated here only so the caps below can be checked
// against them (see test/config.test.ts).

export interface Features {
  ai: boolean;
  sync: boolean;
  supporter: boolean;
}

export interface Plan {
  name: string;
  features: Features;
  /** US prices in dollars. */
  monthlyUsd: number;
  yearlyUsd: number;
}

export const PLANS = {
  ai: { name: "Council AI", features: { ai: true, sync: false, supporter: false }, monthlyUsd: 4.99, yearlyUsd: 39.99 },
  sync: { name: "Council Sync", features: { ai: false, sync: true, supporter: false }, monthlyUsd: 1.99, yearlyUsd: 14.99 },
  both: { name: "Council AI and Sync", features: { ai: true, sync: true, supporter: false }, monthlyUsd: 5.99, yearlyUsd: 49.99 },
  supporter: { name: "Supporter", features: { ai: false, sync: false, supporter: true }, monthlyUsd: 2.99, yearlyUsd: 24.99 },
} satisfies Record<string, Plan>;

export type PlanKey = keyof typeof PLANS;

/**
 * Product ids, the same in App Store Connect and the web checkout. Tips are
 * one-time purchases the server never needs to see.
 */
export const PRODUCTS: Record<string, PlanKey> = {
  "site.spencersmith.council.ai.monthly": "ai",
  "site.spencersmith.council.ai.yearly": "ai",
  "site.spencersmith.council.sync.monthly": "sync",
  "site.spencersmith.council.sync.yearly": "sync",
  "site.spencersmith.council.both.monthly": "both",
  "site.spencersmith.council.both.yearly": "both",
  "site.spencersmith.council.supporter.monthly": "supporter",
  "site.spencersmith.council.supporter.yearly": "supporter",
};

/** Share of the price Apple keeps under the Small Business Program. */
export const STORE_SHARE = 0.15;

/**
 * The most one subscriber's Council AI may cost in a calendar month, in
 * millionths of a dollar: $1.25, about 600 questions on Claude Haiku 5.5.
 * It must stay below what the cheapest AI plan earns after Apple's share.
 */
export const AI_MONTHLY_CAP_MICRO_USD = 1_250_000;

/** Questions allowed during a free trial, whatever their cost. */
export const TRIAL_QUESTION_CAP = 50;

/** The model behind Council AI and its price per token, in micro-dollars. */
export const AI_MODEL = {
  id: "claude-haiku-5-5",
  // $0.10 and $0.50 per million tokens for prompts up to 100K tokens.
  inputMicroUsdPerToken: 0.1,
  outputMicroUsdPerToken: 0.5,
  maxOutputTokens: 4096,
};

/** Largest question the server forwards, in characters of message text. */
export const AI_MAX_INPUT_CHARS = 120_000;

/** What Sync stores. The apps own each kind's JSON shape. */
export const SYNC_KINDS = new Set([
  "highlight",
  "note",
  "bookmark",
  "reading_plan",
  "conversation",
  "conversation_message",
]);
export const SYNC_MAX_CHANGES = 500;
export const SYNC_MAX_PULL = 500;
export const SYNC_MAX_ITEM_BYTES = 64 * 1024;

export function featuresFor(productId: string): Features | undefined {
  const key = PRODUCTS[productId];
  return key ? PLANS[key].features : undefined;
}

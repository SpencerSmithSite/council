import { describe, expect, it } from "vitest";
import { AI_MODEL, AI_MONTHLY_CAP_MICRO_USD, PLANS, PRODUCTS, STORE_SHARE, TRIAL_QUESTION_CAP, featuresFor } from "../src/config";
import { costMicroUsd, highestCost } from "../src/ai";
import { reviewBuild } from "../src/env";
import { testEnvWith } from "./helpers";

describe("the last day of a review", () => {
  const on = (until: string, now: string) =>
    reviewBuild(testEnvWith({ APPSTORE_REVIEW_BUILD: "16", APPSTORE_REVIEW_UNTIL: until }), Date.parse(now));

  it("is open to the end of a day there is", () => {
    expect(on("2028-02-29", "2028-02-29T23:59:59Z")).toBe("16");
    expect(on("2028-02-29", "2028-03-01T00:00:00Z")).toBeNull();
  });

  it("is never open for a day there isn't", () => {
    for (const day of ["2026-02-30", "2026-02-29", "2026-02-31", "2026-04-31", "2026-00-10", "2026-13-01", "2026-02-00"]) {
      expect(on(day, "2026-01-01T12:00:00Z"), day).toBeNull();
      expect(on(day, "2026-03-01T12:00:00Z"), day).toBeNull();
    }
  });
});

describe("plan settings", () => {
  it("keeps every AI plan's cap below what it earns after Apple's share, monthly and yearly", () => {
    for (const plan of Object.values(PLANS)) {
      if (!plan.features.ai) continue;
      const netMonthly = Math.min(plan.monthlyUsd, plan.yearlyUsd / 12) * (1 - STORE_SHARE);
      expect(AI_MONTHLY_CAP_MICRO_USD / 1e6).toBeLessThan(netMonthly / 2);
    }
  });

  it("keeps a trial near ten cents typically and under seventy cents whatever is sent", () => {
    expect(TRIAL_QUESTION_CAP * costMicroUsd(15_000, 800)).toBeLessThan(100_000);
    // The longest question the server forwards in English, about 30,000 tokens, and the longest answer.
    expect(TRIAL_QUESTION_CAP * costMicroUsd(30_000, 4_096)).toBeLessThan(300_000);
    const longest = { messages: [{ role: "user" as const, content: "x".repeat(AI_MODEL.maxInputTokens) }], maxTokens: AI_MODEL.maxOutputTokens };
    expect(TRIAL_QUESTION_CAP * highestCost(longest)).toBeLessThan(700_000);
  });

  it("prices a typical question near $0.002", () => {
    expect(costMicroUsd(15_000, 800)).toBe(1_900);
  });

  it("maps every product id to a plan, monthly and yearly", () => {
    for (const key of Object.keys(PLANS)) {
      expect(PRODUCTS[`site.spencersmith.council.${key}.monthly`]).toBe(key);
      expect(PRODUCTS[`site.spencersmith.council.${key}.yearly`]).toBe(key);
    }
    expect(featuresFor("site.spencersmith.council.both.yearly")).toEqual({ ai: true, sync: true, supporter: false });
    expect(featuresFor("site.spencersmith.council.tip.small")).toBeUndefined();
  });
});

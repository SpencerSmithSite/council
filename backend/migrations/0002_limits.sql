-- This month's Council AI spend is also counted on the subscription that paid
-- for it, so the cap follows the plan when its account is deleted and the
-- purchase restored, or when the plan moves to another account. It holds a
-- month and an amount, and nothing about what was asked.
ALTER TABLE subscriptions ADD COLUMN ai_period TEXT;
ALTER TABLE subscriptions ADD COLUMN ai_micro_usd INTEGER NOT NULL DEFAULT 0;

-- The time a device with a fast clock gave its edit, where the server had to
-- take it as now. The same edit sent again carries the same time, which is how
-- a retry is told from a new edit.
ALTER TABLE sync_items ADD COLUMN clamped_from INTEGER NOT NULL DEFAULT 0;

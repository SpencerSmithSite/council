-- This month's Council AI spend is also counted on the subscription that paid
-- for it, so the cap follows the plan when its account is deleted and the
-- purchase restored, or when the plan moves to another account. It holds a
-- month and an amount, and nothing about what was asked.
ALTER TABLE subscriptions ADD COLUMN ai_period TEXT;
ALTER TABLE subscriptions ADD COLUMN ai_micro_usd INTEGER NOT NULL DEFAULT 0;

-- Edits from a device whose clock is fast, which the server had to take as now.
-- The same edit sent again is told from a new one by a hash of what was sent:
-- its time, whether it deletes, and its data. One is forgotten once the row is
-- as new as the time it gave.
CREATE TABLE sync_ahead (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  id TEXT NOT NULL,
  edit TEXT NOT NULL,
  sent_at INTEGER NOT NULL,
  UNIQUE (user_id, kind, id, edit)
);

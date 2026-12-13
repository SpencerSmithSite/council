-- Council accounts, subscriptions, Council AI usage and Sync.
-- Times are milliseconds since 1970 (UTC).

-- A person. An account made only from an App Store purchase (no Apple or
-- Google sign-in yet) is "anonymous": it can use what it paid for on that
-- Apple ID, and becomes a full account the first time the person signs in.
CREATE TABLE users (
  id TEXT PRIMARY KEY,
  created_at INTEGER NOT NULL,
  email TEXT,
  name TEXT
);

-- How a person proves who they are: 'apple' or 'google' (the token's
-- subject), or 'appstore' (an original transaction id, anonymous accounts).
CREATE TABLE identities (
  provider TEXT NOT NULL,
  subject TEXT NOT NULL,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (provider, subject)
);
CREATE INDEX idx_identities_user ON identities(user_id);

-- Signed-in devices. Only a SHA-256 of each token is stored.
CREATE TABLE sessions (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL
);
CREATE INDEX idx_sessions_user ON sessions(user_id);

-- One row per subscription, from the App Store ('appstore', keyed by the
-- original transaction id) or the website checkout ('web'). user_id is
-- cleared, not deleted, when an account is deleted: Apple keeps billing
-- until the person cancels, and signing in again picks the row back up.
CREATE TABLE subscriptions (
  source TEXT NOT NULL,
  original_id TEXT NOT NULL,
  user_id TEXT REFERENCES users(id) ON DELETE SET NULL,
  product_id TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  is_trial INTEGER NOT NULL DEFAULT 0,
  revoked INTEGER NOT NULL DEFAULT 0,
  environment TEXT,
  trial_questions INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (source, original_id)
);
CREATE INDEX idx_subscriptions_user ON subscriptions(user_id);

-- Council AI spend per person per calendar month (UTC), in millionths of a
-- dollar, checked against the plan's cap before each question.
CREATE TABLE ai_usage (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  period TEXT NOT NULL,
  micro_usd INTEGER NOT NULL DEFAULT 0,
  questions INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (user_id, period)
);

-- Synced rows: notes, highlights, bookmarks, reading plans, Ask history.
-- The app owns the shape of `data` (JSON); the server only keeps the newest
-- edit of each row (by updated_at) and a per-person change counter (seq) so
-- each device can ask for "everything since the last time".
CREATE TABLE sync_items (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  id TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  deleted INTEGER NOT NULL DEFAULT 0,
  data TEXT,
  seq INTEGER NOT NULL,
  PRIMARY KEY (user_id, kind, id)
);
CREATE INDEX idx_sync_items_seq ON sync_items(user_id, seq);

CREATE TABLE sync_counters (
  user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  seq INTEGER NOT NULL DEFAULT 0
);

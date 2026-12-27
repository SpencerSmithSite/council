-- The app build a practice (Sandbox) purchase was accepted from, while Apple
-- was reviewing that build. Empty for every other plan. Such a plan counts
-- only while the Worker still names the same build: see "Apple's reviewers" in
-- README.md.
ALTER TABLE subscriptions ADD COLUMN review_build TEXT;

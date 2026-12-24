# Council backend

The server behind Council's optional subscriptions: sign-in, the App Store
purchases that unlock plans, **Council AI** (questions passed to Claude with a
monthly cap per subscriber) and **Council Sync** (notes, highlights,
bookmarks, reading plans and Ask history).

It is one Cloudflare Worker with a D1 (SQLite) database. On Cloudflare's free
plan it costs nothing: at the free limits (100,000 requests and 100,000 written
rows a day) requests fail rather than bill. Workers Paid ($5 a month) lifts
them. Council AI is billed by Anthropic per question, about $0.002 each, from
prepaid credit.

Nothing in the apps uses it yet; the app side comes next.

## Plans

Prices live in App Store Connect and the web checkout; `src/config.ts` repeats
them so tests can check each AI plan's cap against what it earns.

| Plan | Product ids (`site.spencersmith.council.` + …) | Monthly | Yearly | Unlocks |
| --- | --- | --- | --- | --- |
| Council AI | `ai.monthly`, `ai.yearly` | $4.99 | $39.99 | Council AI |
| Council Sync | `sync.monthly`, `sync.yearly` | $1.99 | $14.99 | Sync |
| Council AI and Sync | `both.monthly`, `both.yearly` | $5.99 | $49.99 | both |
| Supporter | `supporter.monthly`, `supporter.yearly` | $2.99 | $24.99 | nothing extra |

- Council AI stops for the month once a subscriber's questions have cost
  $1.25 (about 600 questions), and says when it resets. A free trial allows 50
  questions. Both are counted before each question is asked, and corrected to
  what it really cost after, where the answer says what that was; one that broke
  off is counted at the most it can have cost. The month is counted for the account and for the
  subscription, so deleting the account and restoring the purchase doesn't start
  it again.
- Tips are one-time purchases (`tip.small`, `tip.medium`, `tip.large` at
  $2.99, $4.99, $9.99). The app doesn't send them here, and the server refuses
  one that is sent.

## Setting it up

You need Node 22 and npm 11 (npm 10 fails on this dependency tree; use
`npx -y npm@11 install`).

1. **Cloudflare.** Make a free account at dash.cloudflare.com, then from this
   folder run `npx wrangler login`.
2. **Database.** `npx wrangler d1 create council`, paste the `database_id` it
   prints into `wrangler.jsonc`, then `npm run db:migrate:remote`.
3. **Anthropic.** In the Anthropic Console make a workspace for Council, set
   its monthly spend limit (the hard stop), add about $10 of credit, create an
   API key there, then `npx wrangler secret put ANTHROPIC_API_KEY`.
4. **Deploy.** `npm run deploy`. It prints the Worker's address,
   `https://council-backend.<your-subdomain>.workers.dev`.
5. **App Store Connect.**
   - Make one subscription group, "Council", with the eight products above.
     Order the levels: AI and Sync, Council AI, Council Sync, Supporter.
   - Give Council AI and AI and Sync a one-week free trial (introductory
     offer). Apple allows one per person per group.
   - Add the three tips as consumable in-app purchases.
   - Set App Store Server Notifications (Version 2) for Production to
     `<worker address>/v1/appstore/notifications`. Leave Sandbox empty: its
     notices are refused (*Practice purchases*, below).
   - Enrol in the App Store Small Business Program if you haven't (15%).
6. **Sign-in.** Turn on the Sign in with Apple capability for the app's
   bundle id in the Apple developer portal. For Google,
   create OAuth client ids (iOS, Android, desktop) and list them in
   `GOOGLE_AUDIENCES` in `wrangler.jsonc`.

### Practice purchases

Only real purchases give a plan. TestFlight testers and Apple's test accounts
buy in Apple's Sandbox, which charges nobody, so `APPSTORE_ENVIRONMENTS` lists
`Production` alone and a Sandbox purchase is refused, sent by the app or in a
notice from Apple (Captain, 2026-12-22: testers shouldn't get the paid plan for
free). To try purchases against a Worker of your own, list `Sandbox` in that
Worker's settings, never in the live one.

**Settle before the app is submitted:** Apple's reviewers buy in Sandbox too
([TN2413](https://developer.apple.com/library/archive/technotes/tn2413/_index.html):
"The App Review team reviews apps in the sandbox"). As it stands a reviewer's
purchase would be refused, and an app whose purchases don't work can be turned
down. Nothing here makes an exception for them yet.

## API

All bodies are JSON objects. Signing in and sending a purchase are limited to 30
tries a minute each from one address (`SIGN_IN_LIMITER` in `wrangler.jsonc`),
and answer 429 `too_many_requests` past that. Signed-in calls send `Authorization: Bearer <token>`.
Errors look like `{"error": {"code": "...", "message": "..."}}`.

| Call | What it does |
| --- | --- |
| `GET /v1/plans` | The plans and prices. |
| `POST /v1/auth/apple` `{identity_token, name?}` | Sign in with Apple. Returns `token` and the account. Send the current token too, if the device has one, so an anonymous purchase joins the account. The other devices using that purchase then have to sign in too: their calls answer 401, and sending the purchase again answers 409 `sign_in_required`. |
| `POST /v1/auth/google` `{id_token}` | Sign in with Google, the same way. |
| `POST /v1/auth/sign-out` | Ends this device's session. |
| `GET /v1/me` | The account, its plan (`ai`, `sync`, `supporter`, `ai_trial`, `expires_at`) and this month's Council AI use. |
| `DELETE /v1/me` | Deletes the account, its synced rows and Ask history (App Review 5.1.1(v)). Subscriptions are unlinked, not cancelled: that happens in the App Store. The subscription's own record stays, with this month's Council AI spend on it and no word of what was asked. |
| `POST /v1/appstore/transactions` `{signed_transaction}` | Send each StoreKit 2 transaction (purchase, renewal, restore) as its `jwsRepresentation`. Without a token it makes an anonymous account and returns one, so Council AI works before sign-in; a purchase that belongs to a full account answers 409 `sign_in_required`, with no token or an anonymous one, and 409 `plan_in_use` to someone signed in to another full account: a plan stays with the account it joined until that account is deleted. A purchase keeps its ten most recent anonymous sessions. |
| `POST /v1/appstore/notifications` | Apple's server notices (renewals, expiries, refunds). |
| `POST /v1/ai/chat/completions` | OpenAI-style chat, streamed as Server-Sent Events, the shape the apps' Custom provider already speaks. 402 without a Council AI plan; 429 `monthly_limit_reached` (with `resets_at`) or `trial_limit_reached`; 502 `upstream_error` when there was no answer, which isn't counted as a question. Once a stream has begun its status is 200, so a failure then comes as an event with that code in place of `[DONE]`. |
| `POST /v1/sync` `{since, changes}` | Sends changed rows (`kind`, `id`, `updated_at` in ms, `deleted`, `data`) and returns every row changed since the cursor `since`, with a new `cursor` and `more`. Kinds: `highlight`, `note`, `bookmark`, `reading_plan`, `conversation`, `conversation_message`. The newest `updated_at` wins, and a row the server kept against the device's edit is always among those returned: take it. Send an edit again exactly as it was the first time, `updated_at` and `data` alike: that is how a retry is told from a new edit when a device's clock is fast. Needs a signed-in (not anonymous) account with Sync. |

App Store data is checked the way Apple's own server library does it: the
`x5c` chain must end at Apple Root CA - G3 (by fingerprint), each certificate
must carry Apple's marker and be signed by the next, and the JWS must be signed
by the leaf.

## Developing

```sh
npx -y npm@11 install
npm test            # runs in the Workers runtime, with a local D1
npm run typecheck
npm run dev         # local server with a local database (run db:migrate:local first)
```

## Still to do

- Website checkout (Paddle or Lemon Squeezy) and its webhook, for Windows,
  Linux and Android.
- Sign-in through the browser for Windows and Linux.
- App Attest and Play Integrity checks on Council AI calls.
- The app side: StoreKit 2 paywall, sign-in, Council AI as a backend choice,
  the sync engine, Account settings with Delete account.

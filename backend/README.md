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
     `<worker address>/v1/appstore/notifications`, and for Sandbox to the same
     address. From Sandbox only refunds are taken, which end a reviewer's plan
     (*Apple's reviewers*, below); its other notices are refused.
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

### Apple's reviewers

Apple's reviewers buy in Sandbox too
([TN2413](https://developer.apple.com/library/archive/technotes/tn2413/_index.html):
"The App Review team reviews apps in the sandbox"), and the purchases an app
offers have to work for them
([guideline 2.1(b)](https://developer.apple.com/app-store/review/guidelines/#app-completeness)).
Nothing in a purchase tells a reviewer from a tester. The build does. Apple
signs an *app transaction* for each copy of the app, naming the build it is, and
a build sent for review need never be given to testers. So a Sandbox purchase
counts when all of these hold, and is refused otherwise:

- a review is on: `APPSTORE_REVIEW_BUILD` names a build, and
  `APPSTORE_REVIEW_UNTIL` a last day (UTC) that hasn't passed;
- the app sent its app transaction with the purchase
  (`signed_app_transaction`), signed by Apple, for Council, from Sandbox;
- that says it is exactly the build under review;
- it and the purchase carry the same `appTransactionId`, which Apple gives to
  each Apple Account, so one can't be borrowed for another's purchase.

A plan given this way counts only while the review is on for that build. Turning
it off, naming another build or passing the last day ends it at once, and Council
AI's usual caps hold meanwhile. Both settings are empty in `wrangler.jsonc`, and
should stay so: they are given on the command line, so any ordinary
`npm run deploy` turns the review off.

A refund ends the plan too, whether the app or Apple's Sandbox notice brings it.
A Sandbox notice can only take a plan away.

**The rule it rests on: never give the build under review to testers.** This
checks the build, not who the person is. Apple documents no way to tell a
reviewer from a tester (looked for on 2026-12-29): both buy in Sandbox, and the fields that could tell their copies
apart ([`appVersionID`](https://developer.apple.com/documentation/storekit/apptransaction/appversionid),
[`appID`](https://developer.apple.com/documentation/storekit/apptransaction/appid))
are empty there for both. So whoever runs that build from TestFlight, or from a
copy signed by your developer team, while the review is on gets a plan for
nothing. Taking a build back out of a TestFlight group isn't enough: those who
have it
[keep it](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/).
If a tester ever had the build, upload a new one.

**Before you submit**, once the app sells plans (it doesn't yet):

1. In App Store Connect, check that the Paid Apps Agreement is in effect and that
   the plans are Ready for Review.
   [Purchases don't work in review](https://developer.apple.com/help/app-review/before-submitting-for-review/configure-in-app-purchases/)
   without the agreement.
2. Close every way a build reaches testers by itself. Under TestFlight, no group
   may have automatic distribution turned on. If Xcode Cloud or any other job
   builds the app, none may hand builds to TestFlight groups after it finishes.
   Make an internal group with only yourself in it.
3. Upload a new build for the review, with a version and a build number that no
   tester has had (not as "TestFlight Internal Only", which can't be submitted).
   Both have to be new because Apple's documentation doesn't settle which of the
   two an app transaction names. Add it to your own group and to no other. Until
   the review is off, give testers nothing with that version or that build number.
4. Bring the live database up to date: `npm run db:migrate:remote`.
5. On the build's page in TestFlight, check that it lists no group but your own,
   no individual testers, and no installs but yours. If anyone else has had it,
   go back to step 3 with a new one. Then turn the review on, with the build
   number and a last day about two weeks off:

   ```sh
   npm run deploy -- --var APPSTORE_REVIEW_BUILD:<build> --var APPSTORE_REVIEW_UNTIL:<YYYY-MM-DD>
   ```

6. Try it as a reviewer would, on an iPhone and an iPad: run `npx wrangler tail`,
   install that build from TestFlight, buy a plan, use it, let it renew and
   restore it. Do it once with your own Apple Account and once with a
   [Sandbox Apple Account](https://developer.apple.com/documentation/storekit/testing-in-app-purchases-with-sandbox),
   since a reviewer's device may use either. If a purchase is refused, the log
   says why ("Practice purchase refused while build …"):
   - *it came from build "…"*, and that is the new version instead of the build
     number: put exactly that in `APPSTORE_REVIEW_BUILD`.
   - *the app transaction belongs to another Apple Account*, or *is not from
     Sandbox*: don't submit. A reviewer could be refused the same way, so the
     check has to change first.
7. Buy in a build that testers do have, too. It must be refused.
8. Submit that same build, choosing to release it by hand. In the review notes,
   say what each plan unlocks, how to reach the plans page, that Council Sync
   needs Sign in with Apple, and that practice purchases work in this build only.

**While it is in review**, deploy only with the two `--var` settings: a plain
deploy turns the review off and the reviewer's plan stops. If the review runs
past the last day, run step 5 again with a later one. If the build is turned down
and you send another, do steps 3 to 8 again with a new version and build number.

**When it is approved**, before you release it or give the build to anyone, turn
the review off:

```sh
npm run deploy
```

Then buy once more in your TestFlight copy: it must be refused. An update is
reviewed the same way, so do this for each build that you submit.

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
| `POST /v1/appstore/transactions` `{signed_transaction, signed_app_transaction?}` | Send each StoreKit 2 transaction (purchase, renewal, restore) as its `jwsRepresentation`. For a Sandbox one, send `AppTransaction.shared`'s too, every time (*Apple's reviewers*, above). Without a token it makes an anonymous account and returns one, so Council AI works before sign-in; a purchase that belongs to a full account answers 409 `sign_in_required`, with no token or an anonymous one, and 409 `plan_in_use` to someone signed in to another full account: a plan stays with the account it joined until that account is deleted. A purchase keeps its ten most recent anonymous sessions. |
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
- The app side: StoreKit 2 paywall (sending the app transaction with each
  Sandbox purchase, or Apple's reviewers can't buy), sign-in, Council AI as a backend choice,
  the sync engine, Account settings with Delete account.

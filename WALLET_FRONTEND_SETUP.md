# Wallet dashboard setup and release status

## What this branch adds
- A standalone `wallet.html` dashboard.
- Supabase email magic-link sign-in using the public anon/publishable key.
- Authenticated reads of the signed-in user's wallet buckets and public Omni ID.
- Calls to the existing server-side daily reward and welcome-spin RPCs.
- Welcome spin prize is displayed only from the database RPC response; the browser does not generate a prize.
- P2P, paid checkout, coin purchases, paid tool execution and report-credit redemption are intentionally not exposed in this UI.

## Configure Supabase (not yet connected)
1. Create a Supabase project and configure Auth email sign-in.
2. Add the deployed wallet URL to Supabase Auth's allowed redirect URLs.
3. Put the project URL and public anon/publishable key in `wallet-config.js`.
4. Never put the service_role key, Payoneer details, payment secrets, private keys or webhook secrets in browser files.
5. Apply migrations only after reviewing and testing the complete migration sequence against a disposable Supabase project. In particular, `202612190009_exact_coin_bucket_accounting.sql` is a substantial replacement of fixed-price and metered-session RPCs and has not yet been independently SQL-tested. Do not run it on production or mark wallets ready based only on this dashboard.
6. Enable the reward policy only after the database migrations and reward tests pass.

## Known blockers before launch
- No Supabase project URL/key is configured in this repository.
- No database migration has been confirmed as applied to a live project.
- The exact-bucket accounting migration needs SQL parsing, schema compatibility checks and automated tests.
- Existing non-empty wallets need controlled reconciliation from trustworthy historical records.
- The P2P step-up Edge Function (WebAuthn/passkey verification + TOTP fallback) is not implemented or deployed. P2P must stay disabled.
- Payment provider/webhook verification, top-up crediting, report credits and admin controls are not implemented.
- Tool execution must be moved behind trusted server-side adapters before coin charges are enabled.
- The current production domain is not final; passkey RP ID configuration must wait for the final domain.

## Local smoke checks
- With blank config, the page should clearly report that Supabase setup is required and disable sign-in.
- With a test Supabase project and reviewed migrations, test magic-link sign-in, sign-out, own-wallet reads, duplicate daily claim, one-time welcome spin, and cross-user RLS isolation.
- Test with two accounts. Never use production customer balances for first-run testing.

## Release policy
This is a frontend integration scaffold, not a production-ready wallet. Keep all coin purchases, paid actions, transfers and report unlocks disabled until their corresponding trusted backend paths and tests are deployed.
# Universal Coin Wallet — implementation notes

## Agreed product policy
- One shared coin wallet across Omni-Asset tools.
- Daily login reward **and** a 7-consecutive-day streak bonus.
- Reserve the tool's server-configured coin cost before execution.
- Finalize the debit only when the server confirms success; otherwise refund.
- Purchased and promotional coins are tracked separately.
- No cash-out or peer-to-peer transfers in the first release.

## Important current limitation
The existing site is static HTML/CSS/JavaScript and has no authentication, database, or trusted payment-verification backend. A browser-only wallet would be insecure: users can alter local balances and reward claims. Therefore this branch adds the database/RPC foundation, not a fake localStorage wallet. Do not advertise coins as live until Supabase Auth, database migration, server-side tool execution callbacks, and payment verification are configured.

## Supabase setup
1. Create a Supabase project.
2. Open SQL Editor and run `supabase/migrations/202612190001_universal_coin_wallet.sql`.
3. Configure `coin_reward_policy` with the final daily and streak amounts. The policy is intentionally disabled and amounts are NULL until explicitly set.
4. Add tool prices to `coin_tool_catalog`; keep tools disabled until their server-side success/failure callback is wired.
5. Enable Supabase Auth and configure allowed redirect URLs for the production domain.
6. Add Supabase URL and anon key as Vercel environment variables only after the frontend auth client is implemented. Never expose service-role keys in browser code.
7. Implement and test purchase crediting only from a verified payment webhook or an owner-only server action. Never credit coins from a client screenshot or UTR text alone.

## RPC contract
- `coin_claim_daily_reward()`: grants configured daily promotional coins once per UTC date, increments the streak only for consecutive UTC dates, and grants the configured bonus on day 7. Repeated claims are idempotent.
- `coin_reserve_tool_usage(request_id, tool_key)`: reads the price from the server catalog, atomically reserves the coins, and is idempotent per user/request ID.
- `coin_complete_tool_usage(request_id, success)`: commits a reserved debit on success or returns the reservation on failure. Repeated completion calls are idempotent.

## Release blockers / tests
- Configure real reward amounts and coin prices based on API/provider costs and desired margin.
- Confirm business rules for streak reset, UTC day boundary, promotional coin expiry, and purchase refunds.
- Add automated tests for concurrent reservations, duplicate request IDs, duplicate daily claims, 7-day streak, failure refund, and insufficient balance.
- A successful browser calculation alone must not consume coins; only a trusted server-side completion callback may settle a usage.
- The current migration uses a single promotional/purchased summary balance. Before paid top-ups go live, implement bucket-aware spending/refunds (including partial mixed-bucket reservations) and verified webhook idempotency.

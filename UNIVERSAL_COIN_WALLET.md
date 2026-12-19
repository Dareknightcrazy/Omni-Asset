# Universal Coin Wallet — implementation notes

## Agreed customer-friendly reward and low-balance policy
- One shared coin wallet across Omni-Asset tools.
- First-time welcome experience: one **Welcome Spin Wheel per account**, with possible prizes from 0 to 100 promotional coins. It is a one-time reward, not a daily wheel.
- Welcome wheel odds (out of 10,000): 0 coins 1%; 5 coins 20%; 10 coins 25%; 15 coins 18%; 20 coins 14%; 30 coins 10%; 50 coins 7%; 75 coins 4%; 100 coins 1%. Expected payout is 19.5 coins per new account.
- The server chooses the prize using secure randomness, records the claim exactly once, and credits the wallet atomically. Never accept a prize amount sent by the browser. A zero-coin result still consumes the one-time welcome spin; the user can earn normal daily rewards afterward.
- Daily login reward: **5 promotional coins** once per UTC calendar day.
- Streak reward: **20 extra promotional coins on the 7th consecutive claimed day** (5 daily + 20 streak = 25 coins on day 7).
- A missed UTC day resets the streak counter, but never removes coins already earned.
- Promotional reward coins do not expire in v1.
- Show the next reward reset in the user's local timezone, while the server remains authoritative and grants at most one reward per UTC date.
- Low-balance reminder threshold: **20 available coins or fewer**. Show a small, dismissible reminder no more than once per 24 hours: “Coins kam hain — recharge karein ya agla daily reward aane ka intezar karein.”
- The reminder is informational only. It must never interrupt an active tool session, cancel work, hide results, or block free tools and unused free-report credits.
- Do not create negative balances or silently provide paid work on credit. If a new paid action cannot be reserved, explain the shortfall gently and keep the user on the page; offer free alternatives and the next reward time. A paid action starts only after a valid reservation.
- Reserve the tool's server-configured coin cost before execution. Finalize the debit only when the server confirms success; otherwise refund.
- Purchased and promotional coins are tracked separately.
- No cash-out or peer-to-peer transfers in the first release.

## Reward timing
The first release uses UTC calendar days for an unambiguous, abuse-resistant server rule. In India, the daily reset is 5:30 AM IST. Display that conversion clearly to the signed-in user. A future account-timezone feature can make the experience more local without trusting a client-supplied clock.

## Important current limitation
The existing site is static HTML/CSS/JavaScript and has no authentication, database, or trusted payment-verification backend. A browser-only wallet would be insecure: users can alter local balances and reward claims. Therefore this branch adds the database/RPC foundation and policy, not a live wallet. Do not advertise coins as live until Supabase Auth, database migration, server-side tool execution callbacks, transaction history, and payment verification are configured.

## Supabase setup
1. Create a Supabase project.
2. Run the migrations in order from `supabase/migrations/`.
3. Migration `202612190004_reward_and_low_balance_policy.sql` enables the selected 5-coin daily / 20-coin day-7 reward policy.
4. Add tool prices to `coin_tool_catalog`; keep tools disabled until their server-side success/failure callback is wired.
5. Enable Supabase Auth and configure allowed redirect URLs for the production domain.
6. Add Supabase URL and anon key as Vercel environment variables only after the frontend auth client is implemented. Never expose service-role keys in browser code.
7. Implement and test purchase crediting only from a verified payment webhook or an owner-only server action. Never credit coins from a client screenshot or UTR text alone.

## RPC contract
- `coin_claim_daily_reward()`: grants configured daily promotional coins once per UTC date, increments the streak only for consecutive UTC dates, and grants the configured bonus on day 7. Repeated claims are idempotent.
- `coin_reserve_tool_usage(request_id, tool_key)`: reads the price from the server catalog, atomically reserves the coins, and is idempotent per user/request ID.
- `coin_complete_tool_usage(request_id, success)`: commits a reserved debit on success or returns the reservation on failure. Repeated completion calls are idempotent.

## Release blockers / tests
- Bucket-aware spending/refunds, transaction history and report-credit accounting still need completion.
- Configure real tool prices based on API/provider costs and desired margin.
- Add automated tests for concurrent reservations, duplicate request IDs, duplicate daily claims, 7-day streak, failure refund, low-balance UX cooldown, and insufficient balance.
- A successful browser calculation alone must not consume coins; only a trusted server-side completion callback may settle a usage.

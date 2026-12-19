# Omni-Asset Universal Coin Wallet and Metered Tool Sessions

## Two billing modes
1. Reports: fixed-price download using report credits first, then coins.
2. Interactive/compute tools: per-minute metered session, with user-selected maximum duration and coins reserved before starting.

## Metered session defaults
- Standard tool: 1 coin per completed minute.
- Compute-heavy tool: 2 coins per completed minute.
- One coin = ₹0.01 at the proposed India denomination (100 coins = ₹1).
- The user sees the rate and maximum lock amount before confirming.
- Reserve the entire selected maximum budget before starting; do not start if the wallet cannot cover it.
- Charge only full minutes completed according to the database clock. No partial-minute charge in v1.
- Stop immediately on user request, tool completion, or maximum session expiry.
- Release all unused reserved coins on stop/expiry.
- A background server job must tick/expire abandoned sessions; a browser timer is never authoritative.
- Rate changes apply only to new sessions. A running session retains its locked-in rate.
- User must see current session, elapsed billed minutes, amount charged and remaining reserved budget.

## Example
A standard tool at 1 coin/minute for a user-selected 10-minute maximum locks 10 coins. If the user stops after 4 completed minutes, charge 4 coins and release 6. A compute-heavy tool at 2 coins/minute for the same cap locks 20 coins; stopping after 4 full minutes charges 8 and releases 12.

## Database
Apply migration `supabase/migrations/202612190002_metered_tool_sessions.sql` after the universal wallet migration. Set `session_rate_coins_per_minute` on each enabled tool in `coin_tool_catalog`. The migration creates start/tick/stop RPCs; it does not configure a tool's rate or activate any product.

## Production safeguards
- Tool execution must run on trusted server infrastructure and be bound to the authenticated session owner.
- Enforce max session duration and idempotency keys.
- Database time determines billing; do not accept client-provided elapsed seconds or charge amounts.
- Use a server scheduler/worker to close abandoned sessions at expiry.
- Prevent concurrent sessions unless a tool explicitly supports them.
- Show a confirmation with the maximum possible lock amount before starting.
- Do not advertise metered billing as live until database migrations, scheduler, session UI, server tool adapters, and concurrency/expiry tests pass.

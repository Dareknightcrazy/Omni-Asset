# Omni-Asset P2P Transfer Security

## Selected method: Passkey primary + OTP fallback
This means one verified factor is required for each transfer:
1. Passkey (WebAuthn) is the primary method. The platform verifies the challenge, origin, RP ID, signature, credential ownership, and authenticator counter on the trusted server.
2. OTP is a fallback when the user cannot use a passkey. OTP must be verified by the configured authentication provider (for example, Supabase Auth MFA); a code typed into the browser is never trusted by itself.
3. This is not a requirement to enter both factors on every transfer. High-risk transfers may later require stronger step-up policy.

## One-time transfer authorization
- Trusted server verification mints a cryptographically random, single-use authorization token.
- Only SHA-256(token) is stored in the database.
- The grant expires after two minutes and is bound to the authenticated sender.
- The transfer RPC consumes the grant atomically. Expired, reused, wrong-user, or missing grants are rejected.
- Completed idempotent retries return the original transfer receipt without another debit.
- The old three-argument transfer RPC is dropped; the four-argument RPC requires the authorization token.
- Only service_role can mint grants. Never expose service_role credentials in browser code.

## Required trusted Edge Function work before activation
The database migration provides the authorization boundary, not a complete WebAuthn/OTP product implementation. A trusted Supabase Edge Function must:
- Create registration/authentication challenges and persist only challenge hashes.
- Verify WebAuthn assertions with a maintained WebAuthn server library, exact expected origin and RP ID, credential public key, user binding, challenge freshness, and signature counter.
- Support passkey registration only after recent authenticated account verification.
- For fallback, ask Supabase Auth MFA to verify the OTP factor and confirm the verified result server-side.
- Mint a random 256-bit token, call `coin_mint_transfer_security_grant` using service_role, and return the raw token once to the authenticated client over TLS.
- Apply per-account, per-IP, and per-device attempt limits; generic failure responses; security alerts; and audit logs.
- Never log OTPs, raw authorization tokens, passkey private material, or service-role secrets.

## Other transfer controls
- Public Omni ID is an account locator only, never a credential.
- Transfer sender identity is always `auth.uid()`.
- Minimum 5 coins, proposed maximum 5,000 per transfer, daily sender limit 10,000, zero fee initially.
- Promotional coins cannot be transferred; purchased and previously received coins can.
- Server-side row locks, atomic paired ledger entries, idempotency, self-transfer checks, and RLS apply.
- P2P remains disabled until bucket-aware usage accounting and all security tests pass.

## Not production-ready yet
No passkey/OTP verification Edge Function is deployed by this migration. Do not enable P2P until that function, Supabase Auth MFA configuration, WebAuthn RP/origin configuration, recovery flows, bucket-aware wallet accounting, monitoring, and tests are implemented and reviewed.


## Wallet bucket accounting safety gate
Migration `202612190008_p2p_accounting_safety_gate.sql` adds a private, fail-closed readiness flag. Even if an operator attempts to set `coin_p2p_policy.enabled=true`, the database rejects it until `coin_wallet_safety_state.bucket_accounting_ready` is explicitly approved with a review timestamp and reference.

This gate is necessary because the existing fixed-price and metered-session settlement RPCs currently update aggregate `available_coins` / `reserved_coins` but do not consistently debit and restore the purchased, promotional, and received buckets. Historical mixed-bucket spend records do not contain enough allocation detail to safely infer every wallet's current bucket balances. Do not mark accounting ready based on aggregate balances alone.

Before readiness can be approved, implement and test exact bucket allocation for new reservations, session charges, refunds, and releases; reconcile existing wallets from trustworthy payment/reward/usage records or require a controlled administrative reconciliation; then run concurrency, idempotency, no-overdraft, and ledger-to-wallet invariant tests. P2P remains disabled until all of that is complete.


## Final coin transferability policy

| Coin source | Spend in Omni-Asset tools | Transfer to another user |
| --- | --- | --- |
| Daily login reward | Yes | No |
| Welcome wheel reward | Yes | No |
| 7-day streak bonus | Yes | No |
| Recharge bonus coins | Yes | No |
| Recharge base/purchased coins | Yes | Yes |
| Coins received through P2P | Yes | Yes |

The wallet keeps promotional, purchased, and received balances separately. Tool usage reserves promotional coins first, then purchased coins, then received coins. A failed tool operation restores the exact original buckets. P2P may debit only purchased and received buckets. Thus login rewards and every other promotional reward/bonus can never be transferred, even after being spent in tools or mixed with other balances.

Migration `202612190009_exact_coin_bucket_accounting.sql` implements the per-bucket reserve, charge, refund, and session-release allocations. Existing non-empty wallets are marked as requiring reconciliation because the old mixed-bucket ledger cannot reliably reconstruct their historic split. P2P enablement also checks that every existing wallet is reconciled and that the global audit approval flag is set. Do not manually mark these flags ready without verified payment, reward, transfer, and usage records plus invariant tests.

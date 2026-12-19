# Omni-Asset: Current P2P Security and Future Asset Compatibility

## Scope boundary

The current product uses OMNI_CREDITS, an internal platform utility-credit system. It is not a blockchain token, does not represent an investment, and has no promised market value, exchange listing, conversion, or withdrawal.

A future separately issued crypto asset is only a possibility. No launch, listing, conversion ratio, allocation, price, or withdrawal is promised.

## Keep current credits separate

If a future token is ever approved, model it as a separate asset with separate:
- asset identifier and supply controls;
- ledger and transaction history;
- custody / wallet infrastructure;
- eligibility and allocation snapshots;
- issuance, conversion, and withdrawal rules.

Do not rename or silently convert existing OMNI_CREDITS into a token. Any future conversion must be opt-in, documented, auditable, and subject to legal and regulatory review in every relevant jurisdiction.

## Current P2P security decision

Selected: Passkey primary + OTP fallback. A user completes one supported verification route for a transfer; they are not asked to provide both every time.

Important implementation constraints:
- Supabase Passkey authentication is currently documented as experimental. Pin and test the required @supabase/supabase-js version, explicitly enable the feature, and configure the final relying-party ID and HTTPS origins before enrolling users. Changing the RP ID later invalidates existing passkeys.
- Supabase's documented MFA fallback supports TOTP app-authenticator and phone factors. Prefer TOTP as the initial low-cost fallback; SMS/phone delivery may incur provider costs.
- Supabase passkey sign-in and Supabase MFA/AAL2 are distinct flows. Do not assume a successful passkey sign-in automatically produces an AAL2 MFA session or that it is a transaction-specific WebAuthn assertion.
- The trusted backend must validate the actual verification result and bind a short-lived, single-use grant to the authenticated sender. The browser must never mint grants or claim that a factor was verified.
- Do not enable P2P until bucket-aware accounting, authorization, concurrency, idempotency, rate limits, recovery, and SQL tests pass.

## Delivery order

1. Confirm the final production domain and Supabase project.
2. Configure Supabase Auth passkeys with a stable RP ID and allowed HTTPS origins.
3. Implement passkey enrollment/sign-in and account recovery; test browser/device compatibility.
4. Implement TOTP enrollment, challenge, and verification as the fallback; enforce verified MFA state server-side.
5. Implement the trusted transfer-authorization Edge Function and one-time grant consumption.
6. Complete exact purchased/received/promotional bucket accounting across fixed-price and metered usage.
7. Add automated tests for unauthorized calls, expired/replayed grants, wrong-user grants, duplicate idempotency keys, concurrent transfers, limits, and overdrafts.
8. Keep transfers disabled until deployment and independent review are complete.

## Official implementation references

- Supabase Passkey guide: https://supabase.com/docs/guides/auth/passkeys
- Supabase MFA guide: https://supabase.com/docs/guides/auth/auth-mfa
- Supabase TOTP guide: https://supabase.com/docs/guides/auth/auth-mfa/totp
# Transaction receipt and bonus transparency

Every report download, fixed-price tool use, metered session, top-up and reward claim should have a user-visible transaction record.

## Metered session receipt
Show:
- Tool name and session ID / date.
- Rate (coins per minute) and billed full minutes.
- Maximum coins locked at start.
- Coins actually charged.
- Unused coins released back to wallet.
- Purchased coins used vs promotional/bonus coins used.
- Bonus coins earned in the transaction (if any).
- Actual discount only when a genuine discount was applied; never label promotional coin usage as a cash discount.
- Estimated INR denomination value, clearly labelled as coin value and not cash payout/refund.
- Final status and a link to the detailed ledger entry.

## Top-up receipt
Show amount paid, base coins, bonus coins awarded, free report credits awarded, payment reference and verified status.

## Reporting integrity
Receipt values must be generated from database records, not client-calculated amounts. Receipt creation must be idempotent. Never reveal other users' ledger data. For mixed purchased/promotional balances, the server should record the exact bucket allocation for each debit; the current metered session migration does not yet allocate bucket-level consumption, so the receipt must not guess it.

## Bonus and savings
- "Bonus coins earned" = promotional coins credited by the top-up/reward.
- "Promotional coins used" = promotional balance consumed for this charge.
- "Discount" = only a real reduction in the listed price; default zero.
- Never count the same bonus both as coins earned and as a discount.

# Omni-Asset LI.FI integration (initial quote-preview stage)

- Target Omni-Asset integrator fee: **0.25%** (fee=0.0025).
- LI.FI's own service fee is separate and may vary by plan and route.
- lifi.html requests an indicative LI.FI quote only. It does not connect a wallet, sign a transaction, execute a swap, or collect fees.
- The placeholder integrator string OMNI_ASSET_PENDING_PARTNER_ID must be replaced with the exact integration ID/string issued in the LI.FI Partner Portal.
- Register at https://portal.li.fi/, configure the fee-collection wallet, and obtain your integration ID/API key before production.
- Next stage: add wallet connection and transaction execution using LI.FI Widget/SDK, display quote costs before signature, and test supported networks.

Never put seed phrases or private keys in this repository. Do not claim fee revenue until successful transactions appear in the LI.FI Partner Portal.

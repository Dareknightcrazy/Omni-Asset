# Omni-Asset LI.FI Widget setup

## What this change adds
- A React/Vite LI.FI Widget app served at `/swap/`.
- LI.FI integrator ID: `omni-asset-098765432`.
- Omni-Asset integrator fee configured as `0.0025` (0.25%) through the Widget `feeConfig`.
- Ethereum-compatible wallet provider support (injected wallets, Coinbase, MetaMask and WalletConnect provider options).
- Existing static calculator pages are copied into the Vercel output so the current site remains available.

## Deployment
The root `vercel.json` runs `npm run build` and serves `dist`. The build installs the Widget dependencies and generates `dist/swap/`. If Vercel project settings override the build command or output directory, set:
- Build command: `npm run build`
- Output directory: `dist`
- Root directory: repository root

## Before real-money launch
1. Confirm the integrator ID in LI.FI Partner Portal exactly matches the ID above.
2. Confirm fee collection wallet settings for each supported chain in the portal.
3. Verify the 0.25% fee appears in LI.FI quotes/transaction details and in the portal reporting. A UI setting alone is not proof of collection.
4. Test with a low-value transaction only after reviewing the token, chain, receive amount, price impact, gas and provider fees.
5. Confirm wallet connection and signing on desktop and Android mobile wallets.

## Scope and limitations
- This first widget release enables EVM wallet connections. Non-EVM ecosystems (Solana, Bitcoin, Tron, Sui, Stellar) need their corresponding LI.FI provider packages and wallet setup before they are enabled.
- This repository change does not contain or request seed phrases or private keys.
- Do not treat a quote as an executed transaction or collected fee.
- Do not merge/deploy to production until Vercel build and wallet tests pass.

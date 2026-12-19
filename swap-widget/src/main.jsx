import React from 'react';
import ReactDOM from 'react-dom/client';
import { QueryClient, QueryClientProvider } from '@tanstack/react-query';
import { LiFiWidget } from '@lifi/widget';
import { EthereumProvider } from '@lifi/widget-provider-ethereum';
import '@lifi/widget/styles.css';
import './style.css';

const queryClient = new QueryClient();

const integrator = 'omni-asset-098765432';
const widgetConfig = {
  integrator,
  feeConfig: {
    name: 'Omni-Asset',
    fee: 0.0025,
    showFeePercentage: true,
    showFeeTooltip: true
  },
  providers: [
    EthereumProvider({
      baseAccount: true,
      coinbase: true,
      metaMask: true,
      walletConnect: true
    })
  ],
  variant: 'wide',
  appearance: 'dark',
  slippage: 0.005,
  theme: {
    container: {
      border: '1px solid #293957',
      borderRadius: '16px',
      background: '#111b2e'
    }
  }
};

function App() {
  return (
    <main className="page">
      <header className="top">
        <a href="/" className="brand">Omni<span>Asset</span></a>
        <p>Non-custodial swaps and cross-chain transfers</p>
      </header>
      <section className="notice">
        <strong>Review before signing.</strong>
        Compare the receive amount, network, price impact, gas and all fees in your wallet and in the quote. Omni-Asset's configured integrator fee target is 0.25%; route availability and fee treatment can vary by chain and provider.
      </section>
      <section className="widget-shell">
        <QueryClientProvider client={queryClient}>
          <LiFiWidget integrator={integrator} config={widgetConfig} />
        </QueryClientProvider>
      </section>
      <footer>
        Omni-Asset does not ask for seed phrases or private keys. Transactions are initiated and signed by you in your wallet. Crypto transfers can be irreversible and involve third-party protocol risks.
      </footer>
    </main>
  );
}

ReactDOM.createRoot(document.getElementById('root')).render(
  <React.StrictMode><App /></React.StrictMode>
);

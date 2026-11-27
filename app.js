document.addEventListener("DOMContentLoaded", () => {
  window.LIVE_USD_INR = 84.50;

  // 1. Live Institutional Price Feed (CoinGecko + ExchangeRate API)
  const fetchLiveRates = async () => {
    try {
      const [cryptoRes, fxRes] = await Promise.all([
        fetch("https://coingecko.com"),
        fetch("https://er-api.com")
      ]);
      const cryptoData = await cryptoRes.json();
      const fxData = await fxRes.json();

      const btc = cryptoData.bitcoin?.usd || 92000;
      const eth = cryptoData.ethereum?.usd || 3200;
      const sol = cryptoData.solana?.usd || 185;
      const inr = fxData.rates?.INR || 84.50;

      ["fromToken", "toToken"].forEach((id) => {
        const sel = document.getElementById(id);
        sel.querySelector('option[value="BTC"]').dataset.price = btc;
        sel.querySelector('option[value="ETH"]').dataset.price = eth;
        sel.querySelector('option[value="SOL"]').dataset.price = sol;
      });
      window.LIVE_USD_INR = inr;

      document.getElementById("liveTicker").innerText =
        `LIVE FEED • BTC: $${btc.toLocaleString()} | ETH: $${eth.toLocaleString()} | SOL: $${sol.toLocaleString()} | USD/INR: ₹${inr.toFixed(2)}`;
    } catch (e) {
      document.getElementById("liveTicker").innerText = "LIVE FEED • Standard Institutional Baseline Rates Active";
    }
  };
  fetchLiveRates();

  // 2. Tab Switcher
  document.querySelectorAll(".tab-btn").forEach((btn) => {
    btn.addEventListener("click", () => {
      document.querySelectorAll(".tool-panel").forEach((p) => p.classList.remove("active"));
      document.querySelectorAll(".tab-btn").forEach((b) => b.classList.remove("active"));
      document.getElementById(btn.dataset.target).classList.add("active");
      btn.classList.add("active");
    });
  });

  // 3. Smart Coin Mode Updater (BTC/TRC20 -> ChangeNOW | ETH/SOL -> LI.FI Web3)
  const updateSwapRoute = () => {
    const fromSym = document.getElementById("fromToken").value;
    const toSym = document.getElementById("toToken").value;
    const netSelect = document.getElementById("networkRoute");
    const netMode = netSelect.options[netSelect.selectedIndex].dataset.mode;

    const isInstantOnly = fromSym === "BTC" || toSym === "BTC" || netMode === "instant";
    const finalMode = isInstantOnly ? "instant" : "web3";

    const btn = document.getElementById("cryptoSwapBtn");
    const title = document.getElementById("swapRouteTitle");

    btn.href = `go.html?type=crypto&mode=${finalMode}`;
    title.innerText = finalMode === "instant"
      ? "Instant Address Swap (No Wallet Connect Needed)"
      : "Web3 DEX Aggregator (MetaMask / Phantom / Trust Wallet)";
  };

  document.getElementById("fromToken").addEventListener("change", updateSwapRoute);
  document.getElementById("toToken").addEventListener("change", updateSwapRoute);
  document.getElementById("networkRoute").addEventListener("change", updateSwapRoute);

  // 4. Crypto Swap Calculator (0.45% Micro-Fee)
  document.getElementById("btnCalcCrypto").addEventListener("click", () => {
    updateSwapRoute();
    const amount = parseFloat(document.getElementById("cryptoAmount").value) || 0;
    const fromSelect = document.getElementById("fromToken");
    const toSelect = document.getElementById("toToken");
    const fromPrice = parseFloat(fromSelect.options[fromSelect.selectedIndex].dataset.price);
    const toPrice = parseFloat(toSelect.options[toSelect.selectedIndex].dataset.price);
    const toSymbol = toSelect.value;
    const gasUsd = parseFloat(document.getElementById("networkRoute").value) || 0;

    const grossUsd = amount * fromPrice;
    const spreadFeeUsd = grossUsd * 0.0045;
    const totalFeeUsd = spreadFeeUsd + gasUsd;
    const netUsd = Math.max(0, grossUsd - totalFeeUsd);
    const netTokens = netUsd / toPrice;

    document.getElementById("resCryptoUsd").innerText = "$" + grossUsd.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    document.getElementById("resCryptoFee").innerText = "$" + totalFeeUsd.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    document.getElementById("resCryptoNet").innerText = netTokens.toFixed(5) + " " + toSymbol;
  });

  // 5. Global Forex Lot Calculator
  document.getElementById("btnCalcFx").addEventListener("click", () => {
    const balance = parseFloat(document.getElementById("fxBalance").value) || 0;
    const riskPct = parseFloat(document.getElementById("fxRisk").value) || 0;
    const slPips = parseFloat(document.getElementById("fxSl").value) || 1;
    const pipVal = parseFloat(document.getElementById("fxPair").value) || 10;

    const riskUsd = balance * (riskPct / 100);
    const standardLots = riskUsd / (slPips * pipVal);
    const miniLots = standardLots * 10;
    const microLots = standardLots * 100;

    document.getElementById("resFxRiskUsd").innerText = "$" + riskUsd.toFixed(2);
    document.getElementById("resFxLots").innerText = standardLots.toFixed(2) + " Lots";
    document.getElementById("resFxSubLots").innerText = miniLots.toFixed(2) + " Mini / " + microLots.toFixed(1) + " Micro";
  });

  // 6. India Mode Toggle & Calculator (Uses Live USD/INR)
  const indiaMode = document.getElementById("indiaMode");
  const calcIndia = () => {
    const mode = indiaMode.value;
    const val1 = parseFloat(document.getElementById("indiaVal1").value) || 0;

    if (mode === "vda") {
      const buyCost = parseFloat(document.getElementById("indiaBuyCost").value) || 0;
      const feePct = parseFloat(document.getElementById("indiaFeePct").value) || 0;
      const tds = val1 * 0.01;
      const fee = val1 * (feePct / 100);
      const netGain = Math.max(0, val1 - buyCost - fee);
      const vdaTax = netGain * 0.30 * 1.04;

      document.getElementById("indRow1Label").innerText = "1% TDS Deducted (Sec 194S)";
      document.getElementById("indRow1Val").innerText = "₹" + tds.toLocaleString("en-IN", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
      document.getElementById("indRow2Label").innerText = "Net Capital Gain (After Fee)";
      document.getElementById("indRow2Val").innerText = "₹" + netGain.toLocaleString("en-IN", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
      document.getElementById("indRow3Label").innerText = "30% VDA Tax + 4% Cess (Sec 115BBH)";
      document.getElementById("indRow3Val").innerText = "₹" + vdaTax.toLocaleString("en-IN", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
    } else {
      const usdRate = window.LIVE_USD_INR || 84.50;
      const contractValueInr = val1 * 1000 * usdRate;
      const tickValueInr = val1 * 2.50;
      const approxMarginInr = contractValueInr * 0.03;

      document.getElementById("indRow1Label").innerText = `Total Contract Exposure (@ ₹${usdRate.toFixed(2)})`;
      document.getElementById("indRow1Val").innerText = "₹" + contractValueInr.toLocaleString("en-IN", { maximumFractionDigits: 0 });
      document.getElementById("indRow2Label").innerText = "Value per 1 Tick (0.0025 move)";
      document.getElementById("indRow2Val").innerText = "₹" + tickValueInr.toLocaleString("en-IN", { minimumFractionDigits: 2 });
      document.getElementById("indRow3Label").innerText = "Est. SPAN + Exposure Margin (~3%)";
      document.getElementById("indRow3Val").innerText = "₹" + approxMarginInr.toLocaleString("en-IN", { maximumFractionDigits: 0 });
    }
  };

  indiaMode.addEventListener("change", () => {
    const vdaRow = document.getElementById("indiaVdaRow");
    const label1 = document.getElementById("indiaInput1Label");
    if (indiaMode.value === "vda") {
      vdaRow.style.display = "grid";
      label1.innerText = "Sell / Trade Value (INR ₹)";
    } else {
      vdaRow.style.display = "none";
      label1.innerText = "Number of NSE USD/INR Lots ($1,000/lot)";
      document.getElementById("indiaVal1").value = 10;
    }
    calcIndia();
  });

  document.getElementById("btnCalcIndia").addEventListener("click", calcIndia);
});

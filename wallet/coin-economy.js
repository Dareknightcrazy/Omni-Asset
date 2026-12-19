/**
 * Omni-Asset Universal Coin Economy
 * Money values are integer paise; wallet balances are integer coins.
 * 100 coins = INR 100 paise = INR 1. Never use floating point for ledger math.
 */
export const COINS_PER_INR = 100;
export const MIN_TOPUP_PAISE = 1000; // ₹10

export const RECHARGE_PLANS = Object.freeze([
  { id: "starter-10", amountPaise: 1000, bonusPercent: 0, bonusCoins: 0, freeReportCredits: 0 },
  { id: "value-49", amountPaise: 4900, bonusPercent: 5, bonusCoins: 245, freeReportCredits: 0 },
  { id: "plus-99", amountPaise: 9900, bonusPercent: 10, bonusCoins: 990, freeReportCredits: 0 },
  { id: "pro-149", amountPaise: 14900, bonusPercent: 20, bonusCoins: 2980, freeReportCredits: 20, featured: true },
  { id: "max-299", amountPaise: 29900, bonusPercent: 25, bonusCoins: 7475, freeReportCredits: 0 },
  { id: "ultra-499", amountPaise: 49900, bonusPercent: 30, bonusCoins: 14970, freeReportCredits: 0 }
].map(plan => Object.freeze({
  ...plan,
  baseCoins: plan.amountPaise,
  totalCoins: plan.amountPaise + plan.bonusCoins
})));

export const REPORT_PRICES = Object.freeze({
  standard: 150, // ₹1.50
  premium: 200  // ₹2.00
});

/**
 * Rewards are promotional coins and never expire in v1.
 * Claims are once per UTC calendar day. The UI must show the next reset time
 * in the user's local timezone; do not use the browser clock to grant rewards.
 */
/**
 * One-time welcome wheel. Weights are basis points out of 10,000.
 * Expected payout = 19.5 coins; selection must happen server-side only.
 */
export const WELCOME_SPIN_REWARDS = Object.freeze([
  { coins: 0, weight: 100 },
  { coins: 5, weight: 2000 },
  { coins: 10, weight: 2500 },
  { coins: 15, weight: 1800 },
  { coins: 20, weight: 1400 },
  { coins: 30, weight: 1000 },
  { coins: 50, weight: 700 },
  { coins: 75, weight: 400 },
  { coins: 100, weight: 100 }
]);

export const DAILY_REWARDS = Object.freeze({
  dailyLoginCoins: 5,
  streakDays: 7,
  streakBonusCoins: 20,
  timezonePolicy: "UTC",
  oneClaimPerUtcDay: true,
  missedDayResetsStreak: true,
  earnedCoinsExpire: false
});

/** UX-only thresholds. These values never authorize a debit or a free paid run. */
export const LOW_BALANCE_UX = Object.freeze({
  reminderThresholdCoins: 20,
  reminderCooldownHours: 24,
  dismissible: true,
  interruptActiveSession: false,
  keepFreeToolsAvailable: true,
  keepFreeReportCreditsAvailable: true
});

export const TOOL_PRICES = Object.freeze({
  cryptoSwapQuote: 5,
  forexCalculator: 3,
  premiumMarketReport: 100,
  indiaTaxReport: 20,
  advancedPortfolioAnalysis: 50
});

export function shouldShowLowBalanceReminder(availableCoins, lastDismissedAt, now = Date.now()) {
  if (!Number.isSafeInteger(availableCoins) || availableCoins < 0) {
    throw new RangeError("availableCoins must be a non-negative safe integer");
  }
  if (availableCoins > LOW_BALANCE_UX.reminderThresholdCoins) return false;
  if (!lastDismissedAt) return true;
  const dismissedAt = new Date(lastDismissedAt).getTime();
  if (!Number.isFinite(dismissedAt)) return true;
  return now - dismissedAt >= LOW_BALANCE_UX.reminderCooldownHours * 60 * 60 * 1000;
}

export function getPlan(planId) {
  return RECHARGE_PLANS.find(plan => plan.id === planId) ?? null;
}

export function formatCoins(coins) {
  if (!Number.isSafeInteger(coins) || coins < 0) throw new RangeError("coins must be a non-negative safe integer");
  return new Intl.NumberFormat("en-IN").format(coins);
}

export function assertTopupAmount(amountPaise) {
  if (!Number.isSafeInteger(amountPaise) || amountPaise < MIN_TOPUP_PAISE) {
    throw new RangeError("Minimum top-up is ₹10 (1000 paise)");
  }
  return true;
}

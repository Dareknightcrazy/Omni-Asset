/**
 * Transaction receipt presentation helpers.
 * All numeric monetary fields use integer paise / integer coins in storage.
 */
export function formatInrFromPaise(paise) {
  if (!Number.isSafeInteger(paise) || paise < 0) throw new RangeError("paise must be a non-negative integer");
  return new Intl.NumberFormat("en-IN", { style: "currency", currency: "INR" }).format(paise / 100);
}

export function buildSessionReceipt(session) {
  const required = ["lockedCoins", "chargedCoins", "releasedCoins", "rateCoinsPerMinute", "billedMinutes"];
  for (const key of required) {
    if (!Number.isSafeInteger(session?.[key]) || session[key] < 0) {
      throw new TypeError(`Invalid session receipt field: ${key}`);
    }
  }
  if (session.chargedCoins + session.releasedCoins > session.lockedCoins) {
    throw new RangeError("Charged and released coins cannot exceed locked coins");
  }
  return Object.freeze({
    title: session.toolName || session.toolKey || "Tool session",
    status: session.status,
    rate: `${session.rateCoinsPerMinute} coins/min`,
    billedMinutes: session.billedMinutes,
    lockedCoins: session.lockedCoins,
    chargedCoins: session.chargedCoins,
    releasedCoins: session.releasedCoins,
    chargedValue: formatInrFromPaise(session.chargedCoins),
    bonusCoinsEarned: session.bonusCoinsEarned ?? 0,
    promotionalCoinsUsed: session.promotionalCoinsUsed ?? 0,
    purchasedCoinsUsed: session.purchasedCoinsUsed ?? 0,
    discountValue: formatInrFromPaise(session.discountPaise ?? 0),
    amountPaid: formatInrFromPaise(session.amountPaidPaise ?? 0)
  });
}

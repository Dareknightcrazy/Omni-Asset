/**
 * Metered session price suggestions. Values are per completed minute.
 * Admin/database catalog is authoritative at runtime; this file is display/config guidance.
 */
export const SESSION_RATES = Object.freeze({
  standardTool: 1,
  computeHeavyTool: 2
});

export const SESSION_LIMITS = Object.freeze({
  minMinutes: 1,
  maxMinutes: 240,
  billingUnitMinutes: 1,
  billPartialMinute: false,
  clockSource: "database",
  reservePolicy: "user-selected-max-duration",
  unusedReservation: "release-on-stop-or-expiry"
});

export function estimateSession({ rateCoinsPerMinute, minutes }) {
  if (!Number.isSafeInteger(rateCoinsPerMinute) || rateCoinsPerMinute < 1) {
    throw new RangeError("rateCoinsPerMinute must be a positive integer");
  }
  if (!Number.isSafeInteger(minutes) || minutes < SESSION_LIMITS.minMinutes || minutes > SESSION_LIMITS.maxMinutes) {
    throw new RangeError("minutes must be between 1 and 240");
  }
  return rateCoinsPerMinute * minutes;
}

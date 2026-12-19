/**
 * Server-side ledger orchestration contract.
 *
 * A production adapter MUST implement transaction(work) with serializable/row-locked
 * semantics and the methods used below. Do not wire this to localStorage or client JS.
 * Reserve prevents concurrent double-spend; capture happens only on success;
 * release restores the reservation on failure. Every requestId is idempotent.
 */
export class CoinLedgerService {
  constructor(repository) {
    if (!repository || typeof repository.transaction !== "function") {
      throw new TypeError("A transactional database repository is required");
    }
    this.repository = repository;
  }

  async reserveUsage({ userId, requestId, amountCoins, purpose, freeReportCredits = 0 }) {
    this.#validate(userId, requestId, amountCoins);
    return this.repository.transaction(async tx => {
      const prior = await tx.getRequest(requestId);
      if (prior) return prior;
      const wallet = await tx.lockWallet(userId);
      const freeToReserve = Math.min(wallet.freeReportCredits, freeReportCredits);
      const coinsToReserve = amountCoins;
      if (wallet.availableCoins < coinsToReserve) {
        throw new Error("INSUFFICIENT_COINS");
      }
      await tx.reserve({ userId, requestId, coins: coinsToReserve, freeReportCredits: freeToReserve, purpose });
      return tx.createRequest({
        userId, requestId, amountCoins: coinsToReserve,
        freeReportCredits: freeToReserve, purpose, status: "reserved"
      });
    });
  }

  async settleSuccess({ userId, requestId, resultRef }) {
    return this.repository.transaction(async tx => {
      const request = await tx.lockRequest(requestId);
      if (!request || request.userId !== userId) throw new Error("REQUEST_NOT_FOUND");
      if (request.status === "captured") return request;
      if (request.status !== "reserved") throw new Error("REQUEST_NOT_SETTLEABLE");
      await tx.captureReservation({ userId, requestId, resultRef });
      return tx.updateRequest(requestId, { status: "captured", resultRef: resultRef ?? null });
    });
  }

  async settleFailure({ userId, requestId, reason }) {
    return this.repository.transaction(async tx => {
      const request = await tx.lockRequest(requestId);
      if (!request || request.userId !== userId) throw new Error("REQUEST_NOT_FOUND");
      if (request.status === "released") return request;
      if (request.status !== "reserved") throw new Error("REQUEST_NOT_REFUNDABLE");
      await tx.releaseReservation({ userId, requestId, reason: String(reason || "TOOL_FAILED") });
      return tx.updateRequest(requestId, { status: "released", failureReason: String(reason || "TOOL_FAILED") });
    });
  }

  async creditVerifiedTopup({ userId, paymentId, planId }) {
    const { getPlan, assertTopupAmount } = await import("./coin-economy.js");
    const plan = getPlan(planId);
    if (!plan) throw new Error("INVALID_PLAN");
    assertTopupAmount(plan.amountPaise);
    return this.repository.transaction(async tx => {
      const existing = await tx.getPayment(paymentId);
      if (existing) return existing;
      // The caller must verify payment signature/status with the payment provider first.
      await tx.creditCoins({
        userId, paymentId, purchasedCoins: plan.baseCoins,
        promotionalCoins: plan.bonusCoins,
        freeReportCredits: plan.freeReportCredits
      });
      return tx.recordPayment({ userId, paymentId, planId, status: "verified" });
    });
  }

  #validate(userId, requestId, amountCoins) {
    if (!userId || !requestId || !Number.isSafeInteger(amountCoins) || amountCoins < 0) {
      throw new TypeError("userId, unique requestId and non-negative integer amountCoins are required");
    }
  }
}

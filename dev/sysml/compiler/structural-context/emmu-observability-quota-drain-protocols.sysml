// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract #42 for ADR-0134:
//   EMMU Cloud-Native Observability, Per-Tenant Quota Backpressure &
//   Async-Signal-Safe OS Signal Auto-Drain
//   (`Runtime.emmu +observability-quota-drain`).

package KontinuumEmmuObservabilityQuotaDrainProtocols {
  private import ScalarValues::*;

  // =========================================================================
  // 1. Formal Requirements (REQ-OQD-01..06)
  // =========================================================================

  requirement def ReqSeparatedLivenessReadinessProbes {
    doc /* REQ-OQD-01: Liveness (/v1/emmu/healthz) ALWAYS returns HTTP 200 while
         * process is alive, including during SIGTERM / DRAINING / SEALED so
         * orchestrators never SIGKILL mid-checkpoint; Readiness (/v1/emmu/readyz)
         * returns HTTP 200 iff active, armed, locked, and bank conservation holds,
         * else HTTP 503. */
  }

  requirement def ReqAsyncSignalSafeStopLatch {
    doc /* REQ-OQD-02: POSIX sigaction handler for SIGTERM/SIGINT touches ONLY
         * volatile sig_atomic_t (100% async-signal-safe), latches monotonically,
         * never clears on duplicate signals, and triggers automatic graceful drain. */
  }

  requirement def ReqPerTenantQuotaBackpressure {
    doc /* REQ-OQD-03: Overflow-safe per-tenant active-session, byte-budget, and
         * token-budget admission returns HTTP 429 + Retry-After on breach without
         * starving sibling tenants or mutating rejected tenant usage. */
  }

  requirement def ReqZeroTenantAndDrainFailClosed {
    doc /* REQ-OQD-04: Zero tenant_domain fails closed HTTP 403 (F12); active drain,
         * latched OS signal, or released flock fails closed HTTP 503. */
  }

  requirement def ReqLivePrometheusExposition {
    doc /* REQ-OQD-05: GET /v1/emmu/metrics serves live Prometheus 0.0.4 exposition
         * unifying DualSiliconBank, DurableCheckpointStore, GracefulDrainCoordinator,
         * signal latch, probes, and per-tenant quota/429 counters. */
  }

  requirement def ReqZeroPolicyBitsSeparation {
    doc /* REQ-OQD-06: Extreme Separation of Gerbil-Scheme and C Frameworks:
         * Plane-1 pure C11 contract enforces policy_bits == 0, zero env-var reads,
         * zero OpenSSL, and explicit sealed Yuanxu DI without untyped wildcards. */
  }

  // =========================================================================
  // 2. Structural Plane Definitions
  // =========================================================================

  part def PlaneOneSignalAndQuotaActuator {
    attribute capsMask : Integer = 31;
    attribute policyBits : Integer = 0;
  }

  part def PlaneTwoObservabilityQuotaFeature {
    attribute featureName : String = "observability-quota-drain";
    attribute zeroAnyPoo : Boolean = true;
    attribute zeroSiblingExternalImports : Boolean = true;
  }

  part def PlaneThreeCloudNativeHttpAdapter {
    attribute healthzRoute : String = "/v1/emmu/healthz";
    attribute readyzRoute : String = "/v1/emmu/readyz";
    attribute metricsRoute : String = "/v1/emmu/metrics";
    attribute quotaAdmitRoute : String = "/v1/emmu/sessions/quota/admit";
    attribute signalTriggerRoute : String = "/v1/emmu/sessions/signal/trigger";
  }

  // =========================================================================
  // 3. Executable Contract Evaluators
  // =========================================================================

  calc def EvalLivenessHttp {
    in processAlive : Integer;
    return : Integer = if processAlive != 0 ? 200 else 503;
  }

  calc def EvalReadinessHttp {
    in processAlive : Integer;
    in signalState : Integer;
    in drainState : Integer;
    in writerLockHeld : Integer;
    in bankConservationOk : Integer;
    return : Integer =
      if processAlive != 0 and signalState == 0 and drainState == 0 and
         writerLockHeld != 0 and bankConservationOk != 0 ? 200 else 503;
  }

  calc def EvalAutoDrainTrigger {
    in processAlive : Integer;
    in signalState : Integer;
    in drainState : Integer;
    return : Integer =
      if processAlive != 0 and signalState != 0 and drainState == 0 ? 1 else 0;
  }

  calc def EvalQuotaHttp {
    in tenantDomain : Integer;
    in drainState : Integer;
    in signalState : Integer;
    in writerLockHeld : Integer;
    in curSessions : Integer;
    in reqSessions : Integer;
    in maxSessions : Integer;
    in curBytes : Integer;
    in reqBytes : Integer;
    in maxBytes : Integer;
    in curTokens : Integer;
    in reqTokens : Integer;
    in maxTokens : Integer;
    return : Integer =
      if tenantDomain == 0 ? 403
      else if maxSessions <= 0 or maxBytes <= 0 or maxTokens <= 0 or reqSessions <= 0 ? 400
      else if signalState != 0 or drainState != 0 or writerLockHeld == 0 ? 503
      else if curSessions + reqSessions > maxSessions ? 429
      else if curBytes + reqBytes > maxBytes ? 429
      else if curTokens + reqTokens > maxTokens ? 429
      else 200;
  }

  calc def EvalSaturatingRelease {
    in curVal : Integer;
    in relVal : Integer;
    return : Integer = if relVal > curVal ? 0 else curVal - relVal;
  }

  calc def EvalSignalLatch {
    in curState : Integer;
    in incomingSig : Integer;
    return : Integer =
      if curState != 0 ? curState
      else if incomingSig == 1 or incomingSig == 2 ? incomingSig
      else 0;
  }

  // =========================================================================
  // 4. Master Strict Audit (12 Executable Witnesses)
  // =========================================================================

  calc def Audit {
    // W1: Full 5-lever capability bitmask
    attribute w1CapsOk : Boolean = (1 + 2 + 4 + 8 + 16) == 31;
    // W2: Alive + armed + active + locked + bank-ok => healthz=200 & readyz=200
    attribute w2ReadyOk : Boolean =
      EvalLivenessHttp(1) == 200 and EvalReadinessHttp(1, 0, 0, 1, 1) == 200;
    // W3: SIGTERM latched while active => healthz=200, readyz=503, auto-drain=1
    attribute w3SignalAutoDrain : Boolean =
      EvalLivenessHttp(1) == 200 and
      EvalReadinessHttp(1, 1, 0, 1, 1) == 503 and
      EvalAutoDrainTrigger(1, 1, 0) == 1;
    // W4: DRAINING / SEALED keeps healthz=200 while readyz=503 & no retrigger
    attribute w4DrainingSurvivesLiveness : Boolean =
      EvalLivenessHttp(1) == 200 and
      EvalReadinessHttp(1, 0, 1, 1, 1) == 503 and
      EvalAutoDrainTrigger(1, 1, 1) == 0;
    // W5: Released flock or broken bank conservation drops readyz=503
    attribute w5LockAndBankGuard : Boolean =
      EvalReadinessHttp(1, 0, 0, 0, 1) == 503 and
      EvalReadinessHttp(1, 0, 0, 1, 0) == 503;
    // W6: Zero tenant_domain fails closed HTTP 403 (F12)
    attribute w6ZeroTenant403 : Boolean =
      EvalQuotaHttp(0, 0, 0, 1, 0, 1, 4, 0, 4096, 65536, 0, 64, 1024) == 403;
    // W7: Quota admission succeeds HTTP 200 within bounds
    attribute w7QuotaAdmit200 : Boolean =
      EvalQuotaHttp(1001, 0, 0, 1, 1, 1, 4, 4096, 4096, 65536, 64, 64, 1024) == 200;
    // W8: Session quota breach returns HTTP 429
    attribute w8SessionBreach429 : Boolean =
      EvalQuotaHttp(1001, 0, 0, 1, 4, 1, 4, 4096, 4096, 65536, 64, 64, 1024) == 429;
    // W9: Byte and token quota breaches return HTTP 429
    attribute w9ByteTokenBreach429 : Boolean =
      EvalQuotaHttp(1001, 0, 0, 1, 1, 1, 4, 65000, 4096, 65536, 64, 64, 1024) == 429 and
      EvalQuotaHttp(1001, 0, 0, 1, 1, 1, 4, 4096, 4096, 65536, 1000, 64, 1024) == 429;
    // W10: Draining or signal latched rejects quota with HTTP 503
    attribute w10DrainingQuota503 : Boolean =
      EvalQuotaHttp(1001, 1, 0, 1, 0, 1, 4, 0, 4096, 65536, 0, 64, 1024) == 503 and
      EvalQuotaHttp(1001, 0, 1, 1, 0, 1, 4, 0, 4096, 65536, 0, 64, 1024) == 503;
    // W11: Saturating release never underflows below 0
    attribute w11ReleaseNoUnderflow : Boolean =
      EvalSaturatingRelease(2, 5) == 0 and EvalSaturatingRelease(5, 2) == 3;
    // W12: Sticky OS signal latch never reverts to ARMED and ignores unknown signals
    attribute w12StickyLatch : Boolean =
      EvalSignalLatch(0, 1) == 1 and
      EvalSignalLatch(1, 2) == 1 and
      EvalSignalLatch(1, 0) == 1 and
      EvalSignalLatch(0, 9) == 0;

    return : Boolean =
      w1CapsOk and w2ReadyOk and w3SignalAutoDrain and w4DrainingSurvivesLiveness and
      w5LockAndBankGuard and w6ZeroTenant403 and w7QuotaAdmit200 and
      w8SessionBreach429 and w9ByteTokenBreach429 and w10DrainingQuota503 and
      w11ReleaseNoUnderflow and w12StickyLatch;
  }
}

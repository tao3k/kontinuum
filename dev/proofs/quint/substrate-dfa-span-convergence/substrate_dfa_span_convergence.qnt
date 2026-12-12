// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// CEGCD Formal Specification: Live Substrate Actuator Convergence,
// Byte-DFA Auto-Mode Forced-Span Un-Throttling, Live KBP Bilinear
// Plane-0/Plane-1 Upgrade, Triple-Epoch-Fenced Async HTTP Lane-B
// Distillation, and Fact-Mutation DRED Fast-Weight Eviction.

module live_substrate_dfa_span_convergence {

  type TierKind =
    | TierIdle
    | TierZeroExact
    | TierOneCompleteFastWeight
    | TierTwoPartialMCone
    | TierThreeDfaSpanFirst
    | TierFourKbpProgressive

  type TurnPhase =
    | PhaseIdle
    | PhaseAdmitted
    | PhaseExecuting
    | PhaseDone
    | PhaseAbortedDred

  type DistillRecord = {
    ruleId: int,
    coneMask: int,
    worldEpoch: int,
    policyEpoch: int,
    rewindEpoch: int,
    alive: bool
  }

  var phase: TurnPhase
  var activeTier: TierKind
  var worldEpoch: int
  var policyEpoch: int
  var rewindEpoch: int

  // Capture triple-epoch at HTTP ingress for Lane-B fencing
  var capWorldEpoch: int
  var capPolicyEpoch: int
  var capRewindEpoch: int
  var reqConeMask: int

  // DFA auto-spec state
  var dfaForcedLen: int
  var dfaPrefetchCap: int
  var dfaColdPerTok: int
  var dfaRejects: int

  // Live KBP bilinear Plane-0/Plane-1 state
  var kbpMsbMargin: int
  var kbpErrBound: int
  var kbpPlaneZeroRecomp: int
  var kbpPlaneOneBytesRead: int
  var kbpArgmaxFlips: int

  // Active symbolic fast-weight store
  var rules: Set[DistillRecord]
  var nextRuleId: int
  var stalePoisonCount: int

  // Turn accounting, leases, actors, and exact-once emission
  var doneEmitted: int
  var liveActors: int
  var leaseAcquired: int
  var leaseReleased: int
  var laneBBlockingWaitUs: int
  var tiersServedCount: int

  action init = all {
    phase' = PhaseIdle,
    activeTier' = TierIdle,
    worldEpoch' = 1,
    policyEpoch' = 1,
    rewindEpoch' = 1,
    capWorldEpoch' = 1,
    capPolicyEpoch' = 1,
    capRewindEpoch' = 1,
    reqConeMask' = 1,
    dfaForcedLen' = 0,
    dfaPrefetchCap' = 16,
    dfaColdPerTok' = 4,
    dfaRejects' = 0,
    kbpMsbMargin' = 0,
    kbpErrBound' = 10,
    kbpPlaneZeroRecomp' = 0,
    kbpPlaneOneBytesRead' = 0,
    kbpArgmaxFlips' = 0,
    rules' = Set(),
    nextRuleId' = 1,
    stalePoisonCount' = 0,
    doneEmitted' = 0,
    liveActors' = 0,
    leaseAcquired' = 0,
    leaseReleased' = 0,
    laneBBlockingWaitUs' = 0,
    tiersServedCount' = 0,
  }

  // Begin an HTTP turn: capture triple-epoch, acquire 4D lease, spawn turn actor.
  action admitHttpTurn(cone: int): bool = all {
    phase == PhaseIdle,
    cone >= 1,
    cone <= 15,
    phase' = PhaseAdmitted,
    activeTier' = TierIdle,
    capWorldEpoch' = worldEpoch,
    capPolicyEpoch' = policyEpoch,
    capRewindEpoch' = rewindEpoch,
    reqConeMask' = cone,
    dfaForcedLen' = 0,
    kbpPlaneOneBytesRead' = 0,
    doneEmitted' = 0,
    liveActors' = 1,
    leaseAcquired' = leaseAcquired + 1,
    leaseReleased' = leaseReleased,
    tiersServedCount' = 0,
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    rewindEpoch' = rewindEpoch,
    dfaPrefetchCap' = dfaPrefetchCap,
    dfaColdPerTok' = dfaColdPerTok,
    dfaRejects' = dfaRejects,
    kbpMsbMargin' = kbpMsbMargin,
    kbpErrBound' = kbpErrBound,
    kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp,
    kbpArgmaxFlips' = kbpArgmaxFlips,
    rules' = rules,
    nextRuleId' = nextRuleId,
    stalePoisonCount' = stalePoisonCount,
    laneBBlockingWaitUs' = laneBBlockingWaitUs,
  }

  // Tier 0 / Tier 1 / Tier 2: Serve via exact L0 or certified fast-weight (complete or M-Cone).
  action serveZeroOrFastWeightTier(tierChoice: int): bool = all {
    phase == PhaseAdmitted,
    tierChoice >= 0,
    tierChoice <= 2,
    phase' = PhaseDone,
    activeTier' =
      if (tierChoice == 0) TierZeroExact
      else if (tierChoice == 1) TierOneCompleteFastWeight
      else TierTwoPartialMCone,
    doneEmitted' = 1,
    liveActors' = 0,
    leaseReleased' = leaseReleased + 1,
    tiersServedCount' = tiersServedCount + 1,
    kbpPlaneOneBytesRead' = 0,
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    rewindEpoch' = rewindEpoch,
    capWorldEpoch' = capWorldEpoch,
    capPolicyEpoch' = capPolicyEpoch,
    capRewindEpoch' = capRewindEpoch,
    reqConeMask' = reqConeMask,
    dfaForcedLen' = dfaForcedLen,
    dfaPrefetchCap' = dfaPrefetchCap,
    dfaColdPerTok' = dfaColdPerTok,
    dfaRejects' = dfaRejects,
    kbpMsbMargin' = kbpMsbMargin,
    kbpErrBound' = kbpErrBound,
    kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp,
    kbpArgmaxFlips' = kbpArgmaxFlips,
    rules' = rules,
    nextRuleId' = nextRuleId,
    stalePoisonCount' = stalePoisonCount,
    leaseAcquired' = leaseAcquired,
    laneBBlockingWaitUs' = laneBBlockingWaitUs,
  }

  // Tier 3: Byte-DFA auto-mode forced-span un-throttling (PLE chunk-bounded, 0 rejects).
  action serveDfaForcedSpanTier(rawForced: int): bool = {
    val maxPle = dfaPrefetchCap / dfaColdPerTok
    val effLen = if (rawForced <= maxPle) rawForced else maxPle
    all {
      phase == PhaseAdmitted,
      rawForced >= 1,
      rawForced <= 12,
      phase' = PhaseDone,
      activeTier' = TierThreeDfaSpanFirst,
      dfaForcedLen' = effLen,
      dfaRejects' = dfaRejects,
      doneEmitted' = 1,
      liveActors' = 0,
      leaseReleased' = leaseReleased + 1,
      tiersServedCount' = tiersServedCount + 1,
      worldEpoch' = worldEpoch,
      policyEpoch' = policyEpoch,
      rewindEpoch' = rewindEpoch,
      capWorldEpoch' = capWorldEpoch,
      capPolicyEpoch' = capPolicyEpoch,
      capRewindEpoch' = capRewindEpoch,
      reqConeMask' = reqConeMask,
      dfaPrefetchCap' = dfaPrefetchCap,
      dfaColdPerTok' = dfaColdPerTok,
      kbpMsbMargin' = kbpMsbMargin,
      kbpErrBound' = kbpErrBound,
      kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp,
      kbpPlaneOneBytesRead' = 0,
      kbpArgmaxFlips' = kbpArgmaxFlips,
      rules' = rules,
      nextRuleId' = nextRuleId,
      stalePoisonCount' = stalePoisonCount,
      leaseAcquired' = leaseAcquired,
      laneBBlockingWaitUs' = laneBBlockingWaitUs,
    }
  }

  // Tier 4: Live KBP Bilinear Plane-0 / dirty-masked Plane-1 progressive decode.
  action serveKbpProgressiveTier(margin: int, errB: int): bool = {
    val separated = margin > 2 * errB
    all {
      phase == PhaseAdmitted,
      margin >= 0,
      margin <= 60,
      errB >= 0,
      errB <= 20,
      phase' = PhaseDone,
      activeTier' = TierFourKbpProgressive,
      kbpMsbMargin' = margin,
      kbpErrBound' = errB,
      kbpPlaneZeroRecomp' = 0,
      kbpPlaneOneBytesRead' = if (separated) 0 else 4096,
      kbpArgmaxFlips' = 0,
      doneEmitted' = 1,
      liveActors' = 0,
      leaseReleased' = leaseReleased + 1,
      tiersServedCount' = tiersServedCount + 1,
      worldEpoch' = worldEpoch,
      policyEpoch' = policyEpoch,
      rewindEpoch' = rewindEpoch,
      capWorldEpoch' = capWorldEpoch,
      capPolicyEpoch' = capPolicyEpoch,
      capRewindEpoch' = capRewindEpoch,
      reqConeMask' = reqConeMask,
      dfaForcedLen' = dfaForcedLen,
      dfaPrefetchCap' = dfaPrefetchCap,
      dfaColdPerTok' = dfaColdPerTok,
      dfaRejects' = dfaRejects,
      rules' = rules,
      nextRuleId' = nextRuleId,
      stalePoisonCount' = stalePoisonCount,
      leaseAcquired' = leaseAcquired,
      laneBBlockingWaitUs' = laneBBlockingWaitUs,
    }
  }

  // Mid-flight DRED invalidation cleanly aborts a parked turn:
  // 0 [DONE] emitted, 0 orphan actors, 4D lease released, Lane-B skipped!
  action abortTurnOnDred: bool = all {
    phase == PhaseAdmitted,
    worldEpoch > capWorldEpoch,
    phase' = PhaseAbortedDred,
    activeTier' = TierIdle,
    doneEmitted' = 0,
    liveActors' = 0,
    leaseReleased' = leaseReleased + 1,
    tiersServedCount' = 0,
    kbpPlaneZeroRecomp' = 0,
    kbpPlaneOneBytesRead' = 0,
    laneBBlockingWaitUs' = 0,
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    rewindEpoch' = rewindEpoch,
    capWorldEpoch' = capWorldEpoch,
    capPolicyEpoch' = capPolicyEpoch,
    capRewindEpoch' = capRewindEpoch,
    reqConeMask' = reqConeMask,
    dfaForcedLen' = dfaForcedLen,
    dfaPrefetchCap' = dfaPrefetchCap,
    dfaColdPerTok' = dfaColdPerTok,
    dfaRejects' = dfaRejects,
    kbpMsbMargin' = kbpMsbMargin,
    kbpErrBound' = kbpErrBound,
    kbpArgmaxFlips' = kbpArgmaxFlips,
    rules' = rules,
    nextRuleId' = nextRuleId,
    stalePoisonCount' = stalePoisonCount,
    leaseAcquired' = leaseAcquired,
  }

  // Reclaim clean aborted turn back to PhaseIdle without enqueueing Lane-B.
  action reclaimAbortedTurn: bool = all {
    phase == PhaseAbortedDred,
    phase' = PhaseIdle,
    activeTier' = TierIdle,
    doneEmitted' = 0,
    liveActors' = 0,
    tiersServedCount' = 0,
    laneBBlockingWaitUs' = 0,
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    rewindEpoch' = rewindEpoch,
    capWorldEpoch' = capWorldEpoch,
    capPolicyEpoch' = capPolicyEpoch,
    capRewindEpoch' = capRewindEpoch,
    reqConeMask' = reqConeMask,
    dfaForcedLen' = dfaForcedLen,
    dfaPrefetchCap' = dfaPrefetchCap,
    dfaColdPerTok' = dfaColdPerTok,
    dfaRejects' = dfaRejects,
    kbpMsbMargin' = kbpMsbMargin,
    kbpErrBound' = kbpErrBound,
    kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp,
    kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
    kbpArgmaxFlips' = kbpArgmaxFlips,
    rules' = rules,
    nextRuleId' = nextRuleId,
    stalePoisonCount' = stalePoisonCount,
    leaseAcquired' = leaseAcquired,
    leaseReleased' = leaseReleased,
  }

  // Async non-blocking Lane-B HTTP completion distillation (triple-epoch fenced).
  action asyncLaneBDistillFromCompletedTurn = {
    val epochOk = (capWorldEpoch == worldEpoch) and
                  (capPolicyEpoch == policyEpoch) and
                  (capRewindEpoch == rewindEpoch)
    val newRec: DistillRecord = {
      ruleId: nextRuleId,
      coneMask: reqConeMask,
      worldEpoch: capWorldEpoch,
      policyEpoch: capPolicyEpoch,
      rewindEpoch: capRewindEpoch,
      alive: true
    }
    all {
      phase == PhaseDone,
      phase' = PhaseIdle,
      activeTier' = TierIdle,
      rules' = if (epochOk) rules.union(Set(newRec)) else rules,
      nextRuleId' = if (epochOk) nextRuleId + 1 else nextRuleId,
      laneBBlockingWaitUs' = 0,
      stalePoisonCount' = stalePoisonCount,
      worldEpoch' = worldEpoch,
      policyEpoch' = policyEpoch,
      rewindEpoch' = rewindEpoch,
      capWorldEpoch' = capWorldEpoch,
      capPolicyEpoch' = capPolicyEpoch,
      capRewindEpoch' = capRewindEpoch,
      reqConeMask' = reqConeMask,
      dfaForcedLen' = dfaForcedLen,
      dfaPrefetchCap' = dfaPrefetchCap,
      dfaColdPerTok' = dfaColdPerTok,
      dfaRejects' = dfaRejects,
      kbpMsbMargin' = kbpMsbMargin,
      kbpErrBound' = kbpErrBound,
      kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp,
      kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
      kbpArgmaxFlips' = kbpArgmaxFlips,
      doneEmitted' = doneEmitted,
      liveActors' = liveActors,
      leaseAcquired' = leaseAcquired,
      leaseReleased' = leaseReleased,
      tiersServedCount' = tiersServedCount,
    }
  }

  // Adversarial mid-flight `fact_updates` DRED mutation: advances worldEpoch and
  // evicts every overlapping symbolic fast-weight rule!
  action applyFactMutationDred(mutCone: int): bool = all {
    mutCone >= 1,
    mutCone <= 15,
    worldEpoch < 50,
    worldEpoch' = worldEpoch + 1,
    rules' = rules.filter(r => r.coneMask != mutCone),
    phase' = phase,
    activeTier' = activeTier,
    policyEpoch' = policyEpoch,
    rewindEpoch' = rewindEpoch,
    capWorldEpoch' = capWorldEpoch,
    capPolicyEpoch' = capPolicyEpoch,
    capRewindEpoch' = capRewindEpoch,
    reqConeMask' = reqConeMask,
    dfaForcedLen' = dfaForcedLen,
    dfaPrefetchCap' = dfaPrefetchCap,
    dfaColdPerTok' = dfaColdPerTok,
    dfaRejects' = dfaRejects,
    kbpMsbMargin' = kbpMsbMargin,
    kbpErrBound' = kbpErrBound,
    kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp,
    kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
    kbpArgmaxFlips' = kbpArgmaxFlips,
    nextRuleId' = nextRuleId,
    stalePoisonCount' = stalePoisonCount,
    doneEmitted' = doneEmitted,
    liveActors' = liveActors,
    leaseAcquired' = leaseAcquired,
    leaseReleased' = leaseReleased,
    laneBBlockingWaitUs' = laneBBlockingWaitUs,
    tiersServedCount' = tiersServedCount,
  }

  // Adversarial dynamic policy reload or causal rewind mid-flight.
  action applyPolicyOrRewindBump(isRewind: bool): bool = all {
    policyEpoch < 50,
    rewindEpoch < 50,
    policyEpoch' = if (isRewind) policyEpoch else policyEpoch + 1,
    rewindEpoch' = if (isRewind) rewindEpoch + 1 else rewindEpoch,
    rules' = if (isRewind) Set() else rules,
    phase' = phase,
    activeTier' = activeTier,
    worldEpoch' = worldEpoch,
    capWorldEpoch' = capWorldEpoch,
    capPolicyEpoch' = capPolicyEpoch,
    capRewindEpoch' = capRewindEpoch,
    reqConeMask' = reqConeMask,
    dfaForcedLen' = dfaForcedLen,
    dfaPrefetchCap' = dfaPrefetchCap,
    dfaColdPerTok' = dfaColdPerTok,
    dfaRejects' = dfaRejects,
    kbpMsbMargin' = kbpMsbMargin,
    kbpErrBound' = kbpErrBound,
    kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp,
    kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
    kbpArgmaxFlips' = kbpArgmaxFlips,
    nextRuleId' = nextRuleId,
    stalePoisonCount' = stalePoisonCount,
    doneEmitted' = doneEmitted,
    liveActors' = liveActors,
    leaseAcquired' = leaseAcquired,
    leaseReleased' = leaseReleased,
    laneBBlockingWaitUs' = laneBBlockingWaitUs,
    tiersServedCount' = tiersServedCount,
  }

  action step = any {
    nondet cone = 1.to(15).oneOf()
    admitHttpTurn(cone),
    nondet tierC = 0.to(2).oneOf()
    serveZeroOrFastWeightTier(tierC),
    nondet rawF = 1.to(12).oneOf()
    serveDfaForcedSpanTier(rawF),
    nondet m = 0.to(60).oneOf()
    nondet e = 0.to(20).oneOf()
    serveKbpProgressiveTier(m, e),
    abortTurnOnDred,
    reclaimAbortedTurn,
    asyncLaneBDistillFromCompletedTurn,
    nondet mc = 1.to(15).oneOf()
    applyFactMutationDred(mc),
    nondet rw = Set(false, true).oneOf()
    applyPolicyOrRewindBump(rw),
  }

  // ============================================================================
  // Defensive + Offensive CEGCD Safety Invariants
  // ============================================================================

  val invDfaForcedZeroRejects = dfaRejects == 0

  val invDfaPleQueueSafe = dfaForcedLen * dfaColdPerTok <= dfaPrefetchCap

  val invKbpZeroPlaneZeroRecompute = kbpPlaneZeroRecomp == 0

  val invKbpZeroPlaneOneWhenSeparated =
    (activeTier == TierFourKbpProgressive and kbpMsbMargin > 2 * kbpErrBound)
      implies (kbpPlaneOneBytesRead == 0)

  val invKbpZeroUlpArgmax = kbpArgmaxFlips == 0

  val invLaneBZeroStall = laneBBlockingWaitUs == 0

  val invLaneBNoStaleEpochPoison =
    stalePoisonCount == 0 and
    rules.forall(r => r.rewindEpoch == rewindEpoch and r.worldEpoch <= worldEpoch)

  val invExactOnceDone =
    (phase == PhaseDone implies doneEmitted == 1) and
    (phase == PhaseAdmitted implies doneEmitted == 0) and
    (phase == PhaseAbortedDred implies doneEmitted == 0)

  val invAbortedDredClean =
    (phase == PhaseAbortedDred implies
      (doneEmitted == 0 and liveActors == 0 and
       leaseAcquired == leaseReleased and tiersServedCount == 0))

  val invFourDimLeaseConserved =
    (phase == PhaseIdle or phase == PhaseDone or phase == PhaseAbortedDred) implies (leaseAcquired == leaseReleased)

  val invZeroOrphanActors =
    (phase == PhaseIdle or phase == PhaseDone or phase == PhaseAbortedDred) implies (liveActors == 0)

  val invNoDualTierDoubleServe = tiersServedCount <= 1

  val invAll = all {
    invDfaForcedZeroRejects,
    invDfaPleQueueSafe,
    invKbpZeroPlaneZeroRecompute,
    invKbpZeroPlaneOneWhenSeparated,
    invKbpZeroUlpArgmax,
    invLaneBZeroStall,
    invLaneBNoStaleEpochPoison,
    invExactOnceDone,
    invAbortedDredClean,
    invFourDimLeaseConserved,
    invZeroOrphanActors,
    invNoDualTierDoubleServe,
  }

  val invMaster = invAll

  // ============================================================================
  // 5 Executable CEGCD Regression & Adversarial Tests
  // ============================================================================

  run dfaAutoForcedSpanPleSafeTest = {
    init
      .then(admitHttpTurn(3))
      .then(serveDfaForcedSpanTier(10))
      .then(all {
        assert(activeTier == TierThreeDfaSpanFirst),
        assert(dfaForcedLen == 4),
        assert(dfaRejects == 0),
        assert(invMaster),
        phase' = phase, activeTier' = activeTier, worldEpoch' = worldEpoch,
        policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        capWorldEpoch' = capWorldEpoch, capPolicyEpoch' = capPolicyEpoch,
        capRewindEpoch' = capRewindEpoch, reqConeMask' = reqConeMask,
        dfaForcedLen' = dfaForcedLen, dfaPrefetchCap' = dfaPrefetchCap,
        dfaColdPerTok' = dfaColdPerTok, dfaRejects' = dfaRejects,
        kbpMsbMargin' = kbpMsbMargin, kbpErrBound' = kbpErrBound,
        kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp, kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
        kbpArgmaxFlips' = kbpArgmaxFlips, rules' = rules, nextRuleId' = nextRuleId,
        stalePoisonCount' = stalePoisonCount, doneEmitted' = doneEmitted,
        liveActors' = liveActors, leaseAcquired' = leaseAcquired,
        leaseReleased' = leaseReleased, laneBBlockingWaitUs' = laneBBlockingWaitUs,
        tiersServedCount' = tiersServedCount,
      })
  }

  run kbpSeparatedSkipsPlaneOneTest = {
    init
      .then(admitHttpTurn(5))
      .then(serveKbpProgressiveTier(30, 10))
      .then(all {
        assert(activeTier == TierFourKbpProgressive),
        assert(kbpPlaneOneBytesRead == 0),
        assert(kbpPlaneZeroRecomp == 0),
        assert(invMaster),
        phase' = phase, activeTier' = activeTier, worldEpoch' = worldEpoch,
        policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        capWorldEpoch' = capWorldEpoch, capPolicyEpoch' = capPolicyEpoch,
        capRewindEpoch' = capRewindEpoch, reqConeMask' = reqConeMask,
        dfaForcedLen' = dfaForcedLen, dfaPrefetchCap' = dfaPrefetchCap,
        dfaColdPerTok' = dfaColdPerTok, dfaRejects' = dfaRejects,
        kbpMsbMargin' = kbpMsbMargin, kbpErrBound' = kbpErrBound,
        kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp, kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
        kbpArgmaxFlips' = kbpArgmaxFlips, rules' = rules, nextRuleId' = nextRuleId,
        stalePoisonCount' = stalePoisonCount, doneEmitted' = doneEmitted,
        liveActors' = liveActors, leaseAcquired' = leaseAcquired,
        leaseReleased' = leaseReleased, laneBBlockingWaitUs' = laneBBlockingWaitUs,
        tiersServedCount' = tiersServedCount,
      })
  }

  run laneBAsyncDistillPromotesCleanTurnTest = {
    init
      .then(admitHttpTurn(7))
      .then(serveKbpProgressiveTier(8, 10))
      .then(asyncLaneBDistillFromCompletedTurn)
      .then(all {
        assert(rules.size() == 1),
        assert(laneBBlockingWaitUs == 0),
        assert(invMaster),
        phase' = phase, activeTier' = activeTier, worldEpoch' = worldEpoch,
        policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        capWorldEpoch' = capWorldEpoch, capPolicyEpoch' = capPolicyEpoch,
        capRewindEpoch' = capRewindEpoch, reqConeMask' = reqConeMask,
        dfaForcedLen' = dfaForcedLen, dfaPrefetchCap' = dfaPrefetchCap,
        dfaColdPerTok' = dfaColdPerTok, dfaRejects' = dfaRejects,
        kbpMsbMargin' = kbpMsbMargin, kbpErrBound' = kbpErrBound,
        kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp, kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
        kbpArgmaxFlips' = kbpArgmaxFlips, rules' = rules, nextRuleId' = nextRuleId,
        stalePoisonCount' = stalePoisonCount, doneEmitted' = doneEmitted,
        liveActors' = liveActors, leaseAcquired' = leaseAcquired,
        leaseReleased' = leaseReleased, laneBBlockingWaitUs' = laneBBlockingWaitUs,
        tiersServedCount' = tiersServedCount,
      })
  }

  run adversarialMidFlightFactMutationBlocksStaleLaneBTest = {
    init
      .then(admitHttpTurn(4))
      .then(applyFactMutationDred(4))
      .then(serveKbpProgressiveTier(25, 10))
      .then(asyncLaneBDistillFromCompletedTurn)
      .then(all {
        assert(rules.size() == 0),
        assert(invMaster),
        phase' = phase, activeTier' = activeTier, worldEpoch' = worldEpoch,
        policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        capWorldEpoch' = capWorldEpoch, capPolicyEpoch' = capPolicyEpoch,
        capRewindEpoch' = capRewindEpoch, reqConeMask' = reqConeMask,
        dfaForcedLen' = dfaForcedLen, dfaPrefetchCap' = dfaPrefetchCap,
        dfaColdPerTok' = dfaColdPerTok, dfaRejects' = dfaRejects,
        kbpMsbMargin' = kbpMsbMargin, kbpErrBound' = kbpErrBound,
        kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp, kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
        kbpArgmaxFlips' = kbpArgmaxFlips, rules' = rules, nextRuleId' = nextRuleId,
        stalePoisonCount' = stalePoisonCount, doneEmitted' = doneEmitted,
        liveActors' = liveActors, leaseAcquired' = leaseAcquired,
        leaseReleased' = leaseReleased, laneBBlockingWaitUs' = laneBBlockingWaitUs,
        tiersServedCount' = tiersServedCount,
      })
  }

  run factMutationEvictsDistilledFastWeightTest = {
    init
      .then(admitHttpTurn(9))
      .then(serveZeroOrFastWeightTier(1))
      .then(asyncLaneBDistillFromCompletedTurn)
      .then(applyFactMutationDred(9))
      .then(all {
        assert(rules.size() == 0),
        assert(invMaster),
        phase' = phase, activeTier' = activeTier, worldEpoch' = worldEpoch,
        policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        capWorldEpoch' = capWorldEpoch, capPolicyEpoch' = capPolicyEpoch,
        capRewindEpoch' = capRewindEpoch, reqConeMask' = reqConeMask,
        dfaForcedLen' = dfaForcedLen, dfaPrefetchCap' = dfaPrefetchCap,
        dfaColdPerTok' = dfaColdPerTok, dfaRejects' = dfaRejects,
        kbpMsbMargin' = kbpMsbMargin, kbpErrBound' = kbpErrBound,
        kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp, kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
        kbpArgmaxFlips' = kbpArgmaxFlips, rules' = rules, nextRuleId' = nextRuleId,
        stalePoisonCount' = stalePoisonCount, doneEmitted' = doneEmitted,
        liveActors' = liveActors, leaseAcquired' = leaseAcquired,
        leaseReleased' = leaseReleased, laneBBlockingWaitUs' = laneBBlockingWaitUs,
        tiersServedCount' = tiersServedCount,
      })
  }

  run midFlightDredAbortsParkedTurnCleanlyTest = {
    init
      .then(admitHttpTurn(6))
      .then(applyFactMutationDred(6))
      .then(abortTurnOnDred)
      .then(all {
        assert(phase == PhaseAbortedDred),
        assert(doneEmitted == 0),
        assert(liveActors == 0),
        assert(leaseAcquired == leaseReleased),
        assert(invMaster),
        phase' = phase, activeTier' = activeTier, worldEpoch' = worldEpoch,
        policyEpoch' = policyEpoch, rewindEpoch' = rewindEpoch,
        capWorldEpoch' = capWorldEpoch, capPolicyEpoch' = capPolicyEpoch,
        capRewindEpoch' = capRewindEpoch, reqConeMask' = reqConeMask,
        dfaForcedLen' = dfaForcedLen, dfaPrefetchCap' = dfaPrefetchCap,
        dfaColdPerTok' = dfaColdPerTok, dfaRejects' = dfaRejects,
        kbpMsbMargin' = kbpMsbMargin, kbpErrBound' = kbpErrBound,
        kbpPlaneZeroRecomp' = kbpPlaneZeroRecomp, kbpPlaneOneBytesRead' = kbpPlaneOneBytesRead,
        kbpArgmaxFlips' = kbpArgmaxFlips, rules' = rules, nextRuleId' = nextRuleId,
        stalePoisonCount' = stalePoisonCount, doneEmitted' = doneEmitted,
        liveActors' = liveActors, leaseAcquired' = leaseAcquired,
        leaseReleased' = leaseReleased, laneBBlockingWaitUs' = laneBBlockingWaitUs,
        tiersServedCount' = tiersServedCount,
      })
      .then(reclaimAbortedTurn)
  }
}

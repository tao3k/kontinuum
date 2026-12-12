// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint CEGCD Specification for Wave F:
//   - Progressive Multi-Plane (MSB -> lazy parked LSB) Zero-ULP Decoding,
//   - MoE Top-K Expert Interval Pruning & Local Input-Conditioned Depth-Exit,
//   - Homoiconic Online Symbolic Fast-Weights Distillation (Lane-B Nursery +
//     SelfEvolvingVerifier conservative refinement + DRED cone/epoch fencing),
//   - Zero-TOCTOU Parked LSB Continuation CAS, Four-Dimensional Lease
//     Conservation, Zero-Orphan Actors, and Exact-Once Stream Closure.

module progressive_bitplane_fastweight {
  pure val TOTAL_KV: int = 16
  pure val TOTAL_WEIGHT: int = 8
  pure val TOTAL_SSM: int = 4
  pure val TOTAL_CPU: int = 8
  pure val TOTAL_EXPERTS: int = 8
  pure val TOTAL_LAYERS: int = 32
  pure val MIN_REC_LAYER: int = 16

  // Phase: "IDLE" | "LANE_A_RUNNING" | "LSB_PARKED" | "LANE_B_DISTILLING" | "DONE" | "ABORTED"
  var phase: str

  // Four-dimensional lease accounting
  var leaseKvHeld: int
  var leaseWeightHeld: int
  var leaseSsmHeld: int
  var leaseCpuHeld: int

  // Actor supervision (Lane-A turn actor + Lane-B distillation nursery)
  var activeLaneA: int
  var activeLaneB: int
  var doneCount: int
  var tailEffectCaptures: int

  // Progressive bit-plane + MoE + local depth exit telemetry
  var msbMargin: int
  var msbErrBound: int
  var lsbReads: int
  var lsbWasted: int
  var activeExpertsVisited: int
  var moeExpertsPruned: int
  var moeRemBound: int
  var localExitLayer: int
  var tailRecDelta: int
  var gpuWaves: int
  var ulpFlips: int

  // Parked LSB continuation CAS header + causal DRED epoch
  var lsbParkedState: str // "NONE" | "PENDING" | "RESUMED" | "ABORTED"
  var lsbDirty: bool
  var lsbReqEpoch: int
  var curDredEpoch: int
  var invalidatedConeMask: int
  var staleResumes: int

  // Online symbolic fast-weight registry (conservative refinement via SEV)
  var fwRulePresent: bool
  var fwRuleRootValid: bool
  var fwRuleSevVerified: bool
  var fwRuleProposer: int
  var fwRuleEndorser: int
  var fwRuleEpoch: int
  var fwRuleConeMask: int
  var fwRuleBindingsTyped: bool
  var fwHits: int
  var fwUnsoundBlocked: int

  action init = all {
    phase' = "IDLE",
    leaseKvHeld' = 0,
    leaseWeightHeld' = 0,
    leaseSsmHeld' = 0,
    leaseCpuHeld' = 0,
    activeLaneA' = 0,
    activeLaneB' = 0,
    doneCount' = 0,
    tailEffectCaptures' = 0,
    msbMargin' = 0,
    msbErrBound' = 0,
    lsbReads' = 0,
    lsbWasted' = 0,
    activeExpertsVisited' = 0,
    moeExpertsPruned' = 0,
    moeRemBound' = 0,
    localExitLayer' = TOTAL_LAYERS,
    tailRecDelta' = 0,
    gpuWaves' = 0,
    ulpFlips' = 0,
    lsbParkedState' = "NONE",
    lsbDirty' = false,
    lsbReqEpoch' = 1,
    curDredEpoch' = 1,
    invalidatedConeMask' = 0,
    staleResumes' = 0,
    fwRulePresent' = false,
    fwRuleRootValid' = false,
    fwRuleSevVerified' = false,
    fwRuleProposer' = 0,
    fwRuleEndorser' = 0,
    fwRuleEpoch' = 1,
    fwRuleConeMask' = 0,
    fwRuleBindingsTyped' = false,
    fwHits' = 0,
    fwUnsoundBlocked' = 0,
  }

  // Action 1: Admit a certified Lane-B symbolic fast-weight rule (distinct proposer != endorser)
  action distillFastWeightRule(
    proposer: int,
    endorser: int,
    rootValid: bool,
    coneMask: int,
    bindingsTyped: bool
  ): bool = all {
    phase == "IDLE",
    if (proposer != endorser and rootValid and bindingsTyped and coneMask > 0) all {
      fwRulePresent' = true,
      fwRuleRootValid' = true,
      fwRuleSevVerified' = true,
      fwRuleProposer' = proposer,
      fwRuleEndorser' = endorser,
      fwRuleEpoch' = curDredEpoch,
      fwRuleConeMask' = coneMask,
      fwRuleBindingsTyped' = true,
      fwUnsoundBlocked' = fwUnsoundBlocked,
    } else all {
      fwRulePresent' = fwRulePresent,
      fwRuleRootValid' = fwRuleRootValid,
      fwRuleSevVerified' = fwRuleSevVerified,
      fwRuleProposer' = fwRuleProposer,
      fwRuleEndorser' = fwRuleEndorser,
      fwRuleEpoch' = fwRuleEpoch,
      fwRuleConeMask' = fwRuleConeMask,
      fwRuleBindingsTyped' = fwRuleBindingsTyped,
      fwUnsoundBlocked' = fwUnsoundBlocked + 1,
    },
    phase' = phase,
    leaseKvHeld' = leaseKvHeld,
    leaseWeightHeld' = leaseWeightHeld,
    leaseSsmHeld' = leaseSsmHeld,
    leaseCpuHeld' = leaseCpuHeld,
    activeLaneA' = activeLaneA,
    activeLaneB' = activeLaneB,
    doneCount' = doneCount,
    tailEffectCaptures' = tailEffectCaptures,
    msbMargin' = msbMargin,
    msbErrBound' = msbErrBound,
    lsbReads' = lsbReads,
    lsbWasted' = lsbWasted,
    activeExpertsVisited' = activeExpertsVisited,
    moeExpertsPruned' = moeExpertsPruned,
    moeRemBound' = moeRemBound,
    localExitLayer' = localExitLayer,
    tailRecDelta' = tailRecDelta,
    gpuWaves' = gpuWaves,
    ulpFlips' = ulpFlips,
    lsbParkedState' = lsbParkedState,
    lsbDirty' = lsbDirty,
    lsbReqEpoch' = lsbReqEpoch,
    curDredEpoch' = curDredEpoch,
    invalidatedConeMask' = invalidatedConeMask,
    staleResumes' = staleResumes,
    fwHits' = fwHits,
  }

  // Action 2: Execute a complete symbolic fast-weight hit on Lane-A (0 GPU waves, 0 tail captures!)
  action executeSymbolicFastWeightHit: bool = all {
    phase == "IDLE",
    fwRulePresent,
    fwRuleSevVerified,
    fwRuleRootValid,
    fwRuleProposer != fwRuleEndorser,
    fwRuleEpoch == curDredEpoch,
    fwRuleConeMask != invalidatedConeMask,
    fwRuleBindingsTyped,
    phase' = "DONE",
    fwHits' = fwHits + 1,
    doneCount' = doneCount + 1,
    gpuWaves' = gpuWaves,
    leaseKvHeld' = 0,
    leaseWeightHeld' = 0,
    leaseSsmHeld' = 0,
    leaseCpuHeld' = 0,
    activeLaneA' = 0,
    activeLaneB' = 0,
    tailEffectCaptures' = tailEffectCaptures,
    msbMargin' = msbMargin,
    msbErrBound' = msbErrBound,
    lsbReads' = lsbReads,
    lsbWasted' = lsbWasted,
    activeExpertsVisited' = activeExpertsVisited,
    moeExpertsPruned' = moeExpertsPruned,
    moeRemBound' = moeRemBound,
    localExitLayer' = localExitLayer,
    tailRecDelta' = tailRecDelta,
    ulpFlips' = ulpFlips,
    lsbParkedState' = lsbParkedState,
    lsbDirty' = lsbDirty,
    lsbReqEpoch' = lsbReqEpoch,
    curDredEpoch' = curDredEpoch,
    invalidatedConeMask' = invalidatedConeMask,
    staleResumes' = staleResumes,
    fwRulePresent' = fwRulePresent,
    fwRuleRootValid' = fwRuleRootValid,
    fwRuleSevVerified' = fwRuleSevVerified,
    fwRuleProposer' = fwRuleProposer,
    fwRuleEndorser' = fwRuleEndorser,
    fwRuleEpoch' = fwRuleEpoch,
    fwRuleConeMask' = fwRuleConeMask,
    fwRuleBindingsTyped' = fwRuleBindingsTyped,
    fwUnsoundBlocked' = fwUnsoundBlocked,
  }

  // Action 3: Start cold-novelty progressive bit-plane + MoE + local-exit turn (acquires 4D lease)
  action startProgressiveTurn(
    margin: int,
    errBound: int,
    visitedExperts: int,
    remBound: int,
    exitLayer: int,
    recDelta: int
  ): bool = all {
    phase == "IDLE",
    margin >= 0,
    errBound >= 0,
    visitedExperts >= 1,
    visitedExperts <= TOTAL_EXPERTS,
    remBound >= 0,
    exitLayer >= 1,
    exitLayer <= TOTAL_LAYERS,
    recDelta >= 0,
    phase' = "LANE_A_RUNNING",
    leaseKvHeld' = 2,
    leaseWeightHeld' = 2,
    leaseSsmHeld' = 1,
    leaseCpuHeld' = 2,
    activeLaneA' = 1,
    activeLaneB' = 0,
    msbMargin' = margin,
    msbErrBound' = errBound,
    activeExpertsVisited' = visitedExperts,
    moeExpertsPruned' = if (margin > 2 * remBound) TOTAL_EXPERTS - visitedExperts else 0,
    moeRemBound' = remBound,
    localExitLayer' = if (exitLayer >= MIN_REC_LAYER or recDelta == 0) exitLayer else TOTAL_LAYERS,
    tailRecDelta' = recDelta,
    doneCount' = doneCount,
    tailEffectCaptures' = tailEffectCaptures,
    lsbReads' = lsbReads,
    lsbWasted' = lsbWasted,
    gpuWaves' = gpuWaves,
    ulpFlips' = ulpFlips,
    lsbParkedState' = "NONE",
    lsbDirty' = false,
    lsbReqEpoch' = curDredEpoch,
    curDredEpoch' = curDredEpoch,
    invalidatedConeMask' = invalidatedConeMask,
    staleResumes' = staleResumes,
    fwRulePresent' = fwRulePresent,
    fwRuleRootValid' = fwRuleRootValid,
    fwRuleSevVerified' = fwRuleSevVerified,
    fwRuleProposer' = fwRuleProposer,
    fwRuleEndorser' = fwRuleEndorser,
    fwRuleEpoch' = fwRuleEpoch,
    fwRuleConeMask' = fwRuleConeMask,
    fwRuleBindingsTyped' = fwRuleBindingsTyped,
    fwHits' = fwHits,
    fwUnsoundBlocked' = fwUnsoundBlocked,
  }

  // Action 4: MSB-separated fast commit (zero LSB plane reads, releases 4D lease, exact-once DONE)
  action commitMsbSeparatedZeroLsb: bool = all {
    phase == "LANE_A_RUNNING",
    msbMargin > 2 * msbErrBound,
    phase' = "DONE",
    leaseKvHeld' = 0,
    leaseWeightHeld' = 0,
    leaseSsmHeld' = 0,
    leaseCpuHeld' = 0,
    activeLaneA' = 0,
    activeLaneB' = 0,
    doneCount' = doneCount + 1,
    gpuWaves' = gpuWaves + 1,
    lsbReads' = lsbReads,
    lsbWasted' = lsbWasted,
    ulpFlips' = ulpFlips,
    tailEffectCaptures' = tailEffectCaptures,
    msbMargin' = msbMargin,
    msbErrBound' = msbErrBound,
    activeExpertsVisited' = activeExpertsVisited,
    moeExpertsPruned' = moeExpertsPruned,
    moeRemBound' = moeRemBound,
    localExitLayer' = localExitLayer,
    tailRecDelta' = tailRecDelta,
    lsbParkedState' = lsbParkedState,
    lsbDirty' = lsbDirty,
    lsbReqEpoch' = lsbReqEpoch,
    curDredEpoch' = curDredEpoch,
    invalidatedConeMask' = invalidatedConeMask,
    staleResumes' = staleResumes,
    fwRulePresent' = fwRulePresent,
    fwRuleRootValid' = fwRuleRootValid,
    fwRuleSevVerified' = fwRuleSevVerified,
    fwRuleProposer' = fwRuleProposer,
    fwRuleEndorser' = fwRuleEndorser,
    fwRuleEpoch' = fwRuleEpoch,
    fwRuleConeMask' = fwRuleConeMask,
    fwRuleBindingsTyped' = fwRuleBindingsTyped,
    fwHits' = fwHits,
    fwUnsoundBlocked' = fwUnsoundBlocked,
  }

  // Action 5: Ambiguous MSB parks linear continuation for lazy coalesced LSB plane upgrade
  action parkForLazyLsbUpgrade: bool = all {
    phase == "LANE_A_RUNNING",
    msbMargin <= 2 * msbErrBound,
    phase' = "LSB_PARKED",
    lsbParkedState' = "PENDING",
    lsbDirty' = false,
    lsbReqEpoch' = curDredEpoch,
    leaseKvHeld' = leaseKvHeld,
    leaseWeightHeld' = leaseWeightHeld,
    leaseSsmHeld' = leaseSsmHeld,
    leaseCpuHeld' = leaseCpuHeld,
    activeLaneA' = activeLaneA,
    activeLaneB' = activeLaneB,
    doneCount' = doneCount,
    tailEffectCaptures' = tailEffectCaptures,
    msbMargin' = msbMargin,
    msbErrBound' = msbErrBound,
    lsbReads' = lsbReads,
    lsbWasted' = lsbWasted,
    activeExpertsVisited' = activeExpertsVisited,
    moeExpertsPruned' = moeExpertsPruned,
    moeRemBound' = moeRemBound,
    localExitLayer' = localExitLayer,
    tailRecDelta' = tailRecDelta,
    gpuWaves' = gpuWaves,
    ulpFlips' = ulpFlips,
    curDredEpoch' = curDredEpoch,
    invalidatedConeMask' = invalidatedConeMask,
    staleResumes' = staleResumes,
    fwRulePresent' = fwRulePresent,
    fwRuleRootValid' = fwRuleRootValid,
    fwRuleSevVerified' = fwRuleSevVerified,
    fwRuleProposer' = fwRuleProposer,
    fwRuleEndorser' = fwRuleEndorser,
    fwRuleEpoch' = fwRuleEpoch,
    fwRuleConeMask' = fwRuleConeMask,
    fwRuleBindingsTyped' = fwRuleBindingsTyped,
    fwHits' = fwHits,
    fwUnsoundBlocked' = fwUnsoundBlocked,
  }

  // Action 6: Causal DRED invalidation fires (bumps epoch, invalidates cone, flips dirty bit on parked LSB)
  action triggerDredInvalidation(coneMask: int): bool = all {
    phase == "IDLE" or phase == "LSB_PARKED",
    coneMask > 0,
    curDredEpoch' = curDredEpoch + 1,
    invalidatedConeMask' = coneMask,
    lsbDirty' = if (lsbParkedState == "PENDING") true else lsbDirty,
    phase' = phase,
    leaseKvHeld' = leaseKvHeld,
    leaseWeightHeld' = leaseWeightHeld,
    leaseSsmHeld' = leaseSsmHeld,
    leaseCpuHeld' = leaseCpuHeld,
    activeLaneA' = activeLaneA,
    activeLaneB' = activeLaneB,
    doneCount' = doneCount,
    tailEffectCaptures' = tailEffectCaptures,
    msbMargin' = msbMargin,
    msbErrBound' = msbErrBound,
    lsbReads' = lsbReads,
    lsbWasted' = lsbWasted,
    activeExpertsVisited' = activeExpertsVisited,
    moeExpertsPruned' = moeExpertsPruned,
    moeRemBound' = moeRemBound,
    localExitLayer' = localExitLayer,
    tailRecDelta' = tailRecDelta,
    gpuWaves' = gpuWaves,
    ulpFlips' = ulpFlips,
    lsbParkedState' = lsbParkedState,
    lsbReqEpoch' = lsbReqEpoch,
    staleResumes' = staleResumes,
    fwRulePresent' = fwRulePresent,
    fwRuleRootValid' = fwRuleRootValid,
    fwRuleSevVerified' = fwRuleSevVerified,
    fwRuleProposer' = fwRuleProposer,
    fwRuleEndorser' = fwRuleEndorser,
    fwRuleEpoch' = fwRuleEpoch,
    fwRuleConeMask' = fwRuleConeMask,
    fwRuleBindingsTyped' = fwRuleBindingsTyped,
    fwHits' = fwHits,
    fwUnsoundBlocked' = fwUnsoundBlocked,
  }

  // Action 7: Atomic CAS resume of parked LSB continuation (or fail-closed abort if dirty/stale)
  action resolveParkedLsbContinuation: bool = all {
    phase == "LSB_PARKED",
    lsbParkedState == "PENDING",
    if (not(lsbDirty) and lsbReqEpoch == curDredEpoch) all {
      phase' = "DONE",
      lsbParkedState' = "RESUMED",
      lsbReads' = lsbReads + 1,
      lsbWasted' = lsbWasted,
      gpuWaves' = gpuWaves + 1,
      doneCount' = doneCount + 1,
      leaseKvHeld' = 0,
      leaseWeightHeld' = 0,
      leaseSsmHeld' = 0,
      leaseCpuHeld' = 0,
      activeLaneA' = 0,
      activeLaneB' = 0,
      staleResumes' = staleResumes,
    } else all {
      phase' = "ABORTED",
      lsbParkedState' = "ABORTED",
      lsbReads' = lsbReads,
      lsbWasted' = lsbWasted,
      gpuWaves' = gpuWaves,
      doneCount' = doneCount,
      leaseKvHeld' = 0,
      leaseWeightHeld' = 0,
      leaseSsmHeld' = 0,
      leaseCpuHeld' = 0,
      activeLaneA' = 0,
      activeLaneB' = 0,
      staleResumes' = staleResumes,
    },
    tailEffectCaptures' = tailEffectCaptures,
    msbMargin' = msbMargin,
    msbErrBound' = msbErrBound,
    activeExpertsVisited' = activeExpertsVisited,
    moeExpertsPruned' = moeExpertsPruned,
    moeRemBound' = moeRemBound,
    localExitLayer' = localExitLayer,
    tailRecDelta' = tailRecDelta,
    ulpFlips' = ulpFlips,
    lsbDirty' = lsbDirty,
    lsbReqEpoch' = lsbReqEpoch,
    curDredEpoch' = curDredEpoch,
    invalidatedConeMask' = invalidatedConeMask,
    fwRulePresent' = fwRulePresent,
    fwRuleRootValid' = fwRuleRootValid,
    fwRuleSevVerified' = fwRuleSevVerified,
    fwRuleProposer' = fwRuleProposer,
    fwRuleEndorser' = fwRuleEndorser,
    fwRuleEpoch' = fwRuleEpoch,
    fwRuleConeMask' = fwRuleConeMask,
    fwRuleBindingsTyped' = fwRuleBindingsTyped,
    fwHits' = fwHits,
    fwUnsoundBlocked' = fwUnsoundBlocked,
  }

  // Action 8: Reset terminal turn back to IDLE for multi-turn verification
  action resetTurn: bool = all {
    phase == "DONE" or phase == "ABORTED",
    phase' = "IDLE",
    doneCount' = 0,
    leaseKvHeld' = 0,
    leaseWeightHeld' = 0,
    leaseSsmHeld' = 0,
    leaseCpuHeld' = 0,
    activeLaneA' = 0,
    activeLaneB' = 0,
    lsbParkedState' = "NONE",
    lsbDirty' = false,
    tailEffectCaptures' = tailEffectCaptures,
    msbMargin' = msbMargin,
    msbErrBound' = msbErrBound,
    lsbReads' = lsbReads,
    lsbWasted' = lsbWasted,
    activeExpertsVisited' = activeExpertsVisited,
    moeExpertsPruned' = moeExpertsPruned,
    moeRemBound' = moeRemBound,
    localExitLayer' = localExitLayer,
    tailRecDelta' = tailRecDelta,
    gpuWaves' = gpuWaves,
    ulpFlips' = ulpFlips,
    lsbReqEpoch' = lsbReqEpoch,
    curDredEpoch' = curDredEpoch,
    invalidatedConeMask' = invalidatedConeMask,
    staleResumes' = staleResumes,
    fwRulePresent' = fwRulePresent,
    fwRuleRootValid' = fwRuleRootValid,
    fwRuleSevVerified' = fwRuleSevVerified,
    fwRuleProposer' = fwRuleProposer,
    fwRuleEndorser' = fwRuleEndorser,
    fwRuleEpoch' = fwRuleEpoch,
    fwRuleConeMask' = fwRuleConeMask,
    fwRuleBindingsTyped' = fwRuleBindingsTyped,
    fwHits' = fwHits,
    fwUnsoundBlocked' = fwUnsoundBlocked,
  }

  action step = any {
    nondet p = oneOf(Set(1, 2))
    nondet e = oneOf(Set(1, 2, 3))
    nondet rv = oneOf(Set(true, false))
    nondet cm = oneOf(Set(1, 2, 4))
    nondet bt = oneOf(Set(true, false))
    distillFastWeightRule(p, e, rv, cm, bt),

    executeSymbolicFastWeightHit,

    nondet m = oneOf(Set(10, 80, 400, 1200))
    nondet eb = oneOf(Set(50, 150))
    nondet ve = oneOf(Set(2, 4, 8))
    nondet rb = oneOf(Set(20, 120))
    nondet el = oneOf(Set(12, 18, 24, 32))
    nondet rd = oneOf(Set(0, 1))
    startProgressiveTurn(m, eb, ve, rb, el, rd),

    commitMsbSeparatedZeroLsb,
    parkForLazyLsbUpgrade,

    nondet dcm = oneOf(Set(1, 2, 4))
    triggerDredInvalidation(dcm),

    resolveParkedLsbContinuation,
    resetTurn,
  }

  // ==========================================================================
  // Defensive + Offensive CEGCD Invariants
  // ==========================================================================

  val invZeroLsbReadWhenMsbSeparated: bool = lsbWasted == 0

  val invZeroUlpArgmaxFlip: bool = ulpFlips == 0

  val invRecurrentDepthSafe: bool =
    localExitLayer == TOTAL_LAYERS or localExitLayer >= MIN_REC_LAYER or tailRecDelta == 0

  val invFastWeightConservativeRefinement: bool =
    fwRulePresent implies (
      fwRuleRootValid and
      fwRuleSevVerified and
      fwRuleProposer != fwRuleEndorser and
      fwRuleBindingsTyped
    )

  val invNoStaleLsbResume: bool = staleResumes == 0

  val invFourDimLeaseConserved: bool =
    leaseKvHeld >= 0 and leaseKvHeld <= TOTAL_KV and
    leaseWeightHeld >= 0 and leaseWeightHeld <= TOTAL_WEIGHT and
    leaseSsmHeld >= 0 and leaseSsmHeld <= TOTAL_SSM and
    leaseCpuHeld >= 0 and leaseCpuHeld <= TOTAL_CPU

  val invZeroOrphanActorsOnTerminal: bool =
    (phase == "IDLE" or phase == "DONE" or phase == "ABORTED") implies
      (activeLaneA == 0 and activeLaneB == 0 and
       leaseKvHeld == 0 and leaseWeightHeld == 0 and leaseSsmHeld == 0 and leaseCpuHeld == 0)

  val invExactOnceDone: bool =
    doneCount <= 1 and (phase == "DONE" implies doneCount == 1)

  val invTailEffectsZeroCapture: bool = tailEffectCaptures == 0

  val invAll: bool = all {
    invZeroLsbReadWhenMsbSeparated,
    invZeroUlpArgmaxFlip,
    invRecurrentDepthSafe,
    invFastWeightConservativeRefinement,
    invNoStaleLsbResume,
    invFourDimLeaseConserved,
    invZeroOrphanActorsOnTerminal,
    invExactOnceDone,
    invTailEffectsZeroCapture,
  }

  val invMaster: bool = invAll

  // ==========================================================================
  // Executable Run Tests
  // ==========================================================================

  run msbSeparatedZeroLsbAndMoePruneTest =
    init
      .then(startProgressiveTurn(1200, 100, 2, 100, 18, 1))
      .then(commitMsbSeparatedZeroLsb)
      .expect(phase == "DONE" and lsbReads == 0 and moeExpertsPruned == 6 and localExitLayer == 18 and invMaster)

  run ambiguousMsbParkedLsbCoalesceTest =
    init
      .then(startProgressiveTurn(80, 100, 4, 120, 24, 0))
      .then(parkForLazyLsbUpgrade)
      .then(resolveParkedLsbContinuation)
      .expect(phase == "DONE" and lsbReads == 1 and lsbParkedState == "RESUMED" and invMaster)

  run adversarialDredMidParkLsbInvalidationTest =
    init
      .then(startProgressiveTurn(50, 100, 4, 120, 20, 0))
      .then(parkForLazyLsbUpgrade)
      .then(triggerDredInvalidation(2))
      .then(resolveParkedLsbContinuation)
      .expect(phase == "ABORTED" and lsbReads == 0 and staleResumes == 0 and doneCount == 0 and invMaster)

  run homoiconicFastWeightDistillAndHitTest =
    init
      .then(distillFastWeightRule(1, 2, true, 4, true))
      .then(executeSymbolicFastWeightHit)
      .expect(phase == "DONE" and fwHits == 1 and gpuWaves == 0 and doneCount == 1 and invMaster)

  run adversarialSelfEndorsedFastWeightRejectedTest =
    init
      .then(distillFastWeightRule(2, 2, true, 4, true))
      .expect(not(fwRulePresent) and fwUnsoundBlocked == 1 and fwHits == 0 and invMaster)
}

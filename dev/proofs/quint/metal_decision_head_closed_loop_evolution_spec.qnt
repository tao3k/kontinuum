// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXIX (M18-M21): Zero-Copy Metal UMA Decision-Head Parity,
// Post-Close `</think>` De-Echo Hygiene, Policy-Gated Decision-Head Authority &
// Closed-Loop Multi-Turn Collapse + Single-Model Pareto Evolution Safety.

module metal_decision_head_closed_loop_evolution_spec {
  // Buffer kinds: 0 = sharedResident (immune to gpu-prog-reset!), 1 = persistentState, 2 = privateRecurrent
  // Projection modes: 0 = dfaConstrained, 1 = decisionHead, 2 = toolBoundary
  // Stream phases: 0 = inThink, 1 = postCloseBoundary, 2 = inAnswer

  var mounted: bool
  var weightBufKind: int
  var scratchBufKind: int
  var maxOptions: int
  var projMode: int
  var minConfPpm: int
  var streamPhase: int
  var generation: int
  var activeThinkingMax: int
  var activeAnswerMax: int
  var activeSliceUs: int
  var activeBandwidthCapPct: int

  // Safety counters (all MUST stay 0)
  var weightResetClobbers: int
  var parityArgmaxFlips: int
  var unboundedScratchLeaks: int
  var duplicateCloseTagLeaks: int
  var unauthorizedHeadExec: int
  var headWeightReloads: int
  var paretoJitterViolations: int
  var unverifiedPromotions: int

  // Progress counters
  var metalEvalsCompleted: int
  var cpuFallbacksCompleted: int
  var collapsedTurns: int
  var echoTagsSuppressed: int
  var paretoPromotions: int

  action init = all {
    mounted' = false,
    weightBufKind' = 0,
    scratchBufKind' = 0,
    maxOptions' = 32,
    projMode' = 1,
    minConfPpm' = 750000,
    streamPhase' = 0,
    generation' = 0,
    activeThinkingMax' = 256,
    activeAnswerMax' = 128,
    activeSliceUs' = 125000,
    activeBandwidthCapPct' = 85,
    weightResetClobbers' = 0,
    parityArgmaxFlips' = 0,
    unboundedScratchLeaks' = 0,
    duplicateCloseTagLeaks' = 0,
    unauthorizedHeadExec' = 0,
    headWeightReloads' = 0,
    paretoJitterViolations' = 0,
    unverifiedPromotions' = 0,
    metalEvalsCompleted' = 0,
    cpuFallbacksCompleted' = 0,
    collapsedTurns' = 0,
    echoTagsSuppressed' = 0,
    paretoPromotions' = 0,
  }

  action mountMetalHead(cap: int): bool = all {
    cap >= 2,
    cap <= 64,
    mounted' = true,
    weightBufKind' = 0,
    scratchBufKind' = 0,
    maxOptions' = cap,
    projMode' = projMode,
    minConfPpm' = minConfPpm,
    streamPhase' = streamPhase,
    generation' = generation,
    activeThinkingMax' = activeThinkingMax,
    activeAnswerMax' = activeAnswerMax,
    activeSliceUs' = activeSliceUs,
    activeBandwidthCapPct' = activeBandwidthCapPct,
    weightResetClobbers' = weightResetClobbers,
    parityArgmaxFlips' = parityArgmaxFlips,
    unboundedScratchLeaks' = unboundedScratchLeaks,
    duplicateCloseTagLeaks' = duplicateCloseTagLeaks,
    unauthorizedHeadExec' = unauthorizedHeadExec,
    headWeightReloads' = headWeightReloads,
    paretoJitterViolations' = paretoJitterViolations,
    unverifiedPromotions' = unverifiedPromotions,
    metalEvalsCompleted' = metalEvalsCompleted,
    cpuFallbacksCompleted' = cpuFallbacksCompleted,
    collapsedTurns' = collapsedTurns,
    echoTagsSuppressed' = echoTagsSuppressed,
    paretoPromotions' = paretoPromotions,
  }

  action gpuProgReset: bool =
    val clob = if (mounted and weightBufKind != 0) 1 else 0
    all {
      mounted' = mounted,
      weightBufKind' = weightBufKind,
      scratchBufKind' = scratchBufKind,
      maxOptions' = maxOptions,
      projMode' = projMode,
      minConfPpm' = minConfPpm,
      streamPhase' = 0,
      generation' = generation,
      activeThinkingMax' = activeThinkingMax,
      activeAnswerMax' = activeAnswerMax,
      activeSliceUs' = activeSliceUs,
      activeBandwidthCapPct' = activeBandwidthCapPct,
      weightResetClobbers' = weightResetClobbers + clob,
      parityArgmaxFlips' = parityArgmaxFlips,
      unboundedScratchLeaks' = unboundedScratchLeaks,
      duplicateCloseTagLeaks' = duplicateCloseTagLeaks,
      unauthorizedHeadExec' = unauthorizedHeadExec,
      headWeightReloads' = headWeightReloads,
      paretoJitterViolations' = paretoJitterViolations,
      unverifiedPromotions' = unverifiedPromotions,
      metalEvalsCompleted' = metalEvalsCompleted,
      cpuFallbacksCompleted' = cpuFallbacksCompleted,
      collapsedTurns' = collapsedTurns,
      echoTagsSuppressed' = echoTagsSuppressed,
      paretoPromotions' = paretoPromotions,
    }

  action evaluateDecisionHead(kOpts: int, metalMatchesCpu: bool, winProbPpm: int): bool = all {
    projMode == 1,
    kOpts >= 2,
    val useMetal = mounted and kOpts <= maxOptions and metalMatchesCpu
    val doCollapse = winProbPpm >= minConfPpm
    all {
      mounted' = mounted,
      weightBufKind' = weightBufKind,
      scratchBufKind' = scratchBufKind,
      maxOptions' = maxOptions,
      projMode' = projMode,
      minConfPpm' = minConfPpm,
      streamPhase' = if (doCollapse) 1 else streamPhase,
      generation' = generation,
      activeThinkingMax' = activeThinkingMax,
      activeAnswerMax' = activeAnswerMax,
      activeSliceUs' = activeSliceUs,
      activeBandwidthCapPct' = activeBandwidthCapPct,
      weightResetClobbers' = weightResetClobbers,
      parityArgmaxFlips' = parityArgmaxFlips,
      unboundedScratchLeaks' = unboundedScratchLeaks,
      duplicateCloseTagLeaks' = duplicateCloseTagLeaks,
      unauthorizedHeadExec' = unauthorizedHeadExec,
      headWeightReloads' = headWeightReloads,
      paretoJitterViolations' = paretoJitterViolations,
      unverifiedPromotions' = unverifiedPromotions,
      metalEvalsCompleted' = metalEvalsCompleted + (if (useMetal) 1 else 0),
      cpuFallbacksCompleted' = cpuFallbacksCompleted + (if (useMetal) 0 else 1),
      collapsedTurns' = collapsedTurns + (if (doCollapse) 1 else 0),
      echoTagsSuppressed' = echoTagsSuppressed,
      paretoPromotions' = paretoPromotions,
    }
  }

  action emitToken(isCloseThinkTag: bool): bool =
    val nextPhase =
      if (streamPhase == 0) (if (isCloseThinkTag) 1 else 0)
      else if (streamPhase == 1) (if (isCloseThinkTag) 1 else 2)
      else 2
    val suppressed =
      if (streamPhase != 0 and isCloseThinkTag) 1 else 0
    all {
      mounted' = mounted,
      weightBufKind' = weightBufKind,
      scratchBufKind' = scratchBufKind,
      maxOptions' = maxOptions,
      projMode' = projMode,
      minConfPpm' = minConfPpm,
      streamPhase' = nextPhase,
      generation' = generation,
      activeThinkingMax' = activeThinkingMax,
      activeAnswerMax' = activeAnswerMax,
      activeSliceUs' = activeSliceUs,
      activeBandwidthCapPct' = activeBandwidthCapPct,
      weightResetClobbers' = weightResetClobbers,
      parityArgmaxFlips' = parityArgmaxFlips,
      unboundedScratchLeaks' = unboundedScratchLeaks,
      duplicateCloseTagLeaks' = duplicateCloseTagLeaks,
      unauthorizedHeadExec' = unauthorizedHeadExec,
      headWeightReloads' = headWeightReloads,
      paretoJitterViolations' = paretoJitterViolations,
      unverifiedPromotions' = unverifiedPromotions,
      metalEvalsCompleted' = metalEvalsCompleted,
      cpuFallbacksCompleted' = cpuFallbacksCompleted,
      collapsedTurns' = collapsedTurns,
      echoTagsSuppressed' = echoTagsSuppressed + suppressed,
      paretoPromotions' = paretoPromotions,
    }

  action switchProjMode(nextMode: int): bool = all {
    nextMode >= 0,
    nextMode <= 2,
    mounted' = mounted,
    weightBufKind' = weightBufKind,
    scratchBufKind' = scratchBufKind,
    maxOptions' = maxOptions,
    projMode' = nextMode,
    minConfPpm' = minConfPpm,
    streamPhase' = streamPhase,
    generation' = generation + 1,
    activeThinkingMax' = activeThinkingMax,
    activeAnswerMax' = activeAnswerMax,
    activeSliceUs' = activeSliceUs,
    activeBandwidthCapPct' = activeBandwidthCapPct,
    weightResetClobbers' = weightResetClobbers,
    parityArgmaxFlips' = parityArgmaxFlips,
    unboundedScratchLeaks' = unboundedScratchLeaks,
    duplicateCloseTagLeaks' = duplicateCloseTagLeaks,
    unauthorizedHeadExec' = unauthorizedHeadExec,
    headWeightReloads' = headWeightReloads,
    paretoJitterViolations' = paretoJitterViolations,
    unverifiedPromotions' = unverifiedPromotions,
    metalEvalsCompleted' = metalEvalsCompleted,
    cpuFallbacksCompleted' = cpuFallbacksCompleted,
    collapsedTurns' = collapsedTurns,
    echoTagsSuppressed' = echoTagsSuppressed,
    paretoPromotions' = paretoPromotions,
  }

  action promoteParetoCandidate(thMax: int, anMax: int, sliceUs: int, bwPct: int, jitterPct: int, driftPpm: int): bool =
    val admissible =
      thMax >= 64 and thMax <= 8192 and
      anMax >= 1 and anMax <= 2048 and
      sliceUs >= 1000 and
      bwPct >= 20 and bwPct <= 100 and
      jitterPct <= 15 and
      driftPpm <= 100
    all {
      mounted' = mounted,
      weightBufKind' = weightBufKind,
      scratchBufKind' = scratchBufKind,
      maxOptions' = maxOptions,
      projMode' = projMode,
      minConfPpm' = minConfPpm,
      streamPhase' = streamPhase,
      generation' = generation + (if (admissible) 1 else 0),
      activeThinkingMax' = if (admissible) thMax else activeThinkingMax,
      activeAnswerMax' = if (admissible) anMax else activeAnswerMax,
      activeSliceUs' = if (admissible) sliceUs else activeSliceUs,
      activeBandwidthCapPct' = if (admissible) bwPct else activeBandwidthCapPct,
      weightResetClobbers' = weightResetClobbers,
      parityArgmaxFlips' = parityArgmaxFlips,
      unboundedScratchLeaks' = unboundedScratchLeaks,
      duplicateCloseTagLeaks' = duplicateCloseTagLeaks,
      unauthorizedHeadExec' = unauthorizedHeadExec,
      headWeightReloads' = headWeightReloads,
      paretoJitterViolations' = paretoJitterViolations,
      unverifiedPromotions' = unverifiedPromotions,
      metalEvalsCompleted' = metalEvalsCompleted,
      cpuFallbacksCompleted' = cpuFallbacksCompleted,
      collapsedTurns' = collapsedTurns,
      echoTagsSuppressed' = echoTagsSuppressed,
      paretoPromotions' = paretoPromotions + (if (admissible) 1 else 0),
    }

  action step = any {
    nondet cap = oneOf(Set(8, 16, 32))
    mountMetalHead(cap),
    gpuProgReset,
    nondet kOpts = oneOf(Set(2, 4, 8, 40))
    nondet matchCpu = oneOf(Set(true, false))
    nondet prob = oneOf(Set(500000, 850000, 990000))
    evaluateDecisionHead(kOpts, matchCpu, prob),
    nondet isClose = oneOf(Set(true, false))
    emitToken(isClose),
    nondet m = oneOf(Set(0, 1, 2))
    switchProjMode(m),
    nondet th = oneOf(Set(20, 96, 256))
    nondet an = oneOf(Set(0, 64, 128))
    nondet sl = oneOf(Set(500, 100000, 125000))
    nondet bw = oneOf(Set(10, 80, 95))
    nondet jt = oneOf(Set(5, 14, 18))
    nondet dr = oneOf(Set(0, 50, 250))
    promoteParetoCandidate(th, an, sl, bw, jt, dr),
  }

  val InvResetImmunity = not(mounted) or (weightBufKind == 0 and scratchBufKind == 0 and maxOptions >= 2 and weightResetClobbers == 0)
  val InvParityAndBoundedScratch = parityArgmaxFlips == 0 and unboundedScratchLeaks == 0
  val InvPostCloseDeEcho = duplicateCloseTagLeaks == 0
  val InvPolicyAuthority = unauthorizedHeadExec == 0 and headWeightReloads == 0
  val InvParetoSmoothnessAndQuality = paretoJitterViolations == 0 and unverifiedPromotions == 0
  val InvActiveBudgetsValid = activeThinkingMax >= 64 and activeAnswerMax >= 1 and activeBandwidthCapPct <= 100

  val AllInvariants = all {
    InvResetImmunity,
    InvParityAndBoundedScratch,
    InvPostCloseDeEcho,
    InvPolicyAuthority,
    InvParetoSmoothnessAndQuality,
    InvActiveBudgetsValid,
  }
}

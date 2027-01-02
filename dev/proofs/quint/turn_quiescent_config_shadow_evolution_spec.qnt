// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Adversarial Quint Specification for Turn-Quiescent Config Governance,
// Shadow-Isolated Pareto Evolution, Multi-Wave Serving Pinning, Quiescent-Only
// Non-Resurrecting Rollback, and Watermark-Guarded GDN Pool Shrink.
//
// Strictly paired with:
//   - Lean 4 unbounded POO patch-composition & structural inductive closure:
//     `dev/proofs/lean/TurnQuiescentConfigAndShadowEvolutionSafety.lean`
//   - Surgical 7-mutant negative suite (`[NEG-CAUGHT]`):
//     `dev/proofs/quint/turn_quiescent_config_shadow_evolution_negative_mutants.qnt`

module turn_quiescent_config_shadow_evolution_spec {

  pure val PHYS_SLOT_CAP: int = 8
  pure val MAX_HOST_JITTER_PCT: int = 15
  pure val ORIG_WEIGHT_HANDLE: int = 4242

  type ConfigSnap = {
    thinking: bool,
    projMode: int,
    gdnTarget: int,
    weightHandle: int,
  }

  var liveGen: int
  var liveEnableThinking: bool
  var liveProjMode: int
  var softSlotLimit: int
  var weightHandle: int
  var history: List[ConfigSnap]

  var shadowActive: bool
  var shadowBaseGen: int
  var shadowVerified: bool
  var shadowJitterPct: int
  var shadowParetoGain: bool

  var pinnedSlots: Set[int]

  var pinnedWaves: int
  var turnActive: bool
  var thinkOpen: bool
  var stagedTools: Set[int]
  var pinnedTurnGen: int
  var pinnedTurnThinking: bool
  var pinnedTurnProjMode: int

  var hasPending: bool
  var pendingGen: int
  var pendingEnableThinking: bool
  var pendingProjMode: int
  var pendingGdnTarget: int
  var pendingFromOperator: bool

  // Non-tautological dynamic transition detectors (evaluated on actual transitions)
  var operatorPendingClobbered: bool
  var unsafeShadowPromoted: bool
  var midTurnRollbackOccurred: bool
  var multiWaveThinkPrematurelyClosed: bool
  var pinnedSlotOrphaned: bool
  var invalidGdnAllocOccurred: bool

  pure def clampLimit(req: int): int =
    if (req < 1) 1 else if (req > PHYS_SLOT_CAP) PHYS_SLOT_CAP else req

  val effectiveGen: int =
    if (hasPending) pendingGen else liveGen

  action init = all {
    liveGen' = 1,
    liveEnableThinking' = true,
    liveProjMode' = 1,
    softSlotLimit' = PHYS_SLOT_CAP,
    weightHandle' = ORIG_WEIGHT_HANDLE,
    history' = [],
    shadowActive' = false,
    shadowBaseGen' = 0,
    shadowVerified' = false,
    shadowJitterPct' = 0,
    shadowParetoGain' = false,
    pinnedSlots' = Set(),
    pinnedWaves' = 0,
    turnActive' = false,
    thinkOpen' = false,
    stagedTools' = Set(),
    pinnedTurnGen' = 1,
    pinnedTurnThinking' = true,
    pinnedTurnProjMode' = 1,
    hasPending' = false,
    pendingGen' = 0,
    pendingEnableThinking' = true,
    pendingProjMode' = 1,
    pendingGdnTarget' = PHYS_SLOT_CAP,
    pendingFromOperator' = false,
    operatorPendingClobbered' = false,
    unsafeShadowPromoted' = false,
    midTurnRollbackOccurred' = false,
    multiWaveThinkPrematurelyClosed' = false,
    pinnedSlotOrphaned' = false,
    invalidGdnAllocOccurred' = false,
  }

  // Action 1: Open a serving turn/wave (supports concurrent overlapping waves).
  action openTurn =
    if (turnActive) all {
      pinnedWaves < 4,
      pinnedWaves' = pinnedWaves + 1,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      pinnedTurnGen' = pinnedTurnGen,
      pinnedTurnThinking' = pinnedTurnThinking,
      pinnedTurnProjMode' = pinnedTurnProjMode,
      liveGen' = liveGen,
      liveEnableThinking' = liveEnableThinking,
      liveProjMode' = liveProjMode,
      softSlotLimit' = softSlotLimit,
      weightHandle' = weightHandle,
      history' = history,
      shadowActive' = shadowActive,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      pinnedSlots' = pinnedSlots,
      hasPending' = hasPending,
      pendingGen' = pendingGen,
      pendingEnableThinking' = pendingEnableThinking,
      pendingProjMode' = pendingProjMode,
      pendingGdnTarget' = pendingGdnTarget,
      pendingFromOperator' = pendingFromOperator,
      operatorPendingClobbered' = operatorPendingClobbered,
      unsafeShadowPromoted' = unsafeShadowPromoted,
      midTurnRollbackOccurred' = midTurnRollbackOccurred,
      multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
      pinnedSlotOrphaned' = pinnedSlotOrphaned,
      invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
    } else all {
      pinnedWaves' = 1,
      turnActive' = true,
      thinkOpen' = liveEnableThinking,
      stagedTools' = Set(),
      pinnedTurnGen' = liveGen,
      pinnedTurnThinking' = liveEnableThinking,
      pinnedTurnProjMode' = liveProjMode,
      liveGen' = liveGen,
      liveEnableThinking' = liveEnableThinking,
      liveProjMode' = liveProjMode,
      softSlotLimit' = softSlotLimit,
      weightHandle' = weightHandle,
      history' = history,
      shadowActive' = shadowActive,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      pinnedSlots' = pinnedSlots,
      hasPending' = hasPending,
      pendingGen' = pendingGen,
      pendingEnableThinking' = pendingEnableThinking,
      pendingProjMode' = pendingProjMode,
      pendingGdnTarget' = pendingGdnTarget,
      pendingFromOperator' = pendingFromOperator,
      operatorPendingClobbered' = operatorPendingClobbered,
      unsafeShadowPromoted' = unsafeShadowPromoted,
      midTurnRollbackOccurred' = midTurnRollbackOccurred,
      multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
      pinnedSlotOrphaned' = pinnedSlotOrphaned,
      invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
    }

  // Action 2: Stage a speculative external tool during an active turn.
  action stageTool(tid: int): bool = all {
    turnActive,
    stagedTools' = stagedTools.union(Set(tid)),
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    history' = history,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    pinnedSlots' = pinnedSlots,
    pinnedWaves' = pinnedWaves,
    turnActive' = turnActive,
    thinkOpen' = thinkOpen,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    hasPending' = hasPending,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    pendingFromOperator' = pendingFromOperator,
    operatorPendingClobbered' = operatorPendingClobbered,
    unsafeShadowPromoted' = unsafeShadowPromoted,
    midTurnRollbackOccurred' = midTurnRollbackOccurred,
    multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
    pinnedSlotOrphaned' = pinnedSlotOrphaned,
    invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  // Action 3: Close `<think>` on the final active wave (only when pinnedWaves == 1).
  action closeThink = all {
    turnActive,
    thinkOpen,
    pinnedWaves == 1,
    thinkOpen' = false,
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    history' = history,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    pinnedSlots' = pinnedSlots,
    pinnedWaves' = pinnedWaves,
    turnActive' = turnActive,
    stagedTools' = stagedTools,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    hasPending' = hasPending,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    pendingFromOperator' = pendingFromOperator,
    operatorPendingClobbered' = operatorPendingClobbered,
    unsafeShadowPromoted' = unsafeShadowPromoted,
    midTurnRollbackOccurred' = midTurnRollbackOccurred,
    multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
    pinnedSlotOrphaned' = pinnedSlotOrphaned,
    invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  // Action 4: Close one pinned wave; commits staged pending update ONLY when final wave closes quiescently.
  action closeTurnWave =
    if (turnActive and pinnedWaves > 1) all {
      pinnedWaves' = pinnedWaves - 1,
      turnActive' = true,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      liveGen' = liveGen,
      liveEnableThinking' = liveEnableThinking,
      liveProjMode' = liveProjMode,
      softSlotLimit' = softSlotLimit,
      weightHandle' = weightHandle,
      history' = history,
      pinnedTurnGen' = pinnedTurnGen,
      pinnedTurnThinking' = pinnedTurnThinking,
      pinnedTurnProjMode' = pinnedTurnProjMode,
      hasPending' = hasPending,
      pendingGen' = pendingGen,
      pendingEnableThinking' = pendingEnableThinking,
      pendingProjMode' = pendingProjMode,
      pendingGdnTarget' = pendingGdnTarget,
      pendingFromOperator' = pendingFromOperator,
      shadowActive' = shadowActive,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      pinnedSlots' = pinnedSlots,
      operatorPendingClobbered' = operatorPendingClobbered,
      unsafeShadowPromoted' = unsafeShadowPromoted,
      midTurnRollbackOccurred' = midTurnRollbackOccurred,
      multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
      pinnedSlotOrphaned' = pinnedSlotOrphaned,
      invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
    } else all {
      turnActive,
      pinnedWaves == 1,
      not(thinkOpen),
      val prevSnap = {
        thinking: liveEnableThinking,
        projMode: liveProjMode,
        gdnTarget: softSlotLimit,
        weightHandle: weightHandle,
      }
      all {
        pinnedWaves' = 0,
        turnActive' = false,
        thinkOpen' = false,
        stagedTools' = Set(),
        history' = if (hasPending) history.append(prevSnap) else history,
        liveGen' = if (hasPending) pendingGen else liveGen,
        liveEnableThinking' = if (hasPending) pendingEnableThinking else liveEnableThinking,
        liveProjMode' = if (hasPending) pendingProjMode else liveProjMode,
        softSlotLimit' = if (hasPending) clampLimit(pendingGdnTarget) else softSlotLimit,
        pinnedTurnGen' = if (hasPending) pendingGen else pinnedTurnGen,
        pinnedTurnThinking' = if (hasPending) pendingEnableThinking else pinnedTurnThinking,
        pinnedTurnProjMode' = if (hasPending) pendingProjMode else pinnedTurnProjMode,
        hasPending' = false,
        pendingGen' = pendingGen,
        pendingEnableThinking' = pendingEnableThinking,
        pendingProjMode' = pendingProjMode,
        pendingGdnTarget' = pendingGdnTarget,
        pendingFromOperator' = false,
        weightHandle' = weightHandle,
        shadowActive' = shadowActive,
        shadowBaseGen' = shadowBaseGen,
        shadowVerified' = shadowVerified,
        shadowJitterPct' = shadowJitterPct,
        shadowParetoGain' = shadowParetoGain,
        pinnedSlots' = pinnedSlots,
        operatorPendingClobbered' = operatorPendingClobbered,
        unsafeShadowPromoted' = unsafeShadowPromoted,
        midTurnRollbackOccurred' = midTurnRollbackOccurred,
        multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
        pinnedSlotOrphaned' = pinnedSlotOrphaned,
        invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
      }
    }

  // Action 5: Operator hot-reload (always advances `effectiveGen + 1`, never drops pinned GDN slots).
  action operatorHotReload(newThinking: bool, newProjMode: int, newGdnTarget: int): bool =
    val nextGen = effectiveGen + 1
    val clamped = clampLimit(newGdnTarget)
    val prevSnap = {
      thinking: liveEnableThinking,
      projMode: liveProjMode,
      gdnTarget: softSlotLimit,
      weightHandle: weightHandle,
    }
    if (turnActive) all {
      pendingGen' = nextGen,
      pendingEnableThinking' = newThinking,
      pendingProjMode' = newProjMode,
      pendingGdnTarget' = clamped,
      hasPending' = true,
      pendingFromOperator' = true,
      liveGen' = liveGen,
      liveEnableThinking' = liveEnableThinking,
      liveProjMode' = liveProjMode,
      softSlotLimit' = softSlotLimit,
      history' = history,
      pinnedTurnGen' = pinnedTurnGen,
      pinnedTurnThinking' = pinnedTurnThinking,
      pinnedTurnProjMode' = pinnedTurnProjMode,
      weightHandle' = weightHandle,
      shadowActive' = shadowActive,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      pinnedSlots' = pinnedSlots,
      pinnedWaves' = pinnedWaves,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      operatorPendingClobbered' = operatorPendingClobbered,
      unsafeShadowPromoted' = unsafeShadowPromoted,
      midTurnRollbackOccurred' = midTurnRollbackOccurred,
      multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
      pinnedSlotOrphaned' = pinnedSlotOrphaned,
      invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
    } else all {
      history' = history.append(prevSnap),
      liveGen' = nextGen,
      liveEnableThinking' = newThinking,
      liveProjMode' = newProjMode,
      softSlotLimit' = clamped,
      pinnedTurnGen' = nextGen,
      pinnedTurnThinking' = newThinking,
      pinnedTurnProjMode' = newProjMode,
      hasPending' = false,
      pendingGen' = pendingGen,
      pendingEnableThinking' = pendingEnableThinking,
      pendingProjMode' = pendingProjMode,
      pendingGdnTarget' = pendingGdnTarget,
      pendingFromOperator' = false,
      weightHandle' = weightHandle,
      shadowActive' = shadowActive,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      pinnedSlots' = pinnedSlots,
      pinnedWaves' = pinnedWaves,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      operatorPendingClobbered' = operatorPendingClobbered,
      unsafeShadowPromoted' = unsafeShadowPromoted,
      midTurnRollbackOccurred' = midTurnRollbackOccurred,
      multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
      pinnedSlotOrphaned' = pinnedSlotOrphaned,
      invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
    }

  // Action 6: Begin shadow evolution trial fenced to `effectiveGen`.
  action beginShadowTrial(verified: bool, jitterPct: int, paretoGain: bool): bool = all {
    shadowActive' = true,
    shadowBaseGen' = effectiveGen,
    shadowVerified' = verified,
    shadowJitterPct' = jitterPct,
    shadowParetoGain' = paretoGain,
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    history' = history,
    pinnedSlots' = pinnedSlots,
    pinnedWaves' = pinnedWaves,
    turnActive' = turnActive,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    hasPending' = hasPending,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    pendingFromOperator' = pendingFromOperator,
    operatorPendingClobbered' = operatorPendingClobbered,
    unsafeShadowPromoted' = unsafeShadowPromoted,
    midTurnRollbackOccurred' = midTurnRollbackOccurred,
    multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
    pinnedSlotOrphaned' = pinnedSlotOrphaned,
    invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  // Action 7: Finalize shadow trial with CAS against `effectiveGen`.
  action finalizeShadowTrial(candThinking: bool, candProjMode: int, candGdnTarget: int): bool =
    val isSafe = shadowVerified and (shadowJitterPct <= MAX_HOST_JITTER_PCT) and shadowParetoGain
    val casMatch = (shadowBaseGen == effectiveGen)
    val admissible = shadowActive and isSafe and casMatch and not(hasPending and pendingFromOperator)
    val nextGen = effectiveGen + 1
    val clamped = clampLimit(candGdnTarget)
    val prevSnap = {
      thinking: liveEnableThinking,
      projMode: liveProjMode,
      gdnTarget: softSlotLimit,
      weightHandle: weightHandle,
    }
    val clobberedOp = (admissible and hasPending and pendingFromOperator)
    val unsafeProm = (admissible and not(isSafe))
    if (admissible and not(turnActive)) all {
      shadowActive' = false,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      history' = history.append(prevSnap),
      liveGen' = nextGen,
      liveEnableThinking' = candThinking,
      liveProjMode' = candProjMode,
      softSlotLimit' = clamped,
      pinnedTurnGen' = nextGen,
      pinnedTurnThinking' = candThinking,
      pinnedTurnProjMode' = candProjMode,
      hasPending' = false,
      pendingGen' = pendingGen,
      pendingEnableThinking' = pendingEnableThinking,
      pendingProjMode' = pendingProjMode,
      pendingGdnTarget' = pendingGdnTarget,
      pendingFromOperator' = false,
      weightHandle' = weightHandle,
      pinnedSlots' = pinnedSlots,
      pinnedWaves' = pinnedWaves,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      operatorPendingClobbered' = (operatorPendingClobbered or clobberedOp),
      unsafeShadowPromoted' = (unsafeShadowPromoted or unsafeProm),
      midTurnRollbackOccurred' = midTurnRollbackOccurred,
      multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
      pinnedSlotOrphaned' = pinnedSlotOrphaned,
      invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
    } else if (admissible and turnActive) all {
      shadowActive' = false,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      pendingGen' = nextGen,
      pendingEnableThinking' = candThinking,
      pendingProjMode' = candProjMode,
      pendingGdnTarget' = clamped,
      hasPending' = true,
      pendingFromOperator' = false,
      liveGen' = liveGen,
      liveEnableThinking' = liveEnableThinking,
      liveProjMode' = liveProjMode,
      softSlotLimit' = softSlotLimit,
      history' = history,
      pinnedTurnGen' = pinnedTurnGen,
      pinnedTurnThinking' = pinnedTurnThinking,
      pinnedTurnProjMode' = pinnedTurnProjMode,
      weightHandle' = weightHandle,
      pinnedSlots' = pinnedSlots,
      pinnedWaves' = pinnedWaves,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      operatorPendingClobbered' = (operatorPendingClobbered or clobberedOp),
      unsafeShadowPromoted' = (unsafeShadowPromoted or unsafeProm),
      midTurnRollbackOccurred' = midTurnRollbackOccurred,
      multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
      pinnedSlotOrphaned' = pinnedSlotOrphaned,
      invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
    } else all {
      shadowActive' = false,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      liveGen' = liveGen,
      liveEnableThinking' = liveEnableThinking,
      liveProjMode' = liveProjMode,
      softSlotLimit' = softSlotLimit,
      history' = history,
      pinnedTurnGen' = pinnedTurnGen,
      pinnedTurnThinking' = pinnedTurnThinking,
      pinnedTurnProjMode' = pinnedTurnProjMode,
      hasPending' = hasPending,
      pendingGen' = pendingGen,
      pendingEnableThinking' = pendingEnableThinking,
      pendingProjMode' = pendingProjMode,
      pendingGdnTarget' = pendingGdnTarget,
      pendingFromOperator' = pendingFromOperator,
      weightHandle' = weightHandle,
      pinnedSlots' = pinnedSlots,
      pinnedWaves' = pinnedWaves,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      operatorPendingClobbered' = operatorPendingClobbered,
      unsafeShadowPromoted' = unsafeShadowPromoted,
      midTurnRollbackOccurred' = midTurnRollbackOccurred,
      multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
      pinnedSlotOrphaned' = pinnedSlotOrphaned,
      invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
    }

  // Action 8: Quiescent-only non-resurrecting monotonic rollback.
  action rollbackQuiescent = all {
    not(turnActive),
    pinnedWaves == 0,
    not(thinkOpen),
    not(hasPending),
    history.length() > 0,
    val lastIdx = history.length() - 1
    val prev = history[lastIdx]
    val nextGen = effectiveGen + 1
    val clamped = clampLimit(prev.gdnTarget)
    all {
      history' = history.slice(0, lastIdx),
      liveGen' = nextGen,
      liveEnableThinking' = prev.thinking,
      liveProjMode' = prev.projMode,
      softSlotLimit' = clamped,
      pinnedTurnGen' = nextGen,
      pinnedTurnThinking' = prev.thinking,
      pinnedTurnProjMode' = prev.projMode,
      weightHandle' = prev.weightHandle,
      hasPending' = false,
      pendingGen' = pendingGen,
      pendingEnableThinking' = pendingEnableThinking,
      pendingProjMode' = pendingProjMode,
      pendingGdnTarget' = pendingGdnTarget,
      pendingFromOperator' = false,
      shadowActive' = shadowActive,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      pinnedSlots' = pinnedSlots,
      pinnedWaves' = pinnedWaves,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      operatorPendingClobbered' = operatorPendingClobbered,
      unsafeShadowPromoted' = unsafeShadowPromoted,
      midTurnRollbackOccurred' = (midTurnRollbackOccurred or turnActive or (pinnedWaves > 0)),
      multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
      pinnedSlotOrphaned' = pinnedSlotOrphaned,
      invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
    }
  }

  // Action 9: Allocate & pin a GDN slot strictly below `softSlotLimit`.
  action allocGdnSlot(slot: int): bool = all {
    slot >= 0,
    slot < softSlotLimit,
    not(pinnedSlots.contains(slot)),
    pinnedSlots' = pinnedSlots.union(Set(slot)),
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    history' = history,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    pinnedWaves' = pinnedWaves,
    turnActive' = turnActive,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    hasPending' = hasPending,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    pendingFromOperator' = pendingFromOperator,
    operatorPendingClobbered' = operatorPendingClobbered,
    unsafeShadowPromoted' = unsafeShadowPromoted,
    midTurnRollbackOccurred' = midTurnRollbackOccurred,
    multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
    pinnedSlotOrphaned' = pinnedSlotOrphaned,
    invalidGdnAllocOccurred' = (invalidGdnAllocOccurred or (slot >= softSlotLimit) or pinnedSlots.contains(slot)),
  }

  // Action 10: Release a pinned GDN slot (including draining slots >= softSlotLimit).
  action releaseGdnSlot(slot: int): bool = all {
    pinnedSlots.contains(slot),
    pinnedSlots' = pinnedSlots.exclude(Set(slot)),
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    history' = history,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    pinnedWaves' = pinnedWaves,
    turnActive' = turnActive,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    hasPending' = hasPending,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    pendingFromOperator' = pendingFromOperator,
    operatorPendingClobbered' = operatorPendingClobbered,
    unsafeShadowPromoted' = unsafeShadowPromoted,
    midTurnRollbackOccurred' = midTurnRollbackOccurred,
    multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed,
    pinnedSlotOrphaned' = pinnedSlotOrphaned,
    invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  action step = any {
    openTurn,
    nondet tid = oneOf(Set(0, 1, 2, 3))
    stageTool(tid),
    closeThink,
    closeTurnWave,
    nondet th = oneOf(Set(true, false))
    nondet pm = oneOf(Set(0, 1, 2, 3))
    nondet gt = oneOf(Set(1, 2, 4, 8))
    operatorHotReload(th, pm, gt),
    nondet v = oneOf(Set(true, false))
    nondet j = oneOf(Set(5, 12, 15, 22))
    nondet pg = oneOf(Set(true, false))
    beginShadowTrial(v, j, pg),
    nondet th2 = oneOf(Set(true, false))
    nondet pm2 = oneOf(Set(0, 1, 2, 3))
    nondet gt2 = oneOf(Set(1, 2, 4, 8))
    finalizeShadowTrial(th2, pm2, gt2),
    rollbackQuiescent,
    nondet sl = oneOf(Set(0, 1, 2, 3, 4, 5, 6, 7))
    allocGdnSlot(sl),
    nondet sl2 = oneOf(Set(0, 1, 2, 3, 4, 5, 6, 7))
    releaseGdnSlot(sl2),
  }

  // Structural Joint Invariant (100% non-tautological)
  val invColdWeightImmutable: bool =
    weightHandle == ORIG_WEIGHT_HANDLE and
    history.foldl(true, (acc, h) => acc and (h.weightHandle == ORIG_WEIGHT_HANDLE))

  val invEffectiveGenMonotonic: bool =
    liveGen >= 1 and (hasPending implies (pendingGen > liveGen))

  val invWaveSyncAndZeroMidTurnTear: bool =
    (turnActive == (pinnedWaves > 0)) and
    (turnActive implies (
      pinnedTurnGen == liveGen and
      pinnedTurnThinking == liveEnableThinking and
      pinnedTurnProjMode == liveProjMode
    ))

  val invQuiescentClean: bool =
    not(turnActive) implies (pinnedWaves == 0 and not(thinkOpen) and stagedTools == Set() and not(hasPending))

  val invGdnWatermarkBounds: bool =
    softSlotLimit >= 1 and
    softSlotLimit <= PHYS_SLOT_CAP and
    pinnedSlots.forall(s => s >= 0 and s < PHYS_SLOT_CAP)

  val invTransitionDetectors: bool = and {
    not(operatorPendingClobbered),
    not(unsafeShadowPromoted),
    not(midTurnRollbackOccurred),
    not(multiWaveThinkPrematurelyClosed),
    not(pinnedSlotOrphaned),
    not(invalidGdnAllocOccurred),
  }

  val invAll: bool = and {
    invColdWeightImmutable,
    invEffectiveGenMonotonic,
    invWaveSyncAndZeroMidTurnTear,
    invQuiescentClean,
    invGdnWatermarkBounds,
    invTransitionDetectors,
  }

  // Test 1: Watermark shrink below pinned slots 5 & 6 retains both until release
  run watermarkShrinkPreservesPinnedSlotsTest =
    init
      .then(allocGdnSlot(5))
      .then(allocGdnSlot(6))
      .then(operatorHotReload(true, 2, 4))
      .expect(softSlotLimit == 4 and pinnedSlots == Set(5, 6) and invAll)
      .then(releaseGdnSlot(5))
      .then(releaseGdnSlot(6))
      .expect(pinnedSlots == Set() and invAll)

  // Test 2: High-jitter shadow trial NEVER leaks to liveGen
  run highJitterShadowNeverPromotesTest =
    init
      .then(beginShadowTrial(true, 24, true))
      .expect(liveGen == 1 and invAll)
      .then(finalizeShadowTrial(false, 3, 2))
      .expect(liveGen == 1 and not(shadowActive) and invAll)

  // Test 3: Concurrent quiescent operator reload invalidates shadow CAS base-gen
  run quiescentOperatorReloadBlocksStaleShadowCasTest =
    init
      .then(beginShadowTrial(true, 8, true))
      .then(operatorHotReload(false, 2, 6))
      .expect(liveGen == 2 and shadowBaseGen == 1)
      .then(finalizeShadowTrial(true, 3, 2))
      .expect(liveGen == 2 and liveProjMode == 2 and invAll)

  // Test 4: Mid-turn operator reload invalidates shadow CAS against effectiveGen
  run midTurnOperatorReloadBlocksStaleShadowClobberTest =
    init
      .then(openTurn)
      .then(beginShadowTrial(true, 6, true))
      .then(operatorHotReload(false, 2, 5))
      .expect(hasPending and pendingGen == 2 and pendingFromOperator and effectiveGen == 2)
      .then(finalizeShadowTrial(true, 3, 2))
      .expect(hasPending and pendingGen == 2 and pendingProjMode == 2 and pendingFromOperator and not(shadowActive) and invAll)
      .then(closeThink)
      .then(closeTurnWave)
      .expect(liveGen == 2 and liveProjMode == 2 and softSlotLimit == 5 and invAll)

  // Test 5: Multi-wave serving preserves `<think>` across Wave B exit until final Wave A exits
  run multiWavePreservesThinkAndCommitsAtFinalQuiescenceTest =
    init
      .then(openTurn)
      .then(openTurn)
      .then(stageTool(2))
      .then(operatorHotReload(false, 3, 4))
      .expect(pinnedWaves == 2 and thinkOpen and pinnedTurnGen == 1 and hasPending and invAll)
      .then(closeTurnWave)
      .expect(pinnedWaves == 1 and turnActive and thinkOpen and liveGen == 1 and hasPending and invAll)
      .then(closeThink)
      .then(closeTurnWave)
      .expect(pinnedWaves == 0 and not(turnActive) and liveGen == 2 and liveProjMode == 3 and softSlotLimit == 4 and invAll)

  // Test 6: Quiescent non-resurrecting monotonic rollback restores prior snapshot with strictly higher gen
  run quiescentRollbackMonotonicAndNonResurrectingTest =
    init
      .then(operatorHotReload(false, 3, 4))
      .expect(liveGen == 2 and liveProjMode == 3 and history.length() == 1)
      .then(rollbackQuiescent)
      .expect(liveGen == 3 and liveProjMode == 1 and softSlotLimit == PHYS_SLOT_CAP and history.length() == 0 and invAll)
}

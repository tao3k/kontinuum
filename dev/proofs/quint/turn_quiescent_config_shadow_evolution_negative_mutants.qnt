// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Surgical 7-Mutant Red-Blue Negative Verification Suite for
// Turn-Quiescent Config Governance, Shadow-Isolated Pareto Evolution,
// Multi-Wave Serving Pinning, Quiescent-Only Rollback, and GDN Watermark Shrink.
//
// Every mutant isolates ONE single injected fault and MUST BOTH:
//   1. Pass `quint typecheck` cleanly (zero false-positive type/syntax rejections), AND
//   2. Trigger an explicit `[violation]` under `quint run` (`NEG_MUTANTS_CAUGHT=7/7`).

// ── Mutant 1: Mid-turn rollback tears active pinned serving wave ──────────────
module neg_mid_turn_rollback_tears_pinned_wave {
  var liveGen: int
  var pinnedWaves: int
  var turnActive: bool
  var pinnedTurnGen: int
  var historyLen: int

  action init = all {
    liveGen' = 2,
    pinnedWaves' = 0,
    turnActive' = false,
    pinnedTurnGen' = 2,
    historyLen' = 1,
  }

  action openTurn = all {
    pinnedWaves' = pinnedWaves + 1,
    turnActive' = true,
    pinnedTurnGen' = if (turnActive) pinnedTurnGen else liveGen,
    liveGen' = liveGen,
    historyLen' = historyLen,
  }

  // FAULT: omits `not(turnActive)` / `pinnedWaves == 0` guard during rollback!
  action buggyRollback = all {
    historyLen > 0,
    liveGen' = liveGen + 1,
    historyLen' = historyLen - 1,
    pinnedWaves' = pinnedWaves,
    turnActive' = turnActive,
    pinnedTurnGen' = pinnedTurnGen,
  }

  action step = any { openTurn, buggyRollback }

  val invNoMidTurnTear: bool =
    turnActive implies (pinnedTurnGen == liveGen)
}

// ── Mutant 2: Shadow CAS compares against `liveGen` instead of `effectiveGen` ─
module neg_stale_shadow_clobbers_midturn_operator_pending {
  var liveGen: int
  var turnActive: bool
  var hasPending: bool
  var pendingGen: int
  var pendingFromOperator: bool
  var shadowActive: bool
  var shadowBaseGen: int
  var operatorPendingClobbered: bool

  val effectiveGen: int = if (hasPending) pendingGen else liveGen

  action init = all {
    liveGen' = 1,
    turnActive' = true,
    hasPending' = false,
    pendingGen' = 0,
    pendingFromOperator' = false,
    shadowActive' = false,
    shadowBaseGen' = 0,
    operatorPendingClobbered' = false,
  }

  action beginShadow = all {
    not(shadowActive),
    shadowActive' = true,
    shadowBaseGen' = liveGen,
    liveGen' = liveGen,
    turnActive' = turnActive,
    hasPending' = hasPending,
    pendingGen' = pendingGen,
    pendingFromOperator' = pendingFromOperator,
    operatorPendingClobbered' = operatorPendingClobbered,
  }

  action operatorMidTurnReload = all {
    turnActive,
    hasPending' = true,
    pendingGen' = effectiveGen + 1,
    pendingFromOperator' = true,
    liveGen' = liveGen,
    turnActive' = turnActive,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    operatorPendingClobbered' = operatorPendingClobbered,
  }

  // FAULT: checks `shadowBaseGen == liveGen` instead of `shadowBaseGen == effectiveGen`!
  action buggyFinalizeShadow = all {
    shadowActive,
    shadowBaseGen == liveGen,
    val clob = (hasPending and pendingFromOperator and (shadowBaseGen < effectiveGen))
    all {
      shadowActive' = false,
      hasPending' = true,
      pendingGen' = effectiveGen + 1,
      pendingFromOperator' = false,
      operatorPendingClobbered' = (operatorPendingClobbered or clob),
      liveGen' = liveGen,
      turnActive' = turnActive,
      shadowBaseGen' = shadowBaseGen,
    }
  }

  action step = any { beginShadow, operatorMidTurnReload, buggyFinalizeShadow }

  val invOperatorPendingPreserved: bool = not(operatorPendingClobbered)
}

// ── Mutant 3: Wave B exit prematurely closes `<think>` while Wave A active ────
module neg_premature_think_close_on_multi_wave_exit {
  var pinnedWaves: int
  var thinkOpen: bool
  var multiWaveThinkClosedPrematurely: bool

  action init = all {
    pinnedWaves' = 0,
    thinkOpen' = false,
    multiWaveThinkClosedPrematurely' = false,
  }

  action openWave = all {
    pinnedWaves < 4,
    pinnedWaves' = pinnedWaves + 1,
    thinkOpen' = if (pinnedWaves == 0) true else thinkOpen,
    multiWaveThinkClosedPrematurely' = multiWaveThinkClosedPrematurely,
  }

  // FAULT: unconditionally closes `<think>` even when `pinnedWaves > 1`!
  action buggyCloseWave = all {
    pinnedWaves > 0,
    val badClose = (pinnedWaves > 1 and thinkOpen)
    all {
      pinnedWaves' = pinnedWaves - 1,
      thinkOpen' = false,
      multiWaveThinkClosedPrematurely' = (multiWaveThinkClosedPrematurely or badClose),
    }
  }

  action step = any { openWave, buggyCloseWave }

  val invMultiWaveThinkIntact: bool = not(multiWaveThinkClosedPrematurely)
}

// ── Mutant 4: Hot-reload directly mutates live config during active turn ──────
module neg_hot_reload_tears_active_turn {
  var liveGen: int
  var liveThinking: bool
  var turnActive: bool
  var pinnedTurnGen: int
  var pinnedTurnThinking: bool

  action init = all {
    liveGen' = 1,
    liveThinking' = true,
    turnActive' = false,
    pinnedTurnGen' = 1,
    pinnedTurnThinking' = true,
  }

  action openTurn = all {
    not(turnActive),
    turnActive' = true,
    pinnedTurnGen' = liveGen,
    pinnedTurnThinking' = liveThinking,
    liveGen' = liveGen,
    liveThinking' = liveThinking,
  }

  // FAULT: bypasses `if (turnActive) stagePending` and mutates live head mid-turn!
  action buggyHotReload = all {
    liveGen' = liveGen + 1,
    liveThinking' = not(liveThinking),
    turnActive' = turnActive,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
  }

  action step = any { openTurn, buggyHotReload }

  val invZeroMidTurnTear: bool =
    turnActive implies (pinnedTurnGen == liveGen and pinnedTurnThinking == liveThinking)
}

// ── Mutant 5: High-jitter (> 15%) shadow candidate promotes to live ───────────
module neg_high_jitter_shadow_promotes {
  pure val MAX_HOST_JITTER_PCT: int = 15

  var shadowActive: bool
  var shadowJitterPct: int
  var unsafeShadowPromoted: bool

  action init = all {
    shadowActive' = false,
    shadowJitterPct' = 0,
    unsafeShadowPromoted' = false,
  }

  action beginHighJitterShadow = all {
    not(shadowActive),
    shadowActive' = true,
    shadowJitterPct' = 24,
    unsafeShadowPromoted' = unsafeShadowPromoted,
  }

  // FAULT: omits `shadowJitterPct <= MAX_HOST_JITTER_PCT` check!
  action buggyPromoteShadow = all {
    shadowActive,
    shadowActive' = false,
    shadowJitterPct' = shadowJitterPct,
    unsafeShadowPromoted' = (unsafeShadowPromoted or (shadowJitterPct > MAX_HOST_JITTER_PCT)),
  }

  action step = any { beginHighJitterShadow, buggyPromoteShadow }

  val invNoUnsafeShadowPromotion: bool = not(unsafeShadowPromoted)
}

// ── Mutant 6: Watermark shrink truncates/orphans already-pinned GDN slots ─────
module neg_watermark_shrink_orphans_pinned_slot {
  var softSlotLimit: int
  var pinnedSlots: Set[int]
  var pinnedSlotOrphaned: bool

  action init = all {
    softSlotLimit' = 8,
    pinnedSlots' = Set(5, 6),
    pinnedSlotOrphaned' = false,
  }

  // FAULT: shrinks `softSlotLimit` to 4 AND evicts/orphans pinned slots >= 4!
  action buggyShrink = all {
    softSlotLimit > 4,
    val surviving = pinnedSlots.filter(s => s < 4)
    val lost = not(pinnedSlots.subseteq(surviving))
    all {
      softSlotLimit' = 4,
      pinnedSlots' = surviving,
      pinnedSlotOrphaned' = (pinnedSlotOrphaned or lost),
    }
  }

  action step = buggyShrink

  val invNoOrphanedPinnedSlots: bool = not(pinnedSlotOrphaned)
}

// ── Mutant 7: GDN slot allocator ignores `softSlotLimit` / overwrites pinned ──
module neg_gdn_alloc_exceeds_soft_limit_or_overwrites {
  var softSlotLimit: int
  var pinnedSlots: Set[int]
  var invalidAllocOccurred: bool

  action init = all {
    softSlotLimit' = 4,
    pinnedSlots' = Set(2),
    invalidAllocOccurred' = false,
  }

  // FAULT: allocates slot 5 (>= softSlotLimit) or overwrites slot 2 (already pinned)!
  action buggyAlloc(slot: int): bool = all {
    slot >= 0,
    slot < 8,
    val bad = (slot >= softSlotLimit or pinnedSlots.contains(slot))
    all {
      pinnedSlots' = pinnedSlots.union(Set(slot)),
      softSlotLimit' = softSlotLimit,
      invalidAllocOccurred' = (invalidAllocOccurred or bad),
    }
  }

  action step = {
    nondet s = oneOf(Set(2, 5))
    buggyAlloc(s)
  }

  val invAllocWithinSoftAndDisjoint: bool = not(invalidAllocOccurred)
}

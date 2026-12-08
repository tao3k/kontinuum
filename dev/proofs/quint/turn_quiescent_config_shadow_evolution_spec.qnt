// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXX (Cross-Plane Defect M22: M12 x M15 x M16 x M18 x M19 x M20 x M21):
// Adversarial Quint specification for:
//   - M22a: Watermark-guarded GDN pool shrink vs pinned refcounted Metal slots
//   - M22b: Shadow-isolated Pareto Evolution + base-generation CAS promotion
//   - M22c: Turn-quiescent config pinning across open <think> & staged external tools
//   - M22d: Pillar-1 graduated L0 slab zero-mutex fast exit

module turn_quiescent_config_shadow_evolution_spec {

  pure val PHYS_SLOT_CAP: int = 8
  pure val MAX_HOST_JITTER_PCT: int = 15
  pure val ORIG_WEIGHT_HANDLE: int = 4242

  var liveGen: int
  var liveEnableThinking: bool
  var liveProjMode: int
  var softSlotLimit: int
  var weightHandle: int
  var weightReloads: int

  var shadowActive: bool
  var shadowBaseGen: int
  var shadowVerified: bool
  var shadowJitterPct: int
  var shadowParetoGain: bool
  var unverifiedTrialTrafficLeaks: int
  var rollbackCorruptions: int

  var pinnedSlots: Set[int]
  var orphanedPinnedSlots: int
  var liveSlotOverwrites: int

  var turnActive: bool
  var thinkOpen: bool
  var stagedTools: Set[int]
  var pinnedTurnGen: int
  var pinnedTurnThinking: bool
  var pinnedTurnProjMode: int
  var pendingGen: int
  var pendingEnableThinking: bool
  var pendingProjMode: int
  var pendingGdnTarget: int
  var hasPending: bool
  var midTurnPolicyTears: int

  var graduatedSlot: bool
  var graduatedFastHits: int
  var graduatedMutexAcquires: int

  pure def clampLimit(req: int): int =
    if (req < 1) 1 else if (req > PHYS_SLOT_CAP) PHYS_SLOT_CAP else req

  action init = all {
    liveGen' = 1,
    liveEnableThinking' = true,
    liveProjMode' = 1,
    softSlotLimit' = PHYS_SLOT_CAP,
    weightHandle' = ORIG_WEIGHT_HANDLE,
    weightReloads' = 0,
    shadowActive' = false,
    shadowBaseGen' = 0,
    shadowVerified' = false,
    shadowJitterPct' = 0,
    shadowParetoGain' = false,
    unverifiedTrialTrafficLeaks' = 0,
    rollbackCorruptions' = 0,
    pinnedSlots' = Set(),
    orphanedPinnedSlots' = 0,
    liveSlotOverwrites' = 0,
    turnActive' = false,
    thinkOpen' = false,
    stagedTools' = Set(),
    pinnedTurnGen' = 1,
    pinnedTurnThinking' = true,
    pinnedTurnProjMode' = 1,
    pendingGen' = 0,
    pendingEnableThinking' = true,
    pendingProjMode' = 1,
    pendingGdnTarget' = PHYS_SLOT_CAP,
    hasPending' = false,
    midTurnPolicyTears' = 0,
    graduatedSlot' = false,
    graduatedFastHits' = 0,
    graduatedMutexAcquires' = 0,
  }

  action openTurn = all {
    not(turnActive),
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
    weightReloads' = weightReloads,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
    rollbackCorruptions' = rollbackCorruptions,
    pinnedSlots' = pinnedSlots,
    orphanedPinnedSlots' = orphanedPinnedSlots,
    liveSlotOverwrites' = liveSlotOverwrites,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    hasPending' = hasPending,
    midTurnPolicyTears' = midTurnPolicyTears,
    graduatedSlot' = graduatedSlot,
    graduatedFastHits' = graduatedFastHits,
    graduatedMutexAcquires' = graduatedMutexAcquires,
  }

  action stageTool(tid: int): bool = all {
    turnActive,
    stagedTools' = stagedTools.union(Set(tid)),
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    weightReloads' = weightReloads,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
    rollbackCorruptions' = rollbackCorruptions,
    pinnedSlots' = pinnedSlots,
    orphanedPinnedSlots' = orphanedPinnedSlots,
    liveSlotOverwrites' = liveSlotOverwrites,
    turnActive' = turnActive,
    thinkOpen' = thinkOpen,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    hasPending' = hasPending,
    midTurnPolicyTears' = midTurnPolicyTears,
    graduatedSlot' = graduatedSlot,
    graduatedFastHits' = graduatedFastHits,
    graduatedMutexAcquires' = graduatedMutexAcquires,
  }

  action closeThink = all {
    turnActive,
    thinkOpen,
    thinkOpen' = false,
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    weightReloads' = weightReloads,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
    rollbackCorruptions' = rollbackCorruptions,
    pinnedSlots' = pinnedSlots,
    orphanedPinnedSlots' = orphanedPinnedSlots,
    liveSlotOverwrites' = liveSlotOverwrites,
    turnActive' = turnActive,
    stagedTools' = stagedTools,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    hasPending' = hasPending,
    midTurnPolicyTears' = midTurnPolicyTears,
    graduatedSlot' = graduatedSlot,
    graduatedFastHits' = graduatedFastHits,
    graduatedMutexAcquires' = graduatedMutexAcquires,
  }

  action closeTurnQuiescent = all {
    turnActive,
    not(thinkOpen),
    turnActive' = false,
    thinkOpen' = false,
    stagedTools' = Set(),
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
    weightHandle' = weightHandle,
    weightReloads' = weightReloads,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
    rollbackCorruptions' = rollbackCorruptions,
    pinnedSlots' = pinnedSlots,
    orphanedPinnedSlots' = orphanedPinnedSlots,
    liveSlotOverwrites' = liveSlotOverwrites,
    midTurnPolicyTears' = midTurnPolicyTears,
    graduatedSlot' = graduatedSlot,
    graduatedFastHits' = graduatedFastHits,
    graduatedMutexAcquires' = graduatedMutexAcquires,
  }

  action operatorHotReload(newThinking: bool, newProjMode: int, newGdnTarget: int): bool =
    val nextGen = liveGen + 1
    val clamped = clampLimit(newGdnTarget)
    if (turnActive) all {
      pendingGen' = nextGen,
      pendingEnableThinking' = newThinking,
      pendingProjMode' = newProjMode,
      pendingGdnTarget' = clamped,
      hasPending' = true,
      liveGen' = liveGen,
      liveEnableThinking' = liveEnableThinking,
      liveProjMode' = liveProjMode,
      softSlotLimit' = softSlotLimit,
      pinnedTurnGen' = pinnedTurnGen,
      pinnedTurnThinking' = pinnedTurnThinking,
      pinnedTurnProjMode' = pinnedTurnProjMode,
      weightHandle' = weightHandle,
      weightReloads' = weightReloads,
      shadowActive' = shadowActive,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
      rollbackCorruptions' = rollbackCorruptions,
      pinnedSlots' = pinnedSlots,
      orphanedPinnedSlots' = orphanedPinnedSlots,
      liveSlotOverwrites' = liveSlotOverwrites,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      midTurnPolicyTears' = midTurnPolicyTears,
      graduatedSlot' = graduatedSlot,
      graduatedFastHits' = graduatedFastHits,
      graduatedMutexAcquires' = graduatedMutexAcquires,
    } else all {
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
      weightHandle' = weightHandle,
      weightReloads' = weightReloads,
      shadowActive' = shadowActive,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
      unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
      rollbackCorruptions' = rollbackCorruptions,
      pinnedSlots' = pinnedSlots,
      orphanedPinnedSlots' = orphanedPinnedSlots,
      liveSlotOverwrites' = liveSlotOverwrites,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      midTurnPolicyTears' = midTurnPolicyTears,
      graduatedSlot' = graduatedSlot,
      graduatedFastHits' = graduatedFastHits,
      graduatedMutexAcquires' = graduatedMutexAcquires,
    }

  action beginShadowTrial(verified: bool, jitterPct: int, paretoGain: bool): bool = all {
    shadowActive' = true,
    shadowBaseGen' = liveGen,
    shadowVerified' = verified,
    shadowJitterPct' = jitterPct,
    shadowParetoGain' = paretoGain,
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    weightReloads' = weightReloads,
    unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
    rollbackCorruptions' = rollbackCorruptions,
    pinnedSlots' = pinnedSlots,
    orphanedPinnedSlots' = orphanedPinnedSlots,
    liveSlotOverwrites' = liveSlotOverwrites,
    turnActive' = turnActive,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    hasPending' = hasPending,
    midTurnPolicyTears' = midTurnPolicyTears,
    graduatedSlot' = graduatedSlot,
    graduatedFastHits' = graduatedFastHits,
    graduatedMutexAcquires' = graduatedMutexAcquires,
  }

  action finalizeShadowTrial(candThinking: bool, candProjMode: int, candGdnTarget: int): bool =
    val admissible =
      shadowActive and shadowVerified and (shadowJitterPct <= MAX_HOST_JITTER_PCT) and
      shadowParetoGain and (shadowBaseGen == liveGen)
    val nextGen = liveGen + 1
    val clamped = clampLimit(candGdnTarget)
    if (admissible and not(turnActive)) all {
      shadowActive' = false,
      shadowBaseGen' = shadowBaseGen,
      shadowVerified' = shadowVerified,
      shadowJitterPct' = shadowJitterPct,
      shadowParetoGain' = shadowParetoGain,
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
      weightHandle' = weightHandle,
      weightReloads' = weightReloads,
      unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
      rollbackCorruptions' = rollbackCorruptions,
      pinnedSlots' = pinnedSlots,
      orphanedPinnedSlots' = orphanedPinnedSlots,
      liveSlotOverwrites' = liveSlotOverwrites,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      midTurnPolicyTears' = midTurnPolicyTears,
      graduatedSlot' = graduatedSlot,
      graduatedFastHits' = graduatedFastHits,
      graduatedMutexAcquires' = graduatedMutexAcquires,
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
      liveGen' = liveGen,
      liveEnableThinking' = liveEnableThinking,
      liveProjMode' = liveProjMode,
      softSlotLimit' = softSlotLimit,
      pinnedTurnGen' = pinnedTurnGen,
      pinnedTurnThinking' = pinnedTurnThinking,
      pinnedTurnProjMode' = pinnedTurnProjMode,
      weightHandle' = weightHandle,
      weightReloads' = weightReloads,
      unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
      rollbackCorruptions' = rollbackCorruptions,
      pinnedSlots' = pinnedSlots,
      orphanedPinnedSlots' = orphanedPinnedSlots,
      liveSlotOverwrites' = liveSlotOverwrites,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      midTurnPolicyTears' = midTurnPolicyTears,
      graduatedSlot' = graduatedSlot,
      graduatedFastHits' = graduatedFastHits,
      graduatedMutexAcquires' = graduatedMutexAcquires,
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
      pinnedTurnGen' = pinnedTurnGen,
      pinnedTurnThinking' = pinnedTurnThinking,
      pinnedTurnProjMode' = pinnedTurnProjMode,
      hasPending' = hasPending,
      pendingGen' = pendingGen,
      pendingEnableThinking' = pendingEnableThinking,
      pendingProjMode' = pendingProjMode,
      pendingGdnTarget' = pendingGdnTarget,
      weightHandle' = weightHandle,
      weightReloads' = weightReloads,
      unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
      rollbackCorruptions' = rollbackCorruptions,
      pinnedSlots' = pinnedSlots,
      orphanedPinnedSlots' = orphanedPinnedSlots,
      liveSlotOverwrites' = liveSlotOverwrites,
      turnActive' = turnActive,
      thinkOpen' = thinkOpen,
      stagedTools' = stagedTools,
      midTurnPolicyTears' = midTurnPolicyTears,
      graduatedSlot' = graduatedSlot,
      graduatedFastHits' = graduatedFastHits,
      graduatedMutexAcquires' = graduatedMutexAcquires,
    }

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
    weightReloads' = weightReloads,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
    rollbackCorruptions' = rollbackCorruptions,
    orphanedPinnedSlots' = orphanedPinnedSlots,
    liveSlotOverwrites' = liveSlotOverwrites,
    turnActive' = turnActive,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    hasPending' = hasPending,
    midTurnPolicyTears' = midTurnPolicyTears,
    graduatedSlot' = graduatedSlot,
    graduatedFastHits' = graduatedFastHits,
    graduatedMutexAcquires' = graduatedMutexAcquires,
  }

  action releaseGdnSlot(slot: int): bool = all {
    pinnedSlots.contains(slot),
    pinnedSlots' = pinnedSlots.exclude(Set(slot)),
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    weightReloads' = weightReloads,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
    rollbackCorruptions' = rollbackCorruptions,
    orphanedPinnedSlots' = orphanedPinnedSlots,
    liveSlotOverwrites' = liveSlotOverwrites,
    turnActive' = turnActive,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    hasPending' = hasPending,
    midTurnPolicyTears' = midTurnPolicyTears,
    graduatedSlot' = graduatedSlot,
    graduatedFastHits' = graduatedFastHits,
    graduatedMutexAcquires' = graduatedMutexAcquires,
  }

  action graduateAndFastHit = all {
    graduatedSlot' = true,
    graduatedFastHits' = graduatedFastHits + 1,
    graduatedMutexAcquires' = graduatedMutexAcquires,
    liveGen' = liveGen,
    liveEnableThinking' = liveEnableThinking,
    liveProjMode' = liveProjMode,
    softSlotLimit' = softSlotLimit,
    weightHandle' = weightHandle,
    weightReloads' = weightReloads,
    shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen,
    shadowVerified' = shadowVerified,
    shadowJitterPct' = shadowJitterPct,
    shadowParetoGain' = shadowParetoGain,
    unverifiedTrialTrafficLeaks' = unverifiedTrialTrafficLeaks,
    rollbackCorruptions' = rollbackCorruptions,
    pinnedSlots' = pinnedSlots,
    orphanedPinnedSlots' = orphanedPinnedSlots,
    liveSlotOverwrites' = liveSlotOverwrites,
    turnActive' = turnActive,
    thinkOpen' = thinkOpen,
    stagedTools' = stagedTools,
    pinnedTurnGen' = pinnedTurnGen,
    pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode,
    pendingGen' = pendingGen,
    pendingEnableThinking' = pendingEnableThinking,
    pendingProjMode' = pendingProjMode,
    pendingGdnTarget' = pendingGdnTarget,
    hasPending' = hasPending,
    midTurnPolicyTears' = midTurnPolicyTears,
  }

  action step = any {
    openTurn,
    nondet tid = oneOf(Set(0, 1, 2, 3))
    stageTool(tid),
    closeThink,
    closeTurnQuiescent,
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
    nondet sl = oneOf(Set(0, 1, 2, 3, 4, 5, 6, 7))
    allocGdnSlot(sl),
    nondet sl2 = oneOf(Set(0, 1, 2, 3, 4, 5, 6, 7))
    releaseGdnSlot(sl2),
    graduateAndFastHit,
  }

  val invAll: bool = and {
    weightHandle == ORIG_WEIGHT_HANDLE,
    weightReloads == 0,
    unverifiedTrialTrafficLeaks == 0,
    rollbackCorruptions == 0,
    orphanedPinnedSlots == 0,
    liveSlotOverwrites == 0,
    midTurnPolicyTears == 0,
    graduatedMutexAcquires == 0,
    softSlotLimit >= 1,
    softSlotLimit <= PHYS_SLOT_CAP,
    pinnedSlots.forall(s => s >= 0 and s < PHYS_SLOT_CAP),
    not(turnActive) implies (not(thinkOpen) and stagedTools == Set()),
  }

  // Adversarial Test 1 (M22a): Shrinking gdn-snapshot-slots below pinned slots 5 & 6 preserves both until release
  run testM22aWatermarkShrinkPreservesPinnedSlots =
    init
      .then(allocGdnSlot(5))
      .then(allocGdnSlot(6))
      .then(operatorHotReload(true, 2, 4))
      .expect(softSlotLimit == 4 and pinnedSlots == Set(5, 6) and orphanedPinnedSlots == 0)
      .then(releaseGdnSlot(5))
      .then(releaseGdnSlot(6))
      .expect(pinnedSlots == Set() and invAll)

  // Adversarial Test 2 (M22b): High-jitter shadow trial NEVER leaks to liveGen
  run testM22bHighJitterShadowNeverLeaks =
    init
      .then(beginShadowTrial(true, 24, true))
      .expect(liveGen == 1 and unverifiedTrialTrafficLeaks == 0)
      .then(finalizeShadowTrial(false, 3, 2))
      .expect(liveGen == 1 and not(shadowActive) and invAll)

  // Adversarial Test 3 (M22b): Concurrent operator reload invalidates shadow CAS base-gen
  run testM22bConcurrentOperatorReloadBlocksStaleShadowCas =
    init
      .then(beginShadowTrial(true, 8, true))
      .then(operatorHotReload(false, 2, 6))
      .expect(liveGen == 2 and shadowBaseGen == 1)
      .then(finalizeShadowTrial(true, 3, 2))
      .expect(liveGen == 2 and liveProjMode == 2 and rollbackCorruptions == 0 and invAll)

  // Adversarial Test 4 (M22c): Mid-turn hot-reload stages pending without tearing active <think> or staged tools
  run testM22cMidTurnHotReloadStagesPendingUntilQuiescent =
    init
      .then(openTurn)
      .then(stageTool(2))
      .then(operatorHotReload(false, 3, 4))
      .expect(pinnedTurnGen == 1 and pinnedTurnThinking == true and hasPending == true and midTurnPolicyTears == 0)
      .then(closeThink)
      .then(closeTurnQuiescent)
      .expect(liveGen == 2 and liveEnableThinking == false and liveProjMode == 3 and softSlotLimit == 4 and not(hasPending) and invAll)

  // Adversarial Test 5 (M22b+M22c): Admissible shadow trial promoted during open turn stages cleanly until quiescent boundary
  run testM22bcShadowPromotionDuringOpenTurnDefersToQuiescent =
    init
      .then(openTurn)
      .then(beginShadowTrial(true, 7, true))
      .then(finalizeShadowTrial(false, 2, 3))
      .expect(liveGen == 1 and pinnedTurnGen == 1 and hasPending == true)
      .then(closeThink)
      .then(closeTurnQuiescent)
      .expect(liveGen == 2 and liveProjMode == 2 and softSlotLimit == 3 and invAll)

  // Adversarial Test 6 (M22d): Graduated L0 slab hits incur zero mutex acquisitions
  run testM22dGraduatedFastHitZeroMutex =
    init
      .then(graduateAndFastHit)
      .then(graduateAndFastHit)
      .expect(graduatedFastHits == 2 and graduatedMutexAcquires == 0 and invAll)
}

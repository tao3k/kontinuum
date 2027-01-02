// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/TurnQuiescentConfigShadowSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Turn-Quiescent Config Evolution.

module turn_quiescent_config_shadow_evolution_adversarial {
  import turn_quiescent_config_shadow_evolution_spec.* from "./turn_quiescent_config_shadow_evolution_spec"

  action faultMidTurnLiveGenTear: bool = all {
    turnActive,
    liveGen' = (liveGen + 1),
    liveEnableThinking' = liveEnableThinking, liveProjMode' = liveProjMode, softSlotLimit' = softSlotLimit, weightHandle' = weightHandle, history' = history, shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen, shadowVerified' = shadowVerified, shadowJitterPct' = shadowJitterPct, shadowParetoGain' = shadowParetoGain, pinnedSlots' = pinnedSlots, pinnedWaves' = pinnedWaves,
    turnActive' = turnActive, thinkOpen' = thinkOpen, stagedTools' = stagedTools, pinnedTurnGen' = pinnedTurnGen, pinnedTurnThinking' = pinnedTurnThinking, pinnedTurnProjMode' = pinnedTurnProjMode,
    hasPending' = hasPending, pendingGen' = pendingGen, pendingEnableThinking' = pendingEnableThinking, pendingProjMode' = pendingProjMode, pendingGdnTarget' = pendingGdnTarget, pendingFromOperator' = pendingFromOperator,
    operatorPendingClobbered' = operatorPendingClobbered, unsafeShadowPromoted' = unsafeShadowPromoted, midTurnRollbackOccurred' = midTurnRollbackOccurred, multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed, pinnedSlotOrphaned' = pinnedSlotOrphaned, invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  action faultOperatorPendingClobber: bool = all {
    hasPending,
    pendingFromOperator,
    operatorPendingClobbered' = true,
    liveGen' = liveGen, liveEnableThinking' = liveEnableThinking, liveProjMode' = liveProjMode, softSlotLimit' = softSlotLimit, weightHandle' = weightHandle, history' = history,
    shadowActive' = shadowActive, shadowBaseGen' = shadowBaseGen, shadowVerified' = shadowVerified, shadowJitterPct' = shadowJitterPct, shadowParetoGain' = shadowParetoGain, pinnedSlots' = pinnedSlots,
    pinnedWaves' = pinnedWaves, turnActive' = turnActive, thinkOpen' = thinkOpen, stagedTools' = stagedTools, pinnedTurnGen' = pinnedTurnGen, pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode, hasPending' = hasPending, pendingGen' = pendingGen, pendingEnableThinking' = pendingEnableThinking, pendingProjMode' = pendingProjMode, pendingGdnTarget' = pendingGdnTarget,
    pendingFromOperator' = pendingFromOperator, unsafeShadowPromoted' = unsafeShadowPromoted, midTurnRollbackOccurred' = midTurnRollbackOccurred, multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed, pinnedSlotOrphaned' = pinnedSlotOrphaned, invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  action faultUnsafeShadowPromote: bool = all {
    shadowActive,
    unsafeShadowPromoted' = true,
    liveGen' = liveGen, liveEnableThinking' = liveEnableThinking, liveProjMode' = liveProjMode, softSlotLimit' = softSlotLimit, weightHandle' = weightHandle, history' = history,
    shadowActive' = shadowActive, shadowBaseGen' = shadowBaseGen, shadowVerified' = shadowVerified, shadowJitterPct' = shadowJitterPct, shadowParetoGain' = shadowParetoGain, pinnedSlots' = pinnedSlots,
    pinnedWaves' = pinnedWaves, turnActive' = turnActive, thinkOpen' = thinkOpen, stagedTools' = stagedTools, pinnedTurnGen' = pinnedTurnGen, pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode, hasPending' = hasPending, pendingGen' = pendingGen, pendingEnableThinking' = pendingEnableThinking, pendingProjMode' = pendingProjMode, pendingGdnTarget' = pendingGdnTarget,
    pendingFromOperator' = pendingFromOperator, operatorPendingClobbered' = operatorPendingClobbered, midTurnRollbackOccurred' = midTurnRollbackOccurred, multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed, pinnedSlotOrphaned' = pinnedSlotOrphaned, invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  action faultMidTurnRollback: bool = all {
    turnActive,
    midTurnRollbackOccurred' = true,
    liveGen' = liveGen, liveEnableThinking' = liveEnableThinking, liveProjMode' = liveProjMode, softSlotLimit' = softSlotLimit, weightHandle' = weightHandle, history' = history,
    shadowActive' = shadowActive, shadowBaseGen' = shadowBaseGen, shadowVerified' = shadowVerified, shadowJitterPct' = shadowJitterPct, shadowParetoGain' = shadowParetoGain, pinnedSlots' = pinnedSlots,
    pinnedWaves' = pinnedWaves, turnActive' = turnActive, thinkOpen' = thinkOpen, stagedTools' = stagedTools, pinnedTurnGen' = pinnedTurnGen, pinnedTurnThinking' = pinnedTurnThinking,
    pinnedTurnProjMode' = pinnedTurnProjMode, hasPending' = hasPending, pendingGen' = pendingGen, pendingEnableThinking' = pendingEnableThinking, pendingProjMode' = pendingProjMode, pendingGdnTarget' = pendingGdnTarget,
    pendingFromOperator' = pendingFromOperator, operatorPendingClobbered' = operatorPendingClobbered, unsafeShadowPromoted' = unsafeShadowPromoted, multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed, pinnedSlotOrphaned' = pinnedSlotOrphaned, invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  action faultPrematureThinkClose: bool = all {
    (pinnedWaves > 1),
    thinkOpen' = false,
    multiWaveThinkPrematurelyClosed' = true,
    liveGen' = liveGen, liveEnableThinking' = liveEnableThinking, liveProjMode' = liveProjMode, softSlotLimit' = softSlotLimit, weightHandle' = weightHandle, history' = history,
    shadowActive' = shadowActive, shadowBaseGen' = shadowBaseGen, shadowVerified' = shadowVerified, shadowJitterPct' = shadowJitterPct, shadowParetoGain' = shadowParetoGain, pinnedSlots' = pinnedSlots,
    pinnedWaves' = pinnedWaves, turnActive' = turnActive, stagedTools' = stagedTools, pinnedTurnGen' = pinnedTurnGen, pinnedTurnThinking' = pinnedTurnThinking, pinnedTurnProjMode' = pinnedTurnProjMode,
    hasPending' = hasPending, pendingGen' = pendingGen, pendingEnableThinking' = pendingEnableThinking, pendingProjMode' = pendingProjMode, pendingGdnTarget' = pendingGdnTarget, pendingFromOperator' = pendingFromOperator,
    operatorPendingClobbered' = operatorPendingClobbered, unsafeShadowPromoted' = unsafeShadowPromoted, midTurnRollbackOccurred' = midTurnRollbackOccurred, pinnedSlotOrphaned' = pinnedSlotOrphaned, invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  action faultWatermarkExceedsCap: bool = all {
    softSlotLimit' = (PHYS_SLOT_CAP + 1),
    liveGen' = liveGen, liveEnableThinking' = liveEnableThinking, liveProjMode' = liveProjMode, weightHandle' = weightHandle, history' = history, shadowActive' = shadowActive,
    shadowBaseGen' = shadowBaseGen, shadowVerified' = shadowVerified, shadowJitterPct' = shadowJitterPct, shadowParetoGain' = shadowParetoGain, pinnedSlots' = pinnedSlots, pinnedWaves' = pinnedWaves,
    turnActive' = turnActive, thinkOpen' = thinkOpen, stagedTools' = stagedTools, pinnedTurnGen' = pinnedTurnGen, pinnedTurnThinking' = pinnedTurnThinking, pinnedTurnProjMode' = pinnedTurnProjMode,
    hasPending' = hasPending, pendingGen' = pendingGen, pendingEnableThinking' = pendingEnableThinking, pendingProjMode' = pendingProjMode, pendingGdnTarget' = pendingGdnTarget, pendingFromOperator' = pendingFromOperator,
    operatorPendingClobbered' = operatorPendingClobbered, unsafeShadowPromoted' = unsafeShadowPromoted, midTurnRollbackOccurred' = midTurnRollbackOccurred, multiWaveThinkPrematurelyClosed' = multiWaveThinkPrematurelyClosed, pinnedSlotOrphaned' = pinnedSlotOrphaned, invalidGdnAllocOccurred' = invalidGdnAllocOccurred,
  }

  run turnQuiescentMultiWaveLifecycleTest =
    init
      .then(openTurn)
      .then(openTurn)
      .then(stageTool(1))
      .then(beginShadowTrial(true, 5, true))
      .then(operatorHotReload(false, 2, 4))
      .then(finalizeShadowTrial(true, 3, 2))
      .then(closeTurnWave)
      .then(closeThink)
      .then(closeTurnWave)
      .then(rollbackQuiescent)
      .expect(and {
    invAll,
    (liveGen == 3),
    not(turnActive),
    not(hasPending)
  })

  run faultMidTurnLiveGenTearRefutedTest =
    init
      .then(openTurn)
      .then(faultMidTurnLiveGenTear)
      .expect(not(invAll))

  run faultOperatorPendingClobberRefutedTest =
    init
      .then(openTurn)
      .then(operatorHotReload(false, 2, 4))
      .then(faultOperatorPendingClobber)
      .expect(not(invAll))

  run faultUnsafeShadowPromoteRefutedTest =
    init
      .then(beginShadowTrial(true, 24, true))
      .then(faultUnsafeShadowPromote)
      .expect(not(invAll))

  run faultMidTurnRollbackRefutedTest =
    init
      .then(openTurn)
      .then(faultMidTurnRollback)
      .expect(not(invAll))

  run faultPrematureThinkCloseRefutedTest =
    init
      .then(openTurn)
      .then(openTurn)
      .then(faultPrematureThinkClose)
      .expect(not(invAll))

  run faultWatermarkExceedsCapRefutedTest =
    init
      .then(faultWatermarkExceedsCap)
      .expect(not(invAll))
}

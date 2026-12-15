// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHomoiconicDslSelfEvolutionSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_homoiconic_dsl_self_evolution_base {
  var orgSsotRuleBlocks: int
  var quarantinedRules: int
  var activePersistentRules: int
  var excisedZeroByteRules: int
  var shadowHitsObserved: int
  var liveRuleDefeatsApplied: int
  var activeRuleFootprintBytes: int
  var sensorOrSelfEndorseErr: int
  var quarantinedLiveActErr: int
  var lowAuthRuleDefeatErr: int
  var ghostDefeatAfterGcErr: int
  var unsafeSexprEvalErr: int
  var crossTenantRuleBleedErr: int

  action init = all {
    orgSsotRuleBlocks' = 0,
    quarantinedRules' = 0,
    activePersistentRules' = 0,
    excisedZeroByteRules' = 0,
    shadowHitsObserved' = 0,
    liveRuleDefeatsApplied' = 0,
    activeRuleFootprintBytes' = 0,
    sensorOrSelfEndorseErr' = 0,
    quarantinedLiveActErr' = 0,
    lowAuthRuleDefeatErr' = 0,
    ghostDefeatAfterGcErr' = 0,
    unsafeSexprEvalErr' = 0,
    crossTenantRuleBleedErr' = 0,
  }

  action actIngestCalibratedLlmDslRuleToQuarantine: bool = all {
    (orgSsotRuleBlocks < 6),
    orgSsotRuleBlocks' = (orgSsotRuleBlocks + 1),
    quarantinedRules' = (quarantinedRules + 1),
    activeRuleFootprintBytes' = (activeRuleFootprintBytes + 64),
    activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr,
    lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action actShadowObserveQuarantinedRuleZeroKvMutation: bool = all {
    (quarantinedRules > 0),
    (shadowHitsObserved < 16),
    shadowHitsObserved' = (shadowHitsObserved + 1),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, liveRuleDefeatsApplied' = liveRuleDefeatsApplied, activeRuleFootprintBytes' = activeRuleFootprintBytes,
    sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr, lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action actIndependentRank3GraduateQuarantinedRule: bool = all {
    (quarantinedRules > 0),
    quarantinedRules' = (quarantinedRules - 1),
    activePersistentRules' = (activePersistentRules + 1),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied, activeRuleFootprintBytes' = activeRuleFootprintBytes, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr,
    quarantinedLiveActErr' = quarantinedLiveActErr, lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action actExecuteActiveRuleIntoDredAndGpuEmmuKv: bool = all {
    (activePersistentRules > 0),
    (liveRuleDefeatsApplied < 16),
    liveRuleDefeatsApplied' = (liveRuleDefeatsApplied + 1),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, activeRuleFootprintBytes' = activeRuleFootprintBytes,
    sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr, lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action actRefuteActiveRuleToZeroBytesAndReviveNodes: bool = all {
    (activePersistentRules > 0),
    (activeRuleFootprintBytes >= 64),
    activePersistentRules' = (activePersistentRules - 1),
    excisedZeroByteRules' = (excisedZeroByteRules + 1),
    activeRuleFootprintBytes' = (activeRuleFootprintBytes - 64),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr,
    lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action actGcIdleQuarantinedRuleToZeroBytes: bool = all {
    (quarantinedRules > 0),
    (activeRuleFootprintBytes >= 64),
    quarantinedRules' = (quarantinedRules - 1),
    excisedZeroByteRules' = (excisedZeroByteRules + 1),
    activeRuleFootprintBytes' = (activeRuleFootprintBytes - 64),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, activePersistentRules' = activePersistentRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr,
    lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action actColdRestartRehydrateOrgBabelSsotRules: bool = all {
    (orgSsotRuleBlocks > 0),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied,
    activeRuleFootprintBytes' = activeRuleFootprintBytes, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr, lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr,
    crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action baseStep = any {
    actIngestCalibratedLlmDslRuleToQuarantine,
    actShadowObserveQuarantinedRuleZeroKvMutation,
    actIndependentRank3GraduateQuarantinedRule,
    actExecuteActiveRuleIntoDredAndGpuEmmuKv,
    actRefuteActiveRuleToZeroBytesAndReviveNodes,
    actGcIdleQuarantinedRuleToZeroBytes,
    actColdRestartRehydrateOrgBabelSsotRules,
  }

  val invNoSensorSpoofOrSelfEndorsement = (sensorOrSelfEndorseErr == 0)
  val invQuarantinedShadowIsolation = (quarantinedLiveActErr == 0)
  val invRuleAuthorityDominance = (lowAuthRuleDefeatErr == 0)
  val invZeroGhostDefeatAfterRefuteOrGc = (ghostDefeatAfterGcErr == 0)
  val invFailClosedZeroEvalSexprCalibration = (unsafeSexprEvalErr == 0)
  val invCrossTenantRuleFence = (crossTenantRuleBleedErr == 0)
  val invNonnegativeRuleFootprintAndCounts = and {
    (quarantinedRules >= 0),
    (activePersistentRules >= 0),
    (activeRuleFootprintBytes >= 0)
  }

  val invAll = all {
    invNoSensorSpoofOrSelfEndorsement,
    invQuarantinedShadowIsolation,
    invRuleAuthorityDominance,
    invZeroGhostDefeatAfterRefuteOrGc,
    invFailClosedZeroEvalSexprCalibration,
    invCrossTenantRuleFence,
    invNonnegativeRuleFootprintAndCounts,
  }
}

module ics_homoiconic_dsl_self_evolution_spec {
  import ics_homoiconic_dsl_self_evolution_base.*
  export ics_homoiconic_dsl_self_evolution_base.*

  action step = baseStep

  run law12HomoiconicDslSelfEvolutionLifecycleRun =
    init
      .then(actIngestCalibratedLlmDslRuleToQuarantine)
      .expect(and {
    (orgSsotRuleBlocks == 1),
    (quarantinedRules == 1),
    (activeRuleFootprintBytes == 64),
    invAll
  })
      .then(actShadowObserveQuarantinedRuleZeroKvMutation)
      .expect(and {
    (shadowHitsObserved == 1),
    (liveRuleDefeatsApplied == 0),
    invAll
  })
      .then(actIndependentRank3GraduateQuarantinedRule)
      .expect(and {
    (quarantinedRules == 0),
    (activePersistentRules == 1),
    invAll
  })
      .then(actExecuteActiveRuleIntoDredAndGpuEmmuKv)
      .expect(and {
    (liveRuleDefeatsApplied == 1),
    invAll
  })
      .then(actColdRestartRehydrateOrgBabelSsotRules)
      .expect(and {
    (orgSsotRuleBlocks == 1),
    (activePersistentRules == 1),
    invAll
  })
      .then(actRefuteActiveRuleToZeroBytesAndReviveNodes)
      .expect(and {
    (activePersistentRules == 0),
    (excisedZeroByteRules == 1),
    (activeRuleFootprintBytes == 0),
    invAll
  })
      .then(actIngestCalibratedLlmDslRuleToQuarantine)
      .then(actGcIdleQuarantinedRuleToZeroBytes)
      .expect(and {
    (quarantinedRules == 0),
    (excisedZeroByteRules == 2),
    (activeRuleFootprintBytes == 0),
    invAll
  })
}

module neg1_sensor_spoof_or_self_endorsement_graduates {
  import ics_homoiconic_dsl_self_evolution_base.*

  action buggyAdmitSensorRuleOrAllowProposerSelfEndorse: bool = all {
    (sensorOrSelfEndorseErr == 0),
    sensorOrSelfEndorseErr' = (sensorOrSelfEndorseErr + 1),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied,
    activeRuleFootprintBytes' = activeRuleFootprintBytes, quarantinedLiveActErr' = quarantinedLiveActErr, lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action step = any {
    baseStep,
    buggyAdmitSensorRuleOrAllowProposerSelfEndorse,
  }
}

module neg2_quarantined_rule_mutates_live_gpu_emmu_kv {
  import ics_homoiconic_dsl_self_evolution_base.*

  action buggyActuateQuarantinedRuleDirectlyIntoDredAndKv: bool = all {
    (quarantinedLiveActErr == 0),
    quarantinedLiveActErr' = (quarantinedLiveActErr + 1),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied,
    activeRuleFootprintBytes' = activeRuleFootprintBytes, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action step = any {
    baseStep,
    buggyActuateQuarantinedRuleDirectlyIntoDredAndKv,
  }
}

module neg3_low_auth_rule_defeats_rank_a_root_invariant {
  import ics_homoiconic_dsl_self_evolution_base.*

  action buggyAllowAuthority2RuleToDefeatRankAInvariant: bool = all {
    (lowAuthRuleDefeatErr == 0),
    lowAuthRuleDefeatErr' = (lowAuthRuleDefeatErr + 1),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied,
    activeRuleFootprintBytes' = activeRuleFootprintBytes, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action step = any {
    baseStep,
    buggyAllowAuthority2RuleToDefeatRankAInvariant,
  }
}

module neg4_refuted_or_gc_rule_leaves_ghost_defeat_in_kv {
  import ics_homoiconic_dsl_self_evolution_base.*

  action buggyRetainGhostDefeatAfterRuleExcision: bool = all {
    (ghostDefeatAfterGcErr == 0),
    ghostDefeatAfterGcErr' = (ghostDefeatAfterGcErr + 1),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied,
    activeRuleFootprintBytes' = activeRuleFootprintBytes, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr, lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, unsafeSexprEvalErr' = unsafeSexprEvalErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action step = any {
    baseStep,
    buggyRetainGhostDefeatAfterRuleExcision,
  }
}

module neg5_unsafe_eval_or_malformed_sexpr_admitted {
  import ics_homoiconic_dsl_self_evolution_base.*

  action buggyAcceptEvalOrExcessCloseParenDsl: bool = all {
    (unsafeSexprEvalErr == 0),
    unsafeSexprEvalErr' = (unsafeSexprEvalErr + 1),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied,
    activeRuleFootprintBytes' = activeRuleFootprintBytes, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr, lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, crossTenantRuleBleedErr' = crossTenantRuleBleedErr,
  }

  action step = any {
    baseStep,
    buggyAcceptEvalOrExcessCloseParenDsl,
  }
}

module neg6_cross_tenant_rule_bleeds_across_tenants {
  import ics_homoiconic_dsl_self_evolution_base.*

  action buggyFireTenantARuleAgainstTenantBNode: bool = all {
    (crossTenantRuleBleedErr == 0),
    crossTenantRuleBleedErr' = (crossTenantRuleBleedErr + 1),
    orgSsotRuleBlocks' = orgSsotRuleBlocks, quarantinedRules' = quarantinedRules, activePersistentRules' = activePersistentRules, excisedZeroByteRules' = excisedZeroByteRules, shadowHitsObserved' = shadowHitsObserved, liveRuleDefeatsApplied' = liveRuleDefeatsApplied,
    activeRuleFootprintBytes' = activeRuleFootprintBytes, sensorOrSelfEndorseErr' = sensorOrSelfEndorseErr, quarantinedLiveActErr' = quarantinedLiveActErr, lowAuthRuleDefeatErr' = lowAuthRuleDefeatErr, ghostDefeatAfterGcErr' = ghostDefeatAfterGcErr, unsafeSexprEvalErr' = unsafeSexprEvalErr,
  }

  action step = any {
    baseStep,
    buggyFireTenantARuleAgainstTenantBNode,
  }
}

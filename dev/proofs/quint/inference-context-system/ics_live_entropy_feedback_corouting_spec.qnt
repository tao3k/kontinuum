// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsLiveEntropyFeedbackCoRoutingSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_live_entropy_feedback_corouting_base {
  pure val SPIKE_MB = 3500
  pure val NAN_FALLBACK_MB = 16000
  pure val VPB_ORG_MUL = 200
  pure val VPB_SLC_MUL = 135
  pure val VPB_COLD_MUL = 100
  pure val ZOMBIE_W_SLC = 3
  pure val HEAVY_W_COLD = 35

  var gpuWaves: int
  var lastSeenWaves: int
  var lastWaveNb: int
  var lastEntropyMb: int
  var lastWaveNan: bool
  var govRank: int
  var callerFloorRank: int
  var effectiveRank: int
  var gpuBufsAllocated: int
  var closed: bool
  var prefillLeakErr: int
  var staleFeedbackErr: int
  var nanSnapErr: int
  var zombieDispErr: int

  action init = all {
    gpuWaves' = 0,
    lastSeenWaves' = 0,
    lastWaveNb' = 0,
    lastEntropyMb' = 3500,
    lastWaveNan' = false,
    govRank' = 2,
    callerFloorRank' = 0,
    effectiveRank' = 2,
    gpuBufsAllocated' = 3,
    closed' = false,
    prefillLeakErr' = 0,
    staleFeedbackErr' = 0,
    nanSnapErr' = 0,
    zombieDispErr' = 0,
  }

  action actPrefillChunk: bool = all {
    not(closed),
    lastWaveNb' = 0,
    gpuWaves' = gpuWaves, lastSeenWaves' = lastSeenWaves, lastEntropyMb' = lastEntropyMb, lastWaveNan' = lastWaveNan, govRank' = govRank, callerFloorRank' = callerFloorRank,
    effectiveRank' = effectiveRank, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, prefillLeakErr' = prefillLeakErr, staleFeedbackErr' = staleFeedbackErr, nanSnapErr' = nanSnapErr,
    zombieDispErr' = zombieDispErr,
  }

  action actDecodeCalmWave: bool = all {
    not(closed),
    gpuWaves' = (gpuWaves + 1),
    lastWaveNb' = 16384,
    lastEntropyMb' = 600,
    lastWaveNan' = false,
    lastSeenWaves' = lastSeenWaves, govRank' = govRank, callerFloorRank' = callerFloorRank, effectiveRank' = effectiveRank, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed,
    prefillLeakErr' = prefillLeakErr, staleFeedbackErr' = staleFeedbackErr, nanSnapErr' = nanSnapErr, zombieDispErr' = zombieDispErr,
  }

  action actDecodeNanWave: bool = all {
    not(closed),
    gpuWaves' = (gpuWaves + 1),
    lastWaveNb' = 16384,
    lastEntropyMb' = NAN_FALLBACK_MB,
    lastWaveNan' = true,
    lastSeenWaves' = lastSeenWaves, govRank' = govRank, callerFloorRank' = callerFloorRank, effectiveRank' = effectiveRank, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed,
    prefillLeakErr' = prefillLeakErr, staleFeedbackErr' = staleFeedbackErr, nanSnapErr' = nanSnapErr, zombieDispErr' = zombieDispErr,
  }

  action actPollFeedback: bool = all {
    not(closed),
    (gpuWaves > lastSeenWaves),
    lastSeenWaves' = gpuWaves,
    govRank' = (if ((lastEntropyMb > SPIKE_MB)) 2 else (if ((govRank > 0)) (govRank - 1) else 0)),
    effectiveRank' = (if ((callerFloorRank >= (if ((lastEntropyMb > SPIKE_MB)) 2 else (if ((govRank > 0)) (govRank - 1) else 0)))) callerFloorRank else (if ((lastEntropyMb > SPIKE_MB)) 2 else (if ((govRank > 0)) (govRank - 1) else 0))),
    nanSnapErr' = (if ((lastWaveNan and (lastEntropyMb <= SPIKE_MB))) (nanSnapErr + 1) else nanSnapErr),
    gpuWaves' = gpuWaves, lastWaveNb' = lastWaveNb, lastEntropyMb' = lastEntropyMb, lastWaveNan' = lastWaveNan, callerFloorRank' = callerFloorRank, gpuBufsAllocated' = gpuBufsAllocated,
    closed' = closed, prefillLeakErr' = prefillLeakErr, staleFeedbackErr' = staleFeedbackErr, zombieDispErr' = zombieDispErr,
  }

  action actSkippedOp20Poll: bool = all {
    not(closed),
    (gpuWaves == lastSeenWaves),
    gpuWaves' = gpuWaves, lastSeenWaves' = lastSeenWaves, lastWaveNb' = lastWaveNb, lastEntropyMb' = lastEntropyMb, lastWaveNan' = lastWaveNan, govRank' = govRank,
    callerFloorRank' = callerFloorRank, effectiveRank' = effectiveRank, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, prefillLeakErr' = prefillLeakErr, staleFeedbackErr' = staleFeedbackErr,
    nanSnapErr' = nanSnapErr, zombieDispErr' = zombieDispErr,
  }

  action actVpbCoRouteSelect: bool = all {
    not(closed),
    zombieDispErr' = (if ((((ZOMBIE_W_SLC * VPB_SLC_MUL) + 200) >= ((HEAVY_W_COLD * VPB_COLD_MUL) + 200))) (zombieDispErr + 1) else zombieDispErr),
    gpuWaves' = gpuWaves, lastSeenWaves' = lastSeenWaves, lastWaveNb' = lastWaveNb, lastEntropyMb' = lastEntropyMb, lastWaveNan' = lastWaveNan, govRank' = govRank,
    callerFloorRank' = callerFloorRank, effectiveRank' = effectiveRank, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, prefillLeakErr' = prefillLeakErr, staleFeedbackErr' = staleFeedbackErr,
    nanSnapErr' = nanSnapErr,
  }

  action actCloseSensor: bool = all {
    not(closed),
    closed' = true,
    gpuBufsAllocated' = 0,
    gpuWaves' = gpuWaves, lastSeenWaves' = lastSeenWaves, lastWaveNb' = lastWaveNb, lastEntropyMb' = lastEntropyMb, lastWaveNan' = lastWaveNan, govRank' = govRank,
    callerFloorRank' = callerFloorRank, effectiveRank' = effectiveRank, prefillLeakErr' = prefillLeakErr, staleFeedbackErr' = staleFeedbackErr, nanSnapErr' = nanSnapErr, zombieDispErr' = zombieDispErr,
  }

  action baseStep = any {
    actPrefillChunk,
    actDecodeCalmWave,
    actDecodeNanWave,
    actPollFeedback,
    actSkippedOp20Poll,
    actVpbCoRouteSelect,
    actCloseSensor,
  }

  val invZeroSafetyViolations = and {
    (prefillLeakErr == 0),
    (staleFeedbackErr == 0),
    (nanSnapErr == 0),
    (zombieDispErr == 0)
  }
  val invMonotonicWaveNonce = (lastSeenWaves <= gpuWaves)
  val invCallerFloorMonotonic = (effectiveRank >= callerFloorRank)
  val invClosedFreesAllGpuBufs = (closed implies (gpuBufsAllocated == 0))

  val invAll = all {
    invZeroSafetyViolations,
    invMonotonicWaveNonce,
    invCallerFloorMonotonic,
    invClosedFreesAllGpuBufs,
  }
}

module ics_live_entropy_feedback_corouting_spec {
  import ics_live_entropy_feedback_corouting_base.*
  export ics_live_entropy_feedback_corouting_base.*

  action step = baseStep

  run liveEntropyFeedbackLifecycleTest =
    init
      .then(actPrefillChunk)
      .expect(and {
    (lastWaveNb == 0),
    (gpuWaves == 0),
    invAll
  })
      .then(actDecodeCalmWave)
      .expect(and {
    (gpuWaves == 1),
    (lastEntropyMb == 600),
    invAll
  })
      .then(actPollFeedback)
      .expect(and {
    (lastSeenWaves == 1),
    (govRank == 1),
    invAll
  })
      .then(actSkippedOp20Poll)
      .expect(and {
    (lastSeenWaves == 1),
    (staleFeedbackErr == 0),
    invAll
  })
      .then(actVpbCoRouteSelect)
      .expect(and {
    (zombieDispErr == 0),
    invAll
  })
      .then(actDecodeNanWave)
      .expect(and {
    (lastEntropyMb == 16000),
    invAll
  })
      .then(actPollFeedback)
      .expect(and {
    (govRank == 2),
    (nanSnapErr == 0),
    invAll
  })
      .then(actCloseSensor)
      .expect(and {
    closed,
    (gpuBufsAllocated == 0),
    invAll
  })
}

module neg1_emit_sensor_on_prefill {
  import ics_live_entropy_feedback_corouting_base.*

  action buggyEmitSensorDuringPrefill: bool = all {
    not(closed),
    lastWaveNb' = 16384,
    prefillLeakErr' = (prefillLeakErr + 1),
    gpuWaves' = gpuWaves, lastSeenWaves' = lastSeenWaves, lastEntropyMb' = lastEntropyMb, lastWaveNan' = lastWaveNan, govRank' = govRank, callerFloorRank' = callerFloorRank,
    effectiveRank' = effectiveRank, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, staleFeedbackErr' = staleFeedbackErr, nanSnapErr' = nanSnapErr, zombieDispErr' = zombieDispErr,
  }

  action step = any {
    baseStep,
    buggyEmitSensorDuringPrefill,
  }
}

module neg2_inject_stale_wave_entropy {
  import ics_live_entropy_feedback_corouting_base.*

  action buggyPollWithoutNonceCheck: bool = all {
    not(closed),
    (gpuWaves == lastSeenWaves),
    staleFeedbackErr' = (staleFeedbackErr + 1),
    gpuWaves' = gpuWaves, lastSeenWaves' = lastSeenWaves, lastWaveNb' = lastWaveNb, lastEntropyMb' = lastEntropyMb, lastWaveNan' = lastWaveNan, govRank' = govRank,
    callerFloorRank' = callerFloorRank, effectiveRank' = effectiveRank, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, prefillLeakErr' = prefillLeakErr, nanSnapErr' = nanSnapErr,
    zombieDispErr' = zombieDispErr,
  }

  action step = any {
    baseStep,
    buggyPollWithoutNonceCheck,
  }
}

module neg3_additive_zombie_slc_displacement {
  import ics_live_entropy_feedback_corouting_base.*

  action buggyLegacyAdditiveBoost: bool = all {
    not(closed),
    zombieDispErr' = (if ((((4000 + ZOMBIE_W_SLC) + 2) >= (HEAVY_W_COLD + 2))) (zombieDispErr + 1) else zombieDispErr),
    gpuWaves' = gpuWaves, lastSeenWaves' = lastSeenWaves, lastWaveNb' = lastWaveNb, lastEntropyMb' = lastEntropyMb, lastWaveNan' = lastWaveNan, govRank' = govRank,
    callerFloorRank' = callerFloorRank, effectiveRank' = effectiveRank, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, prefillLeakErr' = prefillLeakErr, staleFeedbackErr' = staleFeedbackErr,
    nanSnapErr' = nanSnapErr,
  }

  action step = any {
    baseStep,
    buggyLegacyAdditiveBoost,
  }
}

module neg4_ignore_nan_fail_closed {
  import ics_live_entropy_feedback_corouting_base.*

  action buggyTreatNanAsCalm: bool = all {
    not(closed),
    lastWaveNan' = true,
    lastEntropyMb' = 0,
    nanSnapErr' = (nanSnapErr + 1),
    gpuWaves' = gpuWaves, lastSeenWaves' = lastSeenWaves, lastWaveNb' = lastWaveNb, govRank' = govRank, callerFloorRank' = callerFloorRank, effectiveRank' = effectiveRank,
    gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, prefillLeakErr' = prefillLeakErr, staleFeedbackErr' = staleFeedbackErr, zombieDispErr' = zombieDispErr,
  }

  action step = any {
    baseStep,
    buggyTreatNanAsCalm,
  }
}

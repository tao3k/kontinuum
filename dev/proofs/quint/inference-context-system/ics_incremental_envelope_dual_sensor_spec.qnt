// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsIncrementalEnvelopeDualSensorSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_incremental_envelope_dual_sensor_base {
  pure val SPIKE_MB = 3500

  var pos0: int
  var indexedNKv: int
  var curPrefixEp: int
  var envPrefixEp: int
  var curWriteEp: int
  var envWriteEp: int
  var fullBuilds: int
  var incrBuilds: int
  var logitWave: int
  var lastLogitWave: int
  var pendingLogitMb: int
  var prunerWave: int
  var lastPrunerWave: int
  var pendingPrunerMb: int
  var liveHValid: bool
  var liveHEwmaMb: int
  var coldProbesBlocked: int
  var prefixOverwriteBypassErr: int
  var partialBlockSkipErr: int
  var staleDualSensorErr: int
  var highSurprisalColdProbeErr: int

  action init = all {
    pos0' = 2575,
    indexedNKv' = 0,
    curPrefixEp' = 1,
    envPrefixEp' = 0,
    curWriteEp' = 1,
    envWriteEp' = 0,
    fullBuilds' = 0,
    incrBuilds' = 0,
    logitWave' = 0,
    lastLogitWave' = 0,
    pendingLogitMb' = 0,
    prunerWave' = 0,
    lastPrunerWave' = 0,
    pendingPrunerMb' = 4500,
    liveHValid' = false,
    liveHEwmaMb' = 0,
    coldProbesBlocked' = 0,
    prefixOverwriteBypassErr' = 0,
    partialBlockSkipErr' = 0,
    staleDualSensorErr' = 0,
    highSurprisalColdProbeErr' = 0,
  }

  action actSyncEnvelopes: bool = all {
    (pos0 >= 32),
    indexedNKv' = ((pos0 / 32) * 32),
    envPrefixEp' = curPrefixEp,
    envWriteEp' = curWriteEp,
    fullBuilds' = (if (((indexedNKv < 32) or ((envPrefixEp != curPrefixEp) or (indexedNKv > pos0)))) (fullBuilds + 1) else fullBuilds),
    incrBuilds' = (if (((indexedNKv >= 32) and ((envPrefixEp == curPrefixEp) and ((indexedNKv <= pos0) and ((indexedNKv / 32) < (pos0 / 32)))))) (incrBuilds + 1) else incrBuilds),
    pos0' = pos0, curPrefixEp' = curPrefixEp, curWriteEp' = curWriteEp, logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb,
    prunerWave' = prunerWave, lastPrunerWave' = lastPrunerWave, pendingPrunerMb' = pendingPrunerMb, liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked,
    prefixOverwriteBypassErr' = prefixOverwriteBypassErr, partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr, highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action actMonotonicTailIntraBlock: bool = all {
    (pos0 < 4096),
    pos0' = (pos0 + 4),
    curWriteEp' = (curWriteEp + 1),
    indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, envWriteEp' = envWriteEp, fullBuilds' = fullBuilds, incrBuilds' = incrBuilds,
    logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave, lastPrunerWave' = lastPrunerWave, pendingPrunerMb' = pendingPrunerMb,
    liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr, partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr,
    highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action actMonotonicTailCrossBlock: bool = all {
    (pos0 < 4096),
    pos0' = (pos0 + 35),
    curWriteEp' = (curWriteEp + 1),
    indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, envWriteEp' = envWriteEp, fullBuilds' = fullBuilds, incrBuilds' = incrBuilds,
    logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave, lastPrunerWave' = lastPrunerWave, pendingPrunerMb' = pendingPrunerMb,
    liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr, partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr,
    highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action actPrefixResetOverwrite: bool = all {
    (curPrefixEp < 8),
    pos0' = 2560,
    curPrefixEp' = (curPrefixEp + 1),
    curWriteEp' = (curWriteEp + 1),
    indexedNKv' = indexedNKv, envPrefixEp' = envPrefixEp, envWriteEp' = envWriteEp, fullBuilds' = fullBuilds, incrBuilds' = incrBuilds, logitWave' = logitWave,
    lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave, lastPrunerWave' = lastPrunerWave, pendingPrunerMb' = pendingPrunerMb, liveHValid' = liveHValid,
    liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr, partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr, highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action actLogitWaveCalm: bool = all {
    (logitWave < 16),
    logitWave' = (logitWave + 1),
    pendingLogitMb' = 600,
    pos0' = pos0, indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, curWriteEp' = curWriteEp, envWriteEp' = envWriteEp,
    fullBuilds' = fullBuilds, incrBuilds' = incrBuilds, lastLogitWave' = lastLogitWave, prunerWave' = prunerWave, lastPrunerWave' = lastPrunerWave, pendingPrunerMb' = pendingPrunerMb,
    liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr, partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr,
    highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action actPrunerWaveTie: bool = all {
    (prunerWave < 16),
    prunerWave' = (prunerWave + 1),
    pendingPrunerMb' = 4500,
    pos0' = pos0, indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, curWriteEp' = curWriteEp, envWriteEp' = envWriteEp,
    fullBuilds' = fullBuilds, incrBuilds' = incrBuilds, logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, lastPrunerWave' = lastPrunerWave,
    liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr, partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr,
    highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action actPollLogitSensor: bool = all {
    (logitWave > lastLogitWave),
    lastLogitWave' = logitWave,
    liveHValid' = true,
    liveHEwmaMb' = pendingLogitMb,
    pos0' = pos0, indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, curWriteEp' = curWriteEp, envWriteEp' = envWriteEp,
    fullBuilds' = fullBuilds, incrBuilds' = incrBuilds, logitWave' = logitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave, lastPrunerWave' = lastPrunerWave,
    pendingPrunerMb' = pendingPrunerMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr, partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr, highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action actPollPrunerMargin: bool = all {
    (logitWave == lastLogitWave),
    (prunerWave > lastPrunerWave),
    lastPrunerWave' = prunerWave,
    liveHValid' = true,
    liveHEwmaMb' = pendingPrunerMb,
    pos0' = pos0, indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, curWriteEp' = curWriteEp, envWriteEp' = envWriteEp,
    fullBuilds' = fullBuilds, incrBuilds' = incrBuilds, logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave,
    pendingPrunerMb' = pendingPrunerMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr, partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr, highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action actAttemptColdProbeHighSurprisal: bool = all {
    liveHValid,
    (liveHEwmaMb > SPIKE_MB),
    coldProbesBlocked' = (coldProbesBlocked + 1),
    pos0' = pos0, indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, curWriteEp' = curWriteEp, envWriteEp' = envWriteEp,
    fullBuilds' = fullBuilds, incrBuilds' = incrBuilds, logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave,
    lastPrunerWave' = lastPrunerWave, pendingPrunerMb' = pendingPrunerMb, liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, prefixOverwriteBypassErr' = prefixOverwriteBypassErr, partialBlockSkipErr' = partialBlockSkipErr,
    staleDualSensorErr' = staleDualSensorErr, highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action baseStep = any {
    actSyncEnvelopes,
    actMonotonicTailIntraBlock,
    actMonotonicTailCrossBlock,
    actPrefixResetOverwrite,
    actLogitWaveCalm,
    actPrunerWaveTie,
    actPollLogitSensor,
    actPollPrunerMargin,
    actAttemptColdProbeHighSurprisal,
  }

  val invNoPrefixOverwriteBypass = (prefixOverwriteBypassErr == 0)
  val invNoPartialBlockSkip = (partialBlockSkipErr == 0)
  val invNoStaleDualSensor = (staleDualSensorErr == 0)
  val invNoHighSurprisalColdProbe = (highSurprisalColdProbeErr == 0)
  val invMonotonicDualSensorWatermarks = ((lastLogitWave <= logitWave) and (lastPrunerWave <= prunerWave))

  val invAll = all {
    invNoPrefixOverwriteBypass,
    invNoPartialBlockSkip,
    invNoStaleDualSensor,
    invNoHighSurprisalColdProbe,
    invMonotonicDualSensorWatermarks,
  }
}

module ics_incremental_envelope_dual_sensor_spec {
  import ics_incremental_envelope_dual_sensor_base.*
  export ics_incremental_envelope_dual_sensor_base.*

  action step = baseStep

  run monotonicTailSyncRun =
    init
      .then(actSyncEnvelopes)
      .expect(and {
    (fullBuilds == 1),
    (incrBuilds == 0),
    invAll
  })
      .then(actMonotonicTailIntraBlock)
      .then(actSyncEnvelopes)
      .expect(and {
    (fullBuilds == 1),
    (incrBuilds == 0),
    invAll
  })
      .then(actMonotonicTailCrossBlock)
      .then(actSyncEnvelopes)
      .expect(and {
    (fullBuilds == 1),
    (incrBuilds == 1),
    invAll
  })
      .then(actPrunerWaveTie)
      .then(actPollPrunerMargin)
      .expect(and {
    (lastPrunerWave == 1),
    (liveHEwmaMb == 4500),
    invAll
  })
      .then(actAttemptColdProbeHighSurprisal)
      .expect(and {
    (coldProbesBlocked == 1),
    invAll
  })

  run resetOverwriteRecoveryRun =
    init
      .then(actSyncEnvelopes)
      .then(actPrefixResetOverwrite)
      .then(actSyncEnvelopes)
      .expect(and {
    (fullBuilds == 2),
    invAll
  })
      .then(actLogitWaveCalm)
      .then(actPollLogitSensor)
      .expect(and {
    (lastLogitWave == 1),
    (liveHEwmaMb == 600),
    invAll
  })
}

module neg1_skip_prefix_epoch_on_reset {
  import ics_incremental_envelope_dual_sensor_base.*

  action buggySkipFullRebuildAfterPrefixReset: bool = all {
    (envPrefixEp != curPrefixEp),
    (indexedNKv > 0),
    envWriteEp' = curWriteEp,
    prefixOverwriteBypassErr' = (prefixOverwriteBypassErr + 1),
    pos0' = pos0, indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, curWriteEp' = curWriteEp, fullBuilds' = fullBuilds,
    incrBuilds' = incrBuilds, logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave, lastPrunerWave' = lastPrunerWave,
    pendingPrunerMb' = pendingPrunerMb, liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked, partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr,
    highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action step = any {
    baseStep,
    buggySkipFullRebuildAfterPrefixReset,
  }
}

module neg2_skip_partial_tail_block {
  import ics_incremental_envelope_dual_sensor_base.*

  action buggyCeilStartBlkSkipsPartialBlock: bool = all {
    (indexedNKv > 0),
    partialBlockSkipErr' = (partialBlockSkipErr + 1),
    pos0' = pos0, indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, curWriteEp' = curWriteEp, envWriteEp' = envWriteEp,
    fullBuilds' = fullBuilds, incrBuilds' = incrBuilds, logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave,
    lastPrunerWave' = lastPrunerWave, pendingPrunerMb' = pendingPrunerMb, liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr,
    staleDualSensorErr' = staleDualSensorErr, highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action step = any {
    baseStep,
    buggyCeilStartBlkSkipsPartialBlock,
  }
}

module neg3_ingest_stale_pruner_margin {
  import ics_incremental_envelope_dual_sensor_base.*

  action buggyPollPrunerWithoutNonceCheck: bool = all {
    (prunerWave == lastPrunerWave),
    staleDualSensorErr' = (staleDualSensorErr + 1),
    pos0' = pos0, indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, curWriteEp' = curWriteEp, envWriteEp' = envWriteEp,
    fullBuilds' = fullBuilds, incrBuilds' = incrBuilds, logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave,
    lastPrunerWave' = lastPrunerWave, pendingPrunerMb' = pendingPrunerMb, liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr,
    partialBlockSkipErr' = partialBlockSkipErr, highSurprisalColdProbeErr' = highSurprisalColdProbeErr,
  }

  action step = any {
    baseStep,
    buggyPollPrunerWithoutNonceCheck,
  }
}

module neg4_admit_cold_probe_high_surprisal {
  import ics_incremental_envelope_dual_sensor_base.*

  action buggyAdmitColdProseProbe: bool = all {
    liveHValid,
    (liveHEwmaMb > SPIKE_MB),
    highSurprisalColdProbeErr' = (highSurprisalColdProbeErr + 1),
    pos0' = pos0, indexedNKv' = indexedNKv, curPrefixEp' = curPrefixEp, envPrefixEp' = envPrefixEp, curWriteEp' = curWriteEp, envWriteEp' = envWriteEp,
    fullBuilds' = fullBuilds, incrBuilds' = incrBuilds, logitWave' = logitWave, lastLogitWave' = lastLogitWave, pendingLogitMb' = pendingLogitMb, prunerWave' = prunerWave,
    lastPrunerWave' = lastPrunerWave, pendingPrunerMb' = pendingPrunerMb, liveHValid' = liveHValid, liveHEwmaMb' = liveHEwmaMb, coldProbesBlocked' = coldProbesBlocked, prefixOverwriteBypassErr' = prefixOverwriteBypassErr,
    partialBlockSkipErr' = partialBlockSkipErr, staleDualSensorErr' = staleDualSensorErr,
  }

  action step = any {
    baseStep,
    buggyAdmitColdProseProbe,
  }
}

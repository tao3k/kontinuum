// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerWholeModelOneCbAttentionSpec.lean`.
// POO-unified Whole-Model `1-CB` Resident Metal UMA Attention (`WM-1..WM-4`) + 6 mutants.

module beyond_transformer_whole_model_one_cb_attention_positive {
  var kvStage: int
  var staleForkOrReclaimKvReads: int
  var sdpaBatchUlpDrift: int
  var exactFirewallBreaches: int
  var wmStage: int
  var excessWaveCbs: int
  var interLayerHostBarriers: int
  var tapeOverflowViolations: int

  action init = all {
    kvStage' = 0,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    wmStage' = 0,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    tapeOverflowViolations' = 0,
  }

  action stepWriteThroughForkAndReclaim: bool = all {
    (kvStage == 0),
    kvStage' = 1,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepFixedSimd32SdpaAndFirewall: bool = all {
    (kvStage == 1),
    kvStage' = 2,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepEnsureDynamicTapeAndHydrate: bool = all {
    (wmStage == 0),
    wmStage' = 1,
    tapeOverflowViolations' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers,
  }

  action stepEncodeWholeModelOneCbWave: bool = all {
    (wmStage == 1),
    wmStage' = 2,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action step = any {
    stepWriteThroughForkAndReclaim,
    stepFixedSimd32SdpaAndFirewall,
    stepEnsureDynamicTapeAndHydrate,
    stepEncodeWholeModelOneCbWave,
  }

  val invZeroStaleForkOrReclaimKvReads = (staleForkOrReclaimKvReads == 0)
  val invZeroSdpaBatchUlpDrift = (sdpaBatchUlpDrift == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroExcessWaveCbs = (excessWaveCbs == 0)
  val invZeroInterLayerHostBarriers = (interLayerHostBarriers == 0)
  val invZeroTapeOverflowViolations = (tapeOverflowViolations == 0)

  val invAll = all {
    invZeroStaleForkOrReclaimKvReads,
    invZeroSdpaBatchUlpDrift,
    invZeroExactFirewallBreaches,
    invZeroExcessWaveCbs,
    invZeroInterLayerHostBarriers,
    invZeroTapeOverflowViolations,
  }

  run runWholeModelOneCbLifecycle =
    init
      .then(init)
      .then(stepEnsureDynamicTapeAndHydrate)
      .then(stepEncodeWholeModelOneCbWave)
      .then(stepWriteThroughForkAndReclaim)
      .then(stepFixedSimd32SdpaAndFirewall)
}

module neg_per_layer_attn_split_cb {
  var kvStage: int
  var staleForkOrReclaimKvReads: int
  var sdpaBatchUlpDrift: int
  var exactFirewallBreaches: int
  var wmStage: int
  var excessWaveCbs: int
  var interLayerHostBarriers: int
  var tapeOverflowViolations: int

  action init = all {
    kvStage' = 0,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    wmStage' = 0,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    tapeOverflowViolations' = 0,
  }

  action stepWriteThroughForkAndReclaim: bool = all {
    (kvStage == 0),
    kvStage' = 1,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepFixedSimd32SdpaAndFirewall: bool = all {
    (kvStage == 1),
    kvStage' = 2,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepEnsureDynamicTapeAndHydrate: bool = all {
    (wmStage == 0),
    wmStage' = 1,
    tapeOverflowViolations' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers,
  }

  action stepEncodeWholeModelOneCbWave: bool = all {
    (wmStage == 1),
    wmStage' = 2,
    excessWaveCbs' = 4,
    interLayerHostBarriers' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action step = any {
    stepWriteThroughForkAndReclaim,
    stepFixedSimd32SdpaAndFirewall,
    stepEnsureDynamicTapeAndHydrate,
    stepEncodeWholeModelOneCbWave,
  }

  val invZeroStaleForkOrReclaimKvReads = (staleForkOrReclaimKvReads == 0)
  val invZeroSdpaBatchUlpDrift = (sdpaBatchUlpDrift == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroExcessWaveCbs = (excessWaveCbs == 0)
  val invZeroInterLayerHostBarriers = (interLayerHostBarriers == 0)
  val invZeroTapeOverflowViolations = (tapeOverflowViolations == 0)

  val invAll = all {
    invZeroStaleForkOrReclaimKvReads,
    invZeroSdpaBatchUlpDrift,
    invZeroExactFirewallBreaches,
    invZeroExcessWaveCbs,
    invZeroInterLayerHostBarriers,
    invZeroTapeOverflowViolations,
  }

  run runWholeModelOneCbLifecycle =
    init
      .then(init)
      .then(stepEnsureDynamicTapeAndHydrate)
      .then(stepEncodeWholeModelOneCbWave)
      .then(stepWriteThroughForkAndReclaim)
      .then(stepFixedSimd32SdpaAndFirewall)
}

module neg_inter_layer_host_sync_barrier {
  var kvStage: int
  var staleForkOrReclaimKvReads: int
  var sdpaBatchUlpDrift: int
  var exactFirewallBreaches: int
  var wmStage: int
  var excessWaveCbs: int
  var interLayerHostBarriers: int
  var tapeOverflowViolations: int

  action init = all {
    kvStage' = 0,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    wmStage' = 0,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    tapeOverflowViolations' = 0,
  }

  action stepWriteThroughForkAndReclaim: bool = all {
    (kvStage == 0),
    kvStage' = 1,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepFixedSimd32SdpaAndFirewall: bool = all {
    (kvStage == 1),
    kvStage' = 2,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepEnsureDynamicTapeAndHydrate: bool = all {
    (wmStage == 0),
    wmStage' = 1,
    tapeOverflowViolations' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers,
  }

  action stepEncodeWholeModelOneCbWave: bool = all {
    (wmStage == 1),
    wmStage' = 2,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 4,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action step = any {
    stepWriteThroughForkAndReclaim,
    stepFixedSimd32SdpaAndFirewall,
    stepEnsureDynamicTapeAndHydrate,
    stepEncodeWholeModelOneCbWave,
  }

  val invZeroStaleForkOrReclaimKvReads = (staleForkOrReclaimKvReads == 0)
  val invZeroSdpaBatchUlpDrift = (sdpaBatchUlpDrift == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroExcessWaveCbs = (excessWaveCbs == 0)
  val invZeroInterLayerHostBarriers = (interLayerHostBarriers == 0)
  val invZeroTapeOverflowViolations = (tapeOverflowViolations == 0)

  val invAll = all {
    invZeroStaleForkOrReclaimKvReads,
    invZeroSdpaBatchUlpDrift,
    invZeroExactFirewallBreaches,
    invZeroExcessWaveCbs,
    invZeroInterLayerHostBarriers,
    invZeroTapeOverflowViolations,
  }

  run runWholeModelOneCbLifecycle =
    init
      .then(init)
      .then(stepEnsureDynamicTapeAndHydrate)
      .then(stepEncodeWholeModelOneCbWave)
      .then(stepWriteThroughForkAndReclaim)
      .then(stepFixedSimd32SdpaAndFirewall)
}

module neg_fixed_tape_overflow_multilayer {
  var kvStage: int
  var staleForkOrReclaimKvReads: int
  var sdpaBatchUlpDrift: int
  var exactFirewallBreaches: int
  var wmStage: int
  var excessWaveCbs: int
  var interLayerHostBarriers: int
  var tapeOverflowViolations: int

  action init = all {
    kvStage' = 0,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    wmStage' = 0,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    tapeOverflowViolations' = 0,
  }

  action stepWriteThroughForkAndReclaim: bool = all {
    (kvStage == 0),
    kvStage' = 1,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepFixedSimd32SdpaAndFirewall: bool = all {
    (kvStage == 1),
    kvStage' = 2,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepEnsureDynamicTapeAndHydrate: bool = all {
    (wmStage == 0),
    wmStage' = 1,
    tapeOverflowViolations' = 1,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers,
  }

  action stepEncodeWholeModelOneCbWave: bool = all {
    (wmStage == 1),
    wmStage' = 2,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action step = any {
    stepWriteThroughForkAndReclaim,
    stepFixedSimd32SdpaAndFirewall,
    stepEnsureDynamicTapeAndHydrate,
    stepEncodeWholeModelOneCbWave,
  }

  val invZeroStaleForkOrReclaimKvReads = (staleForkOrReclaimKvReads == 0)
  val invZeroSdpaBatchUlpDrift = (sdpaBatchUlpDrift == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroExcessWaveCbs = (excessWaveCbs == 0)
  val invZeroInterLayerHostBarriers = (interLayerHostBarriers == 0)
  val invZeroTapeOverflowViolations = (tapeOverflowViolations == 0)

  val invAll = all {
    invZeroStaleForkOrReclaimKvReads,
    invZeroSdpaBatchUlpDrift,
    invZeroExactFirewallBreaches,
    invZeroExcessWaveCbs,
    invZeroInterLayerHostBarriers,
    invZeroTapeOverflowViolations,
  }

  run runWholeModelOneCbLifecycle =
    init
      .then(init)
      .then(stepEnsureDynamicTapeAndHydrate)
      .then(stepEncodeWholeModelOneCbWave)
      .then(stepWriteThroughForkAndReclaim)
      .then(stepFixedSimd32SdpaAndFirewall)
}

module neg_skip_write_through_stale_fork_kv {
  var kvStage: int
  var staleForkOrReclaimKvReads: int
  var sdpaBatchUlpDrift: int
  var exactFirewallBreaches: int
  var wmStage: int
  var excessWaveCbs: int
  var interLayerHostBarriers: int
  var tapeOverflowViolations: int

  action init = all {
    kvStage' = 0,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    wmStage' = 0,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    tapeOverflowViolations' = 0,
  }

  action stepWriteThroughForkAndReclaim: bool = all {
    (kvStage == 0),
    kvStage' = 1,
    staleForkOrReclaimKvReads' = 1,
    sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepFixedSimd32SdpaAndFirewall: bool = all {
    (kvStage == 1),
    kvStage' = 2,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepEnsureDynamicTapeAndHydrate: bool = all {
    (wmStage == 0),
    wmStage' = 1,
    tapeOverflowViolations' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers,
  }

  action stepEncodeWholeModelOneCbWave: bool = all {
    (wmStage == 1),
    wmStage' = 2,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action step = any {
    stepWriteThroughForkAndReclaim,
    stepFixedSimd32SdpaAndFirewall,
    stepEnsureDynamicTapeAndHydrate,
    stepEncodeWholeModelOneCbWave,
  }

  val invZeroStaleForkOrReclaimKvReads = (staleForkOrReclaimKvReads == 0)
  val invZeroSdpaBatchUlpDrift = (sdpaBatchUlpDrift == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroExcessWaveCbs = (excessWaveCbs == 0)
  val invZeroInterLayerHostBarriers = (interLayerHostBarriers == 0)
  val invZeroTapeOverflowViolations = (tapeOverflowViolations == 0)

  val invAll = all {
    invZeroStaleForkOrReclaimKvReads,
    invZeroSdpaBatchUlpDrift,
    invZeroExactFirewallBreaches,
    invZeroExcessWaveCbs,
    invZeroInterLayerHostBarriers,
    invZeroTapeOverflowViolations,
  }

  run runWholeModelOneCbLifecycle =
    init
      .then(init)
      .then(stepEnsureDynamicTapeAndHydrate)
      .then(stepEncodeWholeModelOneCbWave)
      .then(stepWriteThroughForkAndReclaim)
      .then(stepFixedSimd32SdpaAndFirewall)
}

module neg_batch_dependent_sdpa_reduction {
  var kvStage: int
  var staleForkOrReclaimKvReads: int
  var sdpaBatchUlpDrift: int
  var exactFirewallBreaches: int
  var wmStage: int
  var excessWaveCbs: int
  var interLayerHostBarriers: int
  var tapeOverflowViolations: int

  action init = all {
    kvStage' = 0,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    wmStage' = 0,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    tapeOverflowViolations' = 0,
  }

  action stepWriteThroughForkAndReclaim: bool = all {
    (kvStage == 0),
    kvStage' = 1,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepFixedSimd32SdpaAndFirewall: bool = all {
    (kvStage == 1),
    kvStage' = 2,
    sdpaBatchUlpDrift' = 2,
    exactFirewallBreaches' = 0,
    staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepEnsureDynamicTapeAndHydrate: bool = all {
    (wmStage == 0),
    wmStage' = 1,
    tapeOverflowViolations' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers,
  }

  action stepEncodeWholeModelOneCbWave: bool = all {
    (wmStage == 1),
    wmStage' = 2,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action step = any {
    stepWriteThroughForkAndReclaim,
    stepFixedSimd32SdpaAndFirewall,
    stepEnsureDynamicTapeAndHydrate,
    stepEncodeWholeModelOneCbWave,
  }

  val invZeroStaleForkOrReclaimKvReads = (staleForkOrReclaimKvReads == 0)
  val invZeroSdpaBatchUlpDrift = (sdpaBatchUlpDrift == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroExcessWaveCbs = (excessWaveCbs == 0)
  val invZeroInterLayerHostBarriers = (interLayerHostBarriers == 0)
  val invZeroTapeOverflowViolations = (tapeOverflowViolations == 0)

  val invAll = all {
    invZeroStaleForkOrReclaimKvReads,
    invZeroSdpaBatchUlpDrift,
    invZeroExactFirewallBreaches,
    invZeroExcessWaveCbs,
    invZeroInterLayerHostBarriers,
    invZeroTapeOverflowViolations,
  }

  run runWholeModelOneCbLifecycle =
    init
      .then(init)
      .then(stepEnsureDynamicTapeAndHydrate)
      .then(stepEncodeWholeModelOneCbWave)
      .then(stepWriteThroughForkAndReclaim)
      .then(stepFixedSimd32SdpaAndFirewall)
}

module neg_whole_model_bypass_exact_firewall {
  var kvStage: int
  var staleForkOrReclaimKvReads: int
  var sdpaBatchUlpDrift: int
  var exactFirewallBreaches: int
  var wmStage: int
  var excessWaveCbs: int
  var interLayerHostBarriers: int
  var tapeOverflowViolations: int

  action init = all {
    kvStage' = 0,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    wmStage' = 0,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    tapeOverflowViolations' = 0,
  }

  action stepWriteThroughForkAndReclaim: bool = all {
    (kvStage == 0),
    kvStage' = 1,
    staleForkOrReclaimKvReads' = 0,
    sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepFixedSimd32SdpaAndFirewall: bool = all {
    (kvStage == 1),
    kvStage' = 2,
    sdpaBatchUlpDrift' = 0,
    exactFirewallBreaches' = 1,
    staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, wmStage' = wmStage, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action stepEnsureDynamicTapeAndHydrate: bool = all {
    (wmStage == 0),
    wmStage' = 1,
    tapeOverflowViolations' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, excessWaveCbs' = excessWaveCbs, interLayerHostBarriers' = interLayerHostBarriers,
  }

  action stepEncodeWholeModelOneCbWave: bool = all {
    (wmStage == 1),
    wmStage' = 2,
    excessWaveCbs' = 0,
    interLayerHostBarriers' = 0,
    kvStage' = kvStage, staleForkOrReclaimKvReads' = staleForkOrReclaimKvReads, sdpaBatchUlpDrift' = sdpaBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, tapeOverflowViolations' = tapeOverflowViolations,
  }

  action step = any {
    stepWriteThroughForkAndReclaim,
    stepFixedSimd32SdpaAndFirewall,
    stepEnsureDynamicTapeAndHydrate,
    stepEncodeWholeModelOneCbWave,
  }

  val invZeroStaleForkOrReclaimKvReads = (staleForkOrReclaimKvReads == 0)
  val invZeroSdpaBatchUlpDrift = (sdpaBatchUlpDrift == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroExcessWaveCbs = (excessWaveCbs == 0)
  val invZeroInterLayerHostBarriers = (interLayerHostBarriers == 0)
  val invZeroTapeOverflowViolations = (tapeOverflowViolations == 0)

  val invAll = all {
    invZeroStaleForkOrReclaimKvReads,
    invZeroSdpaBatchUlpDrift,
    invZeroExactFirewallBreaches,
    invZeroExcessWaveCbs,
    invZeroInterLayerHostBarriers,
    invZeroTapeOverflowViolations,
  }

  run runWholeModelOneCbLifecycle =
    init
      .then(init)
      .then(stepEnsureDynamicTapeAndHydrate)
      .then(stepEncodeWholeModelOneCbWave)
      .then(stepWriteThroughForkAndReclaim)
      .then(stepFixedSimd32SdpaAndFirewall)
}

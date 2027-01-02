// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerSuperblockCommandCoalescingSpec.lean`.
// POO-unified Full-Layer Resident Metal UMA Super-Block Command-Buffer Coalescing (`SBF-1..SBF-5`) + 6 mutants.

module beyond_transformer_superblock_command_coalescing_base {
  var cohStage: int
  var staleHostHiddenReads: int
  var microKernelBatchUlpDrift: int
  var exactFirewallBreaches: int
  var cbStage: int
  var denseExcessCbs: int
  var ssmPreExcessCbs: int
  var cpuNormRoundTrips: int

  action init = all {
    cohStage' = 0,
    staleHostHiddenReads' = 0,
    microKernelBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    cbStage' = 0,
    denseExcessCbs' = 0,
    ssmPreExcessCbs' = 0,
    cpuNormRoundTrips' = 0,
  }

  action stepResidentHiddenSliceExitFlush: bool = all {
    (cohStage == 0),
    cohStage' = 1,
    staleHostHiddenReads' = 0,
    microKernelBatchUlpDrift' = microKernelBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, cbStage' = cbStage, denseExcessCbs' = denseExcessCbs, ssmPreExcessCbs' = ssmPreExcessCbs, cpuNormRoundTrips' = cpuNormRoundTrips,
  }

  action stepFixedSimdMicroKernelAndFirewall: bool = all {
    (cohStage == 1),
    cohStage' = 2,
    microKernelBatchUlpDrift' = 0,
    exactFirewallBreaches' = 0,
    staleHostHiddenReads' = staleHostHiddenReads, cbStage' = cbStage, denseExcessCbs' = denseExcessCbs, ssmPreExcessCbs' = ssmPreExcessCbs, cpuNormRoundTrips' = cpuNormRoundTrips,
  }

  action stepPreAttnSuperblock: bool = all {
    (cbStage == 0),
    cbStage' = 1,
    denseExcessCbs' = 0,
    cpuNormRoundTrips' = 0,
    cohStage' = cohStage, staleHostHiddenReads' = staleHostHiddenReads, microKernelBatchUlpDrift' = microKernelBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, ssmPreExcessCbs' = ssmPreExcessCbs,
  }

  action stepCrossLayerAndTerminalChain: bool = all {
    (cbStage == 1),
    cbStage' = 2,
    denseExcessCbs' = 0,
    cpuNormRoundTrips' = 0,
    cohStage' = cohStage, staleHostHiddenReads' = staleHostHiddenReads, microKernelBatchUlpDrift' = microKernelBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, ssmPreExcessCbs' = ssmPreExcessCbs,
  }

  action stepSsmFusedPreProjCb: bool = all {
    (cbStage == 2),
    cbStage' = 3,
    ssmPreExcessCbs' = 0,
    cohStage' = cohStage, staleHostHiddenReads' = staleHostHiddenReads, microKernelBatchUlpDrift' = microKernelBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, denseExcessCbs' = denseExcessCbs, cpuNormRoundTrips' = cpuNormRoundTrips,
  }

  action baseStep = any {
    stepResidentHiddenSliceExitFlush,
    stepFixedSimdMicroKernelAndFirewall,
    stepPreAttnSuperblock,
    stepCrossLayerAndTerminalChain,
    stepSsmFusedPreProjCb,
  }

  val invZeroStaleHostHiddenReads = (staleHostHiddenReads == 0)
  val invZeroMicroKernelBatchUlpDrift = (microKernelBatchUlpDrift == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroDenseExcessCbs = (denseExcessCbs == 0)
  val invZeroSsmPreExcessCbs = (ssmPreExcessCbs == 0)
  val invZeroCpuNormRoundTrips = (cpuNormRoundTrips == 0)

  val invAll = all {
    invZeroStaleHostHiddenReads,
    invZeroMicroKernelBatchUlpDrift,
    invZeroExactFirewallBreaches,
    invZeroDenseExcessCbs,
    invZeroSsmPreExcessCbs,
    invZeroCpuNormRoundTrips,
  }
}

module beyond_transformer_superblock_command_coalescing_positive {
  import beyond_transformer_superblock_command_coalescing_base.*
  export beyond_transformer_superblock_command_coalescing_base.*

  action step = baseStep

  run runSuperblockCommandCoalescingLifecycle =
    init
      .then(init)
      .then(stepPreAttnSuperblock)
      .then(stepCrossLayerAndTerminalChain)
      .then(stepSsmFusedPreProjCb)
      .then(stepResidentHiddenSliceExitFlush)
      .then(stepFixedSimdMicroKernelAndFirewall)
}

module neg_unchained_dense_three_cb {
  import beyond_transformer_superblock_command_coalescing_base.*

  action stepCrossLayerAndTerminalChain__mut: bool = all {
    (cbStage == 1),
    cbStage' = 2,
    denseExcessCbs' = 4,
    cpuNormRoundTrips' = 0,
    cohStage' = cohStage, staleHostHiddenReads' = staleHostHiddenReads, microKernelBatchUlpDrift' = microKernelBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, ssmPreExcessCbs' = ssmPreExcessCbs,
  }

  action step = any {
    stepResidentHiddenSliceExitFlush,
    stepFixedSimdMicroKernelAndFirewall,
    stepPreAttnSuperblock,
    stepCrossLayerAndTerminalChain__mut,
    stepSsmFusedPreProjCb,
  }

  run runSuperblockCommandCoalescingLifecycle =
    init
      .then(init)
      .then(stepPreAttnSuperblock)
      .then(stepCrossLayerAndTerminalChain)
      .then(stepSsmFusedPreProjCb)
      .then(stepResidentHiddenSliceExitFlush)
      .then(stepFixedSimdMicroKernelAndFirewall)
}

module neg_split_ssm_four_pre_cbs {
  import beyond_transformer_superblock_command_coalescing_base.*

  action stepSsmFusedPreProjCb__mut: bool = all {
    (cbStage == 2),
    cbStage' = 3,
    ssmPreExcessCbs' = 3,
    cohStage' = cohStage, staleHostHiddenReads' = staleHostHiddenReads, microKernelBatchUlpDrift' = microKernelBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, denseExcessCbs' = denseExcessCbs, cpuNormRoundTrips' = cpuNormRoundTrips,
  }

  action step = any {
    stepResidentHiddenSliceExitFlush,
    stepFixedSimdMicroKernelAndFirewall,
    stepPreAttnSuperblock,
    stepCrossLayerAndTerminalChain,
    stepSsmFusedPreProjCb__mut,
  }

  run runSuperblockCommandCoalescingLifecycle =
    init
      .then(init)
      .then(stepPreAttnSuperblock)
      .then(stepCrossLayerAndTerminalChain)
      .then(stepSsmFusedPreProjCb)
      .then(stepResidentHiddenSliceExitFlush)
      .then(stepFixedSimdMicroKernelAndFirewall)
}

module neg_host_norm_bounce_between_cbs {
  import beyond_transformer_superblock_command_coalescing_base.*

  action stepPreAttnSuperblock__mut: bool = all {
    (cbStage == 0),
    cbStage' = 1,
    denseExcessCbs' = 0,
    cpuNormRoundTrips' = 2,
    cohStage' = cohStage, staleHostHiddenReads' = staleHostHiddenReads, microKernelBatchUlpDrift' = microKernelBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, ssmPreExcessCbs' = ssmPreExcessCbs,
  }

  action step = any {
    stepResidentHiddenSliceExitFlush,
    stepFixedSimdMicroKernelAndFirewall,
    stepPreAttnSuperblock__mut,
    stepCrossLayerAndTerminalChain,
    stepSsmFusedPreProjCb,
  }

  run runSuperblockCommandCoalescingLifecycle =
    init
      .then(init)
      .then(stepPreAttnSuperblock)
      .then(stepCrossLayerAndTerminalChain)
      .then(stepSsmFusedPreProjCb)
      .then(stepResidentHiddenSliceExitFlush)
      .then(stepFixedSimdMicroKernelAndFirewall)
}

module neg_missing_slice_exit_flush {
  import beyond_transformer_superblock_command_coalescing_base.*

  action stepResidentHiddenSliceExitFlush__mut: bool = all {
    (cohStage == 0),
    cohStage' = 1,
    staleHostHiddenReads' = 1,
    microKernelBatchUlpDrift' = microKernelBatchUlpDrift, exactFirewallBreaches' = exactFirewallBreaches, cbStage' = cbStage, denseExcessCbs' = denseExcessCbs, ssmPreExcessCbs' = ssmPreExcessCbs, cpuNormRoundTrips' = cpuNormRoundTrips,
  }

  action step = any {
    stepResidentHiddenSliceExitFlush__mut,
    stepFixedSimdMicroKernelAndFirewall,
    stepPreAttnSuperblock,
    stepCrossLayerAndTerminalChain,
    stepSsmFusedPreProjCb,
  }

  run runSuperblockCommandCoalescingLifecycle =
    init
      .then(init)
      .then(stepPreAttnSuperblock)
      .then(stepCrossLayerAndTerminalChain)
      .then(stepSsmFusedPreProjCb)
      .then(stepResidentHiddenSliceExitFlush)
      .then(stepFixedSimdMicroKernelAndFirewall)
}

module neg_batch_dependent_rms_reduction {
  import beyond_transformer_superblock_command_coalescing_base.*

  action stepFixedSimdMicroKernelAndFirewall__mut: bool = all {
    (cohStage == 1),
    cohStage' = 2,
    microKernelBatchUlpDrift' = 2,
    exactFirewallBreaches' = 0,
    staleHostHiddenReads' = staleHostHiddenReads, cbStage' = cbStage, denseExcessCbs' = denseExcessCbs, ssmPreExcessCbs' = ssmPreExcessCbs, cpuNormRoundTrips' = cpuNormRoundTrips,
  }

  action step = any {
    stepResidentHiddenSliceExitFlush,
    stepFixedSimdMicroKernelAndFirewall__mut,
    stepPreAttnSuperblock,
    stepCrossLayerAndTerminalChain,
    stepSsmFusedPreProjCb,
  }

  run runSuperblockCommandCoalescingLifecycle =
    init
      .then(init)
      .then(stepPreAttnSuperblock)
      .then(stepCrossLayerAndTerminalChain)
      .then(stepSsmFusedPreProjCb)
      .then(stepResidentHiddenSliceExitFlush)
      .then(stepFixedSimdMicroKernelAndFirewall)
}

module neg_superblock_bypass_exact_firewall {
  import beyond_transformer_superblock_command_coalescing_base.*

  action stepFixedSimdMicroKernelAndFirewall__mut: bool = all {
    (cohStage == 1),
    cohStage' = 2,
    microKernelBatchUlpDrift' = 0,
    exactFirewallBreaches' = 1,
    staleHostHiddenReads' = staleHostHiddenReads, cbStage' = cbStage, denseExcessCbs' = denseExcessCbs, ssmPreExcessCbs' = ssmPreExcessCbs, cpuNormRoundTrips' = cpuNormRoundTrips,
  }

  action step = any {
    stepResidentHiddenSliceExitFlush,
    stepFixedSimdMicroKernelAndFirewall__mut,
    stepPreAttnSuperblock,
    stepCrossLayerAndTerminalChain,
    stepSsmFusedPreProjCb,
  }

  run runSuperblockCommandCoalescingLifecycle =
    init
      .then(init)
      .then(stepPreAttnSuperblock)
      .then(stepCrossLayerAndTerminalChain)
      .then(stepSsmFusedPreProjCb)
      .then(stepResidentHiddenSliceExitFlush)
      .then(stepFixedSimdMicroKernelAndFirewall)
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerDeferredKvAndFp16WeightSpec.lean`.
// POO-unified Deferred Dirty-Range GPU KV & FP16 Resident Weight Bandwidth (`DKF-1..DKF-4`) + 6 mutants.

module beyond_transformer_deferred_kv_and_fp16_weight_positive {
  var fp16Stage: int
  var fp16AccumAuditViolations: int
  var lockOrderInversions: int
  var exactFirewallBreaches: int
  var dkfStage: int
  var steadyHostKvSyncs: int
  var staleForkOrReclaimKv: int
  var sliceExitBhLost: int

  action init = all {
    fp16Stage' = 0,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    dkfStage' = 0,
    steadyHostKvSyncs' = 0,
    staleForkOrReclaimKv' = 0,
    sliceExitBhLost' = 0,
  }

  action stepFp16WeightGemmWithFp32Accum: bool = all {
    (fp16Stage == 0),
    fp16Stage' = 1,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepAcyclicFlushLockAndFp64Firewall: bool = all {
    (fp16Stage == 1),
    fp16Stage' = 2,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    fp16AccumAuditViolations' = fp16AccumAuditViolations, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepDeferredDecodeAndElideTerminalBh: bool = all {
    (dkfStage == 0),
    dkfStage' = 1,
    steadyHostKvSyncs' = 0,
    sliceExitBhLost' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, staleForkOrReclaimKv' = staleForkOrReclaimKv,
  }

  action stepOnDemandFlushBeforeForkOrReclaim: bool = all {
    (dkfStage == 1),
    dkfStage' = 2,
    staleForkOrReclaimKv' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, steadyHostKvSyncs' = steadyHostKvSyncs, sliceExitBhLost' = sliceExitBhLost,
  }

  action step = any {
    stepFp16WeightGemmWithFp32Accum,
    stepAcyclicFlushLockAndFp64Firewall,
    stepDeferredDecodeAndElideTerminalBh,
    stepOnDemandFlushBeforeForkOrReclaim,
  }

  val invZeroFp16AccumAuditViolations = (fp16AccumAuditViolations == 0)
  val invZeroLockOrderInversions = (lockOrderInversions == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroSteadyHostKvSyncs = (steadyHostKvSyncs == 0)
  val invZeroStaleForkOrReclaimKv = (staleForkOrReclaimKv == 0)
  val invZeroSliceExitBhLost = (sliceExitBhLost == 0)

  val invAll = all {
    invZeroFp16AccumAuditViolations,
    invZeroLockOrderInversions,
    invZeroExactFirewallBreaches,
    invZeroSteadyHostKvSyncs,
    invZeroStaleForkOrReclaimKv,
    invZeroSliceExitBhLost,
  }

  run runDeferredKvAndFp16WeightLifecycle =
    init
      .then(init)
      .then(stepDeferredDecodeAndElideTerminalBh)
      .then(stepOnDemandFlushBeforeForkOrReclaim)
      .then(stepFp16WeightGemmWithFp32Accum)
      .then(stepAcyclicFlushLockAndFp64Firewall)
}

module neg_eager_steady_kv_write_through {
  var fp16Stage: int
  var fp16AccumAuditViolations: int
  var lockOrderInversions: int
  var exactFirewallBreaches: int
  var dkfStage: int
  var steadyHostKvSyncs: int
  var staleForkOrReclaimKv: int
  var sliceExitBhLost: int

  action init = all {
    fp16Stage' = 0,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    dkfStage' = 0,
    steadyHostKvSyncs' = 0,
    staleForkOrReclaimKv' = 0,
    sliceExitBhLost' = 0,
  }

  action stepFp16WeightGemmWithFp32Accum: bool = all {
    (fp16Stage == 0),
    fp16Stage' = 1,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepAcyclicFlushLockAndFp64Firewall: bool = all {
    (fp16Stage == 1),
    fp16Stage' = 2,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    fp16AccumAuditViolations' = fp16AccumAuditViolations, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepDeferredDecodeAndElideTerminalBh: bool = all {
    (dkfStage == 0),
    dkfStage' = 1,
    steadyHostKvSyncs' = 8,
    sliceExitBhLost' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, staleForkOrReclaimKv' = staleForkOrReclaimKv,
  }

  action stepOnDemandFlushBeforeForkOrReclaim: bool = all {
    (dkfStage == 1),
    dkfStage' = 2,
    staleForkOrReclaimKv' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, steadyHostKvSyncs' = steadyHostKvSyncs, sliceExitBhLost' = sliceExitBhLost,
  }

  action step = any {
    stepFp16WeightGemmWithFp32Accum,
    stepAcyclicFlushLockAndFp64Firewall,
    stepDeferredDecodeAndElideTerminalBh,
    stepOnDemandFlushBeforeForkOrReclaim,
  }

  val invZeroFp16AccumAuditViolations = (fp16AccumAuditViolations == 0)
  val invZeroLockOrderInversions = (lockOrderInversions == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroSteadyHostKvSyncs = (steadyHostKvSyncs == 0)
  val invZeroStaleForkOrReclaimKv = (staleForkOrReclaimKv == 0)
  val invZeroSliceExitBhLost = (sliceExitBhLost == 0)

  val invAll = all {
    invZeroFp16AccumAuditViolations,
    invZeroLockOrderInversions,
    invZeroExactFirewallBreaches,
    invZeroSteadyHostKvSyncs,
    invZeroStaleForkOrReclaimKv,
    invZeroSliceExitBhLost,
  }

  run runDeferredKvAndFp16WeightLifecycle =
    init
      .then(init)
      .then(stepDeferredDecodeAndElideTerminalBh)
      .then(stepOnDemandFlushBeforeForkOrReclaim)
      .then(stepFp16WeightGemmWithFp32Accum)
      .then(stepAcyclicFlushLockAndFp64Firewall)
}

module neg_skip_pre_fork_flush_stale_kv {
  var fp16Stage: int
  var fp16AccumAuditViolations: int
  var lockOrderInversions: int
  var exactFirewallBreaches: int
  var dkfStage: int
  var steadyHostKvSyncs: int
  var staleForkOrReclaimKv: int
  var sliceExitBhLost: int

  action init = all {
    fp16Stage' = 0,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    dkfStage' = 0,
    steadyHostKvSyncs' = 0,
    staleForkOrReclaimKv' = 0,
    sliceExitBhLost' = 0,
  }

  action stepFp16WeightGemmWithFp32Accum: bool = all {
    (fp16Stage == 0),
    fp16Stage' = 1,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepAcyclicFlushLockAndFp64Firewall: bool = all {
    (fp16Stage == 1),
    fp16Stage' = 2,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    fp16AccumAuditViolations' = fp16AccumAuditViolations, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepDeferredDecodeAndElideTerminalBh: bool = all {
    (dkfStage == 0),
    dkfStage' = 1,
    steadyHostKvSyncs' = 0,
    sliceExitBhLost' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, staleForkOrReclaimKv' = staleForkOrReclaimKv,
  }

  action stepOnDemandFlushBeforeForkOrReclaim: bool = all {
    (dkfStage == 1),
    dkfStage' = 2,
    staleForkOrReclaimKv' = 1,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, steadyHostKvSyncs' = steadyHostKvSyncs, sliceExitBhLost' = sliceExitBhLost,
  }

  action step = any {
    stepFp16WeightGemmWithFp32Accum,
    stepAcyclicFlushLockAndFp64Firewall,
    stepDeferredDecodeAndElideTerminalBh,
    stepOnDemandFlushBeforeForkOrReclaim,
  }

  val invZeroFp16AccumAuditViolations = (fp16AccumAuditViolations == 0)
  val invZeroLockOrderInversions = (lockOrderInversions == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroSteadyHostKvSyncs = (steadyHostKvSyncs == 0)
  val invZeroStaleForkOrReclaimKv = (staleForkOrReclaimKv == 0)
  val invZeroSliceExitBhLost = (sliceExitBhLost == 0)

  val invAll = all {
    invZeroFp16AccumAuditViolations,
    invZeroLockOrderInversions,
    invZeroExactFirewallBreaches,
    invZeroSteadyHostKvSyncs,
    invZeroStaleForkOrReclaimKv,
    invZeroSliceExitBhLost,
  }

  run runDeferredKvAndFp16WeightLifecycle =
    init
      .then(init)
      .then(stepDeferredDecodeAndElideTerminalBh)
      .then(stepOnDemandFlushBeforeForkOrReclaim)
      .then(stepFp16WeightGemmWithFp32Accum)
      .then(stepAcyclicFlushLockAndFp64Firewall)
}

module neg_elide_partial_slice_bh_readback {
  var fp16Stage: int
  var fp16AccumAuditViolations: int
  var lockOrderInversions: int
  var exactFirewallBreaches: int
  var dkfStage: int
  var steadyHostKvSyncs: int
  var staleForkOrReclaimKv: int
  var sliceExitBhLost: int

  action init = all {
    fp16Stage' = 0,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    dkfStage' = 0,
    steadyHostKvSyncs' = 0,
    staleForkOrReclaimKv' = 0,
    sliceExitBhLost' = 0,
  }

  action stepFp16WeightGemmWithFp32Accum: bool = all {
    (fp16Stage == 0),
    fp16Stage' = 1,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepAcyclicFlushLockAndFp64Firewall: bool = all {
    (fp16Stage == 1),
    fp16Stage' = 2,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    fp16AccumAuditViolations' = fp16AccumAuditViolations, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepDeferredDecodeAndElideTerminalBh: bool = all {
    (dkfStage == 0),
    dkfStage' = 1,
    steadyHostKvSyncs' = 0,
    sliceExitBhLost' = 1,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, staleForkOrReclaimKv' = staleForkOrReclaimKv,
  }

  action stepOnDemandFlushBeforeForkOrReclaim: bool = all {
    (dkfStage == 1),
    dkfStage' = 2,
    staleForkOrReclaimKv' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, steadyHostKvSyncs' = steadyHostKvSyncs, sliceExitBhLost' = sliceExitBhLost,
  }

  action step = any {
    stepFp16WeightGemmWithFp32Accum,
    stepAcyclicFlushLockAndFp64Firewall,
    stepDeferredDecodeAndElideTerminalBh,
    stepOnDemandFlushBeforeForkOrReclaim,
  }

  val invZeroFp16AccumAuditViolations = (fp16AccumAuditViolations == 0)
  val invZeroLockOrderInversions = (lockOrderInversions == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroSteadyHostKvSyncs = (steadyHostKvSyncs == 0)
  val invZeroStaleForkOrReclaimKv = (staleForkOrReclaimKv == 0)
  val invZeroSliceExitBhLost = (sliceExitBhLost == 0)

  val invAll = all {
    invZeroFp16AccumAuditViolations,
    invZeroLockOrderInversions,
    invZeroExactFirewallBreaches,
    invZeroSteadyHostKvSyncs,
    invZeroStaleForkOrReclaimKv,
    invZeroSliceExitBhLost,
  }

  run runDeferredKvAndFp16WeightLifecycle =
    init
      .then(init)
      .then(stepDeferredDecodeAndElideTerminalBh)
      .then(stepOnDemandFlushBeforeForkOrReclaim)
      .then(stepFp16WeightGemmWithFp32Accum)
      .then(stepAcyclicFlushLockAndFp64Firewall)
}

module neg_fp16_accum_violates_audit0ulp {
  var fp16Stage: int
  var fp16AccumAuditViolations: int
  var lockOrderInversions: int
  var exactFirewallBreaches: int
  var dkfStage: int
  var steadyHostKvSyncs: int
  var staleForkOrReclaimKv: int
  var sliceExitBhLost: int

  action init = all {
    fp16Stage' = 0,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    dkfStage' = 0,
    steadyHostKvSyncs' = 0,
    staleForkOrReclaimKv' = 0,
    sliceExitBhLost' = 0,
  }

  action stepFp16WeightGemmWithFp32Accum: bool = all {
    (fp16Stage == 0),
    fp16Stage' = 1,
    fp16AccumAuditViolations' = 1,
    lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepAcyclicFlushLockAndFp64Firewall: bool = all {
    (fp16Stage == 1),
    fp16Stage' = 2,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    fp16AccumAuditViolations' = fp16AccumAuditViolations, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepDeferredDecodeAndElideTerminalBh: bool = all {
    (dkfStage == 0),
    dkfStage' = 1,
    steadyHostKvSyncs' = 0,
    sliceExitBhLost' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, staleForkOrReclaimKv' = staleForkOrReclaimKv,
  }

  action stepOnDemandFlushBeforeForkOrReclaim: bool = all {
    (dkfStage == 1),
    dkfStage' = 2,
    staleForkOrReclaimKv' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, steadyHostKvSyncs' = steadyHostKvSyncs, sliceExitBhLost' = sliceExitBhLost,
  }

  action step = any {
    stepFp16WeightGemmWithFp32Accum,
    stepAcyclicFlushLockAndFp64Firewall,
    stepDeferredDecodeAndElideTerminalBh,
    stepOnDemandFlushBeforeForkOrReclaim,
  }

  val invZeroFp16AccumAuditViolations = (fp16AccumAuditViolations == 0)
  val invZeroLockOrderInversions = (lockOrderInversions == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroSteadyHostKvSyncs = (steadyHostKvSyncs == 0)
  val invZeroStaleForkOrReclaimKv = (staleForkOrReclaimKv == 0)
  val invZeroSliceExitBhLost = (sliceExitBhLost == 0)

  val invAll = all {
    invZeroFp16AccumAuditViolations,
    invZeroLockOrderInversions,
    invZeroExactFirewallBreaches,
    invZeroSteadyHostKvSyncs,
    invZeroStaleForkOrReclaimKv,
    invZeroSliceExitBhLost,
  }

  run runDeferredKvAndFp16WeightLifecycle =
    init
      .then(init)
      .then(stepDeferredDecodeAndElideTerminalBh)
      .then(stepOnDemandFlushBeforeForkOrReclaim)
      .then(stepFp16WeightGemmWithFp32Accum)
      .then(stepAcyclicFlushLockAndFp64Firewall)
}

module neg_flush_inside_arena_write_lock_deadlock {
  var fp16Stage: int
  var fp16AccumAuditViolations: int
  var lockOrderInversions: int
  var exactFirewallBreaches: int
  var dkfStage: int
  var steadyHostKvSyncs: int
  var staleForkOrReclaimKv: int
  var sliceExitBhLost: int

  action init = all {
    fp16Stage' = 0,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    dkfStage' = 0,
    steadyHostKvSyncs' = 0,
    staleForkOrReclaimKv' = 0,
    sliceExitBhLost' = 0,
  }

  action stepFp16WeightGemmWithFp32Accum: bool = all {
    (fp16Stage == 0),
    fp16Stage' = 1,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepAcyclicFlushLockAndFp64Firewall: bool = all {
    (fp16Stage == 1),
    fp16Stage' = 2,
    lockOrderInversions' = 1,
    exactFirewallBreaches' = 0,
    fp16AccumAuditViolations' = fp16AccumAuditViolations, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepDeferredDecodeAndElideTerminalBh: bool = all {
    (dkfStage == 0),
    dkfStage' = 1,
    steadyHostKvSyncs' = 0,
    sliceExitBhLost' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, staleForkOrReclaimKv' = staleForkOrReclaimKv,
  }

  action stepOnDemandFlushBeforeForkOrReclaim: bool = all {
    (dkfStage == 1),
    dkfStage' = 2,
    staleForkOrReclaimKv' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, steadyHostKvSyncs' = steadyHostKvSyncs, sliceExitBhLost' = sliceExitBhLost,
  }

  action step = any {
    stepFp16WeightGemmWithFp32Accum,
    stepAcyclicFlushLockAndFp64Firewall,
    stepDeferredDecodeAndElideTerminalBh,
    stepOnDemandFlushBeforeForkOrReclaim,
  }

  val invZeroFp16AccumAuditViolations = (fp16AccumAuditViolations == 0)
  val invZeroLockOrderInversions = (lockOrderInversions == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroSteadyHostKvSyncs = (steadyHostKvSyncs == 0)
  val invZeroStaleForkOrReclaimKv = (staleForkOrReclaimKv == 0)
  val invZeroSliceExitBhLost = (sliceExitBhLost == 0)

  val invAll = all {
    invZeroFp16AccumAuditViolations,
    invZeroLockOrderInversions,
    invZeroExactFirewallBreaches,
    invZeroSteadyHostKvSyncs,
    invZeroStaleForkOrReclaimKv,
    invZeroSliceExitBhLost,
  }

  run runDeferredKvAndFp16WeightLifecycle =
    init
      .then(init)
      .then(stepDeferredDecodeAndElideTerminalBh)
      .then(stepOnDemandFlushBeforeForkOrReclaim)
      .then(stepFp16WeightGemmWithFp32Accum)
      .then(stepAcyclicFlushLockAndFp64Firewall)
}

module neg_fp16_weight_bypasses_exact_firewall {
  var fp16Stage: int
  var fp16AccumAuditViolations: int
  var lockOrderInversions: int
  var exactFirewallBreaches: int
  var dkfStage: int
  var steadyHostKvSyncs: int
  var staleForkOrReclaimKv: int
  var sliceExitBhLost: int

  action init = all {
    fp16Stage' = 0,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 0,
    dkfStage' = 0,
    steadyHostKvSyncs' = 0,
    staleForkOrReclaimKv' = 0,
    sliceExitBhLost' = 0,
  }

  action stepFp16WeightGemmWithFp32Accum: bool = all {
    (fp16Stage == 0),
    fp16Stage' = 1,
    fp16AccumAuditViolations' = 0,
    lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepAcyclicFlushLockAndFp64Firewall: bool = all {
    (fp16Stage == 1),
    fp16Stage' = 2,
    lockOrderInversions' = 0,
    exactFirewallBreaches' = 1,
    fp16AccumAuditViolations' = fp16AccumAuditViolations, dkfStage' = dkfStage, steadyHostKvSyncs' = steadyHostKvSyncs, staleForkOrReclaimKv' = staleForkOrReclaimKv, sliceExitBhLost' = sliceExitBhLost,
  }

  action stepDeferredDecodeAndElideTerminalBh: bool = all {
    (dkfStage == 0),
    dkfStage' = 1,
    steadyHostKvSyncs' = 0,
    sliceExitBhLost' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, staleForkOrReclaimKv' = staleForkOrReclaimKv,
  }

  action stepOnDemandFlushBeforeForkOrReclaim: bool = all {
    (dkfStage == 1),
    dkfStage' = 2,
    staleForkOrReclaimKv' = 0,
    fp16Stage' = fp16Stage, fp16AccumAuditViolations' = fp16AccumAuditViolations, lockOrderInversions' = lockOrderInversions, exactFirewallBreaches' = exactFirewallBreaches, steadyHostKvSyncs' = steadyHostKvSyncs, sliceExitBhLost' = sliceExitBhLost,
  }

  action step = any {
    stepFp16WeightGemmWithFp32Accum,
    stepAcyclicFlushLockAndFp64Firewall,
    stepDeferredDecodeAndElideTerminalBh,
    stepOnDemandFlushBeforeForkOrReclaim,
  }

  val invZeroFp16AccumAuditViolations = (fp16AccumAuditViolations == 0)
  val invZeroLockOrderInversions = (lockOrderInversions == 0)
  val invZeroExactFirewallBreaches = (exactFirewallBreaches == 0)
  val invZeroSteadyHostKvSyncs = (steadyHostKvSyncs == 0)
  val invZeroStaleForkOrReclaimKv = (staleForkOrReclaimKv == 0)
  val invZeroSliceExitBhLost = (sliceExitBhLost == 0)

  val invAll = all {
    invZeroFp16AccumAuditViolations,
    invZeroLockOrderInversions,
    invZeroExactFirewallBreaches,
    invZeroSteadyHostKvSyncs,
    invZeroStaleForkOrReclaimKv,
    invZeroSliceExitBhLost,
  }

  run runDeferredKvAndFp16WeightLifecycle =
    init
      .then(init)
      .then(stepDeferredDecodeAndElideTerminalBh)
      .then(stepOnDemandFlushBeforeForkOrReclaim)
      .then(stepFp16WeightGemmWithFp32Accum)
      .then(stepAcyclicFlushLockAndFp64Firewall)
}

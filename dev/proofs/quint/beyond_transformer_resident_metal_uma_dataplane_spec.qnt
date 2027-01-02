// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerResidentMetalUmaDataplaneSpec.lean`.
// POO-unified Resident Metal UMA Dataplane Convergence: Resident Weight Cache,
// 1-CB Fused QKV/FFN Tapes, 0-ULP Batch-Invariant SIMD Reduction, Roofline & Firewall + 6 mutants.

module beyond_transformer_resident_metal_uma_dataplane_base {
  var guardStage: int
  var batchUlpDrift: int
  var tinyGpuLaunchPenaltyUs: int
  var exactFirewallViolations: int
  var umaStage: int
  var steadyWeightUploads: int
  var ffnInterHostXferBytes: int
  var reclaimUafFaults: int

  action init = all {
    guardStage' = 0,
    batchUlpDrift' = 0,
    tinyGpuLaunchPenaltyUs' = 0,
    exactFirewallViolations' = 0,
    umaStage' = 0,
    steadyWeightUploads' = 0,
    ffnInterHostXferBytes' = 0,
    reclaimUafFaults' = 0,
  }

  action stepBatchInvariantSimdReduce: bool = all {
    (guardStage == 0),
    guardStage' = 1,
    batchUlpDrift' = 0,
    tinyGpuLaunchPenaltyUs' = tinyGpuLaunchPenaltyUs, exactFirewallViolations' = exactFirewallViolations, umaStage' = umaStage, steadyWeightUploads' = steadyWeightUploads, ffnInterHostXferBytes' = ffnInterHostXferBytes, reclaimUafFaults' = reclaimUafFaults,
  }

  action stepRooflineAndFirewallGate: bool = all {
    (guardStage == 1),
    guardStage' = 2,
    tinyGpuLaunchPenaltyUs' = 0,
    exactFirewallViolations' = 0,
    batchUlpDrift' = batchUlpDrift, umaStage' = umaStage, steadyWeightUploads' = steadyWeightUploads, ffnInterHostXferBytes' = ffnInterHostXferBytes, reclaimUafFaults' = reclaimUafFaults,
  }

  action stepWarmResidentUmaWeights: bool = all {
    (umaStage == 0),
    umaStage' = 1,
    steadyWeightUploads' = 0,
    guardStage' = guardStage, batchUlpDrift' = batchUlpDrift, tinyGpuLaunchPenaltyUs' = tinyGpuLaunchPenaltyUs, exactFirewallViolations' = exactFirewallViolations, ffnInterHostXferBytes' = ffnInterHostXferBytes, reclaimUafFaults' = reclaimUafFaults,
  }

  action stepSteadyFusedQkvAndFfnCb: bool = all {
    (umaStage == 1),
    umaStage' = 2,
    steadyWeightUploads' = 0,
    ffnInterHostXferBytes' = 0,
    guardStage' = guardStage, batchUlpDrift' = batchUlpDrift, tinyGpuLaunchPenaltyUs' = tinyGpuLaunchPenaltyUs, exactFirewallViolations' = exactFirewallViolations, reclaimUafFaults' = reclaimUafFaults,
  }

  action stepFencedReclaimIdleUma: bool = all {
    (umaStage == 2),
    umaStage' = 3,
    reclaimUafFaults' = 0,
    guardStage' = guardStage, batchUlpDrift' = batchUlpDrift, tinyGpuLaunchPenaltyUs' = tinyGpuLaunchPenaltyUs, exactFirewallViolations' = exactFirewallViolations, steadyWeightUploads' = steadyWeightUploads, ffnInterHostXferBytes' = ffnInterHostXferBytes,
  }

  action baseStep = any {
    stepBatchInvariantSimdReduce,
    stepRooflineAndFirewallGate,
    stepWarmResidentUmaWeights,
    stepSteadyFusedQkvAndFfnCb,
    stepFencedReclaimIdleUma,
  }

  val invZeroUlpBatchInvariance = (batchUlpDrift == 0)
  val invZeroTinyGpuLaunchPenalty = (tinyGpuLaunchPenaltyUs == 0)
  val invZeroExactFirewallViolations = (exactFirewallViolations == 0)
  val invZeroSteadyWeightUploads = (steadyWeightUploads == 0)
  val invZeroFfnInterHostXfer = (ffnInterHostXferBytes == 0)
  val invZeroReclaimUafFaults = (reclaimUafFaults == 0)

  val invAll = all {
    invZeroUlpBatchInvariance,
    invZeroTinyGpuLaunchPenalty,
    invZeroExactFirewallViolations,
    invZeroSteadyWeightUploads,
    invZeroFfnInterHostXfer,
    invZeroReclaimUafFaults,
  }
}

module beyond_transformer_resident_metal_uma_dataplane_positive {
  import beyond_transformer_resident_metal_uma_dataplane_base.*
  export beyond_transformer_resident_metal_uma_dataplane_base.*

  action step = baseStep

  run runResidentMetalUmaDataplaneLifecycle =
    init
      .then(init)
      .then(stepWarmResidentUmaWeights)
      .then(stepSteadyFusedQkvAndFfnCb)
      .then(stepFencedReclaimIdleUma)
      .then(stepBatchInvariantSimdReduce)
      .then(stepRooflineAndFirewallGate)
}

module neg_per_wave_weight_reupload {
  import beyond_transformer_resident_metal_uma_dataplane_base.*

  action stepSteadyFusedQkvAndFfnCb__mut: bool = all {
    (umaStage == 1),
    umaStage' = 2,
    steadyWeightUploads' = 1,
    ffnInterHostXferBytes' = 0,
    guardStage' = guardStage, batchUlpDrift' = batchUlpDrift, tinyGpuLaunchPenaltyUs' = tinyGpuLaunchPenaltyUs, exactFirewallViolations' = exactFirewallViolations, reclaimUafFaults' = reclaimUafFaults,
  }

  action step = any {
    stepBatchInvariantSimdReduce,
    stepRooflineAndFirewallGate,
    stepWarmResidentUmaWeights,
    stepSteadyFusedQkvAndFfnCb__mut,
    stepFencedReclaimIdleUma,
  }

  run runResidentMetalUmaDataplaneLifecycle =
    init
      .then(init)
      .then(stepWarmResidentUmaWeights)
      .then(stepSteadyFusedQkvAndFfnCb)
      .then(stepFencedReclaimIdleUma)
      .then(stepBatchInvariantSimdReduce)
      .then(stepRooflineAndFirewallGate)
}

module neg_split_ffn_inter_host_xfer {
  import beyond_transformer_resident_metal_uma_dataplane_base.*

  action stepSteadyFusedQkvAndFfnCb__mut: bool = all {
    (umaStage == 1),
    umaStage' = 2,
    steadyWeightUploads' = 0,
    ffnInterHostXferBytes' = 65536,
    guardStage' = guardStage, batchUlpDrift' = batchUlpDrift, tinyGpuLaunchPenaltyUs' = tinyGpuLaunchPenaltyUs, exactFirewallViolations' = exactFirewallViolations, reclaimUafFaults' = reclaimUafFaults,
  }

  action step = any {
    stepBatchInvariantSimdReduce,
    stepRooflineAndFirewallGate,
    stepWarmResidentUmaWeights,
    stepSteadyFusedQkvAndFfnCb__mut,
    stepFencedReclaimIdleUma,
  }

  run runResidentMetalUmaDataplaneLifecycle =
    init
      .then(init)
      .then(stepWarmResidentUmaWeights)
      .then(stepSteadyFusedQkvAndFfnCb)
      .then(stepFencedReclaimIdleUma)
      .then(stepBatchInvariantSimdReduce)
      .then(stepRooflineAndFirewallGate)
}

module neg_unfenced_reclaim_uaf {
  import beyond_transformer_resident_metal_uma_dataplane_base.*

  action stepFencedReclaimIdleUma__mut: bool = all {
    (umaStage == 2),
    umaStage' = 3,
    reclaimUafFaults' = 1,
    guardStage' = guardStage, batchUlpDrift' = batchUlpDrift, tinyGpuLaunchPenaltyUs' = tinyGpuLaunchPenaltyUs, exactFirewallViolations' = exactFirewallViolations, steadyWeightUploads' = steadyWeightUploads, ffnInterHostXferBytes' = ffnInterHostXferBytes,
  }

  action step = any {
    stepBatchInvariantSimdReduce,
    stepRooflineAndFirewallGate,
    stepWarmResidentUmaWeights,
    stepSteadyFusedQkvAndFfnCb,
    stepFencedReclaimIdleUma__mut,
  }

  run runResidentMetalUmaDataplaneLifecycle =
    init
      .then(init)
      .then(stepWarmResidentUmaWeights)
      .then(stepSteadyFusedQkvAndFfnCb)
      .then(stepFencedReclaimIdleUma)
      .then(stepBatchInvariantSimdReduce)
      .then(stepRooflineAndFirewallGate)
}

module neg_batch_dependent_reduction_drift {
  import beyond_transformer_resident_metal_uma_dataplane_base.*

  action stepBatchInvariantSimdReduce__mut: bool = all {
    (guardStage == 0),
    guardStage' = 1,
    batchUlpDrift' = 3,
    tinyGpuLaunchPenaltyUs' = tinyGpuLaunchPenaltyUs, exactFirewallViolations' = exactFirewallViolations, umaStage' = umaStage, steadyWeightUploads' = steadyWeightUploads, ffnInterHostXferBytes' = ffnInterHostXferBytes, reclaimUafFaults' = reclaimUafFaults,
  }

  action step = any {
    stepBatchInvariantSimdReduce__mut,
    stepRooflineAndFirewallGate,
    stepWarmResidentUmaWeights,
    stepSteadyFusedQkvAndFfnCb,
    stepFencedReclaimIdleUma,
  }

  run runResidentMetalUmaDataplaneLifecycle =
    init
      .then(init)
      .then(stepWarmResidentUmaWeights)
      .then(stepSteadyFusedQkvAndFfnCb)
      .then(stepFencedReclaimIdleUma)
      .then(stepBatchInvariantSimdReduce)
      .then(stepRooflineAndFirewallGate)
}

module neg_unguarded_tiny_gpu_launch {
  import beyond_transformer_resident_metal_uma_dataplane_base.*

  action stepRooflineAndFirewallGate__mut: bool = all {
    (guardStage == 1),
    guardStage' = 2,
    tinyGpuLaunchPenaltyUs' = 120,
    exactFirewallViolations' = 0,
    batchUlpDrift' = batchUlpDrift, umaStage' = umaStage, steadyWeightUploads' = steadyWeightUploads, ffnInterHostXferBytes' = ffnInterHostXferBytes, reclaimUafFaults' = reclaimUafFaults,
  }

  action step = any {
    stepBatchInvariantSimdReduce,
    stepRooflineAndFirewallGate__mut,
    stepWarmResidentUmaWeights,
    stepSteadyFusedQkvAndFfnCb,
    stepFencedReclaimIdleUma,
  }

  run runResidentMetalUmaDataplaneLifecycle =
    init
      .then(init)
      .then(stepWarmResidentUmaWeights)
      .then(stepSteadyFusedQkvAndFfnCb)
      .then(stepFencedReclaimIdleUma)
      .then(stepBatchInvariantSimdReduce)
      .then(stepRooflineAndFirewallGate)
}

module neg_bypass_exact_precision_firewall {
  import beyond_transformer_resident_metal_uma_dataplane_base.*

  action stepRooflineAndFirewallGate__mut: bool = all {
    (guardStage == 1),
    guardStage' = 2,
    tinyGpuLaunchPenaltyUs' = 0,
    exactFirewallViolations' = 1,
    batchUlpDrift' = batchUlpDrift, umaStage' = umaStage, steadyWeightUploads' = steadyWeightUploads, ffnInterHostXferBytes' = ffnInterHostXferBytes, reclaimUafFaults' = reclaimUafFaults,
  }

  action step = any {
    stepBatchInvariantSimdReduce,
    stepRooflineAndFirewallGate__mut,
    stepWarmResidentUmaWeights,
    stepSteadyFusedQkvAndFfnCb,
    stepFencedReclaimIdleUma,
  }

  run runResidentMetalUmaDataplaneLifecycle =
    init
      .then(init)
      .then(stepWarmResidentUmaWeights)
      .then(stepSteadyFusedQkvAndFfnCb)
      .then(stepFencedReclaimIdleUma)
      .then(stepBatchInvariantSimdReduce)
      .then(stepRooflineAndFirewallGate)
}

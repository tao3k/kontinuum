// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaBlindTapeSpec.lean`.
// POO-unified Blind NVIDIA CUDA 256B Dispatch-Tape Actuator +
// Zero-Hardcoding 64B Silicon Register Shannon Probe + 6 delta mutants.

module beyond_transformer_cuda_blind_tape_base {
  var capsMagicValid: bool
  var hardcodedSkuEntries: int
  var probedOptinSmemBytes: int
  var derivedSramBudgetBytes: int
  var derivedPeakBwGbps: int
  var pingpongInterstageHbmBytes: int
  var completedSiliconProbes: int
  var explicitGpuFfiCount: int
  var hardcodedShaderCount: int
  var streamSubmitsPerWave: int
  var interlayerHostBounces: int
  var singleStream1CbCostUs: int
  var multiLaunchSyncCostUs: int
  var completedCudaTapeWaves: int

  action init = all {
    capsMagicValid' = true,
    hardcodedSkuEntries' = 0,
    probedOptinSmemBytes' = 101376,
    derivedSramBudgetBytes' = 101376,
    derivedPeakBwGbps' = 300,
    pingpongInterstageHbmBytes' = 0,
    completedSiliconProbes' = 0,
    explicitGpuFfiCount' = 13,
    hardcodedShaderCount' = 0,
    streamSubmitsPerWave' = 1,
    interlayerHostBounces' = 0,
    singleStream1CbCostUs' = 95,
    multiLaunchSyncCostUs' = 1420,
    completedCudaTapeWaves' = 0,
  }

  action stepDynamicCudaShannonProbe(adaGeneration: bool): bool = all {
    (completedSiliconProbes < 128),
    capsMagicValid' = true,
    hardcodedSkuEntries' = 0,
    probedOptinSmemBytes' = 101376,
    derivedSramBudgetBytes' = 101376,
    derivedPeakBwGbps' = 300,
    pingpongInterstageHbmBytes' = 0,
    completedSiliconProbes' = (completedSiliconProbes + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, hardcodedShaderCount' = hardcodedShaderCount, streamSubmitsPerWave' = streamSubmitsPerWave, interlayerHostBounces' = interlayerHostBounces, singleStream1CbCostUs' = singleStream1CbCostUs, multiLaunchSyncCostUs' = multiLaunchSyncCostUs,
    completedCudaTapeWaves' = completedCudaTapeWaves,
  }

  action stepCudaBlindTapeWave(fp16Weights: bool): bool = all {
    (completedCudaTapeWaves < 128),
    explicitGpuFfiCount' = 13,
    hardcodedShaderCount' = 0,
    streamSubmitsPerWave' = 1,
    interlayerHostBounces' = 0,
    singleStream1CbCostUs' = 95,
    multiLaunchSyncCostUs' = 1420,
    completedCudaTapeWaves' = (completedCudaTapeWaves + 1),
    capsMagicValid' = capsMagicValid, hardcodedSkuEntries' = hardcodedSkuEntries, probedOptinSmemBytes' = probedOptinSmemBytes, derivedSramBudgetBytes' = derivedSramBudgetBytes, derivedPeakBwGbps' = derivedPeakBwGbps, pingpongInterstageHbmBytes' = pingpongInterstageHbmBytes,
    completedSiliconProbes' = completedSiliconProbes,
  }

  action baseStep = any {
    {
      nondet adaGeneration = oneOf(Set(false, true))
      stepDynamicCudaShannonProbe(adaGeneration)
    },
    {
      nondet fp16Weights = oneOf(Set(false, true))
      stepCudaBlindTapeWave(fp16Weights)
    },
  }

  val invDynamicCudaShannonProbeSafety = and {
    (capsMagicValid == true),
    (hardcodedSkuEntries == 0),
    (derivedSramBudgetBytes == probedOptinSmemBytes),
    (derivedPeakBwGbps >= 1),
    (pingpongInterstageHbmBytes == 0),
    (completedSiliconProbes >= 0)
  }
  val invCudaBlindTapeActuatorSafety = and {
    (explicitGpuFfiCount == 13),
    (hardcodedShaderCount == 0),
    (streamSubmitsPerWave == 1),
    (interlayerHostBounces == 0),
    (singleStream1CbCostUs < multiLaunchSyncCostUs),
    (completedCudaTapeWaves >= 0)
  }

  val invAll = all {
    invDynamicCudaShannonProbeSafety,
    invCudaBlindTapeActuatorSafety,
  }
}

module beyond_transformer_cuda_blind_tape_positive {
  import beyond_transformer_cuda_blind_tape_base.*
  export beyond_transformer_cuda_blind_tape_base.*

  action step = baseStep

  run positiveBeyondTransformerCudaBlindTapeLifecycleTest =
    init
      .then(stepDynamicCudaShannonProbe(false))
      .then(stepDynamicCudaShannonProbe(true))
      .then(stepCudaBlindTapeWave(false))
      .then(stepCudaBlindTapeWave(true))
      .expect(and {
    invAll,
    (completedSiliconProbes == 2),
    (completedCudaTapeWaves == 2),
    (explicitGpuFfiCount == 13),
    (hardcodedShaderCount == 0),
    (hardcodedSkuEntries == 0),
    (derivedSramBudgetBytes == probedOptinSmemBytes),
    (streamSubmitsPerWave == 1),
    (interlayerHostBounces == 0)
  })
}

module neg_extra_cuda_vendor_ffi_leak_above_thirteen {
  import beyond_transformer_cuda_blind_tape_base.*

  action stepCudaBlindTapeWave__mut(fp16Weights: bool): bool = all {
    (completedCudaTapeWaves < 128),
    explicitGpuFfiCount' = 17,
    hardcodedShaderCount' = 0,
    streamSubmitsPerWave' = 1,
    interlayerHostBounces' = 0,
    singleStream1CbCostUs' = 95,
    multiLaunchSyncCostUs' = 1420,
    completedCudaTapeWaves' = (completedCudaTapeWaves + 1),
    capsMagicValid' = capsMagicValid, hardcodedSkuEntries' = hardcodedSkuEntries, probedOptinSmemBytes' = probedOptinSmemBytes, derivedSramBudgetBytes' = derivedSramBudgetBytes, derivedPeakBwGbps' = derivedPeakBwGbps, pingpongInterstageHbmBytes' = pingpongInterstageHbmBytes,
    completedSiliconProbes' = completedSiliconProbes,
  }

  action step = any {
    {
      nondet adaGeneration = oneOf(Set(false, true))
      stepDynamicCudaShannonProbe(adaGeneration)
    },
    {
      nondet fp16Weights = oneOf(Set(false, true))
      stepCudaBlindTapeWave__mut(fp16Weights)
    },
  }

  run positiveBeyondTransformerCudaBlindTapeLifecycleTest =
    init
      .then(stepDynamicCudaShannonProbe(false))
      .then(stepDynamicCudaShannonProbe(true))
      .then(stepCudaBlindTapeWave(false))
      .then(stepCudaBlindTapeWave(true))
      .expect(and {
    invAll,
    (completedSiliconProbes == 2),
    (completedCudaTapeWaves == 2),
    (explicitGpuFfiCount == 13),
    (hardcodedShaderCount == 0),
    (hardcodedSkuEntries == 0),
    (derivedSramBudgetBytes == probedOptinSmemBytes),
    (streamSubmitsPerWave == 1),
    (interlayerHostBounces == 0)
  })
}

module neg_hardcoded_cuda_shader_in_csrc_actuator {
  import beyond_transformer_cuda_blind_tape_base.*

  action stepCudaBlindTapeWave__mut(fp16Weights: bool): bool = all {
    (completedCudaTapeWaves < 128),
    explicitGpuFfiCount' = 13,
    hardcodedShaderCount' = 4,
    streamSubmitsPerWave' = 1,
    interlayerHostBounces' = 0,
    singleStream1CbCostUs' = 95,
    multiLaunchSyncCostUs' = 1420,
    completedCudaTapeWaves' = (completedCudaTapeWaves + 1),
    capsMagicValid' = capsMagicValid, hardcodedSkuEntries' = hardcodedSkuEntries, probedOptinSmemBytes' = probedOptinSmemBytes, derivedSramBudgetBytes' = derivedSramBudgetBytes, derivedPeakBwGbps' = derivedPeakBwGbps, pingpongInterstageHbmBytes' = pingpongInterstageHbmBytes,
    completedSiliconProbes' = completedSiliconProbes,
  }

  action step = any {
    {
      nondet adaGeneration = oneOf(Set(false, true))
      stepDynamicCudaShannonProbe(adaGeneration)
    },
    {
      nondet fp16Weights = oneOf(Set(false, true))
      stepCudaBlindTapeWave__mut(fp16Weights)
    },
  }

  run positiveBeyondTransformerCudaBlindTapeLifecycleTest =
    init
      .then(stepDynamicCudaShannonProbe(false))
      .then(stepDynamicCudaShannonProbe(true))
      .then(stepCudaBlindTapeWave(false))
      .then(stepCudaBlindTapeWave(true))
      .expect(and {
    invAll,
    (completedSiliconProbes == 2),
    (completedCudaTapeWaves == 2),
    (explicitGpuFfiCount == 13),
    (hardcodedShaderCount == 0),
    (hardcodedSkuEntries == 0),
    (derivedSramBudgetBytes == probedOptinSmemBytes),
    (streamSubmitsPerWave == 1),
    (interlayerHostBounces == 0)
  })
}

module neg_interlayer_host_sync_bounce_in_cuda_wave {
  import beyond_transformer_cuda_blind_tape_base.*

  action stepCudaBlindTapeWave__mut(fp16Weights: bool): bool = all {
    (completedCudaTapeWaves < 128),
    explicitGpuFfiCount' = 13,
    hardcodedShaderCount' = 0,
    streamSubmitsPerWave' = 1,
    interlayerHostBounces' = 7,
    singleStream1CbCostUs' = 95,
    multiLaunchSyncCostUs' = 1420,
    completedCudaTapeWaves' = (completedCudaTapeWaves + 1),
    capsMagicValid' = capsMagicValid, hardcodedSkuEntries' = hardcodedSkuEntries, probedOptinSmemBytes' = probedOptinSmemBytes, derivedSramBudgetBytes' = derivedSramBudgetBytes, derivedPeakBwGbps' = derivedPeakBwGbps, pingpongInterstageHbmBytes' = pingpongInterstageHbmBytes,
    completedSiliconProbes' = completedSiliconProbes,
  }

  action step = any {
    {
      nondet adaGeneration = oneOf(Set(false, true))
      stepDynamicCudaShannonProbe(adaGeneration)
    },
    {
      nondet fp16Weights = oneOf(Set(false, true))
      stepCudaBlindTapeWave__mut(fp16Weights)
    },
  }

  run positiveBeyondTransformerCudaBlindTapeLifecycleTest =
    init
      .then(stepDynamicCudaShannonProbe(false))
      .then(stepDynamicCudaShannonProbe(true))
      .then(stepCudaBlindTapeWave(false))
      .then(stepCudaBlindTapeWave(true))
      .expect(and {
    invAll,
    (completedSiliconProbes == 2),
    (completedCudaTapeWaves == 2),
    (explicitGpuFfiCount == 13),
    (hardcodedShaderCount == 0),
    (hardcodedSkuEntries == 0),
    (derivedSramBudgetBytes == probedOptinSmemBytes),
    (streamSubmitsPerWave == 1),
    (interlayerHostBounces == 0)
  })
}

module neg_hardcoded_gpu_sku_table_in_shannon_probe {
  import beyond_transformer_cuda_blind_tape_base.*

  action stepDynamicCudaShannonProbe__mut(adaGeneration: bool): bool = all {
    (completedSiliconProbes < 128),
    capsMagicValid' = true,
    hardcodedSkuEntries' = 3,
    probedOptinSmemBytes' = 101376,
    derivedSramBudgetBytes' = 101376,
    derivedPeakBwGbps' = 300,
    pingpongInterstageHbmBytes' = 0,
    completedSiliconProbes' = (completedSiliconProbes + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, hardcodedShaderCount' = hardcodedShaderCount, streamSubmitsPerWave' = streamSubmitsPerWave, interlayerHostBounces' = interlayerHostBounces, singleStream1CbCostUs' = singleStream1CbCostUs, multiLaunchSyncCostUs' = multiLaunchSyncCostUs,
    completedCudaTapeWaves' = completedCudaTapeWaves,
  }

  action step = any {
    {
      nondet adaGeneration = oneOf(Set(false, true))
      stepDynamicCudaShannonProbe__mut(adaGeneration)
    },
    {
      nondet fp16Weights = oneOf(Set(false, true))
      stepCudaBlindTapeWave(fp16Weights)
    },
  }

  run positiveBeyondTransformerCudaBlindTapeLifecycleTest =
    init
      .then(stepDynamicCudaShannonProbe(false))
      .then(stepDynamicCudaShannonProbe(true))
      .then(stepCudaBlindTapeWave(false))
      .then(stepCudaBlindTapeWave(true))
      .expect(and {
    invAll,
    (completedSiliconProbes == 2),
    (completedCudaTapeWaves == 2),
    (explicitGpuFfiCount == 13),
    (hardcodedShaderCount == 0),
    (hardcodedSkuEntries == 0),
    (derivedSramBudgetBytes == probedOptinSmemBytes),
    (streamSubmitsPerWave == 1),
    (interlayerHostBounces == 0)
  })
}

module neg_invalid_kcud_caps_magic_admitted {
  import beyond_transformer_cuda_blind_tape_base.*

  action stepDynamicCudaShannonProbe__mut(adaGeneration: bool): bool = all {
    (completedSiliconProbes < 128),
    capsMagicValid' = false,
    hardcodedSkuEntries' = 0,
    probedOptinSmemBytes' = 101376,
    derivedSramBudgetBytes' = 101376,
    derivedPeakBwGbps' = 300,
    pingpongInterstageHbmBytes' = 0,
    completedSiliconProbes' = (completedSiliconProbes + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, hardcodedShaderCount' = hardcodedShaderCount, streamSubmitsPerWave' = streamSubmitsPerWave, interlayerHostBounces' = interlayerHostBounces, singleStream1CbCostUs' = singleStream1CbCostUs, multiLaunchSyncCostUs' = multiLaunchSyncCostUs,
    completedCudaTapeWaves' = completedCudaTapeWaves,
  }

  action step = any {
    {
      nondet adaGeneration = oneOf(Set(false, true))
      stepDynamicCudaShannonProbe__mut(adaGeneration)
    },
    {
      nondet fp16Weights = oneOf(Set(false, true))
      stepCudaBlindTapeWave(fp16Weights)
    },
  }

  run positiveBeyondTransformerCudaBlindTapeLifecycleTest =
    init
      .then(stepDynamicCudaShannonProbe(false))
      .then(stepDynamicCudaShannonProbe(true))
      .then(stepCudaBlindTapeWave(false))
      .then(stepCudaBlindTapeWave(true))
      .expect(and {
    invAll,
    (completedSiliconProbes == 2),
    (completedCudaTapeWaves == 2),
    (explicitGpuFfiCount == 13),
    (hardcodedShaderCount == 0),
    (hardcodedSkuEntries == 0),
    (derivedSramBudgetBytes == probedOptinSmemBytes),
    (streamSubmitsPerWave == 1),
    (interlayerHostBounces == 0)
  })
}

module neg_mismatched_sram_budget_causes_hbm_spill {
  import beyond_transformer_cuda_blind_tape_base.*

  action stepDynamicCudaShannonProbe__mut(adaGeneration: bool): bool = all {
    (completedSiliconProbes < 128),
    capsMagicValid' = true,
    hardcodedSkuEntries' = 0,
    probedOptinSmemBytes' = 101376,
    derivedSramBudgetBytes' = 233472,
    derivedPeakBwGbps' = 300,
    pingpongInterstageHbmBytes' = 0,
    completedSiliconProbes' = (completedSiliconProbes + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, hardcodedShaderCount' = hardcodedShaderCount, streamSubmitsPerWave' = streamSubmitsPerWave, interlayerHostBounces' = interlayerHostBounces, singleStream1CbCostUs' = singleStream1CbCostUs, multiLaunchSyncCostUs' = multiLaunchSyncCostUs,
    completedCudaTapeWaves' = completedCudaTapeWaves,
  }

  action step = any {
    {
      nondet adaGeneration = oneOf(Set(false, true))
      stepDynamicCudaShannonProbe__mut(adaGeneration)
    },
    {
      nondet fp16Weights = oneOf(Set(false, true))
      stepCudaBlindTapeWave(fp16Weights)
    },
  }

  run positiveBeyondTransformerCudaBlindTapeLifecycleTest =
    init
      .then(stepDynamicCudaShannonProbe(false))
      .then(stepDynamicCudaShannonProbe(true))
      .then(stepCudaBlindTapeWave(false))
      .then(stepCudaBlindTapeWave(true))
      .expect(and {
    invAll,
    (completedSiliconProbes == 2),
    (completedCudaTapeWaves == 2),
    (explicitGpuFfiCount == 13),
    (hardcodedShaderCount == 0),
    (hardcodedSkuEntries == 0),
    (derivedSramBudgetBytes == probedOptinSmemBytes),
    (streamSubmitsPerWave == 1),
    (interlayerHostBounces == 0)
  })
}

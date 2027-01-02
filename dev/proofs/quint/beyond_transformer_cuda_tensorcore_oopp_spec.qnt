// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaTensorCoreOoppSpec.lean`.
// POO-unified Dynamic-CC Tensor Core MMA + Native OOPP x EMMU-KV Block-Sparse
// Attention + Whole-Model 1-CB/CUgraph & Async Double-Buffer + 6 delta mutants.

module beyond_transformer_cuda_tensorcore_oopp_base {
  var explicitGpuFfiCount: int
  var osMutexCount: int
  var pytorchTaxMib: int
  var usedVramMib: int
  var freeVramMib: int
  var syncSerialMs: int
  var asyncOverlapMs: int
  var allSmCoalescedRouter: bool
  var completedWholeModelSteps: int
  var probedCcMajor: int
  var fp32AccumAuditClean: bool
  var simtPrefillGflops: int
  var tcPrefillGflops: int
  var totalKvBlocks: int
  var activeOoppBlocks: int
  var dredPoisonLeak: int
  var completedOoppTcWaves: int

  action init = all {
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    pytorchTaxMib' = 0,
    usedVramMib' = 20555,
    freeVramMib' = 22564,
    syncSerialMs' = 358,
    asyncOverlapMs' = 294,
    allSmCoalescedRouter' = true,
    completedWholeModelSteps' = 0,
    probedCcMajor' = 8,
    fp32AccumAuditClean' = true,
    simtPrefillGflops' = 2019,
    tcPrefillGflops' = 37869,
    totalKvBlocks' = 128,
    activeOoppBlocks' = 20,
    dredPoisonLeak' = 0,
    completedOoppTcWaves' = 0,
  }

  action stepWholeModelCuGraphAndAsyncStream(useCuGraph: bool): bool = all {
    (completedWholeModelSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    pytorchTaxMib' = 0,
    usedVramMib' = 20555,
    freeVramMib' = 22564,
    syncSerialMs' = 358,
    asyncOverlapMs' = 294,
    allSmCoalescedRouter' = true,
    completedWholeModelSteps' = (completedWholeModelSteps + 1),
    probedCcMajor' = probedCcMajor, fp32AccumAuditClean' = fp32AccumAuditClean, simtPrefillGflops' = simtPrefillGflops, tcPrefillGflops' = tcPrefillGflops, totalKvBlocks' = totalKvBlocks, activeOoppBlocks' = activeOoppBlocks,
    dredPoisonLeak' = dredPoisonLeak, completedOoppTcWaves' = completedOoppTcWaves,
  }

  action stepDynamicTcOoppPrefillWave(causalMask: bool): bool = all {
    (completedOoppTcWaves < 128),
    probedCcMajor' = 8,
    fp32AccumAuditClean' = true,
    simtPrefillGflops' = 2019,
    tcPrefillGflops' = 37869,
    totalKvBlocks' = 128,
    activeOoppBlocks' = 20,
    dredPoisonLeak' = 0,
    completedOoppTcWaves' = (completedOoppTcWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, pytorchTaxMib' = pytorchTaxMib, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, syncSerialMs' = syncSerialMs,
    asyncOverlapMs' = asyncOverlapMs, allSmCoalescedRouter' = allSmCoalescedRouter, completedWholeModelSteps' = completedWholeModelSteps,
  }

  action baseStep = any {
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepWholeModelCuGraphAndAsyncStream(useCuGraph)
    },
    {
      nondet causalMask = oneOf(Set(false, true))
      stepDynamicTcOoppPrefillWave(causalMask)
    },
  }

  val invWholeModelCuGraphAndAsyncSafety = and {
    (explicitGpuFfiCount == 13),
    (osMutexCount == 0),
    (pytorchTaxMib == 0),
    (usedVramMib < freeVramMib),
    (asyncOverlapMs < syncSerialMs),
    (allSmCoalescedRouter == true),
    (completedWholeModelSteps >= 0)
  }
  val invDynamicTensorCoreOoppSafety = and {
    (probedCcMajor >= 8),
    (fp32AccumAuditClean == true),
    (tcPrefillGflops > simtPrefillGflops),
    (activeOoppBlocks < totalKvBlocks),
    (dredPoisonLeak == 0),
    (completedOoppTcWaves >= 0)
  }

  val invAll = all {
    invWholeModelCuGraphAndAsyncSafety,
    invDynamicTensorCoreOoppSafety,
  }
}

module beyond_transformer_cuda_tensorcore_oopp_positive {
  import beyond_transformer_cuda_tensorcore_oopp_base.*
  export beyond_transformer_cuda_tensorcore_oopp_base.*

  action step = baseStep

  run positiveBeyondTransformerCudaTensorCoreOoppLifecycleTest =
    init
      .then(stepDynamicTcOoppPrefillWave(true))
      .then(stepDynamicTcOoppPrefillWave(false))
      .then(stepWholeModelCuGraphAndAsyncStream(false))
      .then(stepWholeModelCuGraphAndAsyncStream(true))
      .expect(and {
    invAll,
    (completedOoppTcWaves == 2),
    (completedWholeModelSteps == 2),
    (probedCcMajor >= 8),
    (activeOoppBlocks < totalKvBlocks),
    (dredPoisonLeak == 0),
    (pytorchTaxMib == 0),
    (usedVramMib < freeVramMib),
    (asyncOverlapMs < syncSerialMs)
  })
}

module neg_fp16_accum_in_tensorcore_mma {
  import beyond_transformer_cuda_tensorcore_oopp_base.*

  action stepDynamicTcOoppPrefillWave__mut(causalMask: bool): bool = all {
    (completedOoppTcWaves < 128),
    probedCcMajor' = 8,
    fp32AccumAuditClean' = false,
    simtPrefillGflops' = 2019,
    tcPrefillGflops' = 37869,
    totalKvBlocks' = 128,
    activeOoppBlocks' = 20,
    dredPoisonLeak' = 0,
    completedOoppTcWaves' = (completedOoppTcWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, pytorchTaxMib' = pytorchTaxMib, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, syncSerialMs' = syncSerialMs,
    asyncOverlapMs' = asyncOverlapMs, allSmCoalescedRouter' = allSmCoalescedRouter, completedWholeModelSteps' = completedWholeModelSteps,
  }

  action step = any {
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepWholeModelCuGraphAndAsyncStream(useCuGraph)
    },
    {
      nondet causalMask = oneOf(Set(false, true))
      stepDynamicTcOoppPrefillWave__mut(causalMask)
    },
  }

  run positiveBeyondTransformerCudaTensorCoreOoppLifecycleTest =
    init
      .then(stepDynamicTcOoppPrefillWave(true))
      .then(stepDynamicTcOoppPrefillWave(false))
      .then(stepWholeModelCuGraphAndAsyncStream(false))
      .then(stepWholeModelCuGraphAndAsyncStream(true))
      .expect(and {
    invAll,
    (completedOoppTcWaves == 2),
    (completedWholeModelSteps == 2),
    (probedCcMajor >= 8),
    (activeOoppBlocks < totalKvBlocks),
    (dredPoisonLeak == 0),
    (pytorchTaxMib == 0),
    (usedVramMib < freeVramMib),
    (asyncOverlapMs < syncSerialMs)
  })
}

module neg_dense_flash_attention_o_l2_trap {
  import beyond_transformer_cuda_tensorcore_oopp_base.*

  action stepDynamicTcOoppPrefillWave__mut(causalMask: bool): bool = all {
    (completedOoppTcWaves < 128),
    probedCcMajor' = 8,
    fp32AccumAuditClean' = true,
    simtPrefillGflops' = 2019,
    tcPrefillGflops' = 37869,
    totalKvBlocks' = 128,
    activeOoppBlocks' = 128,
    dredPoisonLeak' = 0,
    completedOoppTcWaves' = (completedOoppTcWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, pytorchTaxMib' = pytorchTaxMib, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, syncSerialMs' = syncSerialMs,
    asyncOverlapMs' = asyncOverlapMs, allSmCoalescedRouter' = allSmCoalescedRouter, completedWholeModelSteps' = completedWholeModelSteps,
  }

  action step = any {
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepWholeModelCuGraphAndAsyncStream(useCuGraph)
    },
    {
      nondet causalMask = oneOf(Set(false, true))
      stepDynamicTcOoppPrefillWave__mut(causalMask)
    },
  }

  run positiveBeyondTransformerCudaTensorCoreOoppLifecycleTest =
    init
      .then(stepDynamicTcOoppPrefillWave(true))
      .then(stepDynamicTcOoppPrefillWave(false))
      .then(stepWholeModelCuGraphAndAsyncStream(false))
      .then(stepWholeModelCuGraphAndAsyncStream(true))
      .expect(and {
    invAll,
    (completedOoppTcWaves == 2),
    (completedWholeModelSteps == 2),
    (probedCcMajor >= 8),
    (activeOoppBlocks < totalKvBlocks),
    (dredPoisonLeak == 0),
    (pytorchTaxMib == 0),
    (usedVramMib < freeVramMib),
    (asyncOverlapMs < syncSerialMs)
  })
}

module neg_dred_retracted_block_poison_leak {
  import beyond_transformer_cuda_tensorcore_oopp_base.*

  action stepDynamicTcOoppPrefillWave__mut(causalMask: bool): bool = all {
    (completedOoppTcWaves < 128),
    probedCcMajor' = 8,
    fp32AccumAuditClean' = true,
    simtPrefillGflops' = 2019,
    tcPrefillGflops' = 37869,
    totalKvBlocks' = 128,
    activeOoppBlocks' = 20,
    dredPoisonLeak' = 4,
    completedOoppTcWaves' = (completedOoppTcWaves + 1),
    explicitGpuFfiCount' = explicitGpuFfiCount, osMutexCount' = osMutexCount, pytorchTaxMib' = pytorchTaxMib, usedVramMib' = usedVramMib, freeVramMib' = freeVramMib, syncSerialMs' = syncSerialMs,
    asyncOverlapMs' = asyncOverlapMs, allSmCoalescedRouter' = allSmCoalescedRouter, completedWholeModelSteps' = completedWholeModelSteps,
  }

  action step = any {
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepWholeModelCuGraphAndAsyncStream(useCuGraph)
    },
    {
      nondet causalMask = oneOf(Set(false, true))
      stepDynamicTcOoppPrefillWave__mut(causalMask)
    },
  }

  run positiveBeyondTransformerCudaTensorCoreOoppLifecycleTest =
    init
      .then(stepDynamicTcOoppPrefillWave(true))
      .then(stepDynamicTcOoppPrefillWave(false))
      .then(stepWholeModelCuGraphAndAsyncStream(false))
      .then(stepWholeModelCuGraphAndAsyncStream(true))
      .expect(and {
    invAll,
    (completedOoppTcWaves == 2),
    (completedWholeModelSteps == 2),
    (probedCcMajor >= 8),
    (activeOoppBlocks < totalKvBlocks),
    (dredPoisonLeak == 0),
    (pytorchTaxMib == 0),
    (usedVramMib < freeVramMib),
    (asyncOverlapMs < syncSerialMs)
  })
}

module neg_pytorch_vram_tax_overflows_l4 {
  import beyond_transformer_cuda_tensorcore_oopp_base.*

  action stepWholeModelCuGraphAndAsyncStream__mut(useCuGraph: bool): bool = all {
    (completedWholeModelSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    pytorchTaxMib' = 0,
    usedVramMib' = 23755,
    freeVramMib' = 22564,
    syncSerialMs' = 358,
    asyncOverlapMs' = 294,
    allSmCoalescedRouter' = true,
    completedWholeModelSteps' = (completedWholeModelSteps + 1),
    probedCcMajor' = probedCcMajor, fp32AccumAuditClean' = fp32AccumAuditClean, simtPrefillGflops' = simtPrefillGflops, tcPrefillGflops' = tcPrefillGflops, totalKvBlocks' = totalKvBlocks, activeOoppBlocks' = activeOoppBlocks,
    dredPoisonLeak' = dredPoisonLeak, completedOoppTcWaves' = completedOoppTcWaves,
  }

  action step = any {
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepWholeModelCuGraphAndAsyncStream__mut(useCuGraph)
    },
    {
      nondet causalMask = oneOf(Set(false, true))
      stepDynamicTcOoppPrefillWave(causalMask)
    },
  }

  run positiveBeyondTransformerCudaTensorCoreOoppLifecycleTest =
    init
      .then(stepDynamicTcOoppPrefillWave(true))
      .then(stepDynamicTcOoppPrefillWave(false))
      .then(stepWholeModelCuGraphAndAsyncStream(false))
      .then(stepWholeModelCuGraphAndAsyncStream(true))
      .expect(and {
    invAll,
    (completedOoppTcWaves == 2),
    (completedWholeModelSteps == 2),
    (probedCcMajor >= 8),
    (activeOoppBlocks < totalKvBlocks),
    (dredPoisonLeak == 0),
    (pytorchTaxMib == 0),
    (usedVramMib < freeVramMib),
    (asyncOverlapMs < syncSerialMs)
  })
}

module neg_unoverlapped_serial_pcie_dma {
  import beyond_transformer_cuda_tensorcore_oopp_base.*

  action stepWholeModelCuGraphAndAsyncStream__mut(useCuGraph: bool): bool = all {
    (completedWholeModelSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    pytorchTaxMib' = 0,
    usedVramMib' = 20555,
    freeVramMib' = 22564,
    syncSerialMs' = 358,
    asyncOverlapMs' = 390,
    allSmCoalescedRouter' = true,
    completedWholeModelSteps' = (completedWholeModelSteps + 1),
    probedCcMajor' = probedCcMajor, fp32AccumAuditClean' = fp32AccumAuditClean, simtPrefillGflops' = simtPrefillGflops, tcPrefillGflops' = tcPrefillGflops, totalKvBlocks' = totalKvBlocks, activeOoppBlocks' = activeOoppBlocks,
    dredPoisonLeak' = dredPoisonLeak, completedOoppTcWaves' = completedOoppTcWaves,
  }

  action step = any {
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepWholeModelCuGraphAndAsyncStream__mut(useCuGraph)
    },
    {
      nondet causalMask = oneOf(Set(false, true))
      stepDynamicTcOoppPrefillWave(causalMask)
    },
  }

  run positiveBeyondTransformerCudaTensorCoreOoppLifecycleTest =
    init
      .then(stepDynamicTcOoppPrefillWave(true))
      .then(stepDynamicTcOoppPrefillWave(false))
      .then(stepWholeModelCuGraphAndAsyncStream(false))
      .then(stepWholeModelCuGraphAndAsyncStream(true))
      .expect(and {
    invAll,
    (completedOoppTcWaves == 2),
    (completedWholeModelSteps == 2),
    (probedCcMajor >= 8),
    (activeOoppBlocks < totalKvBlocks),
    (dredPoisonLeak == 0),
    (pytorchTaxMib == 0),
    (usedVramMib < freeVramMib),
    (asyncOverlapMs < syncSerialMs)
  })
}

module neg_single_block_uncoalesced_moe_router {
  import beyond_transformer_cuda_tensorcore_oopp_base.*

  action stepWholeModelCuGraphAndAsyncStream__mut(useCuGraph: bool): bool = all {
    (completedWholeModelSteps < 128),
    explicitGpuFfiCount' = 13,
    osMutexCount' = 0,
    pytorchTaxMib' = 0,
    usedVramMib' = 20555,
    freeVramMib' = 22564,
    syncSerialMs' = 358,
    asyncOverlapMs' = 294,
    allSmCoalescedRouter' = false,
    completedWholeModelSteps' = (completedWholeModelSteps + 1),
    probedCcMajor' = probedCcMajor, fp32AccumAuditClean' = fp32AccumAuditClean, simtPrefillGflops' = simtPrefillGflops, tcPrefillGflops' = tcPrefillGflops, totalKvBlocks' = totalKvBlocks, activeOoppBlocks' = activeOoppBlocks,
    dredPoisonLeak' = dredPoisonLeak, completedOoppTcWaves' = completedOoppTcWaves,
  }

  action step = any {
    {
      nondet useCuGraph = oneOf(Set(false, true))
      stepWholeModelCuGraphAndAsyncStream__mut(useCuGraph)
    },
    {
      nondet causalMask = oneOf(Set(false, true))
      stepDynamicTcOoppPrefillWave(causalMask)
    },
  }

  run positiveBeyondTransformerCudaTensorCoreOoppLifecycleTest =
    init
      .then(stepDynamicTcOoppPrefillWave(true))
      .then(stepDynamicTcOoppPrefillWave(false))
      .then(stepWholeModelCuGraphAndAsyncStream(false))
      .then(stepWholeModelCuGraphAndAsyncStream(true))
      .expect(and {
    invAll,
    (completedOoppTcWaves == 2),
    (completedWholeModelSteps == 2),
    (probedCcMajor >= 8),
    (activeOoppBlocks < totalKvBlocks),
    (dredPoisonLeak == 0),
    (pytorchTaxMib == 0),
    (usedVramMib < freeVramMib),
    (asyncOverlapMs < syncSerialMs)
  })
}

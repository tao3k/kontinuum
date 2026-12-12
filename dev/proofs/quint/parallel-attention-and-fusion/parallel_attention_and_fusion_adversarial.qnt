// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial negative-control mutant suite for `parallel_attention_and_fusion`.
// Each mutant injects one concrete failure mode and must be rejected by `invAll`.

module parallel_attention_and_fusion_adversarial {
  import parallel_attention_and_fusion.* from "./parallel_attention_and_fusion"

  // Mutant 1: CPU GQA workers share a single `att_buf` (data race across threads).
  action buggyCpuSharedAttRace: bool = all {
    activeBackend' = 0, cpuGqaWorkers' = 8,
    cpuWorkerAttAliased' = true, cpuWorkerAttBytesOnGpu' = 0,
    cpuGqaReallocs' = 1, cpuGqaParityOk' = true,
    metalAmxWukActive' = metalAmxWukActive, metalAmxWuvActive' = metalAmxWuvActive,
    metalAmxSramBytes' = metalAmxSramBytes, metalAmxTailOob' = metalAmxTailOob,
    metalAmxParityOk' = metalAmxParityOk, cudaMultiProjAligned' = cudaMultiProjAligned,
    cudaMultiProjActive' = cudaMultiProjActive, cudaMoeReduceCanonical' = cudaMoeReduceCanonical,
    cudaLayer0RmsHoisted' = cudaLayer0RmsHoisted, cudaFinalRmsApplied' = cudaFinalRmsApplied,
    cudaCrossLayerSmemBytes' = cudaCrossLayerSmemBytes, cudaFusionParityOk' = cudaFusionParityOk,
  }

  // Mutant 2: GPU backend eagerly allocates CPU worker_att scratch (violates 0 B GPU guarantee).
  action buggyGpuAllocatesCpuAttScratch: bool = all {
    activeBackend' = 1, cpuGqaWorkers' = cpuGqaWorkers,
    cpuWorkerAttAliased' = false, cpuWorkerAttBytesOnGpu' = 131072,
    cpuGqaReallocs' = cpuGqaReallocs, cpuGqaParityOk' = cpuGqaParityOk,
    metalAmxWukActive' = true, metalAmxWuvActive' = true,
    metalAmxSramBytes' = 3456, metalAmxTailOob' = false,
    metalAmxParityOk' = true, cudaMultiProjAligned' = cudaMultiProjAligned,
    cudaMultiProjActive' = cudaMultiProjActive, cudaMoeReduceCanonical' = cudaMoeReduceCanonical,
    cudaLayer0RmsHoisted' = cudaLayer0RmsHoisted, cudaFinalRmsApplied' = cudaFinalRmsApplied,
    cudaCrossLayerSmemBytes' = cudaCrossLayerSmemBytes, cudaFusionParityOk' = cudaFusionParityOk,
  }

  // Mutant 3: Metal batched AMX MLA kernel writes past unaligned `r_kv` / `d_v` boundary.
  action buggyMetalAmxTailOob: bool = all {
    activeBackend' = 1, cpuGqaWorkers' = cpuGqaWorkers,
    cpuWorkerAttAliased' = false, cpuWorkerAttBytesOnGpu' = 0,
    cpuGqaReallocs' = cpuGqaReallocs, cpuGqaParityOk' = cpuGqaParityOk,
    metalAmxWukActive' = true, metalAmxWuvActive' = true,
    metalAmxSramBytes' = 3456, metalAmxTailOob' = true,
    metalAmxParityOk' = true, cudaMultiProjAligned' = cudaMultiProjAligned,
    cudaMultiProjActive' = cudaMultiProjActive, cudaMoeReduceCanonical' = cudaMoeReduceCanonical,
    cudaLayer0RmsHoisted' = cudaLayer0RmsHoisted, cudaFinalRmsApplied' = cudaFinalRmsApplied,
    cudaCrossLayerSmemBytes' = cudaCrossLayerSmemBytes, cudaFusionParityOk' = cudaFusionParityOk,
  }

  // Mutant 4: Metal batched AMX MLA allocates TG SRAM beyond 32 KiB Apple Silicon limit.
  action buggyMetalAmxSramOverflow: bool = all {
    activeBackend' = 1, cpuGqaWorkers' = cpuGqaWorkers,
    cpuWorkerAttAliased' = false, cpuWorkerAttBytesOnGpu' = 0,
    cpuGqaReallocs' = cpuGqaReallocs, cpuGqaParityOk' = cpuGqaParityOk,
    metalAmxWukActive' = true, metalAmxWuvActive' = true,
    metalAmxSramBytes' = 40960, metalAmxTailOob' = false,
    metalAmxParityOk' = true, cudaMultiProjAligned' = cudaMultiProjAligned,
    cudaMultiProjActive' = cudaMultiProjActive, cudaMoeReduceCanonical' = cudaMoeReduceCanonical,
    cudaLayer0RmsHoisted' = cudaLayer0RmsHoisted, cudaFinalRmsApplied' = cudaFinalRmsApplied,
    cudaCrossLayerSmemBytes' = cudaCrossLayerSmemBytes, cudaFusionParityOk' = cudaFusionParityOk,
  }

  // Mutant 5: CUDA 3-way heterogeneous MLA Multi-Proj bypasses block-alignment check.
  action buggyCudaMultiProjUnalignedBypass: bool = all {
    activeBackend' = 2, cpuGqaWorkers' = cpuGqaWorkers,
    cpuWorkerAttAliased' = false, cpuWorkerAttBytesOnGpu' = 0,
    cpuGqaReallocs' = cpuGqaReallocs, cpuGqaParityOk' = cpuGqaParityOk,
    metalAmxWukActive' = metalAmxWukActive, metalAmxWuvActive' = metalAmxWuvActive,
    metalAmxSramBytes' = metalAmxSramBytes, metalAmxTailOob' = metalAmxTailOob,
    metalAmxParityOk' = metalAmxParityOk, cudaMultiProjAligned' = false,
    cudaMultiProjActive' = true, cudaMoeReduceCanonical' = true,
    cudaLayer0RmsHoisted' = true, cudaFinalRmsApplied' = true,
    cudaCrossLayerSmemBytes' = 3072, cudaFusionParityOk' = true,
  }

  // Mutant 6: CUDA cross-layer fused MoE reduce + RMSNorm skips hoisted Layer-0 RMSNorm or final RMSNorm.
  action buggyCudaDropFinalRms: bool = all {
    activeBackend' = 2, cpuGqaWorkers' = cpuGqaWorkers,
    cpuWorkerAttAliased' = false, cpuWorkerAttBytesOnGpu' = 0,
    cpuGqaReallocs' = cpuGqaReallocs, cpuGqaParityOk' = cpuGqaParityOk,
    metalAmxWukActive' = metalAmxWukActive, metalAmxWuvActive' = metalAmxWuvActive,
    metalAmxSramBytes' = metalAmxSramBytes, metalAmxTailOob' = metalAmxTailOob,
    metalAmxParityOk' = metalAmxParityOk, cudaMultiProjAligned' = true,
    cudaMultiProjActive' = true, cudaMoeReduceCanonical' = true,
    cudaLayer0RmsHoisted' = true, cudaFinalRmsApplied' = false,
    cudaCrossLayerSmemBytes' = 1024, cudaFusionParityOk' = true,
  }

  // Mutant 7: CUDA fused MoE canonical reduce + RMSNorm breaks 0-ULP parity with unfused pass.
  action buggyCudaFusedMoeRmsDrift: bool = all {
    activeBackend' = 2, cpuGqaWorkers' = cpuGqaWorkers,
    cpuWorkerAttAliased' = false, cpuWorkerAttBytesOnGpu' = 0,
    cpuGqaReallocs' = cpuGqaReallocs, cpuGqaParityOk' = cpuGqaParityOk,
    metalAmxWukActive' = metalAmxWukActive, metalAmxWuvActive' = metalAmxWuvActive,
    metalAmxSramBytes' = metalAmxSramBytes, metalAmxTailOob' = metalAmxTailOob,
    metalAmxParityOk' = metalAmxParityOk, cudaMultiProjAligned' = true,
    cudaMultiProjActive' = true, cudaMoeReduceCanonical' = false,
    cudaLayer0RmsHoisted' = true, cudaFinalRmsApplied' = true,
    cudaCrossLayerSmemBytes' = 1024, cudaFusionParityOk' = false,
  }

  run cleanEndToEndTraceTest =
    init
      .then(cpuGqaParallelStep(8))
      .then(cpuGqaParallelStep(4))
      .then(metalMlaBatchedAmxStep(true))
      .then(metalMlaBatchedAmxStep(false))
      .then(cudaMlaMoeCrossLayerStep(true, true))
      .then(cudaMlaMoeCrossLayerStep(false, true))
      .expect(invAll)

  run mutantCpuSharedAttRaceCaughtTest =
    init.then(buggyCpuSharedAttRace).expect(not(invCpuGqaWorkerAttDisjoint))

  run mutantGpuAllocatesCpuAttCaughtTest =
    init.then(buggyGpuAllocatesCpuAttScratch).expect(not(invCpuGqaZeroGpuScratchAndZeroChurn))

  run mutantMetalAmxTailOobCaughtTest =
    init.then(buggyMetalAmxTailOob).expect(not(invMetalMlaAmxTailSafeAndParity))

  run mutantMetalAmxSramOverflowCaughtTest =
    init.then(buggyMetalAmxSramOverflow).expect(not(invMetalMlaAmxSramBounded))

  run mutantCudaMultiProjUnalignedCaughtTest =
    init.then(buggyCudaMultiProjUnalignedBypass).expect(not(invCudaMultiProjFailClosedAlignment))

  run mutantCudaDropFinalRmsCaughtTest =
    init.then(buggyCudaDropFinalRms).expect(not(invCudaMoeCrossLayerCanonicalAndHoisted))

  run mutantCudaFusedMoeRmsDriftCaughtTest =
    init.then(buggyCudaFusedMoeRmsDrift).expect(not(invCudaCrossLayerSmemBoundedAndParity))
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial negative-control mutant suite for `portable_state_moe_parallel`.
// Each mutant injects one real failure mode and must be caught by `invAll`.

module portable_state_moe_parallel_adversarial {
  import portable_state_moe_parallel.* from "./portable_state_moe_parallel"

  // Mutant 1: destination accepts `'paged-kv` descriptor on an `'ssm-snapshot` shard.
  action buggyCrossStateMigrate: bool = all {
    srcStateKind' = srcStateKind, dstStateKind' = dstStateKind,
    descExported' = descExported, descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp, dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest, dstDigest' = dstDigest,
    descMatPos' = descMatPos, liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts, liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs, cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs, cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = metalMoe4SgEnabled, metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk, cudaCoreBlockDim' = cudaCoreBlockDim,
    cudaRmsSmemBytes' = cudaRmsSmemBytes, cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
    crossStateMigrated' = true,
    custodyDowngraded' = custodyDowngraded, slabAllocOnRejected' = slabAllocOnRejected,
  }

  // Mutant 2: Audit0ULP destination admits a FastCommodity portable checkpoint.
  action buggyCustodyDowngrade: bool = all {
    srcStateKind' = srcStateKind, dstStateKind' = dstStateKind,
    descExported' = descExported, descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp, dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest, dstDigest' = dstDigest,
    descMatPos' = descMatPos, liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts, liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs, cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs, cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = metalMoe4SgEnabled, metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk, cudaCoreBlockDim' = cudaCoreBlockDim,
    cudaRmsSmemBytes' = cudaRmsSmemBytes, cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = true, slabAllocOnRejected' = slabAllocOnRejected,
  }

  // Mutant 3: rejected portable migration leaks HBM slabs before failing closed.
  action buggyLeakSlabOnReject: bool = all {
    srcStateKind' = srcStateKind, dstStateKind' = dstStateKind,
    descExported' = descExported, descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp, dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest, dstDigest' = dstDigest,
    descMatPos' = descMatPos, liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts, liveReceipts' = liveReceipts,
    liveCowSlabs' = 4, cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs, cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = metalMoe4SgEnabled, metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk, cudaCoreBlockDim' = cudaCoreBlockDim,
    cudaRmsSmemBytes' = cudaRmsSmemBytes, cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded, slabAllocOnRejected' = true,
  }

  // Mutant 4: CPU MLA/MoE re-allocates heap scratch in steady state (malloc churn).
  action buggyCpuScratchChurn: bool = all {
    srcStateKind' = srcStateKind, dstStateKind' = dstStateKind,
    descExported' = descExported, descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp, dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest, dstDigest' = dstDigest,
    descMatPos' = descMatPos, liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts, liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs, cpuScratchAllocBytes' = 65536,
    cpuSteadyReallocs' = 15, cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = metalMoe4SgEnabled, metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk, cudaCoreBlockDim' = cudaCoreBlockDim,
    cudaRmsSmemBytes' = cudaRmsSmemBytes, cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded, slabAllocOnRejected' = slabAllocOnRejected,
  }

  // Mutant 5: Metal 4-simdgroup grouped AMX MoE overflows 32 KiB TG SRAM ceiling.
  action buggyMetalSramOverflow: bool = all {
    srcStateKind' = srcStateKind, dstStateKind' = dstStateKind,
    descExported' = descExported, descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp, dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest, dstDigest' = dstDigest,
    descMatPos' = descMatPos, liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts, liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs, cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs, cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = true, metalMoe4SgSramBytes' = 36864,
    metalMoe4SgParityOk' = metalMoe4SgParityOk, cudaCoreBlockDim' = cudaCoreBlockDim,
    cudaRmsSmemBytes' = cudaRmsSmemBytes, cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded, slabAllocOnRejected' = slabAllocOnRejected,
  }

  // Mutant 6: CUDA core kernel regresses to serial 1-thread `<<<1, 1>>>` launch.
  action buggyCudaSerialCoreLaunch: bool = all {
    srcStateKind' = srcStateKind, dstStateKind' = dstStateKind,
    descExported' = descExported, descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp, dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest, dstDigest' = dstDigest,
    descMatPos' = descMatPos, liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts, liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs, cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs, cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = metalMoe4SgEnabled, metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk, cudaCoreBlockDim' = 1,
    cudaRmsSmemBytes' = cudaRmsSmemBytes, cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = true,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded, slabAllocOnRejected' = slabAllocOnRejected,
  }

  // Mutant 7: CUDA fused residual+RMSNorm breaks 0-ULP parity with unfused pass.
  action buggyCudaFusedRmsDrift: bool = all {
    srcStateKind' = srcStateKind, dstStateKind' = dstStateKind,
    descExported' = descExported, descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp, dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest, dstDigest' = dstDigest,
    descMatPos' = descMatPos, liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts, liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs, cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs, cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = metalMoe4SgEnabled, metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk, cudaCoreBlockDim' = 256,
    cudaRmsSmemBytes' = 1024, cudaCoreParityOk' = false,
    cudaSerialLaunchDetected' = false,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded, slabAllocOnRejected' = slabAllocOnRejected,
  }

  run cleanEndToEndTraceTest =
    init
      .then(exportPortableDescriptor(2, 27, true))
      .then(configureDestination(2, true, 42))
      .then(attemptPortableMigrate)
      .then(runCpuParallelMlaMoe(true))
      .then(runMetalMoe4Sg(true))
      .then(runCudaParallelCore)
      .expect(invAll)

  run mutant1CrossStateCaughtTest =
    init.then(exportPortableDescriptor(0, 27, true))
        .then(configureDestination(2, true, 42))
        .then(buggyCrossStateMigrate)
        .expect(not(invNoCrossStateKindMigration))

  run mutant2CustodyDowngradeCaughtTest =
    init.then(exportPortableDescriptor(1, 32, false))
        .then(configureDestination(1, true, 42))
        .then(buggyCustodyDowngrade)
        .expect(not(invNoCustodyDowngradeOnMigrate))

  run mutant3SlabLeakOnRejectCaughtTest =
    init.then(exportPortableDescriptor(0, 16, true))
        .then(configureDestination(1, true, 42))
        .then(buggyLeakSlabOnReject)
        .expect(not(invZeroSlabAllocOnRejectedMigrate))

  run mutant4CpuScratchChurnCaughtTest =
    init.then(buggyCpuScratchChurn)
        .expect(not(invCpuParallelZeroChurnAndParity))

  run mutant5MetalSramOverflowCaughtTest =
    init.then(buggyMetalSramOverflow)
        .expect(not(invMetalMoe4SgSramBoundedAndParity))

  run mutant6CudaSerialLaunchCaughtTest =
    init.then(buggyCudaSerialCoreLaunch)
        .expect(not(invCudaCoreWarpAlignedAndNoSerial))

  run mutant7CudaFusedRmsDriftCaughtTest =
    init.then(buggyCudaFusedRmsDrift)
        .expect(not(invCudaFusedRmsSmemBoundedAndParity))
}

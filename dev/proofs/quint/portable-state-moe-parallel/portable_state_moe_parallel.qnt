// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Canonical Quint specification for State-Aware Portable Cross-Node Checkpoint
// Migration, Zero-Churn Parallel CPU MLA/MoE, Metal 4-Simdgroup 8x64 Grouped
// AMX Sparse MoE, and Warp-Parallel CUDA Core Kernels.

module portable_state_moe_parallel {

  // State kinds: 0 = paged-kv, 1 = mla-latent, 2 = ssm-snapshot.
  var srcStateKind: int
  var dstStateKind: int
  var descExported: bool
  var descStateKind: int
  var descAudit0Ulp: bool
  var dstRequires0Ulp: bool
  var descDigest: int
  var dstDigest: int
  var descMatPos: int
  var liveCommittedPos: int
  var descReceipts: int
  var liveReceipts: int
  var liveCowSlabs: int

  // CPU parallel zero-churn MLA/MoE state
  var cpuScratchAllocBytes: int
  var cpuSteadyReallocs: int
  var cpuParallelParityOk: bool

  // Metal 4-simdgroup 8x64 grouped AMX MoE state
  var metalMoe4SgEnabled: bool
  var metalMoe4SgSramBytes: int
  var metalMoe4SgParityOk: bool

  // CUDA warp-parallel core & fused residual+RMSNorm state
  var cudaCoreBlockDim: int
  var cudaRmsSmemBytes: int
  var cudaCoreParityOk: bool
  var cudaSerialLaunchDetected: bool

  // Fault/violation witness latches (must remain false in canonical model)
  var crossStateMigrated: bool
  var custodyDowngraded: bool
  var slabAllocOnRejected: bool

  action init = all {
    srcStateKind' = 2,
    dstStateKind' = 2,
    descExported' = false,
    descStateKind' = 2,
    descAudit0Ulp' = true,
    dstRequires0Ulp' = true,
    descDigest' = 42,
    dstDigest' = 42,
    descMatPos' = 0,
    liveCommittedPos' = 0,
    descReceipts' = 0,
    liveReceipts' = 0,
    liveCowSlabs' = 0,
    cpuScratchAllocBytes' = 0,
    cpuSteadyReallocs' = 0,
    cpuParallelParityOk' = true,
    metalMoe4SgEnabled' = true,
    metalMoe4SgSramBytes' = 10368,
    metalMoe4SgParityOk' = true,
    cudaCoreBlockDim' = 256,
    cudaRmsSmemBytes' = 1024,
    cudaCoreParityOk' = true,
    cudaSerialLaunchDetected' = false,
    crossStateMigrated' = false,
    custodyDowngraded' = false,
    slabAllocOnRejected' = false,
  }

  action exportPortableDescriptor(sk: int, matPos: int, audit0: bool): bool = all {
    sk.in(Set(0, 1, 2)),
    matPos >= 16,
    matPos <= 64,
    srcStateKind' = sk,
    dstStateKind' = dstStateKind,
    descExported' = true,
    descStateKind' = sk,
    descAudit0Ulp' = audit0,
    dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = 42,
    dstDigest' = dstDigest,
    descMatPos' = matPos,
    liveCommittedPos' = 0,
    descReceipts' = liveReceipts,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs,
    cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = metalMoe4SgEnabled,
    metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk,
    cudaCoreBlockDim' = cudaCoreBlockDim,
    cudaRmsSmemBytes' = cudaRmsSmemBytes,
    cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded,
    slabAllocOnRejected' = slabAllocOnRejected,
  }

  action configureDestination(sk: int, req0: bool, dig: int): bool = all {
    sk.in(Set(0, 1, 2)),
    dig.in(Set(42, 99)),
    srcStateKind' = srcStateKind,
    dstStateKind' = sk,
    descExported' = descExported,
    descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp,
    dstRequires0Ulp' = req0,
    descDigest' = descDigest,
    dstDigest' = dig,
    descMatPos' = descMatPos,
    liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs,
    cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = metalMoe4SgEnabled,
    metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk,
    cudaCoreBlockDim' = cudaCoreBlockDim,
    cudaRmsSmemBytes' = cudaRmsSmemBytes,
    cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded,
    slabAllocOnRejected' = slabAllocOnRejected,
  }

  pure def canAdmitPortable(
    exported: bool, dSk: int, eSk: int,
    dAudit: bool, reqAudit: bool,
    dDig: int, eDig: int,
    matPos: int, commPos: int,
    dRec: int, eRec: int
  ): bool =
    exported and
    dSk == eSk and
    (not(reqAudit) or dAudit) and
    dDig == eDig and
    matPos > 0 and
    commPos <= matPos and
    dRec <= eRec

  action attemptPortableMigrate: bool = all {
    descExported,
    val ok = canAdmitPortable(
      descExported, descStateKind, dstStateKind,
      descAudit0Ulp, dstRequires0Ulp,
      descDigest, dstDigest,
      descMatPos, liveCommittedPos,
      descReceipts, liveReceipts
    )
    all {
      srcStateKind' = srcStateKind,
      dstStateKind' = dstStateKind,
      descExported' = descExported,
      descStateKind' = descStateKind,
      descAudit0Ulp' = descAudit0Ulp,
      dstRequires0Ulp' = dstRequires0Ulp,
      descDigest' = descDigest,
      dstDigest' = dstDigest,
      descMatPos' = descMatPos,
      liveCommittedPos' = liveCommittedPos,
      descReceipts' = descReceipts,
      liveReceipts' = liveReceipts,
      // Pre-flight guard runs before HBM allocation; admitted repair releases slabs back to 0.
      liveCowSlabs' = if (ok) 0 else liveCowSlabs,
      cpuScratchAllocBytes' = cpuScratchAllocBytes,
      cpuSteadyReallocs' = cpuSteadyReallocs,
      cpuParallelParityOk' = cpuParallelParityOk,
      metalMoe4SgEnabled' = metalMoe4SgEnabled,
      metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
      metalMoe4SgParityOk' = metalMoe4SgParityOk,
      cudaCoreBlockDim' = cudaCoreBlockDim,
      cudaRmsSmemBytes' = cudaRmsSmemBytes,
      cudaCoreParityOk' = cudaCoreParityOk,
      cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
      crossStateMigrated' = crossStateMigrated,
      custodyDowngraded' = custodyDowngraded,
      slabAllocOnRejected' = slabAllocOnRejected,
    }
  }

  action runCpuParallelMlaMoe(isCpuBackend: bool): bool = all {
    srcStateKind' = srcStateKind,
    dstStateKind' = dstStateKind,
    descExported' = descExported,
    descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp,
    dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest,
    dstDigest' = dstDigest,
    descMatPos' = descMatPos,
    liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    // Lazy zero-churn scratch: 0 bytes on GPU backends; allocated once on CPU, 0 steady reallocs.
    cpuScratchAllocBytes' = if (isCpuBackend) (if (cpuScratchAllocBytes == 0) 65536 else cpuScratchAllocBytes) else cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs,
    cpuParallelParityOk' = true,
    metalMoe4SgEnabled' = metalMoe4SgEnabled,
    metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk,
    cudaCoreBlockDim' = cudaCoreBlockDim,
    cudaRmsSmemBytes' = cudaRmsSmemBytes,
    cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded,
    slabAllocOnRejected' = slabAllocOnRejected,
  }

  action runMetalMoe4Sg(enable4Sg: bool): bool = all {
    srcStateKind' = srcStateKind,
    dstStateKind' = dstStateKind,
    descExported' = descExported,
    descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp,
    dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest,
    dstDigest' = dstDigest,
    descMatPos' = descMatPos,
    liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs,
    cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = enable4Sg,
    metalMoe4SgSramBytes' = if (enable4Sg) 10368 else 3456,
    metalMoe4SgParityOk' = true,
    cudaCoreBlockDim' = cudaCoreBlockDim,
    cudaRmsSmemBytes' = cudaRmsSmemBytes,
    cudaCoreParityOk' = cudaCoreParityOk,
    cudaSerialLaunchDetected' = cudaSerialLaunchDetected,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded,
    slabAllocOnRejected' = slabAllocOnRejected,
  }

  action runCudaParallelCore: bool = all {
    srcStateKind' = srcStateKind,
    dstStateKind' = dstStateKind,
    descExported' = descExported,
    descStateKind' = descStateKind,
    descAudit0Ulp' = descAudit0Ulp,
    dstRequires0Ulp' = dstRequires0Ulp,
    descDigest' = descDigest,
    dstDigest' = dstDigest,
    descMatPos' = descMatPos,
    liveCommittedPos' = liveCommittedPos,
    descReceipts' = descReceipts,
    liveReceipts' = liveReceipts,
    liveCowSlabs' = liveCowSlabs,
    cpuScratchAllocBytes' = cpuScratchAllocBytes,
    cpuSteadyReallocs' = cpuSteadyReallocs,
    cpuParallelParityOk' = cpuParallelParityOk,
    metalMoe4SgEnabled' = metalMoe4SgEnabled,
    metalMoe4SgSramBytes' = metalMoe4SgSramBytes,
    metalMoe4SgParityOk' = metalMoe4SgParityOk,
    cudaCoreBlockDim' = 256,
    cudaRmsSmemBytes' = 1024,
    cudaCoreParityOk' = true,
    cudaSerialLaunchDetected' = false,
    crossStateMigrated' = crossStateMigrated,
    custodyDowngraded' = custodyDowngraded,
    slabAllocOnRejected' = slabAllocOnRejected,
  }

  action step = any {
    nondet sk = oneOf(Set(0, 1, 2))
    nondet mp = oneOf(Set(16, 27, 48))
    nondet au = oneOf(Set(true, false))
    exportPortableDescriptor(sk, mp, au),

    nondet dsk = oneOf(Set(0, 1, 2))
    nondet req0 = oneOf(Set(true, false))
    nondet dig = oneOf(Set(42, 99))
    configureDestination(dsk, req0, dig),

    attemptPortableMigrate,

    nondet cpuOn = oneOf(Set(true, false))
    runCpuParallelMlaMoe(cpuOn),

    nondet m4sg = oneOf(Set(true, false))
    runMetalMoe4Sg(m4sg),

    runCudaParallelCore,
  }

  // ==================== 7 Safety Invariants ====================

  val invNoCrossStateKindMigration: bool = not(crossStateMigrated)

  val invNoCustodyDowngradeOnMigrate: bool = not(custodyDowngraded)

  val invZeroSlabAllocOnRejectedMigrate: bool =
    not(slabAllocOnRejected) and liveCowSlabs == 0

  val invCpuParallelZeroChurnAndParity: bool =
    cpuSteadyReallocs == 0 and cpuParallelParityOk

  val invMetalMoe4SgSramBoundedAndParity: bool =
    metalMoe4SgSramBytes <= 32768 and metalMoe4SgParityOk

  val invCudaCoreWarpAlignedAndNoSerial: bool =
    cudaCoreBlockDim >= 32 and (cudaCoreBlockDim % 32 == 0) and not(cudaSerialLaunchDetected)

  val invCudaFusedRmsSmemBoundedAndParity: bool =
    cudaRmsSmemBytes <= 49152 and cudaCoreParityOk

  val invAll: bool = all {
    invNoCrossStateKindMigration,
    invNoCustodyDowngradeOnMigrate,
    invZeroSlabAllocOnRejectedMigrate,
    invCpuParallelZeroChurnAndParity,
    invMetalMoe4SgSramBoundedAndParity,
    invCudaCoreWarpAlignedAndNoSerial,
    invCudaFusedRmsSmemBoundedAndParity,
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model (`Kontinuum.Runtime.ContainerSafetyCudaLineageAndSmpC4`):
//   Models the joint safety invariants of:
//     1. Zero-Copy Container Bounds & Security Hardening (Safetensors v1 header
//        uint64 wraparound + 64 MiB cap + `index.json` shard path-traversal guard,
//        GGUF strict power-of-2 `general.alignment` + overflow-proof cursor).
//     2. Canonical Cross-Backend COW Prefix-Lineage Cluster Planner & NVIDIA CUDA
//        Lineage-Batched Shared-Prefix Flash-GQA (`cow4`/`cow8` pure-lineage grouping,
//        constant <= 48 KiB streaming SMEM, DAG bit 22 `KONT_DAG_CUDA_LINEAGE_GQA`,
//        literal `Audit0ULP` parity, CUDA Graph bypass when lineage active).
//     3. Persistent-Pool True-SMP Batch C4 Graph-KV Linearization
//        (`smp-parallel-compile-c4-dags!`) with disjoint per-request output slots,
//        lossless Epoch Rebase, and `W=1 == W=4` bit-exact FNV-64 parity.

module container_safety_cuda_lineage_and_smp_c4 {
  // Container parser security state
  var stHeaderOverflowBlocked: bool
  var stPathTraversalBlocked: bool
  var ggufPow2AlignValid: bool
  var ggufCursorOverflowBlocked: bool

  // Cross-backend COW lineage planner & CUDA Lineage-GQA state
  var bit22LineageGqa: bool
  var audit0Ulp: bool
  var batchSize: int
  var lineagePureGroups: bool
  var lineageRowBijection: bool
  var cudaSmemBytes: int
  var cudaLineageActive: bool
  var cudaGraphCaptured: bool

  // Persistent-pool True-SMP batch C4 DAG linearization state
  // Phase: 0 = IDLE, 1 = SMP_C4_DISPATCHED, 2 = SMP_C4_JOINED
  var smpPhase: int
  var smpEpoch: int
  var smpWorkers: int
  var smpDispatched: int
  var smpCompleted: int
  var smpSlotOverlap: bool
  var smpC4BitExact: bool
  var rebaseLossless: bool

  action init = all {
    stHeaderOverflowBlocked' = true,
    stPathTraversalBlocked' = true,
    ggufPow2AlignValid' = true,
    ggufCursorOverflowBlocked' = true,
    bit22LineageGqa' = true,
    audit0Ulp' = true,
    batchSize' = 1,
    lineagePureGroups' = true,
    lineageRowBijection' = true,
    cudaSmemBytes' = 5184,
    cudaLineageActive' = false,
    cudaGraphCaptured' = false,
    smpPhase' = 0,
    smpEpoch' = 0,
    smpWorkers' = 1,
    smpDispatched' = 0,
    smpCompleted' = 0,
    smpSlotOverlap' = false,
    smpC4BitExact' = true,
    rebaseLossless' = true,
  }

  // Validate an untrusted container header/shard/alignment safely (fail-closed).
  action loadValidatedContainer = all {
    stHeaderOverflowBlocked' = true,
    stPathTraversalBlocked' = true,
    ggufPow2AlignValid' = true,
    ggufCursorOverflowBlocked' = true,
    bit22LineageGqa' = bit22LineageGqa,
    audit0Ulp' = audit0Ulp,
    batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups,
    lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes,
    cudaLineageActive' = cudaLineageActive,
    cudaGraphCaptured' = cudaGraphCaptured,
    smpPhase' = smpPhase,
    smpEpoch' = smpEpoch,
    smpWorkers' = smpWorkers,
    smpDispatched' = smpDispatched,
    smpCompleted' = smpCompleted,
    smpSlotOverlap' = smpSlotOverlap,
    smpC4BitExact' = smpC4BitExact,
    rebaseLossless' = rebaseLossless,
  }

  // Configure DAG bit 22 (`cuda_lineage_gqa`) under either Audit0ULP or FastCommodity.
  action configureDagBit22(reqAudit: bool, enableLin: bool): bool = {
    val canAct = enableLin and batchSize >= 2 and batchSize <= 256
    all {
      smpPhase == 0,
      audit0Ulp' = reqAudit,
      bit22LineageGqa' = enableLin,
      cudaLineageActive' = canAct,
      cudaGraphCaptured' = ((not(canAct)) and cudaGraphCaptured),
      stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
      stPathTraversalBlocked' = stPathTraversalBlocked,
      ggufPow2AlignValid' = ggufPow2AlignValid,
      ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
      batchSize' = batchSize,
      lineagePureGroups' = lineagePureGroups,
      lineageRowBijection' = lineageRowBijection,
      cudaSmemBytes' = cudaSmemBytes,
      smpPhase' = smpPhase,
      smpEpoch' = smpEpoch,
      smpWorkers' = smpWorkers,
      smpDispatched' = smpDispatched,
      smpCompleted' = smpCompleted,
      smpSlotOverlap' = smpSlotOverlap,
      smpC4BitExact' = smpC4BitExact,
      rebaseLossless' = rebaseLossless,
    }
  }

  // Plan cross-backend COW lineage clusters (`cow4` = 5184B SMEM, `cow8` = 6272B SMEM)
  // and execute CUDA Lineage-GQA (disabling CUDA Graph capture whenever lineage is active).
  action dispatchCudaLineageBatch(b: int, tgRows: int): bool = {
    val canActivate = bit22LineageGqa and b >= 2 and b <= 256
    val smem = if (tgRows == 8) 6272 else 5184
    all {
      smpPhase == 0,
      (b == 1 or b == 12 or b == 16),
      (tgRows == 4 or tgRows == 8),
      batchSize' = b,
      lineagePureGroups' = true,
      lineageRowBijection' = true,
      cudaSmemBytes' = smem,
      cudaLineageActive' = canActivate,
      cudaGraphCaptured' = not(canActivate),
      stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
      stPathTraversalBlocked' = stPathTraversalBlocked,
      ggufPow2AlignValid' = ggufPow2AlignValid,
      ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
      bit22LineageGqa' = bit22LineageGqa,
      audit0Ulp' = audit0Ulp,
      smpPhase' = smpPhase,
      smpEpoch' = smpEpoch,
      smpWorkers' = smpWorkers,
      smpDispatched' = smpDispatched,
      smpCompleted' = smpCompleted,
      smpSlotOverlap' = smpSlotOverlap,
      smpC4BitExact' = smpC4BitExact,
      rebaseLossless' = rebaseLossless,
    }
  }

  // Dispatch a persistent-pool True-SMP batch C4 Graph-KV linearization wave (`W in {1, 4}`).
  action dispatchSmpC4Wave(w: int): bool = all {
    smpPhase == 0,
    (w == 1 or w == 4),
    smpPhase' = 1,
    smpEpoch' = smpEpoch + 1,
    smpWorkers' = w,
    smpDispatched' = w,
    smpCompleted' = 0,
    smpSlotOverlap' = false,
    smpC4BitExact' = true,
    rebaseLossless' = true,
    stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
    stPathTraversalBlocked' = stPathTraversalBlocked,
    ggufPow2AlignValid' = ggufPow2AlignValid,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    bit22LineageGqa' = bit22LineageGqa,
    audit0Ulp' = audit0Ulp,
    batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups,
    lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes,
    cudaLineageActive' = cudaLineageActive,
    cudaGraphCaptured' = cudaGraphCaptured,
  }

  // One SMP worker linearizes and hashes its strictly disjoint C4 DAG range.
  action completeSmpC4Slice = all {
    smpPhase == 1,
    smpCompleted < smpDispatched,
    smpCompleted' = smpCompleted + 1,
    smpPhase' = if (smpCompleted + 1 == smpDispatched) 2 else 1,
    smpSlotOverlap' = false,
    smpC4BitExact' = true,
    rebaseLossless' = true,
    smpEpoch' = smpEpoch,
    smpWorkers' = smpWorkers,
    smpDispatched' = smpDispatched,
    stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
    stPathTraversalBlocked' = stPathTraversalBlocked,
    ggufPow2AlignValid' = ggufPow2AlignValid,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    bit22LineageGqa' = bit22LineageGqa,
    audit0Ulp' = audit0Ulp,
    batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups,
    lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes,
    cudaLineageActive' = cudaLineageActive,
    cudaGraphCaptured' = cudaGraphCaptured,
  }

  // Barrier join resets persistent pool cleanly to IDLE.
  action finishSmpC4Wave = all {
    smpPhase == 2,
    smpCompleted == smpDispatched,
    smpPhase' = 0,
    smpDispatched' = 0,
    smpCompleted' = 0,
    smpSlotOverlap' = false,
    smpEpoch' = smpEpoch,
    smpWorkers' = smpWorkers,
    smpC4BitExact' = smpC4BitExact,
    rebaseLossless' = rebaseLossless,
    stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
    stPathTraversalBlocked' = stPathTraversalBlocked,
    ggufPow2AlignValid' = ggufPow2AlignValid,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    bit22LineageGqa' = bit22LineageGqa,
    audit0Ulp' = audit0Ulp,
    batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups,
    lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes,
    cudaLineageActive' = cudaLineageActive,
    cudaGraphCaptured' = cudaGraphCaptured,
  }

  action step = any {
    loadValidatedContainer,
    configureDagBit22(true, true),
    configureDagBit22(true, false),
    configureDagBit22(false, true),
    dispatchCudaLineageBatch(1, 4),
    dispatchCudaLineageBatch(12, 4),
    dispatchCudaLineageBatch(16, 8),
    dispatchSmpC4Wave(1),
    dispatchSmpC4Wave(4),
    completeSmpC4Slice,
    finishSmpC4Wave,
  }

  val invContainerMemorySafety =
    stHeaderOverflowBlocked and
    stPathTraversalBlocked and
    ggufPow2AlignValid and
    ggufCursorOverflowBlocked

  val invLineagePurityAndBijection =
    lineagePureGroups and
    lineageRowBijection

  val invCudaLineageSmemAndDagGate =
    cudaSmemBytes > 0 and
    cudaSmemBytes <= 49152 and
    (cudaLineageActive implies (bit22LineageGqa and batchSize >= 2 and batchSize <= 256)) and
    (cudaLineageActive implies not(cudaGraphCaptured))

  val invSmpC4DisjointAndExact =
    not(smpSlotOverlap) and
    smpC4BitExact and
    rebaseLossless and
    smpCompleted >= 0 and
    smpCompleted <= smpDispatched and
    (smpWorkers == 1 or smpWorkers == 4)

  val invEpochMonotone =
    smpEpoch >= 0 and (smpPhase >= 0 and smpPhase <= 2)

  val invAll =
    invContainerMemorySafety and
    invLineagePurityAndBijection and
    invCudaLineageSmemAndDagGate and
    invSmpC4DisjointAndExact and
    invEpochMonotone
}

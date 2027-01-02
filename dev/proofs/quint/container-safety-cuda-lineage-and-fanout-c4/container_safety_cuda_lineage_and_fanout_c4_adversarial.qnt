// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `container_safety_cuda_lineage_and_fanout_c4` (7 negative mutants).

module container_safety_cuda_lineage_and_fanout_c4_adversarial {
  import container_safety_cuda_lineage_and_fanout_c4.* from "./container_safety_cuda_lineage_and_fanout_c4"

  // Mutant 1: Safetensors header uint64 wraparound (`8 + hdr_len`) bypasses check.
  action mutantStHeaderWraparound = all {
    stHeaderOverflowBlocked' = false,
    stPathTraversalBlocked' = stPathTraversalBlocked,
    ggufPow2AlignValid' = ggufPow2AlignValid,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    bit22LineageGqa' = bit22LineageGqa, audit0Ulp' = audit0Ulp, batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups, lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes, cudaLineageActive' = cudaLineageActive,
    cudaGraphCaptured' = cudaGraphCaptured,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutSlotOverlap' = fanoutSlotOverlap, fanoutC4BitExact' = fanoutC4BitExact, rebaseLossless' = rebaseLossless,
  }

  // Mutant 2: Untrusted `index.json` shard path traversal (`../secret`) accepted.
  action mutantStShardPathTraversal = all {
    stPathTraversalBlocked' = false,
    stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
    ggufPow2AlignValid' = ggufPow2AlignValid,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    bit22LineageGqa' = bit22LineageGqa, audit0Ulp' = audit0Ulp, batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups, lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes, cudaLineageActive' = cudaLineageActive,
    cudaGraphCaptured' = cudaGraphCaptured,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutSlotOverlap' = fanoutSlotOverlap, fanoutC4BitExact' = fanoutC4BitExact, rebaseLossless' = rebaseLossless,
  }

  // Mutant 3: GGUF non-power-of-2 `general.alignment` accepted by bitmask alignment.
  action mutantGgufNonPow2Align = all {
    ggufPow2AlignValid' = false,
    stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
    stPathTraversalBlocked' = stPathTraversalBlocked,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    bit22LineageGqa' = bit22LineageGqa, audit0Ulp' = audit0Ulp, batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups, lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes, cudaLineageActive' = cudaLineageActive,
    cudaGraphCaptured' = cudaGraphCaptured,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutSlotOverlap' = fanoutSlotOverlap, fanoutC4BitExact' = fanoutC4BitExact, rebaseLossless' = rebaseLossless,
  }

  // Mutant 4: Distinct repos mixed into the same CUDA lineage CTA group.
  action mutantMixDistinctReposInCta = all {
    lineagePureGroups' = false,
    stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
    stPathTraversalBlocked' = stPathTraversalBlocked,
    ggufPow2AlignValid' = ggufPow2AlignValid,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    bit22LineageGqa' = bit22LineageGqa, audit0Ulp' = audit0Ulp, batchSize' = batchSize,
    lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes, cudaLineageActive' = cudaLineageActive,
    cudaGraphCaptured' = cudaGraphCaptured,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutSlotOverlap' = fanoutSlotOverlap, fanoutC4BitExact' = fanoutC4BitExact, rebaseLossless' = rebaseLossless,
  }

  // Mutant 5: Unbounded SMEM scaling exceeds 48 KiB static CTA budget.
  action mutantUnboundedCudaSmem = all {
    cudaSmemBytes' = 65536,
    stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
    stPathTraversalBlocked' = stPathTraversalBlocked,
    ggufPow2AlignValid' = ggufPow2AlignValid,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    bit22LineageGqa' = bit22LineageGqa, audit0Ulp' = audit0Ulp, batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups, lineageRowBijection' = lineageRowBijection,
    cudaLineageActive' = cudaLineageActive, cudaGraphCaptured' = cudaGraphCaptured,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutSlotOverlap' = fanoutSlotOverlap, fanoutC4BitExact' = fanoutC4BitExact, rebaseLossless' = rebaseLossless,
  }

  // Mutant 6: CUDA Lineage-GQA activated despite cleared DAG bit 22 (or with stale CUDA Graph capture).
  action mutantBypassDagBit22 = all {
    bit22LineageGqa' = false,
    cudaLineageActive' = true,
    stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
    stPathTraversalBlocked' = stPathTraversalBlocked,
    ggufPow2AlignValid' = ggufPow2AlignValid,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    audit0Ulp' = audit0Ulp, batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups, lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes, cudaGraphCaptured' = cudaGraphCaptured,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutSlotOverlap' = fanoutSlotOverlap, fanoutC4BitExact' = fanoutC4BitExact, rebaseLossless' = rebaseLossless,
  }

  // Mutant 7: Persistent-pool fan-out C4 batch linearization drifts from W=1 deterministic output.
  action mutantFanoutC4ParityDrift = all {
    fanoutC4BitExact' = false,
    stHeaderOverflowBlocked' = stHeaderOverflowBlocked,
    stPathTraversalBlocked' = stPathTraversalBlocked,
    ggufPow2AlignValid' = ggufPow2AlignValid,
    ggufCursorOverflowBlocked' = ggufCursorOverflowBlocked,
    bit22LineageGqa' = bit22LineageGqa, audit0Ulp' = audit0Ulp, batchSize' = batchSize,
    lineagePureGroups' = lineagePureGroups, lineageRowBijection' = lineageRowBijection,
    cudaSmemBytes' = cudaSmemBytes, cudaLineageActive' = cudaLineageActive,
    cudaGraphCaptured' = cudaGraphCaptured,
    fanoutPhase' = fanoutPhase, fanoutEpoch' = fanoutEpoch, hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched, fanoutCompleted' = fanoutCompleted,
    fanoutSlotOverlap' = fanoutSlotOverlap, rebaseLossless' = rebaseLossless,
  }

  run testMutant1StHeaderWrapCaught =
    init.then(mutantStHeaderWraparound).expect(not(invContainerMemorySafety))

  run testMutant2StPathTraversalCaught =
    init.then(mutantStShardPathTraversal).expect(not(invContainerMemorySafety))

  run testMutant3GgufNonPow2AlignCaught =
    init.then(mutantGgufNonPow2Align).expect(not(invContainerMemorySafety))

  run testMutant4MixDistinctReposCaught =
    init.then(dispatchCudaLineageBatch(12, 4)).then(mutantMixDistinctReposInCta)
      .expect(not(invLineagePurityAndBijection))

  run testMutant5UnboundedCudaSmemCaught =
    init.then(dispatchCudaLineageBatch(16, 8)).then(mutantUnboundedCudaSmem)
      .expect(not(invCudaLineageSmemAndDagGate))

  run testMutant6BypassDagBit22Caught =
    init.then(mutantBypassDagBit22).expect(not(invCudaLineageSmemAndDagGate))

  run testMutant7FanoutC4ParityDriftCaught =
    init.then(dispatchFanoutC4Wave(4)).then(mutantFanoutC4ParityDrift)
      .expect(not(invFanoutC4DisjointAndExact))
}

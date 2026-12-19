// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #31 (ADR-0023):
// 1 positive control + 6 negative-control mutants proving every invariant catches its fault.

module frontier_gguf_cuda_mla_moe_adversarial {
  import frontier_gguf_cuda_mla_moe.* from "./frontier_gguf_cuda_mla_moe"

  // Mutant A: accept unaligned Q4_K_M tensor (cols=128 not multiple of 256)
  action mutantALoadUnalignedQ4KM: bool = all {
    not(loaded),
    loaded' = true,
    weightDtype' = 7,
    innerCols' = 128,
    nExperts' = 8,
    expertRows' = 256,
    is3DStacked' = true,
    mergedKvB' = false,
    splitByteDelta' = 0,
    activeDispatches' = activeDispatches,
    warpTreeViolations' = warpTreeViolations,
    shapeViolations' = shapeViolations,
  }

  // Mutant B: accept malformed 3D stacked expert shape (dims[1] * dims[2] mismatch)
  action mutantBBad3DExpertShape: bool = all {
    not(loaded),
    loaded' = true,
    weightDtype' = 8,
    innerCols' = 256,
    nExperts' = 8,
    expertRows' = 256,
    is3DStacked' = true,
    mergedKvB' = false,
    splitByteDelta' = 0,
    activeDispatches' = activeDispatches,
    warpTreeViolations' = warpTreeViolations,
    shapeViolations' = 1,
  }

  // Mutant C: lossy merged attn_kv_b head split drops quantized row bytes
  action mutantCLossyMergedKvBSplit: bool = all {
    not(loaded),
    loaded' = true,
    weightDtype' = 7,
    innerCols' = 256,
    nExperts' = 8,
    expertRows' = 256,
    is3DStacked' = true,
    mergedKvB' = true,
    splitByteDelta' = 16,
    activeDispatches' = activeDispatches,
    warpTreeViolations' = warpTreeViolations,
    shapeViolations' = shapeViolations,
  }

  // Mutant D: GPU kernel uses non-deterministic atomicAdd instead of fixed warp-32 tree
  action mutantDNonDeterministicAtomicOrder: bool = all {
    loaded,
    activeDispatches < MAX_INFLIGHT,
    activeDispatches' = activeDispatches + 1,
    loaded' = loaded,
    weightDtype' = weightDtype,
    innerCols' = innerCols,
    nExperts' = nExperts,
    expertRows' = expertRows,
    is3DStacked' = is3DStacked,
    mergedKvB' = mergedKvB,
    splitByteDelta' = splitByteDelta,
    warpTreeViolations' = warpTreeViolations + 1,
    shapeViolations' = shapeViolations,
  }

  // Mutant E: unmap mmap GGUF model while GPU command buffer is still in flight
  action mutantEUnloadWhileInflight: bool = all {
    loaded,
    activeDispatches > 0,
    loaded' = false,
    weightDtype' = weightDtype,
    innerCols' = innerCols,
    nExperts' = nExperts,
    expertRows' = expertRows,
    is3DStacked' = is3DStacked,
    mergedKvB' = mergedKvB,
    splitByteDelta' = splitByteDelta,
    activeDispatches' = activeDispatches,
    warpTreeViolations' = warpTreeViolations,
    shapeViolations' = shapeViolations,
  }

  // Mutant F: overflow MAX_INFLIGHT async dispatch slots
  action mutantFOverflowInflightSlots: bool = all {
    loaded,
    activeDispatches' = MAX_INFLIGHT + 1,
    loaded' = loaded,
    weightDtype' = weightDtype,
    innerCols' = innerCols,
    nExperts' = nExperts,
    expertRows' = expertRows,
    is3DStacked' = is3DStacked,
    mergedKvB' = mergedKvB,
    splitByteDelta' = splitByteDelta,
    warpTreeViolations' = warpTreeViolations,
    shapeViolations' = shapeViolations,
  }

  run positiveControlLifecycleTest =
    init
      .then(loadModel(7, 256, 8, 256, true, true))
      .then(dispatchWarp32Kernel)
      .then(dispatchWarp32Kernel)
      .then(retireWarp32Kernel)
      .then(retireWarp32Kernel)
      .then(unloadModel)
      .expect(invAll)

  run mutantAUnalignedQ4KMCaughtTest =
    init
      .then(mutantALoadUnalignedQ4KM)
      .expect(not(invSuperblockAligned))

  run mutantBBad3DShapeCaughtTest =
    init
      .then(mutantBBad3DExpertShape)
      .expect(not(inv3DStackedShapeSound))

  run mutantCLossyMergedKvBCaughtTest =
    init
      .then(mutantCLossyMergedKvBSplit)
      .expect(not(invMergedKvBByteConserved))

  run mutantDAtomicOrderCaughtTest =
    init
      .then(loadModel(8, 512, 16, 256, true, false))
      .then(mutantDNonDeterministicAtomicOrder)
      .expect(not(invFixedWarp32TreeOrder))

  run mutantEUnloadInflightCaughtTest =
    init
      .then(loadModel(6, 256, 8, 256, true, true))
      .then(dispatchWarp32Kernel)
      .then(mutantEUnloadWhileInflight)
      .expect(not(invNoUnloadWhileInflight))

  run mutantFOverflowSlotsCaughtTest =
    init
      .then(loadModel(1, 256, 8, 256, true, false))
      .then(mutantFOverflowInflightSlots)
      .expect(not(invBoundedInflightSlots))
}

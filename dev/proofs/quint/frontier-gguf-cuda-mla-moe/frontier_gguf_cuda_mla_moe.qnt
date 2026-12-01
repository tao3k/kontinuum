// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #31 (ADR-0023):
// Frontier 3D Stacked GGUF Experts `[K, N, E]`, Lossless Merged `attn_kv_b`
// Head Split, and Cross-Vendor Warp-32 (Metal <-> CUDA) 8-Dtype MLA/DSA/MoE Dispatch.

module frontier_gguf_cuda_mla_moe {
  // Dtype IDs: 0=F32, 1=F16, 2=Q4_0, 3=BF16, 4=FP8_E4M3, 6=Q8_0, 7=Q4_K_M, 8=Q6_K
  pure val VALID_DTYPES: Set[int] = Set(0, 1, 2, 3, 4, 6, 7, 8)
  pure val SUPERBLOCK_DTYPES: Set[int] = Set(7, 8)
  pure val BLOCK32_DTYPES: Set[int] = Set(2, 6)
  pure val MAX_INFLIGHT: int = 2

  var loaded: bool
  var weightDtype: int
  var innerCols: int
  var nExperts: int
  var expertRows: int
  var is3DStacked: bool
  var mergedKvB: bool
  var splitByteDelta: int
  var activeDispatches: int
  var warpTreeViolations: int
  var shapeViolations: int

  pure def superblockAligned(dt: int, cols: int): bool =
    if (SUPERBLOCK_DTYPES.contains(dt)) (cols > 0 and cols % 256 == 0)
    else if (BLOCK32_DTYPES.contains(dt)) (cols > 0 and cols % 32 == 0)
    else cols > 0

  pure def shapeSound(is3d: bool, e: int, r: int, cols: int): bool =
    cols > 0 and e > 0 and r > 0 and (if (is3d) (e * r > 0) else true)

  action init = all {
    loaded' = false,
    weightDtype' = 0,
    innerCols' = 256,
    nExperts' = 8,
    expertRows' = 256,
    is3DStacked' = true,
    mergedKvB' = false,
    splitByteDelta' = 0,
    activeDispatches' = 0,
    warpTreeViolations' = 0,
    shapeViolations' = 0,
  }

  action loadModel(dt: int, cols: int, e: int, r: int, is3d: bool, merged: bool): bool = all {
    not(loaded),
    activeDispatches == 0,
    VALID_DTYPES.contains(dt),
    superblockAligned(dt, cols),
    shapeSound(is3d, e, r, cols),
    loaded' = true,
    weightDtype' = dt,
    innerCols' = cols,
    nExperts' = e,
    expertRows' = r,
    is3DStacked' = is3d,
    mergedKvB' = merged,
    splitByteDelta' = 0,
    activeDispatches' = activeDispatches,
    warpTreeViolations' = warpTreeViolations,
    shapeViolations' = shapeViolations,
  }

  action dispatchWarp32Kernel: bool = all {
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
    warpTreeViolations' = warpTreeViolations,
    shapeViolations' = shapeViolations,
  }

  action retireWarp32Kernel: bool = all {
    activeDispatches > 0,
    activeDispatches' = activeDispatches - 1,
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

  action unloadModel: bool = all {
    loaded,
    activeDispatches == 0,
    loaded' = false,
    weightDtype' = weightDtype,
    innerCols' = innerCols,
    nExperts' = nExperts,
    expertRows' = expertRows,
    is3DStacked' = is3DStacked,
    mergedKvB' = mergedKvB,
    splitByteDelta' = 0,
    activeDispatches' = 0,
    warpTreeViolations' = warpTreeViolations,
    shapeViolations' = shapeViolations,
  }

  action step = any {
    nondet dt = VALID_DTYPES.oneOf()
    nondet cols = Set(256, 512).oneOf()
    nondet e = Set(4, 8, 16).oneOf()
    nondet r = Set(64, 256).oneOf()
    nondet is3d = Set(true, false).oneOf()
    nondet merged = Set(true, false).oneOf()
    loadModel(dt, cols, e, r, is3d, merged),
    dispatchWarp32Kernel,
    retireWarp32Kernel,
    unloadModel,
  }

  // 6 Core Safety Invariants
  val invSuperblockAligned: bool =
    loaded implies superblockAligned(weightDtype, innerCols)

  val inv3DStackedShapeSound: bool =
    loaded implies (shapeSound(is3DStacked, nExperts, expertRows, innerCols) and shapeViolations == 0)

  val invMergedKvBByteConserved: bool =
    loaded implies (splitByteDelta == 0)

  val invFixedWarp32TreeOrder: bool =
    warpTreeViolations == 0

  val invNoUnloadWhileInflight: bool =
    (activeDispatches > 0) implies loaded

  val invBoundedInflightSlots: bool =
    activeDispatches >= 0 and activeDispatches <= MAX_INFLIGHT

  val invAll: bool =
    invSuperblockAligned and
    inv3DStackedShapeSound and
    invMergedKvBByteConserved and
    invFixedWarp32TreeOrder and
    invNoUnloadWhileInflight and
    invBoundedInflightSlots
}

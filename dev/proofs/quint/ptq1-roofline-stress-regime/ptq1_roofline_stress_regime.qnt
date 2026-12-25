// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #48: PTQ1_0 Algebraic-Collapse Roofline, Dual-Regime Custody
// (`Audit0ULP` vs `FastCommodity` AMX Prefill), Register-Resident `d128`
// Gated DeltaNet Threadgroup Bounds, and Concurrent Multi-Branch COW
// Unified-Memory Stress Admission (`ptq1_roofline_stress_regime.qnt`).

module ptq1_roofline_stress_regime {
  // Host & 27B concrete scale constants (24 GiB unified memory host ceiling)
  val MEM_CEILING_MIB: int = 24576
  val MODEL_BASE_MIB: int = 6144
  val MODEL_LOOPED_MIB: int = 6400
  val SLAB_T1_MIB: int = 154
  val SLAB_T3_MIB: int = 231
  val MAX_TG_SRAM: int = 32768
  val MAX_TG_SRAM_2X_OCC: int = 16384
  val DN_MAX_TG_THREADS: int = 384

  // Kernel regime identifiers:
  //   0 = AlgB1 (Audit0ULP B=1), 1 = AlgB4 (Audit0ULP multi-batch),
  //   2 = AmxHalf16x64, 3 = AmxHalf64x64, 4 = AmxHalf64x64DirA
  var deterministicGemm: bool
  var batchSize: int
  var activeKernel: int
  var lutBytes: int
  var minLaneTrits: int
  var maxLaneTrits: int
  var byteReloadFactor: int
  var tgSramBytes: int
  var dnTgThreads: int
  var dnSpillBytes: int

  // Concurrent multi-branch COW memory-pressure state
  var activePasses: int
  var sharedPrefixSlabs: int
  var activeBranches: int
  var privateTailSlabs: int
  var liveSlabs: int
  var livePrefixSegs: int
  var rejectedForPressure: int

  pure def modelMiB(passes: int): int =
    if (passes > 1) MODEL_LOOPED_MIB else MODEL_BASE_MIB

  pure def slabMiB(passes: int): int =
    if (passes > 1) SLAB_T3_MIB else SLAB_T1_MIB

  pure def totalMemMiB(passes: int, slabs: int): int =
    modelMiB(passes) + slabs * slabMiB(passes)

  pure def kernelSram(k: int): int =
    if (k == 0 or k == 1) 0
    else if (k == 2) 20480
    else if (k == 3) 32768
    else 16384

  pure def selectKernel(det: bool, b: int): int =
    if (det) (if (b <= 1) 0 else 1)
    else if (b >= 64 and b % 64 == 0) 4
    else if (b >= 32) 3
    else if (b >= 8) 2
    else if (b <= 1) 0
    else 1

  action init = all {
    deterministicGemm' = true,
    batchSize' = 1,
    activeKernel' = 0,
    lutBytes' = 0,
    minLaneTrits' = 16,
    maxLaneTrits' = 16,
    byteReloadFactor' = 1,
    tgSramBytes' = 0,
    dnTgThreads' = 256,
    dnSpillBytes' = 0,
    activePasses' = 1,
    sharedPrefixSlabs' = 0,
    activeBranches' = 0,
    privateTailSlabs' = 0,
    liveSlabs' = 0,
    livePrefixSegs' = 0,
    rejectedForPressure' = 0
  }

  // Dispatch a PTQ1_0 GEMM/Prefill wave under chosen regime and batch size
  action dispatchWave(det: bool, b: int): bool = {
    val k = selectKernel(det, b)
    all {
      b >= 1,
      b <= 256,
      deterministicGemm' = det,
      batchSize' = b,
      activeKernel' = k,
      lutBytes' = 0,
      minLaneTrits' = 16,
      maxLaneTrits' = 16,
      byteReloadFactor' = 1,
      tgSramBytes' = kernelSram(k),
      dnTgThreads' = 256,
      dnSpillBytes' = 0,
      activePasses' = activePasses,
      sharedPrefixSlabs' = sharedPrefixSlabs,
      activeBranches' = activeBranches,
      privateTailSlabs' = privateTailSlabs,
      liveSlabs' = liveSlabs,
      livePrefixSegs' = livePrefixSegs,
      rejectedForPressure' = rejectedForPressure
    }
  }

  // Prefill a shared prompt prefix and fork K concurrent COW branches (with pressure admission!)
  action startConcurrentCowBurst(passes: int, pSlabs: int, kBranches: int, tailPerBranch: int): bool = {
    val neededSlabs = pSlabs + kBranches * tailPerBranch
    val nextLive = liveSlabs + neededSlabs
    all {
      passes == 1 or passes == 3,
      pSlabs >= 1,
      pSlabs <= 4,
      kBranches >= 1,
      kBranches <= 8,
      tailPerBranch >= 1,
      tailPerBranch <= 2,
      if (totalMemMiB(passes, nextLive) <= MEM_CEILING_MIB) all {
        activePasses' = passes,
        sharedPrefixSlabs' = sharedPrefixSlabs + pSlabs,
        activeBranches' = activeBranches + kBranches,
        privateTailSlabs' = privateTailSlabs + kBranches * tailPerBranch,
        liveSlabs' = nextLive,
        livePrefixSegs' = livePrefixSegs + (if (pSlabs >= 2) 1 else 0),
        rejectedForPressure' = rejectedForPressure,
        deterministicGemm' = deterministicGemm,
        batchSize' = batchSize,
        activeKernel' = activeKernel,
        lutBytes' = lutBytes,
        minLaneTrits' = minLaneTrits,
        maxLaneTrits' = maxLaneTrits,
        byteReloadFactor' = byteReloadFactor,
        tgSramBytes' = tgSramBytes,
        dnTgThreads' = dnTgThreads,
        dnSpillBytes' = dnSpillBytes
      } else all {
        // Backpressure admission rejects overload instead of OOMing the 24 GiB host
        rejectedForPressure' = rejectedForPressure + 1,
        activePasses' = activePasses,
        sharedPrefixSlabs' = sharedPrefixSlabs,
        activeBranches' = activeBranches,
        privateTailSlabs' = privateTailSlabs,
        liveSlabs' = liveSlabs,
        livePrefixSegs' = livePrefixSegs,
        deterministicGemm' = deterministicGemm,
        batchSize' = batchSize,
        activeKernel' = activeKernel,
        lutBytes' = lutBytes,
        minLaneTrits' = minLaneTrits,
        maxLaneTrits' = maxLaneTrits,
        byteReloadFactor' = byteReloadFactor,
        tgSramBytes' = tgSramBytes,
        dnTgThreads' = dnTgThreads,
        dnSpillBytes' = dnSpillBytes
      }
    }
  }

  // Drain all completed/cancelled concurrent COW branches -> zero leaks
  action drainAllBranches: bool = all {
    sharedPrefixSlabs' = 0,
    activeBranches' = 0,
    privateTailSlabs' = 0,
    liveSlabs' = 0,
    livePrefixSegs' = 0,
    activePasses' = activePasses,
    rejectedForPressure' = rejectedForPressure,
    deterministicGemm' = deterministicGemm,
    batchSize' = batchSize,
    activeKernel' = activeKernel,
    lutBytes' = lutBytes,
    minLaneTrits' = minLaneTrits,
    maxLaneTrits' = maxLaneTrits,
    byteReloadFactor' = byteReloadFactor,
    tgSramBytes' = tgSramBytes,
    dnTgThreads' = dnTgThreads,
    dnSpillBytes' = dnSpillBytes
  }

  action step = any {
    nondet det = oneOf(Set(true, false))
    nondet b = oneOf(Set(1, 4, 8, 16, 32, 64, 128))
    dispatchWave(det, b),
    nondet passes = oneOf(Set(1, 3))
    nondet pSlabs = oneOf(Set(1, 2, 4))
    nondet kBr = oneOf(Set(1, 4, 8))
    nondet tailSlabs = oneOf(Set(1, 2))
    startConcurrentCowBurst(passes, pSlabs, kBr, tailSlabs),
    drainAllBranches
  }

  val invZeroLutAndUniformWork: bool =
    lutBytes == 0 and minLaneTrits == 16 and maxLaneTrits == 16 and minLaneTrits == maxLaneTrits

  val invSingleReadAndSramRoofline: bool =
    byteReloadFactor == 1 and
    tgSramBytes <= MAX_TG_SRAM and
    (activeKernel != 4 or tgSramBytes <= MAX_TG_SRAM_2X_OCC)

  val invAuditNonDowngrade: bool =
    (not(deterministicGemm)) or (activeKernel == 0 or activeKernel == 1)

  val invFastPrefillDominance: bool =
    deterministicGemm or batchSize < 8 or (activeKernel == 2 or activeKernel == 3 or activeKernel == 4)

  val invDeltaNetThreadgroupAndZeroSpill: bool =
    dnTgThreads <= DN_MAX_TG_THREADS and dnSpillBytes == 0

  val invConcurrentStressMemoryCeiling: bool =
    liveSlabs == sharedPrefixSlabs + privateTailSlabs and
    liveSlabs >= 0 and livePrefixSegs >= 0 and
    totalMemMiB(activePasses, liveSlabs) <= MEM_CEILING_MIB

  val invAll: bool = all {
    invZeroLutAndUniformWork,
    invSingleReadAndSramRoofline,
    invAuditNonDowngrade,
    invFastPrefillDominance,
    invDeltaNetThreadgroupAndZeroSpill,
    invConcurrentStressMemoryCeiling
  }
}

// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #43: Native Zero-Python Looped Recurrent Latent Depth
// (`Looped-Qwen3.8-27B`), Pass-Indexed Hybrid KV/DeltaNet O(1) COW,
// Dynamic SRFI-226 Depth Escalation (`T=1 -> T=3`), and `PTQ1_0` + FWHT.

module looped_recurrent_depth_ptq1 {
  val N_LAYERS: int = 64
  val CORE_START: int = 24
  val CORE_END: int = 40
  val N_CORE: int = 16
  val MAX_PASSES: int = 4

  var activePasses: int
  var cachedWatermark: int
  var foldEpoch: int
  var syncedMetalEpoch: int
  var codaSlotBase: int
  var liveCowSlabs: int
  var livePrefixSegs: int
  var ptq1BlockBytes: int
  var ptq1BlockElems: int
  var hadamardBlock: int
  var warmReused: bool
  var lastEscalationAdmitted: bool

  pure def totalCacheSlots(maxP: int): int =
    N_LAYERS + (maxP - 1) * N_CORE

  pure def codaBase(maxP: int): int =
    CORE_START + maxP * N_CORE

  pure def validPow2Block(b: int): bool =
    b == 0 or b == 32 or b == 64 or b == 128

  action init = all {
    activePasses' = 1,
    cachedWatermark' = 1,
    foldEpoch' = 1,
    syncedMetalEpoch' = 1,
    codaSlotBase' = codaBase(MAX_PASSES),
    liveCowSlabs' = 0,
    livePrefixSegs' = 0,
    ptq1BlockBytes' = 28,
    ptq1BlockElems' = 128,
    hadamardBlock' = 128,
    warmReused' = false,
    lastEscalationAdmitted' = true
  }

  // Dynamic per-clause depth escalation/de-escalation with automatic epoch sync
  action setActivePasses(t: int): bool = all {
    t >= 1,
    t <= MAX_PASSES,
    activePasses' = t,
    cachedWatermark' = cachedWatermark,
    foldEpoch' = foldEpoch + 1,
    syncedMetalEpoch' = foldEpoch + 1,
    codaSlotBase' = codaSlotBase,
    liveCowSlabs' = liveCowSlabs,
    livePrefixSegs' = livePrefixSegs,
    ptq1BlockBytes' = ptq1BlockBytes,
    ptq1BlockElems' = ptq1BlockElems,
    hadamardBlock' = hadamardBlock,
    warmReused' = false,
    lastEscalationAdmitted' = true
  }

  // Warm prefix reuse succeeds iff activePasses <= cachedWatermark;
  // escalating above cachedWatermark forces safe re-hydration raising watermark.
  action runClauseWithEscalation(targetT: int, branchBlocks: int): bool = all {
    targetT >= 1,
    targetT <= MAX_PASSES,
    branchBlocks >= 1,
    branchBlocks <= 8,
    if (targetT <= cachedWatermark) all {
      activePasses' = targetT,
      cachedWatermark' = cachedWatermark,
      foldEpoch' = foldEpoch + 1,
      syncedMetalEpoch' = foldEpoch + 1,
      codaSlotBase' = codaSlotBase,
      liveCowSlabs' = liveCowSlabs + branchBlocks,
      livePrefixSegs' = livePrefixSegs + 1,
      ptq1BlockBytes' = ptq1BlockBytes,
      ptq1BlockElems' = ptq1BlockElems,
      hadamardBlock' = hadamardBlock,
      warmReused' = true,
      lastEscalationAdmitted' = true
    } else all {
      // Safe re-hydration path: raises watermark to targetT before reuse
      activePasses' = targetT,
      cachedWatermark' = targetT,
      foldEpoch' = foldEpoch + 1,
      syncedMetalEpoch' = foldEpoch + 1,
      codaSlotBase' = codaSlotBase,
      liveCowSlabs' = liveCowSlabs + branchBlocks,
      livePrefixSegs' = livePrefixSegs + 1,
      ptq1BlockBytes' = ptq1BlockBytes,
      ptq1BlockElems' = ptq1BlockElems,
      hadamardBlock' = hadamardBlock,
      warmReused' = false,
      lastEscalationAdmitted' = true
    }
  }

  // Release / abort a speculative or repaired looped branch -> exact zero-leak reclamation
  action releaseAllBranches: bool = all {
    liveCowSlabs' = 0,
    livePrefixSegs' = 0,
    activePasses' = activePasses,
    cachedWatermark' = cachedWatermark,
    foldEpoch' = foldEpoch,
    syncedMetalEpoch' = syncedMetalEpoch,
    codaSlotBase' = codaSlotBase,
    ptq1BlockBytes' = ptq1BlockBytes,
    ptq1BlockElems' = ptq1BlockElems,
    hadamardBlock' = hadamardBlock,
    warmReused' = false,
    lastEscalationAdmitted' = true
  }

  action configureHadamard(blk: int): bool = all {
    validPow2Block(blk),
    hadamardBlock' = blk,
    activePasses' = activePasses,
    cachedWatermark' = cachedWatermark,
    foldEpoch' = foldEpoch,
    syncedMetalEpoch' = syncedMetalEpoch,
    codaSlotBase' = codaSlotBase,
    liveCowSlabs' = liveCowSlabs,
    livePrefixSegs' = livePrefixSegs,
    ptq1BlockBytes' = ptq1BlockBytes,
    ptq1BlockElems' = ptq1BlockElems,
    warmReused' = warmReused,
    lastEscalationAdmitted' = lastEscalationAdmitted
  }

  action step = any {
    nondet t = oneOf(Set(1, 2, 3, 4))
    setActivePasses(t),
    nondet t = oneOf(Set(1, 2, 3, 4))
    nondet blks = oneOf(Set(1, 2, 4))
    runClauseWithEscalation(t, blks),
    releaseAllBranches,
    nondet hb = oneOf(Set(0, 32, 64, 128))
    configureHadamard(hb)
  }

  val invPtq1ExactGeometry: bool =
    ptq1BlockBytes == 28 and ptq1BlockElems == 128 and (ptq1BlockBytes * 8 * 4 == ptq1BlockElems * 7)

  val invPassBoundsAndCodaInvariant: bool =
    activePasses >= 1 and activePasses <= MAX_PASSES and
    cachedWatermark >= 1 and cachedWatermark <= MAX_PASSES and
    codaSlotBase == CORE_START + MAX_PASSES * N_CORE and
    totalCacheSlots(MAX_PASSES) == 112

  val invWarmReuseWatermarkSound: bool =
    (not(warmReused)) or (activePasses <= cachedWatermark)

  val invMetalEpochSynchronized: bool =
    syncedMetalEpoch == foldEpoch

  val invHadamardPow2Aligned: bool =
    validPow2Block(hadamardBlock)

  val invCowAccountingNonNegative: bool =
    liveCowSlabs >= 0 and livePrefixSegs >= 0

  val invAll: bool = all {
    invPtq1ExactGeometry,
    invPassBoundsAndCodaInvariant,
    invWarmReuseWatermarkSound,
    invMetalEpochSynchronized,
    invHadamardPow2Aligned,
    invCowAccountingNonNegative
  }
}

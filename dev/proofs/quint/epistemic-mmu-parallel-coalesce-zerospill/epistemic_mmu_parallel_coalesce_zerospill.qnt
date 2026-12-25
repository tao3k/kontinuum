// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State-Machine Specification for All-Core Multi-TG Parallel
// Epistemic Coalescing, Zero-Spill Full-Occupancy Paired-Block Compute Tile
// Governance & Heterogeneous Zero-Penalty Context Ceiling Control
// (`REQ-EMMU-74..75`).

module epistemic_mmu_parallel_coalesce_zerospill {
  val HALF_CORE_SRAM_CAP : int = 16384
  val MAX_ACCUM_PER_UNIT : int = 8
  val MIN_FULL_OCCUPANCY : int = 1024
  val OOPP_HARD_FLOOR_BPS : int = 2500
  val BPS_SCALE : int = 10000

  // Phase states: 0=IDLE, 1=TOPK_HIST_DONE, 2=EXFOLD_EMIT_DONE, 3=SCATTER_DONE, 4=SPARSE_DONE
  var coalPhase : int
  var batchTokens : int
  var topkTgs : int
  var activePairsHist : int
  var scatteredPairs : int
  var spineBypassed : int
  var tileCap : int
  var tileSramBytes : int
  var accumPerUnit : int
  var maxThreadsPerTg : int
  var ooppKeepBps : int
  var stage0Us : int
  var gpuWallUs : int
  var osPressure : int
  var execTier : int // 0=LOW_POWER_CPU, 1=PERF_CPU, 2=GPU_OFFLOAD

  pure def computeTier(s0: int, wall: int, plvl: int): int =
    if (plvl >= 2 or s0 > wall) 2
    else if (s0 * 4 <= wall * 3) 0
    else 1

  action init = all {
    coalPhase' = 0,
    batchTokens' = 4096,
    topkTgs' = 16,
    activePairsHist' = 0,
    scatteredPairs' = 0,
    spineBypassed' = 0,
    tileCap' = 64,
    tileSramBytes' = 16384,
    accumPerUnit' = 8,
    maxThreadsPerTg' = 1024,
    ooppKeepBps' = 2500,
    stage0Us' = 45000,
    gpuWallUs' = 110000,
    osPressure' = 0,
    execTier' = 0,
  }

  // REQ-EMMU-74 Step 1: Multi-TG Parallel Top-K + Local SRAM Histogram
  action runPhase1TopkHist = all {
    coalPhase == 0,
    nondet b = Set(1024, 2048, 4096).oneOf()
    nondet pairs = Set(1024, 3072, 6144, 8192).oneOf()
    all {
      batchTokens' = b,
      topkTgs' = (b + 255) / 256,
      activePairsHist' = pairs,
      scatteredPairs' = 0,
      spineBypassed' = 0,
      coalPhase' = 1,
      tileCap' = tileCap,
      tileSramBytes' = tileSramBytes,
      accumPerUnit' = accumPerUnit,
      maxThreadsPerTg' = maxThreadsPerTg,
      ooppKeepBps' = ooppKeepBps,
      stage0Us' = stage0Us,
      gpuWallUs' = gpuWallUs,
      osPressure' = osPressure,
      execTier' = execTier,
    }
  }

  // REQ-EMMU-74 Step 2: 1-TG Expert-Only ExFold-2 + Prefix-Sum + Bucket Emit
  action runPhase2ExfoldEmit = all {
    coalPhase == 1,
    coalPhase' = 2,
    batchTokens' = batchTokens,
    topkTgs' = topkTgs,
    activePairsHist' = activePairsHist,
    scatteredPairs' = 0,
    spineBypassed' = spineBypassed,
    tileCap' = 64,
    tileSramBytes' = 16384,
    accumPerUnit' = 8,
    maxThreadsPerTg' = 1024,
    ooppKeepBps' = ooppKeepBps,
    stage0Us' = stage0Us,
    gpuWallUs' = gpuWallUs,
    osPressure' = osPressure,
    execTier' = execTier,
  }

  // REQ-EMMU-74 Step 3: Multi-TG Parallel ExFold Remap + Scatter
  action runPhase3Scatter = all {
    coalPhase == 2,
    coalPhase' = 3,
    scatteredPairs' = activePairsHist,
    batchTokens' = batchTokens,
    topkTgs' = topkTgs,
    activePairsHist' = activePairsHist,
    spineBypassed' = spineBypassed,
    tileCap' = tileCap,
    tileSramBytes' = tileSramBytes,
    accumPerUnit' = accumPerUnit,
    maxThreadsPerTg' = maxThreadsPerTg,
    ooppKeepBps' = ooppKeepBps,
    stage0Us' = stage0Us,
    gpuWallUs' = gpuWallUs,
    osPressure' = osPressure,
    execTier' = execTier,
  }

  // REQ-EMMU-75 Step 4: Zero-Spill Paired-Block Sparse GU+DN Completion
  action runZeroSpillSparse = all {
    coalPhase == 3,
    scatteredPairs == activePairsHist,
    coalPhase' = 0,
    batchTokens' = batchTokens,
    topkTgs' = topkTgs,
    activePairsHist' = activePairsHist,
    scatteredPairs' = scatteredPairs,
    spineBypassed' = spineBypassed,
    tileCap' = 64,
    tileSramBytes' = 16384,
    accumPerUnit' = 8,
    maxThreadsPerTg' = 1024,
    ooppKeepBps' = ooppKeepBps,
    stage0Us' = stage0Us,
    gpuWallUs' = gpuWallUs,
    osPressure' = osPressure,
    execTier' = execTier,
  }

  // REQ-EMMU-75 Step 5: Heterogeneous Zero-Penalty Context Ceiling Governor Update
  action updateContextCeiling = all {
    nondet keep = Set(2500, 5000, 7500, 10000).oneOf()
    nondet s0 = Set(25000, 65000, 95000, 140000, 220000).oneOf()
    nondet wall = Set(80000, 110000, 178000).oneOf()
    nondet plvl = Set(0, 1, 2).oneOf()
    all {
      ooppKeepBps' = keep,
      stage0Us' = s0,
      gpuWallUs' = wall,
      osPressure' = plvl,
      execTier' = computeTier(s0, wall, plvl),
      coalPhase' = coalPhase,
      batchTokens' = batchTokens,
      topkTgs' = topkTgs,
      activePairsHist' = activePairsHist,
      scatteredPairs' = scatteredPairs,
      spineBypassed' = spineBypassed,
      tileCap' = tileCap,
      tileSramBytes' = tileSramBytes,
      accumPerUnit' = accumPerUnit,
      maxThreadsPerTg' = maxThreadsPerTg,
    }
  }

  action step = any {
    runPhase1TopkHist,
    runPhase2ExfoldEmit,
    runPhase3Scatter,
    runZeroSpillSparse,
    updateContextCeiling,
  }

  val invPhaseBounds = coalPhase >= 0 and coalPhase <= 3
  val invTopkCoversBatch = topkTgs * 256 >= batchTokens
  val invScatterConservation = (coalPhase == 3) implies (scatteredPairs == activePairsHist)
  val invSpineImmune = spineBypassed == 0
  val invZeroSpillSram = tileSramBytes <= HALF_CORE_SRAM_CAP and tileCap <= 64
  val invZeroSpillOcc = accumPerUnit <= MAX_ACCUM_PER_UNIT and maxThreadsPerTg >= MIN_FULL_OCCUPANCY
  val invOoppFloor = ooppKeepBps >= OOPP_HARD_FLOOR_BPS and ooppKeepBps <= BPS_SCALE
  val invZeroPenaltyCpu = (execTier != 2) implies (stage0Us <= gpuWallUs and osPressure < 2)
  val invLowPowerMargin = (execTier == 0) implies (stage0Us * 4 <= gpuWallUs * 3)

  val allInvariants = and {
    invPhaseBounds,
    invTopkCoversBatch,
    invScatterConservation,
    invSpineImmune,
    invZeroSpillSram,
    invZeroSpillOcc,
    invOoppFloor,
    invZeroPenaltyCpu,
    invLowPowerMargin,
  }
}

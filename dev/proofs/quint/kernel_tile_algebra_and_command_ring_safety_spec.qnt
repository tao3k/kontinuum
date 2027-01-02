// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification: Kernel Tile Geometry Algebra & Atomic Command Ring Safety
// (`dev/proofs/quint/kernel_tile_algebra_and_command_ring_safety_spec.qnt`).

module kernel_tile_algebra_and_command_ring_safety_spec {
  pure val RING_CAP = 4
  pure val MAX_SRAM_BYTES = 32768
  pure val MAX_LIVE_MMA = 8

  var lastAction: str
  var ringHead: int
  var ringTail: int
  var epoch: int
  var dequeuedCount: int
  var tileChecks: int
  var ringOverflowViolations: int
  var ringUnderflowViolations: int
  var tileBudgetViolations: int

  action init = all {
    lastAction' = "init",
    ringHead' = 0,
    ringTail' = 0,
    epoch' = 1,
    dequeuedCount' = 0,
    tileChecks' = 0,
    ringOverflowViolations' = 0,
    ringUnderflowViolations' = 0,
    tileBudgetViolations' = 0,
  }

  action ringEnqueue = all {
    ringHead < 20,
    val full = (ringHead - ringTail) >= RING_CAP
    val nextHead = if (full) ringHead else ringHead + 1
    all {
      lastAction' = "ring-enqueue",
      ringHead' = nextHead,
      ringTail' = ringTail,
      epoch' = epoch,
      dequeuedCount' = dequeuedCount,
      tileChecks' = tileChecks,
      ringOverflowViolations' = if ((nextHead - ringTail) > RING_CAP) ringOverflowViolations + 1 else ringOverflowViolations,
      ringUnderflowViolations' = ringUnderflowViolations,
      tileBudgetViolations' = tileBudgetViolations,
    }
  }

  action ringDequeue = all {
    val empty = ringHead == ringTail
    val nextTail = if (empty) ringTail else ringTail + 1
    all {
      lastAction' = "ring-dequeue",
      ringHead' = ringHead,
      ringTail' = nextTail,
      epoch' = epoch,
      dequeuedCount' = if (empty) dequeuedCount else dequeuedCount + 1,
      tileChecks' = tileChecks,
      ringOverflowViolations' = ringOverflowViolations,
      ringUnderflowViolations' = if (nextTail > ringHead) ringUnderflowViolations + 1 else ringUnderflowViolations,
      tileBudgetViolations' = tileBudgetViolations,
    }
  }

  action ringEpochFence = all {
    epoch < 16,
    lastAction' = "ring-epoch-fence",
    ringHead' = ringHead,
    ringTail' = ringTail,
    epoch' = epoch + 1,
    dequeuedCount' = dequeuedCount,
    tileChecks' = tileChecks,
    ringOverflowViolations' = ringOverflowViolations,
    ringUnderflowViolations' = ringUnderflowViolations,
    tileBudgetViolations' = tileBudgetViolations,
  }

  action verifyTileGeometry = all {
    nondet fp16Mode = oneOf(Set(false, true))
    val sram = (32 + 32) * (32 + 4) * 2
    val rawTiles = if (fp16Mode) 16 else 8
    val liveAcc = if (fp16Mode) (rawTiles + 1) / 2 else rawTiles
    val bad = sram > MAX_SRAM_BYTES or liveAcc > MAX_LIVE_MMA
    all {
      lastAction' = if (fp16Mode) "tile-check-fp16" else "tile-check-fp32",
      ringHead' = ringHead,
      ringTail' = ringTail,
      epoch' = epoch,
      dequeuedCount' = dequeuedCount,
      tileChecks' = tileChecks + 1,
      ringOverflowViolations' = ringOverflowViolations,
      ringUnderflowViolations' = ringUnderflowViolations,
      tileBudgetViolations' = if (bad) tileBudgetViolations + 1 else tileBudgetViolations,
    }
  }

  action step = any {
    ringEnqueue,
    ringDequeue,
    ringEpochFence,
    verifyTileGeometry,
  }

  val invRingBounded = ringTail >= 0 and ringHead >= ringTail and (ringHead - ringTail) <= RING_CAP and ringOverflowViolations == 0 and ringUnderflowViolations == 0
  val invEpochMonotonic = epoch >= 1 and dequeuedCount == ringTail
  val invTileBudget = tileBudgetViolations == 0

  val invAll = invRingBounded and invEpochMonotonic and invTileBudget
}

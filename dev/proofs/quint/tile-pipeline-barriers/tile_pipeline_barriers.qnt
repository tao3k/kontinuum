// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Challenge C4: Multi-Stage Software-Pipelined GPU Tile Kernel
// Producer-Consumer Barrier Protocol (`tile_pipeline_barriers.qnt`).
//
// Models an S=2 double-buffered shared-memory / threadgroup-SRAM pipeline
// across `K_TILES = 4` reduction tiles (generalizing Metal `simdgroup_barrier` /
// `threadgroup_barrier` and CUDA `cp.async` / `mbarrier` async pipelines).
//
// Slot states:
//   0 = EMPTY   (producer may launch async load)
//   1 = LOADING (DMA / threadgroup copy in flight; consumer MUST NOT read)
//   2 = READY   (producer commit barrier passed; consumer may acquire)
//   3 = READING (AMX / MMA in flight; producer MUST NOT overwrite)

module tile_pipeline_barriers {
  pure val STAGES: int = 2
  pure val K_TILES: int = 4

  var slotState: int -> int      // 0 -> 0..3, 1 -> 0..3
  var slotTile: int -> int       // tile index currently stored in slot (-1 if empty)
  var nextLoadTile: int          // next K-tile index producer will issue (0..K_TILES)
  var nextConsumeTile: int       // next K-tile index consumer will MMA (0..K_TILES)
  var consumedCount: int         // completed MMA tiles (0..K_TILES)
  var epilogueCommitted: bool
  var rawRace: bool              // consumer read while LOADING or wrong tile!
  var warRace: bool              // producer overwrote while READING!
  var lostTile: bool             // producer overwrote unconsumed READY tile!
  var truncatedEpilogue: bool    // epilogue stored before all K_TILES consumed!
  var prodBarriers: int          // producer->consumer commit barriers (exact: 1 per tile)
  var consBarriers: int          // consumer->producer release barriers (exact: 1 per tile)

  action init = all {
    slotState' = Map(0 -> 0, 1 -> 0),
    slotTile' = Map(0 -> -1, 1 -> -1),
    nextLoadTile' = 0,
    nextConsumeTile' = 0,
    consumedCount' = 0,
    epilogueCommitted' = false,
    rawRace' = false,
    warRace' = false,
    lostTile' = false,
    truncatedEpilogue' = false,
    prodBarriers' = 0,
    consBarriers' = 0,
  }

  // Producer launches async copy for `nextLoadTile` into slot = `nextLoadTile % STAGES`.
  // Guarded strictly by `slotState.get(s) == 0` (consumer release barrier already passed).
  action producerStartLoad: bool = {
    val k = nextLoadTile
    val s = k % STAGES
    all {
      k < K_TILES,
      not(epilogueCommitted),
      slotState.get(s) == 0,
      slotState' = slotState.set(s, 1),
      slotTile' = slotTile.set(s, k),
      nextLoadTile' = k + 1,
      nextConsumeTile' = nextConsumeTile,
      consumedCount' = consumedCount,
      epilogueCommitted' = epilogueCommitted,
      rawRace' = rawRace,
      warRace' = warRace,
      lostTile' = lostTile,
      truncatedEpilogue' = truncatedEpilogue,
      prodBarriers' = prodBarriers,
      consBarriers' = consBarriers,
    }
  }

  // Producer executes commit barrier (e.g. `threadgroup_barrier` / `cp.async.wait_group` / `mbarrier.arrive`).
  action producerCommitBarrier(s: int): bool = all {
    s == 0 or s == 1,
    slotState.get(s) == 1,
    slotState' = slotState.set(s, 2),
    slotTile' = slotTile,
    nextLoadTile' = nextLoadTile,
    nextConsumeTile' = nextConsumeTile,
    consumedCount' = consumedCount,
    epilogueCommitted' = epilogueCommitted,
    rawRace' = rawRace,
    warRace' = warRace,
    lostTile' = lostTile,
    truncatedEpilogue' = truncatedEpilogue,
    prodBarriers' = prodBarriers + 1,
    consBarriers' = consBarriers,
  }

  // Consumer starts MMA / `simdgroup_multiply_accumulate` on `nextConsumeTile` in canonical order (0-ULP!).
  action consumerStartMma: bool = {
    val k = nextConsumeTile
    val s = k % STAGES
    all {
      k < K_TILES,
      slotState.get(s) == 2,
      slotTile.get(s) == k,
      slotState' = slotState.set(s, 3),
      slotTile' = slotTile,
      nextLoadTile' = nextLoadTile,
      nextConsumeTile' = k + 1,
      consumedCount' = consumedCount,
      epilogueCommitted' = epilogueCommitted,
      rawRace' = rawRace,
      warRace' = warRace,
      lostTile' = lostTile,
      truncatedEpilogue' = truncatedEpilogue,
      prodBarriers' = prodBarriers,
      consBarriers' = consBarriers,
    }
  }

  // Consumer finishes MMA and signals release barrier so producer can reuse slot `s`.
  action consumerReleaseBarrier(s: int): bool = all {
    s == 0 or s == 1,
    slotState.get(s) == 3,
    slotState' = slotState.set(s, 0),
    slotTile' = slotTile.set(s, -1),
    nextLoadTile' = nextLoadTile,
    nextConsumeTile' = nextConsumeTile,
    consumedCount' = consumedCount + 1,
    epilogueCommitted' = epilogueCommitted,
    rawRace' = rawRace,
    warRace' = warRace,
    lostTile' = lostTile,
    truncatedEpilogue' = truncatedEpilogue,
    prodBarriers' = prodBarriers,
    consBarriers' = consBarriers + 1,
  }

  // Epilogue writes accumulator to global memory ONLY after all `K_TILES` finish MMA.
  action commitEpilogue: bool = all {
    not(epilogueCommitted),
    consumedCount == K_TILES,
    slotState.get(0) == 0,
    slotState.get(1) == 0,
    slotState' = slotState,
    slotTile' = slotTile,
    nextLoadTile' = nextLoadTile,
    nextConsumeTile' = nextConsumeTile,
    consumedCount' = consumedCount,
    epilogueCommitted' = true,
    rawRace' = rawRace,
    warRace' = warRace,
    lostTile' = lostTile,
    truncatedEpilogue' = truncatedEpilogue,
    prodBarriers' = prodBarriers,
    consBarriers' = consBarriers,
  }

  // Allow stuttering once epilogue commits cleanly (avoid deadlocks in bounded checks).
  action doneStutter: bool = all {
    epilogueCommitted,
    slotState' = slotState,
    slotTile' = slotTile,
    nextLoadTile' = nextLoadTile,
    nextConsumeTile' = nextConsumeTile,
    consumedCount' = consumedCount,
    epilogueCommitted' = epilogueCommitted,
    rawRace' = rawRace,
    warRace' = warRace,
    lostTile' = lostTile,
    truncatedEpilogue' = truncatedEpilogue,
    prodBarriers' = prodBarriers,
    consBarriers' = consBarriers,
  }

  action step = any {
    producerStartLoad,
    producerCommitBarrier(0),
    producerCommitBarrier(1),
    consumerStartMma,
    consumerReleaseBarrier(0),
    consumerReleaseBarrier(1),
    commitEpilogue,
    doneStutter,
  }

  // Exact safety, canonical order, and barrier-budget invariants
  val invNoRaces: bool = not(rawRace) and not(warRace) and not(lostTile) and not(truncatedEpilogue)
  val invMonotoneProgress: bool =
    0 <= consumedCount and consumedCount <= nextConsumeTile and
    nextConsumeTile <= nextLoadTile and nextLoadTile <= K_TILES
  val invBoundedInflight: bool = nextLoadTile - consumedCount <= STAGES
  val invExactBarrierBudget: bool =
    prodBarriers <= nextLoadTile and consBarriers == consumedCount and
    (epilogueCommitted implies (prodBarriers == K_TILES and consBarriers == K_TILES and consumedCount == K_TILES))
  val invSlotsWellFormed: bool =
    Set(0, 1).forall(s =>
      slotState.get(s) >= 0 and slotState.get(s) <= 3 and
      (slotState.get(s) == 0 implies slotTile.get(s) == -1) and
      (slotState.get(s) > 0 implies (slotTile.get(s) >= 0 and slotTile.get(s) < K_TILES and slotTile.get(s) % STAGES == s)))

  val invAll: bool =
    invNoRaces and
    invMonotoneProgress and
    invBoundedInflight and
    invExactBarrierBudget and
    invSlotsWellFormed
}

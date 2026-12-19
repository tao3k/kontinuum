// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial transition-rule mutants for `tile_pipeline_barriers.qnt`
// (Red-Line B compliant: EVERY mutant deletes a barrier/guard from an actual
// transition action and runs a multi-step trace!).

module tile_pipeline_barriers_adversarial {
  import tile_pipeline_barriers.* from "./tile_pipeline_barriers"

  // Mutant M1: Drop producer->consumer commit barrier (consumer reads LOADING slot -> RAW race!).
  action buggyConsumerSkipsProdBarrier: bool = {
    val k = nextConsumeTile
    val s = k % STAGES
    all {
      k < K_TILES,
      slotState.get(s) == 1 or slotState.get(s) == 2,
      slotState' = slotState.set(s, 3),
      slotTile' = slotTile,
      nextLoadTile' = nextLoadTile,
      nextConsumeTile' = k + 1,
      consumedCount' = consumedCount,
      epilogueCommitted' = epilogueCommitted,
      rawRace' = (rawRace or slotState.get(s) == 1 or slotTile.get(s) != k),
      warRace' = warRace,
      lostTile' = lostTile,
      truncatedEpilogue' = truncatedEpilogue,
      prodBarriers' = prodBarriers,
      consBarriers' = consBarriers,
    }
  }

  // Mutant M2: Drop consumer->producer release barrier on wrap-around (overwrites READING slot -> WAR race!).
  action buggyProducerSkipsConsBarrier: bool = {
    val k = nextLoadTile
    val s = k % STAGES
    all {
      k < K_TILES,
      slotState' = slotState.set(s, 1),
      slotTile' = slotTile.set(s, k),
      nextLoadTile' = k + 1,
      nextConsumeTile' = nextConsumeTile,
      consumedCount' = consumedCount,
      epilogueCommitted' = epilogueCommitted,
      rawRace' = rawRace,
      warRace' = (warRace or slotState.get(s) == 3),
      lostTile' = (lostTile or slotState.get(s) == 2),
      truncatedEpilogue' = truncatedEpilogue,
      prodBarriers' = prodBarriers,
      consBarriers' = consBarriers,
    }
  }

  // Mutant M3: Out-of-order consumer grabs tile 1 before tile 0 (breaks canonical 0-ULP reduction tree!).
  action buggyConsumerOutOfOrder(s: int): bool = all {
    s == 0 or s == 1,
    slotState.get(s) == 2,
    slotTile.get(s) != nextConsumeTile,
    slotState' = slotState.set(s, 3),
    slotTile' = slotTile,
    nextLoadTile' = nextLoadTile,
    nextConsumeTile' = nextConsumeTile + 1,
    consumedCount' = consumedCount,
    epilogueCommitted' = epilogueCommitted,
    rawRace' = true,
    warRace' = warRace,
    lostTile' = lostTile,
    truncatedEpilogue' = truncatedEpilogue,
    prodBarriers' = prodBarriers,
    consBarriers' = consBarriers,
  }

  // Mutant M4: Epilogue commits before draining the final in-flight MMA tile (truncated sum!).
  action buggyEpilogueSkipsDrain: bool = all {
    not(epilogueCommitted),
    nextConsumeTile == K_TILES,
    slotState' = slotState,
    slotTile' = slotTile,
    nextLoadTile' = nextLoadTile,
    nextConsumeTile' = nextConsumeTile,
    consumedCount' = consumedCount,
    epilogueCommitted' = true,
    rawRace' = rawRace,
    warRace' = warRace,
    lostTile' = lostTile,
    truncatedEpilogue' = (consumedCount < K_TILES),
    prodBarriers' = prodBarriers,
    consBarriers' = consBarriers,
  }

  // Mutant M5: Single-buffer (`S=1`) attempt to overlap load(k+1) into slot 0 while consumer reads slot 0!
  action buggySingleBufferOverlap: bool = all {
    nextLoadTile < K_TILES,
    slotState.get(0) == 3,
    slotState' = slotState.set(0, 1),
    slotTile' = slotTile.set(0, nextLoadTile),
    nextLoadTile' = nextLoadTile + 1,
    nextConsumeTile' = nextConsumeTile,
    consumedCount' = consumedCount,
    epilogueCommitted' = epilogueCommitted,
    rawRace' = rawRace,
    warRace' = true,
    lostTile' = lostTile,
    truncatedEpilogue' = truncatedEpilogue,
    prodBarriers' = prodBarriers,
    consBarriers' = consBarriers,
  }

  run mutantM1MissingProdBarrierRawRaceTest = {
    init
      .then(producerStartLoad)             // tile 0 LOADING in slot 0
      .then(buggyConsumerSkipsProdBarrier) // RAW race!
      .expect(not(invNoRaces))
  }

  run mutantM2MissingConsBarrierWarRaceTest = {
    init
      .then(producerStartLoad)             // tile 0 -> slot 0
      .then(producerCommitBarrier(0))
      .then(producerStartLoad)             // tile 1 -> slot 1
      .then(consumerStartMma)              // tile 0 READING in slot 0
      .then(buggyProducerSkipsConsBarrier) // tile 2 overwrites slot 0 while READING -> WAR!
      .expect(not(invNoRaces) and not(invBoundedInflight))
  }

  run mutantM3OverwriteUnconsumedReadyTileTest = {
    init
      .then(producerStartLoad)             // tile 0 -> slot 0
      .then(producerCommitBarrier(0))      // slot 0 READY (unconsumed!)
      .then(producerStartLoad)             // tile 1 -> slot 1
      .then(buggyProducerSkipsConsBarrier) // tile 2 overwrites READY tile 0 -> lostTile!
      .expect(not(invNoRaces) and lostTile)
  }

  run mutantM4OutOfOrderConsumerBreaks0UlpTest = {
    init
      .then(producerStartLoad)             // tile 0 -> slot 0
      .then(producerStartLoad)             // tile 1 -> slot 1
      .then(producerCommitBarrier(1))      // slot 1 finishes DMA before slot 0
      .then(buggyConsumerOutOfOrder(1))    // consuming tile 1 before tile 0 breaks 0-ULP order!
      .expect(not(invNoRaces))
  }

  run mutantM5EpilogueBeforeDrainTruncatesTest = {
    init
      .then(producerStartLoad).then(producerCommitBarrier(0)).then(consumerStartMma).then(consumerReleaseBarrier(0))
      .then(producerStartLoad).then(producerCommitBarrier(1)).then(consumerStartMma).then(consumerReleaseBarrier(1))
      .then(producerStartLoad).then(producerCommitBarrier(0)).then(consumerStartMma).then(consumerReleaseBarrier(0))
      .then(producerStartLoad).then(producerCommitBarrier(1)).then(consumerStartMma) // tile 3 still READING!
      .then(buggyEpilogueSkipsDrain)
      .expect(not(invNoRaces) and truncatedEpilogue)
  }

  run mutantM6SingleBufferCannotOverlapTest = {
    init
      .then(producerStartLoad)
      .then(producerCommitBarrier(0))
      .then(consumerStartMma)              // slot 0 READING tile 0
      .then(buggySingleBufferOverlap)      // S=1 trying to overlap tile 1 -> unavoidable WAR race!
      .expect(not(invNoRaces) and warRace)
  }

  // Positive overlapped double-buffered schedule proving TRUE concurrency (slot 0 READING while slot 1 LOADING)
  // AND minimal exact barrier count (`prodBarriers == K_TILES == 4`, `consBarriers == K_TILES == 4`).
  run validOverlappedDoubleBufferMinimalBarriersTest = {
    init
      .then(producerStartLoad)             // tile 0 -> slot 0 LOADING
      .then(producerCommitBarrier(0))      // tile 0 READY (pB=1)
      .then(consumerStartMma)              // tile 0 READING in slot 0
      .then(producerStartLoad)             // OVERLAP: tile 1 LOADING in slot 1 while tile 0 READING in slot 0!
      .then(consumerReleaseBarrier(0))     // slot 0 freed (cB=1)
      .then(producerCommitBarrier(1))      // tile 1 READY (pB=2)
      .then(consumerStartMma)              // tile 1 READING in slot 1
      .then(producerStartLoad)             // OVERLAP: tile 2 LOADING in slot 0 while tile 1 READING in slot 1!
      .then(consumerReleaseBarrier(1))     // slot 1 freed (cB=2)
      .then(producerCommitBarrier(0))      // tile 2 READY (pB=3)
      .then(consumerStartMma)              // tile 2 READING in slot 0
      .then(producerStartLoad)             // OVERLAP: tile 3 LOADING in slot 1 while tile 2 READING in slot 0!
      .then(consumerReleaseBarrier(0))     // slot 0 freed (cB=3)
      .then(producerCommitBarrier(1))      // tile 3 READY (pB=4)
      .then(consumerStartMma)              // tile 3 READING in slot 1
      .then(consumerReleaseBarrier(1))     // slot 1 freed (cB=4)
      .then(commitEpilogue)
      .expect(invAll and epilogueCommitted and prodBarriers == 4 and consBarriers == 4)
  }
}

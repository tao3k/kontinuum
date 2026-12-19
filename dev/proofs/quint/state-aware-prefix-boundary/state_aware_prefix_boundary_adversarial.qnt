// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutation Test Suite for Quint Spec #38 (ADR-0030):
//   2 positive control tests + 7 negative-control mutants proving every
//   invariant catches its exact pre-ADR-0030 defect or partial-fix trap!

module state_aware_prefix_boundary_adversarial {
  import state_aware_prefix_boundary.* from "./state_aware_prefix_boundary"

  // Positive control 1: full multi-turn mid-block + exact repeat + single-flight + multi-choice + drain
  run positiveFullLifecycleTest =
    init
      .then(pinTurn1Session)
      .then(admitTurn2Aligned(6, 12))
      .then(admitTurn2Aligned(10, 10))
      .then(admitTurn2Aligned(3, 12))
      .then(sfParkWaiterAligned)
      .then(sfLeaderOvershootPublishAligned)
      .then(mcLeaderSnapshotExact(9))
      .then(verifyUnifiedSafetensors(17))
      .then(drainAll)
      .expect(invAll)

  // Positive control 2: exact block-boundary prefix hit (`lcp = 8`, `plen = 12`)
  run positiveExactBlockHitTest =
    init
      .then(pinTurn1Session)
      .then(admitTurn2Aligned(8, 12))
      .expect(lastAdmitStartPos == 8 and lastAdmitKeepBlks == 2 and invAll)

  // Mutant 1: Pre-ADR-0030 `admit-req!` mid-block `ceil(startPos / TPB)` on SSM (`lcp=6, plen=12`).
  // Must break `invSsmPrefixBlockAligned` and `invSsmColdParityExact`!
  run mutant1PreAdr0027MidBlockAdmitTest =
    init
      .then(pinTurn1Session)
      .then(all {
        lastAdmitStartPos' = 6,
        lastAdmitKeepBlks' = (6 + TPB - 1) / TPB,
        lastAdmitPlen' = 12,
        lastAdmitColdExact' = false,
        liveSlabs' = liveSlabs,
        pinnedSessionBlks' = pinnedSessionBlks,
        pinnedSessionExactTail' = pinnedSessionExactTail,
        sfLeaderPos' = sfLeaderPos,
        sfPublishedToks' = sfPublishedToks,
        sfPublishedBlks' = sfPublishedBlks,
        sfPublishedPolluted' = sfPublishedPolluted,
        sfWaiterTarget' = sfWaiterTarget,
        sfWaiterWoken' = sfWaiterWoken,
        sfLeaderDone' = sfLeaderDone,
        mcLeaderPos' = mcLeaderPos,
        mcPlen' = mcPlen,
        mcSnapshotTaken' = mcSnapshotTaken,
        mcSnapshotCorrupted' = mcSnapshotCorrupted,
        stFusedHash' = stFusedHash,
        stSplitHash' = stSplitHash,
        drained' = drained,
      })
      .expect(not(invSsmPrefixBlockAligned) and not(invSsmColdParityExact))

  // Mutant 2: Pre-ADR-0030 exact-repeat `startPos = plen - 1 = 9` (`9 % 4 == 1 != 0`) on SSM.
  // Must break `invSsmPrefixBlockAligned` and `invSsmColdParityExact`!
  run mutant2ExactRepeatOffByOneTailTest =
    init
      .then(pinTurn1Session)
      .then(all {
        lastAdmitStartPos' = PLEN_TURN1 - 1,
        lastAdmitKeepBlks' = (PLEN_TURN1 - 1 + TPB - 1) / TPB,
        lastAdmitPlen' = PLEN_TURN1,
        lastAdmitColdExact' = false,
        liveSlabs' = liveSlabs,
        pinnedSessionBlks' = pinnedSessionBlks,
        pinnedSessionExactTail' = pinnedSessionExactTail,
        sfLeaderPos' = sfLeaderPos,
        sfPublishedToks' = sfPublishedToks,
        sfPublishedBlks' = sfPublishedBlks,
        sfPublishedPolluted' = sfPublishedPolluted,
        sfWaiterTarget' = sfWaiterTarget,
        sfWaiterWoken' = sfWaiterWoken,
        sfLeaderDone' = sfLeaderDone,
        mcLeaderPos' = mcLeaderPos,
        mcPlen' = mcPlen,
        mcSnapshotTaken' = mcSnapshotTaken,
        mcSnapshotCorrupted' = mcSnapshotCorrupted,
        stFusedHash' = stFusedHash,
        stSplitHash' = stSplitHash,
        drained' = drained,
      })
      .expect(not(invSsmPrefixBlockAligned) and not(invSsmColdParityExact))

  // Mutant 3: Pre-ADR-0030 C4 Single-Flight publishing unaligned `ceil(6 / 4) = 2` blocks after chunk overshoot (`pos=8`).
  // Must break `invSingleFlightAlignedNoPollute`!
  run mutant3SingleFlightUnalignedOvershootTest =
    init
      .then(sfParkWaiterAligned)
      .then(all {
        sfLeaderPos' = 8,
        sfPublishedToks' = RAW_STRATUM,
        sfPublishedBlks' = (RAW_STRATUM + TPB - 1) / TPB,
        sfPublishedPolluted' = true,
        sfWaiterWoken' = true,
        sfLeaderDone' = true,
        liveSlabs' = liveSlabs + 2,
        drained' = false,
        pinnedSessionBlks' = pinnedSessionBlks,
        pinnedSessionExactTail' = pinnedSessionExactTail,
        lastAdmitStartPos' = lastAdmitStartPos,
        lastAdmitKeepBlks' = lastAdmitKeepBlks,
        lastAdmitPlen' = lastAdmitPlen,
        lastAdmitColdExact' = lastAdmitColdExact,
        sfWaiterTarget' = sfWaiterTarget,
        mcLeaderPos' = mcLeaderPos,
        mcPlen' = mcPlen,
        mcSnapshotTaken' = mcSnapshotTaken,
        mcSnapshotCorrupted' = mcSnapshotCorrupted,
        stFusedHash' = stFusedHash,
        stSplitHash' = stSplitHash,
      })
      .expect(not(invSingleFlightAlignedNoPollute))

  // Mutant 4: Partial fix aligning `pin-one-prefix-hash!` (`4`) WITHOUT aligning waiter target (`6`) -> waiter stalls!
  // Must break `invSingleFlightNoDeadlock`!
  run mutant4SingleFlightUnalignedWaiterDeadlockTest =
    init
      .then(all {
        sfWaiterTarget' = RAW_STRATUM, // 6 (unaligned!)
        sfPublishedToks' = 4,          // aligned publication < 6!
        sfPublishedBlks' = 1,
        sfPublishedPolluted' = false,
        sfWaiterWoken' = false,        // lcp (4) < waiterTarget (6) -> stuck!
        sfLeaderDone' = true,
        sfLeaderPos' = 8,
        liveSlabs' = liveSlabs + 1,
        drained' = false,
        pinnedSessionBlks' = pinnedSessionBlks,
        pinnedSessionExactTail' = pinnedSessionExactTail,
        lastAdmitStartPos' = lastAdmitStartPos,
        lastAdmitKeepBlks' = lastAdmitKeepBlks,
        lastAdmitPlen' = lastAdmitPlen,
        lastAdmitColdExact' = lastAdmitColdExact,
        mcLeaderPos' = mcLeaderPos,
        mcPlen' = mcPlen,
        mcSnapshotTaken' = mcSnapshotTaken,
        mcSnapshotCorrupted' = mcSnapshotCorrupted,
        stFusedHash' = stFusedHash,
        stSplitHash' = stSplitHash,
      })
      .expect(not(invSingleFlightNoDeadlock))

  // Mutant 5: Pre-ADR-0030 `stage-coalesced-prefill-wave!` line 408 omitting `fanout-req-is-leader?`
  // advances greedy multi-choice leader to `plen` BEFORE snapshotting `[0..plen-2]`!
  // Must break `invMultiChoiceLeaderStopsBeforeTail`!
  run mutant5MultiChoiceLeaderOverrunsTailTest =
    init
      .then(all {
        mcPlen' = 9,
        mcLeaderPos' = 9, // overran `plen - 1 = 8`!
        mcSnapshotTaken' = true,
        mcSnapshotCorrupted' = true,
        liveSlabs' = liveSlabs,
        pinnedSessionBlks' = pinnedSessionBlks,
        pinnedSessionExactTail' = pinnedSessionExactTail,
        lastAdmitStartPos' = lastAdmitStartPos,
        lastAdmitKeepBlks' = lastAdmitKeepBlks,
        lastAdmitPlen' = lastAdmitPlen,
        lastAdmitColdExact' = lastAdmitColdExact,
        sfLeaderPos' = sfLeaderPos,
        sfPublishedToks' = sfPublishedToks,
        sfPublishedBlks' = sfPublishedBlks,
        sfPublishedPolluted' = sfPublishedPolluted,
        sfWaiterTarget' = sfWaiterTarget,
        sfWaiterWoken' = sfWaiterWoken,
        sfLeaderDone' = sfLeaderDone,
        stFusedHash' = stFusedHash,
        stSplitHash' = stSplitHash,
        drained' = drained,
      })
      .expect(not(invMultiChoiceLeaderStopsBeforeTail))

  // Mutant 6: Divergent split vs fused tensor packing in `safetensors_common`.
  // Must break `invUnifiedSafetensorsParity`!
  run mutant6SafetensorsCommonDivergenceTest =
    init
      .then(all {
        stFusedHash' = 1001,
        stSplitHash' = 1002,
        liveSlabs' = liveSlabs,
        pinnedSessionBlks' = pinnedSessionBlks,
        pinnedSessionExactTail' = pinnedSessionExactTail,
        lastAdmitStartPos' = lastAdmitStartPos,
        lastAdmitKeepBlks' = lastAdmitKeepBlks,
        lastAdmitPlen' = lastAdmitPlen,
        lastAdmitColdExact' = lastAdmitColdExact,
        sfLeaderPos' = sfLeaderPos,
        sfPublishedToks' = sfPublishedToks,
        sfPublishedBlks' = sfPublishedBlks,
        sfPublishedPolluted' = sfPublishedPolluted,
        sfWaiterTarget' = sfWaiterTarget,
        sfWaiterWoken' = sfWaiterWoken,
        sfLeaderDone' = sfLeaderDone,
        mcLeaderPos' = mcLeaderPos,
        mcPlen' = mcPlen,
        mcSnapshotTaken' = mcSnapshotTaken,
        mcSnapshotCorrupted' = mcSnapshotCorrupted,
        drained' = drained,
      })
      .expect(not(invUnifiedSafetensorsParity))

  // Mutant 7: Draining sessions without releasing pinned single-flight spine slabs -> arena leak!
  // Must break `invZeroArenaSlabLeak`!
  run mutant7DrainLeaksSingleFlightSlabsTest =
    init
      .then(pinTurn1Session)
      .then(sfParkWaiterAligned)
      .then(sfLeaderOvershootPublishAligned)
      .then(all {
        liveSlabs' = liveSlabs - pinnedSessionBlks, // forgot `sfPublishedBlks`!
        pinnedSessionBlks' = 0,
        sfPublishedBlks' = 0,
        sfPublishedToks' = 0,
        sfWaiterTarget' = 0,
        sfWaiterWoken' = false,
        sfLeaderDone' = false,
        drained' = true,
        pinnedSessionExactTail' = false,
        lastAdmitStartPos' = lastAdmitStartPos,
        lastAdmitKeepBlks' = lastAdmitKeepBlks,
        lastAdmitPlen' = lastAdmitPlen,
        lastAdmitColdExact' = lastAdmitColdExact,
        sfLeaderPos' = sfLeaderPos,
        sfPublishedPolluted' = false,
        mcLeaderPos' = mcLeaderPos,
        mcPlen' = mcPlen,
        mcSnapshotTaken' = mcSnapshotTaken,
        mcSnapshotCorrupted' = mcSnapshotCorrupted,
        stFusedHash' = stFusedHash,
        stSplitHash' = stSplitHash,
      })
      .expect(not(invZeroArenaSlabLeak))
}

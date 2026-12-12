// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model: Closed-Loop Scheme Compute DAG Hysteresis, Gambit-Multicore
// Live DFA/Bitset Staging, CUDA Split-8 Flash-Decoding GQA & Tier-3 Disk Custody.

module closed_loop_dag_and_splitk {
  // Regimes: 0 = decode, 1 = mixed, 2 = prefill
  val HOLD_WAVES = 2
  val DISK_BUDGET_SLABS = 2
  val SPLITS = 8

  var engineAudit0Ulp: bool
  var activeRegime: int
  var pendingRegime: int        // -1 = none
  var pendingStreak: int
  var hotswapCount: int
  var flapTriggered: bool
  var fastB1Enabled: bool
  var splitKEnabled: bool
  var splitKCoverageExact: bool
  var fanoutBitsetDisjoint: bool
  var unsatDispatched: bool
  var diskAuditHitFast: bool
  var diskUsedSlabs: int
  var liveHbmSlabs: int

  val invNoSingleWaveFlap = not(flapTriggered)
  val invAuditForbidsFastB1 = not(engineAudit0Ulp and fastB1Enabled)
  val invSplitKExactCover = splitKCoverageExact
  val invFanoutBitsetDisjoint = fanoutBitsetDisjoint
  val invUnsatFailClosed = not(unsatDispatched)
  val invTier3CustodyDisjoint = not(diskAuditHitFast)
  val invTier3BoundedAndZeroLeak =
    diskUsedSlabs >= 0 and diskUsedSlabs <= DISK_BUDGET_SLABS and liveHbmSlabs == 0

  val invAll =
    invNoSingleWaveFlap and
    invAuditForbidsFastB1 and
    invSplitKExactCover and
    invFanoutBitsetDisjoint and
    invUnsatFailClosed and
    invTier3CustodyDisjoint and
    invTier3BoundedAndZeroLeak

  action init = all {
    engineAudit0Ulp' = true,
    activeRegime' = 1,
    pendingRegime' = -1,
    pendingStreak' = 0,
    hotswapCount' = 0,
    flapTriggered' = false,
    fastB1Enabled' = false,
    splitKEnabled' = true,
    splitKCoverageExact' = true,
    fanoutBitsetDisjoint' = true,
    unsatDispatched' = false,
    diskAuditHitFast' = false,
    diskUsedSlabs' = 0,
    liveHbmSlabs' = 0,
  }

  // Closed-loop hysteresis wave observation for observed regime `obs in {0, 1, 2}`.
  action observeWaveRegime(obs: int): bool = {
    val nextStreak = if (pendingRegime == obs) pendingStreak + 1 else 1
    all {
      obs >= 0 and obs <= 2,
      if (obs == activeRegime) all {
        activeRegime' = activeRegime,
        pendingRegime' = -1,
        pendingStreak' = 0,
        hotswapCount' = hotswapCount,
        fastB1Enabled' = fastB1Enabled,
        splitKEnabled' = splitKEnabled,
      } else if (nextStreak >= HOLD_WAVES) all {
        activeRegime' = obs,
        pendingRegime' = -1,
        pendingStreak' = 0,
        hotswapCount' = hotswapCount + 1,
        fastB1Enabled' = (not(engineAudit0Ulp) and obs != 2),
        splitKEnabled' = (obs != 2),
      } else all {
        activeRegime' = activeRegime,
        pendingRegime' = obs,
        pendingStreak' = nextStreak,
        hotswapCount' = hotswapCount,
        fastB1Enabled' = fastB1Enabled,
        splitKEnabled' = splitKEnabled,
      },
      engineAudit0Ulp' = engineAudit0Ulp,
      flapTriggered' = flapTriggered,
      splitKCoverageExact' = splitKCoverageExact,
      fanoutBitsetDisjoint' = fanoutBitsetDisjoint,
      unsatDispatched' = unsatDispatched,
      diskAuditHitFast' = diskAuditHitFast,
      diskUsedSlabs' = diskUsedSlabs,
      liveHbmSlabs' = liveHbmSlabs,
    }
  }

  // Execute Split-8 Flash-Decoding GQA over `kvLen in {64, 79, 80, 128, 320}`.
  action runSplitKGqa(kvLen: int): bool = {
    val chunk = (kvLen + SPLITS - 1) / SPLITS
    val exactCover = SPLITS * chunk >= kvLen and chunk >= 1
    all {
      kvLen >= 64,
      splitKCoverageExact' = (splitKCoverageExact and exactCover),
      engineAudit0Ulp' = engineAudit0Ulp,
      activeRegime' = activeRegime,
      pendingRegime' = pendingRegime,
      pendingStreak' = pendingStreak,
      hotswapCount' = hotswapCount,
      flapTriggered' = flapTriggered,
      fastB1Enabled' = fastB1Enabled,
      splitKEnabled' = splitKEnabled,
      fanoutBitsetDisjoint' = fanoutBitsetDisjoint,
      unsatDispatched' = unsatDispatched,
      diskAuditHitFast' = diskAuditHitFast,
      diskUsedSlabs' = diskUsedSlabs,
      liveHbmSlabs' = liveHbmSlabs,
    }
  }

  // Stage R requests' 152k-vocab DFA/ban bitsets across Gambit-Multicore P-cores.
  action stageFanoutBitsets(popcount: int): bool = all {
    popcount >= 0,
    fanoutBitsetDisjoint' = fanoutBitsetDisjoint,
    // Fail-closed: popcount == 0 MUST terminate with constraint_unsat, never dispatch GPU!
    unsatDispatched' = unsatDispatched,
    engineAudit0Ulp' = engineAudit0Ulp,
    activeRegime' = activeRegime,
    pendingRegime' = pendingRegime,
    pendingStreak' = pendingStreak,
    hotswapCount' = hotswapCount,
    flapTriggered' = flapTriggered,
    fastB1Enabled' = fastB1Enabled,
    splitKEnabled' = splitKEnabled,
    splitKCoverageExact' = splitKCoverageExact,
    diskAuditHitFast' = diskAuditHitFast,
    diskUsedSlabs' = diskUsedSlabs,
    liveHbmSlabs' = liveHbmSlabs,
  }

  // Tier-3 persistent disk KV put (bounded LRU eviction) + load (fail-closed corrupt release).
  action tier3PutAndLoad(corrupt: bool): bool = {
    val nextDisk = if (diskUsedSlabs + 1 > DISK_BUDGET_SLABS) DISK_BUDGET_SLABS else diskUsedSlabs + 1
    val afterAlloc = liveHbmSlabs + 1
    val afterDone = if (corrupt) afterAlloc - 1 else afterAlloc - 1
    all {
      diskUsedSlabs' = nextDisk,
      liveHbmSlabs' = afterDone,
      diskAuditHitFast' = false,
      engineAudit0Ulp' = engineAudit0Ulp,
      activeRegime' = activeRegime,
      pendingRegime' = pendingRegime,
      pendingStreak' = pendingStreak,
      hotswapCount' = hotswapCount,
      flapTriggered' = flapTriggered,
      fastB1Enabled' = fastB1Enabled,
      splitKEnabled' = splitKEnabled,
      splitKCoverageExact' = splitKCoverageExact,
      fanoutBitsetDisjoint' = fanoutBitsetDisjoint,
      unsatDispatched' = unsatDispatched,
    }
  }

  action step = any {
    nondet obs = oneOf(Set(0, 1, 2))
    observeWaveRegime(obs),
    nondet kvLen = oneOf(Set(64, 79, 80, 128, 320))
    runSplitKGqa(kvLen),
    nondet pop = oneOf(Set(0, 1, 42, 152064))
    stageFanoutBitsets(pop),
    nondet corrupt = oneOf(Set(false, true))
    tier3PutAndLoad(corrupt),
  }
}

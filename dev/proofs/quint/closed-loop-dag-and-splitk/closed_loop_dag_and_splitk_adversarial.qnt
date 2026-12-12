// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Mutation Suite (7 mutants) for `closed_loop_dag_and_splitk.qnt`.

module closed_loop_dag_and_splitk_adversarial {
  import closed_loop_dag_and_splitk.* from "./closed_loop_dag_and_splitk"

  // Mutant 1: Single-wave regime oscillation flaps Compute DAG immediately (breaks hysteresis).
  action mutant1SingleWaveFlap = all {
    flapTriggered' = true,
    hotswapCount' = hotswapCount + 1,
    engineAudit0Ulp' = engineAudit0Ulp,
    activeRegime' = 0,
    pendingRegime' = -1,
    pendingStreak' = 0,
    fastB1Enabled' = fastB1Enabled,
    splitKEnabled' = splitKEnabled,
    splitKCoverageExact' = splitKCoverageExact,
    fanoutBitsetDisjoint' = fanoutBitsetDisjoint,
    unsatDispatched' = unsatDispatched,
    diskAuditHitFast' = diskAuditHitFast,
    diskUsedSlabs' = diskUsedSlabs,
    liveHbmSlabs' = liveHbmSlabs,
  }

  // Mutant 2: Regime transition into decode enables FastB1 under Audit0ULP custody.
  action mutant2AuditEnablesFastB1 = all {
    engineAudit0Ulp' = true,
    fastB1Enabled' = true,
    activeRegime' = 0,
    pendingRegime' = pendingRegime,
    pendingStreak' = pendingStreak,
    hotswapCount' = hotswapCount,
    flapTriggered' = flapTriggered,
    splitKEnabled' = splitKEnabled,
    splitKCoverageExact' = splitKCoverageExact,
    fanoutBitsetDisjoint' = fanoutBitsetDisjoint,
    unsatDispatched' = unsatDispatched,
    diskAuditHitFast' = diskAuditHitFast,
    diskUsedSlabs' = diskUsedSlabs,
    liveHbmSlabs' = liveHbmSlabs,
  }

  // Mutant 3: Split-K floor division drops tail KV tokens (`SPLITS * (kvLen / SPLITS) < kvLen`).
  action mutant3SplitKTruncatesTail = all {
    splitKCoverageExact' = false,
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

  // Mutant 4: Gambit-Multicore bitset workers share one mutable scratch bitset (data race).
  action mutant4FanoutBitsetAliasing = all {
    fanoutBitsetDisjoint' = false,
    engineAudit0Ulp' = engineAudit0Ulp,
    activeRegime' = activeRegime,
    pendingRegime' = pendingRegime,
    pendingStreak' = pendingStreak,
    hotswapCount' = hotswapCount,
    flapTriggered' = flapTriggered,
    fastB1Enabled' = fastB1Enabled,
    splitKEnabled' = splitKEnabled,
    splitKCoverageExact' = splitKCoverageExact,
    unsatDispatched' = unsatDispatched,
    diskAuditHitFast' = diskAuditHitFast,
    diskUsedSlabs' = diskUsedSlabs,
    liveHbmSlabs' = liveHbmSlabs,
  }

  // Mutant 5: Empty DFA & ban intersection (popcount == 0) dispatched to GPU instead of UNSAT.
  action mutant5DispatchUnsatBitset = all {
    unsatDispatched' = true,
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
    diskAuditHitFast' = diskAuditHitFast,
    diskUsedSlabs' = diskUsedSlabs,
    liveHbmSlabs' = liveHbmSlabs,
  }

  // Mutant 6: Tier-3 disk KV Audit0ULP caller consumes a FastCommodity-written slab.
  action mutant6Tier3CrossCustodyHit = all {
    diskAuditHitFast' = true,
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
    diskUsedSlabs' = diskUsedSlabs,
    liveHbmSlabs' = liveHbmSlabs,
  }

  // Mutant 7: Corrupt Tier-3 disk read leaks pre-allocated HBM slab.
  action mutant7Tier3CorruptSlabLeak = all {
    liveHbmSlabs' = liveHbmSlabs + 1,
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
    diskAuditHitFast' = diskAuditHitFast,
    diskUsedSlabs' = diskUsedSlabs,
  }

  run cleanLifecycleTest =
    init
      .then(observeWaveRegime(0))
      .then(observeWaveRegime(1)) // single-wave glitch suppressed!
      .then(observeWaveRegime(0))
      .then(observeWaveRegime(0)) // 2 consecutive decode waves -> hot-swap!
      .then(runSplitKGqa(80))
      .then(stageFanoutBitsets(0))
      .then(tier3PutAndLoad(true))
      .then(tier3PutAndLoad(false))
      .expect(invAll and activeRegime == 0 and hotswapCount == 1)

  run mutant1SingleWaveFlapCaughtTest =
    init.then(mutant1SingleWaveFlap).expect(not(invNoSingleWaveFlap))

  run mutant2AuditEnablesFastB1CaughtTest =
    init.then(mutant2AuditEnablesFastB1).expect(not(invAuditForbidsFastB1))

  run mutant3SplitKTruncatesTailCaughtTest =
    init.then(mutant3SplitKTruncatesTail).expect(not(invSplitKExactCover))

  run mutant4FanoutBitsetAliasingCaughtTest =
    init.then(mutant4FanoutBitsetAliasing).expect(not(invFanoutBitsetDisjoint))

  run mutant5DispatchUnsatBitsetCaughtTest =
    init.then(mutant5DispatchUnsatBitset).expect(not(invUnsatFailClosed))

  run mutant6Tier3CrossCustodyHitCaughtTest =
    init.then(mutant6Tier3CrossCustodyHit).expect(not(invTier3CustodyDisjoint))

  run mutant7Tier3CorruptSlabLeakCaughtTest =
    init.then(mutant7Tier3CorruptSlabLeak).expect(not(invTier3BoundedAndZeroLeak))
}

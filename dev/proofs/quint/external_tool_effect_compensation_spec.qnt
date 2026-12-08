// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXV Adversarial Quint Specification:
// Idempotent External Tool Side-Effect & Compensation Safety Across Crash/Rewind
// (Cross-Plane Defect M10: Zombie Side-Effect Replay & Orphaned Branch Effects).

module external_tool_effect_compensation_spec {
  var epoch: int
  var stagedEffects: Set[int]
  var committedEffects: Set[int]
  var compensatedEffects: Set[int]
  var doubleExecutions: int
  var orphanedBranchEffects: int
  var uncompensatedRewinds: int
  var blockedReplays: int

  pure val EFFECT_DOMAIN: Set[int] = Set(1, 2, 3, 4, 5, 6, 7, 8)

  action init = all {
    epoch' = 1,
    stagedEffects' = Set(),
    committedEffects' = Set(),
    compensatedEffects' = Set(),
    doubleExecutions' = 0,
    orphanedBranchEffects' = 0,
    uncompensatedRewinds' = 0,
    blockedReplays' = 0,
  }

  action stageBranchEffect(eff: int): bool = all {
    eff.in(EFFECT_DOMAIN),
    stagedEffects' = stagedEffects.union(Set(eff)),
    epoch' = epoch,
    committedEffects' = committedEffects,
    compensatedEffects' = compensatedEffects,
    doubleExecutions' = doubleExecutions,
    orphanedBranchEffects' = orphanedBranchEffects,
    uncompensatedRewinds' = uncompensatedRewinds,
    blockedReplays' = blockedReplays,
  }

  action abortBranchStaging: bool = all {
    stagedEffects' = Set(),
    epoch' = epoch,
    committedEffects' = committedEffects,
    compensatedEffects' = compensatedEffects,
    doubleExecutions' = doubleExecutions,
    orphanedBranchEffects' = orphanedBranchEffects,
    uncompensatedRewinds' = uncompensatedRewinds,
    blockedReplays' = blockedReplays,
  }

  action commitWinnerOutbox(branchEpoch: int, verified: bool): bool =
    if (verified and branchEpoch == epoch) {
      val fresh = stagedEffects.exclude(committedEffects.union(compensatedEffects))
      all {
        epoch' = epoch + 1,
        stagedEffects' = Set(),
        committedEffects' = committedEffects.union(fresh),
        compensatedEffects' = compensatedEffects,
        doubleExecutions' = doubleExecutions,
        orphanedBranchEffects' = orphanedBranchEffects,
        uncompensatedRewinds' = uncompensatedRewinds,
        blockedReplays' = blockedReplays,
      }
    } else {
      all {
        epoch' = epoch,
        stagedEffects' = Set(),
        committedEffects' = committedEffects,
        compensatedEffects' = compensatedEffects,
        doubleExecutions' = doubleExecutions,
        orphanedBranchEffects' = orphanedBranchEffects,
        uncompensatedRewinds' = uncompensatedRewinds,
        blockedReplays' = blockedReplays + 1,
      }
    }

  action retryIdempotentDispatch(eff: int): bool = all {
    eff.in(EFFECT_DOMAIN),
    if (eff.in(committedEffects.union(compensatedEffects))) {
      all {
        epoch' = epoch,
        stagedEffects' = stagedEffects,
        committedEffects' = committedEffects,
        compensatedEffects' = compensatedEffects,
        doubleExecutions' = doubleExecutions,
        orphanedBranchEffects' = orphanedBranchEffects,
        uncompensatedRewinds' = uncompensatedRewinds,
        blockedReplays' = blockedReplays + 1,
      }
    } else {
      all {
        epoch' = epoch,
        stagedEffects' = stagedEffects,
        committedEffects' = committedEffects.union(Set(eff)),
        compensatedEffects' = compensatedEffects,
        doubleExecutions' = doubleExecutions,
        orphanedBranchEffects' = orphanedBranchEffects,
        uncompensatedRewinds' = uncompensatedRewinds,
        blockedReplays' = blockedReplays,
      }
    }
  }

  action rewindAndCompensate(target: Set[int]): bool = {
    val toComp = committedEffects.intersect(target)
    all {
      epoch' = epoch + 1,
      stagedEffects' = Set(),
      committedEffects' = committedEffects.exclude(toComp),
      compensatedEffects' = compensatedEffects.union(toComp),
      doubleExecutions' = doubleExecutions,
      orphanedBranchEffects' = orphanedBranchEffects,
      uncompensatedRewinds' = uncompensatedRewinds,
      blockedReplays' = blockedReplays,
    }
  }

  action crashAndResume: bool = all {
    epoch' = epoch,
    stagedEffects' = Set(),
    committedEffects' = committedEffects,
    compensatedEffects' = compensatedEffects,
    doubleExecutions' = doubleExecutions,
    orphanedBranchEffects' = orphanedBranchEffects,
    uncompensatedRewinds' = uncompensatedRewinds,
    blockedReplays' = blockedReplays,
  }

  action step = any {
    nondet eff = EFFECT_DOMAIN.oneOf()
    stageBranchEffect(eff),
    abortBranchStaging,
    nondet ver = Set(true, false).oneOf()
    nondet bep = Set(epoch, epoch - 1).oneOf()
    commitWinnerOutbox(bep, ver),
    nondet eff = EFFECT_DOMAIN.oneOf()
    retryIdempotentDispatch(eff),
    nondet eff = EFFECT_DOMAIN.oneOf()
    rewindAndCompensate(Set(eff)),
    crashAndResume,
  }

  val safetyInvariant: bool = and {
    epoch >= 1,
    doubleExecutions == 0,
    orphanedBranchEffects == 0,
    uncompensatedRewinds == 0,
    committedEffects.intersect(compensatedEffects) == Set(),
  }

  run crashReplayBlockedZeroDuplicatesTest =
    init
      .then(stageBranchEffect(1))
      .then(commitWinnerOutbox(1, true))
      .then(crashAndResume)
      .then(retryIdempotentDispatch(1))
      .expect(safetyInvariant and blockedReplays == 1 and committedEffects == Set(1))

  run abortedSpeculativeBranchZeroOrphansTest =
    init
      .then(stageBranchEffect(2))
      .then(stageBranchEffect(3))
      .then(abortBranchStaging)
      .expect(safetyInvariant and committedEffects == Set() and stagedEffects == Set())

  run staleBranchEpochBlockedTest =
    init
      .then(stageBranchEffect(4))
      .then(commitWinnerOutbox(1, true))
      .then(stageBranchEffect(5))
      .then(commitWinnerOutbox(1, true))
      .expect(safetyInvariant and blockedReplays == 1 and not(5.in(committedEffects)))

  run rewindCompensatesOnceAndBlocksZombieReplayTest =
    init
      .then(stageBranchEffect(6))
      .then(stageBranchEffect(7))
      .then(commitWinnerOutbox(1, true))
      .then(rewindAndCompensate(Set(6)))
      .then(retryIdempotentDispatch(6))
      .expect(safetyInvariant and committedEffects == Set(7) and compensatedEffects == Set(6) and blockedReplays == 1)

  run unverifiedBranchRejectedTest =
    init
      .then(stageBranchEffect(8))
      .then(commitWinnerOutbox(1, false))
      .expect(safetyInvariant and committedEffects == Set() and blockedReplays == 1)

  run multiCrashCompensateLifecycleTest =
    init
      .then(stageBranchEffect(1))
      .then(crashAndResume)
      .then(stageBranchEffect(2))
      .then(commitWinnerOutbox(1, true))
      .then(rewindAndCompensate(Set(2)))
      .then(crashAndResume)
      .then(retryIdempotentDispatch(2))
      .expect(safetyInvariant and committedEffects == Set() and compensatedEffects == Set(2))
}

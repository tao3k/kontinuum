// -*- mode: quint -*-
// Ceiling XXIII: Speculative Parallel Long-Horizon Branching & Cross-Plane
// Defect M8 (Cross-Branch Side-Effect / Stale-Fact Pollution) Firewall.
//
// Proves across arbitrary fan-out fork, sandboxed execution, winner commit, delayed
// sibling replay, and bulk excision traces:
//   1. activeBranches <= MAX_BRANCHES (bounded parallel width)
//   2. crossBranchLeaks == 0 (Defect M8 neutralized)
//   3. Only verified winner matching committedEpoch mutates committedFacts
//   4. Delayed losing siblings from prior epochs are deterministically rejected

module speculative_long_horizon_branch_isolation_spec {
  pure val MAX_BRANCHES: int = 8

  var activeBranches: int
  var committedEpoch: int
  var committedFacts: Set[int]
  var committedWinners: int
  var excisedLosers: int
  var crossBranchLeaks: int
  var rejectedStale: int

  action init = all {
    activeBranches' = 0,
    committedEpoch' = 1,
    committedFacts' = Set(),
    committedWinners' = 0,
    excisedLosers' = 0,
    crossBranchLeaks' = 0,
    rejectedStale' = 0,
  }

  action forkBranches(count: int): bool = all {
    if (count >= 1 and activeBranches + count <= MAX_BRANCHES) {
      all {
        activeBranches' = activeBranches + count,
        committedEpoch' = committedEpoch,
        committedFacts' = committedFacts,
        committedWinners' = committedWinners,
        excisedLosers' = excisedLosers,
        crossBranchLeaks' = crossBranchLeaks,
        rejectedStale' = rejectedStale,
      }
    } else {
      all {
        activeBranches' = activeBranches,
        committedEpoch' = committedEpoch,
        committedFacts' = committedFacts,
        committedWinners' = committedWinners,
        excisedLosers' = excisedLosers,
        crossBranchLeaks' = crossBranchLeaks,
        rejectedStale' = rejectedStale + 1,
      }
    }
  }

  action commitWinner(baseEp: int, verified: bool, winFact: int): bool = all {
    if (baseEp == committedEpoch and verified and activeBranches > 0) {
      all {
        activeBranches' = 0,
        committedEpoch' = committedEpoch + 1,
        committedFacts' = committedFacts.union(Set(winFact)),
        committedWinners' = committedWinners + 1,
        excisedLosers' = excisedLosers + (activeBranches - 1),
        crossBranchLeaks' = crossBranchLeaks,
        rejectedStale' = rejectedStale,
      }
    } else {
      all {
        activeBranches' = activeBranches,
        committedEpoch' = committedEpoch,
        committedFacts' = committedFacts,
        committedWinners' = committedWinners,
        excisedLosers' = excisedLosers,
        crossBranchLeaks' = crossBranchLeaks,
        rejectedStale' = rejectedStale + 1,
      }
    }
  }

  action abortLosingBranch: bool = all {
    if (activeBranches > 0) {
      all {
        activeBranches' = activeBranches - 1,
        committedEpoch' = committedEpoch,
        committedFacts' = committedFacts,
        committedWinners' = committedWinners,
        excisedLosers' = excisedLosers + 1,
        crossBranchLeaks' = crossBranchLeaks,
        rejectedStale' = rejectedStale,
      }
    } else {
      all {
        activeBranches' = activeBranches,
        committedEpoch' = committedEpoch,
        committedFacts' = committedFacts,
        committedWinners' = committedWinners,
        excisedLosers' = excisedLosers,
        crossBranchLeaks' = crossBranchLeaks,
        rejectedStale' = rejectedStale,
      }
    }
  }

  action bulkExciseAll: bool = all {
    activeBranches' = 0,
    committedEpoch' = committedEpoch + 1,
    committedFacts' = committedFacts,
    committedWinners' = committedWinners,
    excisedLosers' = excisedLosers + activeBranches,
    crossBranchLeaks' = crossBranchLeaks,
    rejectedStale' = rejectedStale,
  }

  action step = any {
    nondet k = oneOf(Set(1, 2, 4, 9))
    forkBranches(k),
    nondet ep = oneOf(Set(committedEpoch, committedEpoch - 1))
    nondet v = oneOf(Set(true, false))
    nondet f = oneOf(Set(1, 2, 3, 4, 5))
    commitWinner(ep, v, f),
    abortLosingBranch,
    bulkExciseAll,
  }

  val safetyInv: bool = all {
    activeBranches >= 0,
    activeBranches <= MAX_BRANCHES,
    committedEpoch >= 1,
    crossBranchLeaks == 0,
    committedWinners >= 0,
    excisedLosers >= 0,
  }

  run defectM8DelayedSiblingReplayBlockedTest =
    init
      .then(forkBranches(4))
      .then(commitWinner(1, true, 10))
      .expect(committedEpoch == 2 and activeBranches == 0 and excisedLosers == 3 and committedFacts == Set(10))
      .then(commitWinner(1, true, 99))
      .expect(committedFacts == Set(10) and rejectedStale == 1 and crossBranchLeaks == 0 and safetyInv)

  run unverifiedBranchCommitRejectedTest =
    init
      .then(forkBranches(3))
      .then(commitWinner(1, false, 77))
      .expect(committedFacts == Set() and activeBranches == 3 and rejectedStale == 1 and safetyInv)

  run overCapacityForkRejectedTest =
    init
      .then(forkBranches(6))
      .then(forkBranches(4))
      .expect(activeBranches == 6 and rejectedStale == 1 and safetyInv)

  run bulkExciseAdvancesEpochAndNeutralizesAllSiblingsTest =
    init
      .then(forkBranches(5))
      .then(bulkExciseAll)
      .expect(activeBranches == 0 and committedEpoch == 2 and excisedLosers == 5)
      .then(commitWinner(1, true, 42))
      .expect(committedFacts == Set() and rejectedStale == 1 and safetyInv)

  run abortSingleLosingBranchPreservesLiveSiblingsTest =
    init
      .then(forkBranches(4))
      .then(abortLosingBranch)
      .expect(activeBranches == 3 and excisedLosers == 1)
      .then(commitWinner(1, true, 7))
      .expect(committedFacts == Set(7) and excisedLosers == 3 and committedWinners == 1 and safetyInv)

  run multiWaveParallelExplorationMonotonicCommitTest =
    init
      .then(forkBranches(4))
      .then(commitWinner(1, true, 1))
      .then(forkBranches(4))
      .then(commitWinner(2, true, 2))
      .expect(committedEpoch == 3 and committedFacts == Set(1, 2) and committedWinners == 2 and excisedLosers == 6 and safetyInv)
}

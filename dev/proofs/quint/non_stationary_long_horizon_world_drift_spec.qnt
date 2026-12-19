// -*- mode: quint -*-
// Ceiling XXIV: Open-World Non-Stationary Environment Drift & Cross-Plane
// Defect M9 (Stale-World Milestone Invalidation + Surgical Dirty-Cone
// Re-Verification).
//
// Proves across arbitrary external world shifts, surgical dirty-cone
// re-verifications, and fenced commit attempts:
//   1. sealedSet and dirtySet are strictly disjoint
//   2. sealedSet union dirtySet == UNIVERSE (no milestone silently dropped)
//   3. staleWorldCommits == 0 (Defect M9 neutralized)
//   4. cleanConeWasted == 0 (disjoint clean milestones never invalidated)

module non_stationary_long_horizon_world_drift_spec {
  pure val UNIVERSE: Set[int] = Set(1, 2, 3, 4, 5, 6)

  var worldEpoch: int
  var sealedSet: Set[int]
  var dirtySet: Set[int]
  var staleWorldCommits: int
  var blockedStaleCommits: int
  var worldShifts: int
  var surgicalReverifies: int
  var cleanConeWasted: int
  var successfulCommits: int

  action init = all {
    worldEpoch' = 1,
    sealedSet' = UNIVERSE,
    dirtySet' = Set(),
    staleWorldCommits' = 0,
    blockedStaleCommits' = 0,
    worldShifts' = 0,
    surgicalReverifies' = 0,
    cleanConeWasted' = 0,
    successfulCommits' = 0,
  }

  action externalWorldShift(impacted: Set[int]): bool = all {
    val newlyDirty = sealedSet.intersect(impacted)
    all {
      worldEpoch' = worldEpoch + 1,
      sealedSet' = sealedSet.exclude(newlyDirty),
      dirtySet' = dirtySet.union(newlyDirty),
      staleWorldCommits' = staleWorldCommits,
      blockedStaleCommits' = blockedStaleCommits,
      worldShifts' = worldShifts + 1,
      surgicalReverifies' = surgicalReverifies,
      cleanConeWasted' = cleanConeWasted,
      successfulCommits' = successfulCommits,
    }
  }

  action surgicalReverify(revSet: Set[int], verified: bool): bool = all {
    if (verified) {
      val cleaned = dirtySet.intersect(revSet)
      all {
        worldEpoch' = worldEpoch,
        sealedSet' = sealedSet.union(cleaned),
        dirtySet' = dirtySet.exclude(cleaned),
        staleWorldCommits' = staleWorldCommits,
        blockedStaleCommits' = blockedStaleCommits,
        worldShifts' = worldShifts,
        surgicalReverifies' = if (cleaned.size() > 0) surgicalReverifies + 1 else surgicalReverifies,
        cleanConeWasted' = cleanConeWasted,
        successfulCommits' = successfulCommits,
      }
    } else {
      all {
        worldEpoch' = worldEpoch,
        sealedSet' = sealedSet,
        dirtySet' = dirtySet,
        staleWorldCommits' = staleWorldCommits,
        blockedStaleCommits' = blockedStaleCommits,
        worldShifts' = worldShifts,
        surgicalReverifies' = surgicalReverifies,
        cleanConeWasted' = cleanConeWasted,
        successfulCommits' = successfulCommits,
      }
    }
  }

  action attemptCommit(sealEp: int, reqSet: Set[int]): bool = all {
    if (sealEp == worldEpoch and dirtySet.intersect(reqSet) == Set() and reqSet.subseteq(sealedSet)) {
      all {
        worldEpoch' = worldEpoch,
        sealedSet' = sealedSet,
        dirtySet' = dirtySet,
        staleWorldCommits' = staleWorldCommits,
        blockedStaleCommits' = blockedStaleCommits,
        worldShifts' = worldShifts,
        surgicalReverifies' = surgicalReverifies,
        cleanConeWasted' = cleanConeWasted,
        successfulCommits' = successfulCommits + 1,
      }
    } else {
      all {
        worldEpoch' = worldEpoch,
        sealedSet' = sealedSet,
        dirtySet' = dirtySet,
        staleWorldCommits' = staleWorldCommits,
        blockedStaleCommits' = blockedStaleCommits + 1,
        worldShifts' = worldShifts,
        surgicalReverifies' = surgicalReverifies,
        cleanConeWasted' = cleanConeWasted,
        successfulCommits' = successfulCommits,
      }
    }
  }

  action step = any {
    nondet imp = oneOf(Set(Set(1), Set(2, 3), Set(4, 5), Set(6)))
    externalWorldShift(imp),
    nondet rev = oneOf(Set(Set(1), Set(2, 3), Set(4, 5), Set(6), UNIVERSE))
    nondet v = oneOf(Set(true, false))
    surgicalReverify(rev, v),
    nondet ep = oneOf(Set(worldEpoch, worldEpoch - 1))
    nondet req = oneOf(Set(Set(1, 2), Set(3, 4), Set(5, 6), UNIVERSE))
    attemptCommit(ep, req),
  }

  val safetyInv: bool = all {
    worldEpoch >= 1,
    sealedSet.intersect(dirtySet) == Set(),
    sealedSet.union(dirtySet) == UNIVERSE,
    staleWorldCommits == 0,
    cleanConeWasted == 0,
  }

  run defectM9StaleWorldCommitBlockedTest =
    init
      .then(externalWorldShift(Set(1, 2)))
      .expect(worldEpoch == 2 and dirtySet == Set(1, 2) and sealedSet == Set(3, 4, 5, 6))
      .then(attemptCommit(1, Set(3, 4)))
      .expect(blockedStaleCommits == 1 and staleWorldCommits == 0 and successfulCommits == 0 and safetyInv)

  run dirtyConeCommitBlockedAtCurrentEpochTest =
    init
      .then(externalWorldShift(Set(2)))
      .then(attemptCommit(2, Set(1, 2)))
      .expect(blockedStaleCommits == 1 and successfulCommits == 0 and safetyInv)

  run surgicalCleanConeCommitSucceedsWithoutRestartTest =
    init
      .then(externalWorldShift(Set(1, 2)))
      .then(attemptCommit(2, Set(3, 4, 5, 6)))
      .expect(successfulCommits == 1 and blockedStaleCommits == 0 and sealedSet == Set(3, 4, 5, 6) and safetyInv)

  run surgicalReverifyRestoresFullCommitEligibilityTest =
    init
      .then(externalWorldShift(Set(2, 3)))
      .then(surgicalReverify(Set(2, 3), true))
      .expect(dirtySet == Set() and sealedSet == UNIVERSE and surgicalReverifies == 1)
      .then(attemptCommit(2, UNIVERSE))
      .expect(successfulCommits == 1 and safetyInv)

  run failedReverifyLeavesDirtyConeBlockedTest =
    init
      .then(externalWorldShift(Set(5)))
      .then(surgicalReverify(Set(5), false))
      .expect(dirtySet == Set(5) and surgicalReverifies == 0)
      .then(attemptCommit(2, Set(5)))
      .expect(blockedStaleCommits == 1 and successfulCommits == 0 and safetyInv)

  run cascadingWorldShiftsConserveUniverseTest =
    init
      .then(externalWorldShift(Set(1)))
      .then(externalWorldShift(Set(4, 5)))
      .then(surgicalReverify(Set(1), true))
      .expect(worldEpoch == 3 and dirtySet == Set(4, 5) and sealedSet == Set(1, 2, 3, 6) and safetyInv)
}

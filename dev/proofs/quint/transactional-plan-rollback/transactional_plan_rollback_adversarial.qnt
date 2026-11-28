// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial Fault-Injection & Negative-Control Suite for Kontinuum P0.
// Proves that each invariant in `transactional_plan_rollback` actively catches
// the corresponding real-world serving bug class before runtime code is written:
//   1. Mutant A (Eager SSE Flush before validation)       -> violates `invNoUnvalidatedSseLeak`
//   2. Mutant B (Stale-Fact Commit Race after mutateFact) -> violates `invNoUnvalidatedSseLeak`
//   3. Mutant C (Inference Rollback erasing tool write)   -> violates `invExternalWriteMonotonicity`
//   4. Mutant D (Session clear forgetting Radix eviction) -> violates `invExactSlabRefcountConservation` & `invZeroLeakWhenDrained`
//   5. Mutant E (Broadcast invalidation hitting B3)       -> violates `invSelectiveInvalidationIsolation`
//   6. Mutant F (Rollback leaking tentative suffix slab)  -> violates `invExactSlabRefcountConservation` & `invZeroLeakWhenDrained`
module transactional_plan_rollback_adversarial {
  import transactional_plan_rollback.* from "./transactional_plan_rollback"

  // Mutant A: Models eager unbuffered SSE emission on tentative clause generation.
  action buggyEagerSseEmit(b: BranchId, c: ClauseId, f: FactId, suffixSlab: SlabId): bool = all {
    branchState.get(b) == "decoding",
    tentativeClause.get(b) == 0,
    slabRefcount.get(suffixSlab) == 0,
    val nextAct = activeSlabs.set(b, activeSlabs.get(b).union(Set(suffixSlab)))
    all {
      activeSlabs' = nextAct,
      slabRefcount' = SLABS.mapBy(s => liveHoldersCount(nextAct, ckptSlabs, radixPinnedSlabs, s)),
      tentativeClause' = tentativeClause.set(b, c),
      tentativeFact' = tentativeFact.set(b, f),
      tentativeFactVer' = tentativeFactVer.set(b, factVersion.get(f)),
      tentativeValidAtGen' = tentativeValidAtGen.set(b, false),
      // BUG: leaks unvalidated clause `c` onto SSE immediately before validation!
      sseEmitted' = sseEmitted.set(b, sseEmitted.get(b).union(Set(c))),
      sseClean' = false,
      branchFactDeps' = branchFactDeps.set(b, Set(f)),
      factVersion' = factVersion,
      factValid' = factValid,
      branchState' = branchState,
      ckptSlabs' = ckptSlabs,
      radixPinnedSlabs' = radixPinnedSlabs,
      committedClauses' = committedClauses,
      externalWrites' = externalWrites,
      writeHistory' = writeHistory,
      lastInvalidatedFact' = 0,
      unaffectedPreserved' = unaffectedPreserved,
    }
  }

  // Mutant B: Commits tentative clause ignoring a concurrent mid-flight `mutateFact` version bump!
  action buggyStaleFactCommit(b: BranchId): bool = all {
    tentativeClause.get(b) > 0,
    val c = tentativeClause.get(b)
    val f = tentativeFact.get(b)
    val isStale = (not(factValid.get(f))) or (factVersion.get(f) != tentativeFactVer.get(b))
    val nextCkpt = ckptSlabs.set(b, activeSlabs.get(b))
    all {
      isStale,
      // BUG: commits and flushes to SSE despite stale fact version!
      ckptSlabs' = nextCkpt,
      slabRefcount' = SLABS.mapBy(s => liveHoldersCount(activeSlabs, nextCkpt, radixPinnedSlabs, s)),
      committedClauses' = committedClauses.set(b, committedClauses.get(b).union(Set(c))),
      sseEmitted' = sseEmitted.set(b, sseEmitted.get(b).union(Set(c))),
      sseClean' = false,
      tentativeClause' = tentativeClause.set(b, 0),
      tentativeFact' = tentativeFact.set(b, 0),
      tentativeFactVer' = tentativeFactVer.set(b, 0),
      tentativeValidAtGen' = tentativeValidAtGen.set(b, true),
      branchFactDeps' = branchFactDeps.set(b, Set()),
      factVersion' = factVersion,
      factValid' = factValid,
      branchState' = branchState,
      activeSlabs' = activeSlabs,
      radixPinnedSlabs' = radixPinnedSlabs,
      externalWrites' = externalWrites,
      writeHistory' = writeHistory,
      lastInvalidatedFact' = 0,
      unaffectedPreserved' = unaffectedPreserved,
    }
  }

  // Mutant C: Inference rollback mistakenly wipes committed external tool write receipts!
  action buggyRollbackWipesExternalWrite(b: BranchId, w: WriteId): bool = all {
    externalWrites.contains(w),
    val nextAct = activeSlabs.set(b, ckptSlabs.get(b))
    all {
      branchState' = branchState.set(b, "decoding"),
      activeSlabs' = nextAct,
      slabRefcount' = SLABS.mapBy(s => liveHoldersCount(nextAct, ckptSlabs, radixPinnedSlabs, s)),
      // BUG: erases already-committed external tool write receipt!
      externalWrites' = externalWrites.exclude(Set(w)),
      tentativeClause' = tentativeClause.set(b, 0),
      tentativeFact' = tentativeFact.set(b, 0),
      tentativeFactVer' = tentativeFactVer.set(b, 0),
      tentativeValidAtGen' = tentativeValidAtGen.set(b, true),
      branchFactDeps' = branchFactDeps.set(b, Set()),
      factVersion' = factVersion,
      factValid' = factValid,
      ckptSlabs' = ckptSlabs,
      radixPinnedSlabs' = radixPinnedSlabs,
      committedClauses' = committedClauses,
      sseEmitted' = sseEmitted,
      sseClean' = sseClean,
      writeHistory' = writeHistory,
      lastInvalidatedFact' = 0,
      unaffectedPreserved' = unaffectedPreserved,
    }
  }

  // Mutant D: Clears session table (`radixPinnedSlabs = Set()`) without releasing slabRefcount!
  action buggyClearSessionsLeaky: bool = all {
    radixPinnedSlabs.size() > 0,
    radixPinnedSlabs' = Set(),
    // BUG: forgets to decrement `slabRefcount` for evicted Radix slabs!
    slabRefcount' = slabRefcount,
    factVersion' = factVersion,
    factValid' = factValid,
    branchState' = branchState,
    activeSlabs' = activeSlabs,
    ckptSlabs' = ckptSlabs,
    tentativeClause' = tentativeClause,
    tentativeFact' = tentativeFact,
    tentativeFactVer' = tentativeFactVer,
    tentativeValidAtGen' = tentativeValidAtGen,
    committedClauses' = committedClauses,
    sseEmitted' = sseEmitted,
    sseClean' = sseClean,
    branchFactDeps' = branchFactDeps,
    externalWrites' = externalWrites,
    writeHistory' = writeHistory,
    lastInvalidatedFact' = 0,
    unaffectedPreserved' = unaffectedPreserved,
  }

  // Mutant E: Naive broadcast invalidation marks ALL decoding branches (including unrelated B3)!
  action buggyBroadcastInvalidateAll(f: FactId, newValid: bool): bool = {
    val nextStates = BRANCHES.mapBy(b =>
      if (branchState.get(b) == "decoding") "needs_rollback" else branchState.get(b))
    val preservedOk = BRANCHES.forall(b =>
      (branchState.get(b) == "decoding" and not(branchFactDeps.get(b).contains(f)))
        implies nextStates.get(b) == "decoding")
    val nextFactVer = factVersion.set(f, factVersion.get(f) + 1)
    val nextFactVal = factValid.set(f, newValid)
    val nextPreserved = unaffectedPreserved and preservedOk
    all {
      factVersion' = nextFactVer,
      factValid' = nextFactVal,
      branchState' = nextStates,
      lastInvalidatedFact' = f,
      unaffectedPreserved' = nextPreserved,
      activeSlabs' = activeSlabs,
      ckptSlabs' = ckptSlabs,
      radixPinnedSlabs' = radixPinnedSlabs,
      slabRefcount' = slabRefcount,
      tentativeClause' = tentativeClause,
      tentativeFact' = tentativeFact,
      tentativeFactVer' = tentativeFactVer,
      tentativeValidAtGen' = tentativeValidAtGen,
      committedClauses' = committedClauses,
      sseEmitted' = sseEmitted,
      sseClean' = sseClean,
      branchFactDeps' = branchFactDeps,
      externalWrites' = externalWrites,
      writeHistory' = writeHistory,
    }
  }

  // Mutant F: Rollback restores activeSlabs to checkpoint but forgets to release tentative suffix slab refcount!
  action buggyRollbackLeaksSuffixSlab(b: BranchId): bool = {
    val nextAct = activeSlabs.set(b, ckptSlabs.get(b))
    all {
      branchState.get(b) == "needs_rollback" or tentativeClause.get(b) > 0,
      branchState' = branchState.set(b, "decoding"),
      activeSlabs' = nextAct,
      // BUG: forgets to decrement refcount of dropped tentative suffix slab!
      slabRefcount' = slabRefcount,
      tentativeClause' = tentativeClause.set(b, 0),
      tentativeFact' = tentativeFact.set(b, 0),
      tentativeFactVer' = tentativeFactVer.set(b, 0),
      tentativeValidAtGen' = tentativeValidAtGen.set(b, true),
      branchFactDeps' = branchFactDeps.set(b, Set()),
      factVersion' = factVersion,
      factValid' = factValid,
      ckptSlabs' = ckptSlabs,
      radixPinnedSlabs' = radixPinnedSlabs,
      committedClauses' = committedClauses,
      sseEmitted' = sseEmitted,
      sseClean' = sseClean,
      externalWrites' = externalWrites,
      writeHistory' = writeHistory,
      lastInvalidatedFact' = 0,
      unaffectedPreserved' = unaffectedPreserved,
    }
  }

  // Negative-control tests: each MUST prove that our invariant catches the injected bug!
  run mutantACaughtByInvNoUnvalidatedSseLeakTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(buggyEagerSseEmit(1, 1, 1, 2))
      .expect(not(invNoUnvalidatedSseLeak) and not(invAll))
  }

  run mutantBCaughtByInvStaleCommitTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(generateTentativeClause(1, 1, 1, 2, true))
      .then(mutateFact(1, false))
      .then(buggyStaleFactCommit(1))
      .expect(not(invNoUnvalidatedSseLeak) and not(invAll))
  }

  run mutantCCaughtByInvExternalWriteTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(generateTentativeClause(1, 1, 1, 2, true))
      .then(commitClauseToSse(1))
      .then(recordExternalWrite(1, 1))
      .then(buggyRollbackWipesExternalWrite(1, 1))
      .expect(not(invExternalWriteMonotonicity) and not(invAll))
  }

  run mutantDCaughtByInvZeroLeakTest = {
    init
      .then(admitBranch(1, 1, true))
      .then(finishOrCancelBranch(1, false))
      .then(buggyClearSessionsLeaky)
      .expect(not(invExactSlabRefcountConservation) and not(invZeroLeakWhenDrained) and not(invAll))
  }

  run mutantECaughtByInvSelectiveIsolationTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(admitBranch(3, 2, false))
      .then(generateTentativeClause(1, 1, 1, 3, true))
      .then(generateTentativeClause(3, 1, 2, 4, true))
      .then(buggyBroadcastInvalidateAll(1, false))
      .expect(not(invSelectiveInvalidationIsolation) and not(invAll))
  }

  run mutantFCaughtByInvRefcountConservationTest = {
    init
      .then(admitBranch(1, 1, false))
      .then(generateTentativeClause(1, 1, 1, 2, false))
      .then(buggyRollbackLeaksSuffixSlab(1))
      .expect(not(invExactSlabRefcountConservation) and not(invAll))
  }
}

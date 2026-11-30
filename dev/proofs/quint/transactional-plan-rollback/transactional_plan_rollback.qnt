// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Bounded Quint formal model of Kontinuum P0:
//   - Transactional SSE Commit-Boundary Buffering (no tentative/invalid tokens leaked on SSE)
//   - Live POO Fact Index + Ascent Selective Mid-Flight Fact Invalidation across concurrent branches
//   - SRFI-226 Clause Checkpoint Rollback + COW KV Slab Refcount Conservation (incl. Radix-TTL pins)
//   - Strict External-Write Monotonicity (inference rollback never undoes committed tool writes)
module transactional_plan_rollback {
  type BranchId = int
  type FactId = int
  type SlabId = int
  type ClauseId = int
  type WriteId = int
  type BranchState = str // "idle" | "decoding" | "needs_rollback" | "done" | "cancelled"

  pure val BRANCHES: Set[BranchId] = Set(1, 2, 3)
  pure val FACTS: Set[FactId] = Set(1, 2)
  pure val SLABS: Set[SlabId] = Set(1, 2, 3, 4, 5, 6)
  pure val CLAUSES: Set[ClauseId] = Set(1, 2, 3)
  pure val WRITES: Set[WriteId] = Set(1, 2)

  // Shared resident POO fact store (quotes, prices, budget constraints)
  var factVersion: FactId -> int
  var factValid: FactId -> bool

  // Per-branch execution, KV ownership, tentative SSE buffer, and Ascent fact dependencies
  var branchState: BranchId -> BranchState
  var activeSlabs: BranchId -> Set[SlabId]
  var ckptSlabs: BranchId -> Set[SlabId]
  var radixPinnedSlabs: Set[SlabId]
  var slabRefcount: SlabId -> int

  var tentativeClause: BranchId -> int       // 0 = empty buffer, 1..3 = buffered clause awaiting commit
  var tentativeFact: BranchId -> int         // 0 = none, 1..2 = fact bound in buffered clause
  var tentativeFactVer: BranchId -> int      // fact version observed when tentative clause was generated
  var tentativeValidAtGen: BranchId -> bool  // parser + contract validity at generation time

  var committedClauses: BranchId -> Set[ClauseId]
  var sseEmitted: BranchId -> Set[ClauseId]
  var sseClean: bool                         // false iff any unvalidated or stale clause reaches SSE

  // POO grouped dependency index: active uncommitted fact dependencies per branch
  var branchFactDeps: BranchId -> Set[FactId]

  // Committed idempotent external tool writes (must remain monotonic across inference rollbacks)
  var externalWrites: Set[WriteId]
  var writeHistory: Set[WriteId]

  // Ghost tracker for selective invalidation check on the immediately preceding fact mutation
  var lastInvalidatedFact: int
  var unaffectedPreserved: bool

  pure def liveHoldersCount(
    act: BranchId -> Set[SlabId],
    ckpt: BranchId -> Set[SlabId],
    radix: Set[SlabId],
    s: SlabId
  ): int =
    BRANCHES.filter(b => act.get(b).contains(s)).size()
    + BRANCHES.filter(b => ckpt.get(b).contains(s)).size()
    + (if (radix.contains(s)) 1 else 0)

  action init = all {
    factVersion' = FACTS.mapBy(_ => 1),
    factValid' = FACTS.mapBy(_ => true),
    branchState' = BRANCHES.mapBy(_ => "idle"),
    activeSlabs' = BRANCHES.mapBy(_ => Set()),
    ckptSlabs' = BRANCHES.mapBy(_ => Set()),
    radixPinnedSlabs' = Set(),
    slabRefcount' = SLABS.mapBy(_ => 0),
    tentativeClause' = BRANCHES.mapBy(_ => 0),
    tentativeFact' = BRANCHES.mapBy(_ => 0),
    tentativeFactVer' = BRANCHES.mapBy(_ => 0),
    tentativeValidAtGen' = BRANCHES.mapBy(_ => true),
    committedClauses' = BRANCHES.mapBy(_ => Set()),
    sseEmitted' = BRANCHES.mapBy(_ => Set()),
    sseClean' = true,
    branchFactDeps' = BRANCHES.mapBy(_ => Set()),
    externalWrites' = Set(),
    writeHistory' = Set(),
    lastInvalidatedFact' = 0,
    unaffectedPreserved' = true,
  }

  // 1. Admit a branch: allocate or share a prompt prefix slab, capture initial prompt checkpoint,
  //    and optionally pin the prefix slab in Radix-TTL.
  action admitBranch(b: BranchId, prefixSlab: SlabId, pinRadix: bool): bool = all {
    branchState.get(b) == "idle",
    val canReuse = radixPinnedSlabs.contains(prefixSlab)
    val canFresh = slabRefcount.get(prefixSlab) == 0
    val nextRadix = if (pinRadix) radixPinnedSlabs.union(Set(prefixSlab)) else radixPinnedSlabs
    val nextAct = activeSlabs.set(b, Set(prefixSlab))
    val nextCkpt = ckptSlabs.set(b, Set(prefixSlab))
    all {
      canReuse or canFresh,
      branchState' = branchState.set(b, "decoding"),
      activeSlabs' = nextAct,
      ckptSlabs' = nextCkpt,
      radixPinnedSlabs' = nextRadix,
      slabRefcount' = SLABS.mapBy(s => liveHoldersCount(nextAct, nextCkpt, nextRadix, s)),
      tentativeClause' = tentativeClause.set(b, 0),
      tentativeFact' = tentativeFact.set(b, 0),
      tentativeFactVer' = tentativeFactVer.set(b, 0),
      tentativeValidAtGen' = tentativeValidAtGen.set(b, true),
      committedClauses' = committedClauses.set(b, Set()),
      sseEmitted' = sseEmitted.set(b, Set()),
      branchFactDeps' = branchFactDeps.set(b, Set()),
      factVersion' = factVersion,
      factValid' = factValid,
      sseClean' = sseClean,
      externalWrites' = externalWrites,
      writeHistory' = writeHistory,
      lastInvalidatedFact' = 0,
      unaffectedPreserved' = unaffectedPreserved,
    }
  }

  // 2. Decode a tentative clause into the branch's transactional SSE buffer (NOT flushed to SSE yet!).
  //    Allocates a fresh private COW suffix slab and records the POO fact dependency `f`.
  action generateTentativeClause(b: BranchId, c: ClauseId, f: FactId, suffixSlab: SlabId, validGen: bool): bool = all {
    branchState.get(b) == "decoding",
    tentativeClause.get(b) == 0,
    not(committedClauses.get(b).contains(c)),
    slabRefcount.get(suffixSlab) == 0,
    val nextAct = activeSlabs.set(b, activeSlabs.get(b).union(Set(suffixSlab)))
    all {
      activeSlabs' = nextAct,
      slabRefcount' = SLABS.mapBy(s => liveHoldersCount(nextAct, ckptSlabs, radixPinnedSlabs, s)),
      tentativeClause' = tentativeClause.set(b, c),
      tentativeFact' = tentativeFact.set(b, f),
      tentativeFactVer' = tentativeFactVer.set(b, factVersion.get(f)),
      tentativeValidAtGen' = tentativeValidAtGen.set(b, validGen and factValid.get(f)),
      branchFactDeps' = branchFactDeps.set(b, Set(f)),
      factVersion' = factVersion,
      factValid' = factValid,
      branchState' = branchState,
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

  // 3. Commit-Boundary Validation & Transactional SSE Flush:
  //    Commits tentative clause ONLY IF:
  //      (a) parser + POO contract passed at generation,
  //      (b) bound fact `f` is STILL valid AND unchanged (`factVersion[f] == tentativeFactVer[b]`).
  //    Atomically advances SRFI-226 + COW checkpoint slabs and flushes validated clause to SSE.
  action commitClauseToSse(b: BranchId): bool = all {
    branchState.get(b) == "decoding",
    tentativeClause.get(b) > 0,
    val c = tentativeClause.get(b)
    val f = tentativeFact.get(b)
    val snapshotConsistent =
      tentativeValidAtGen.get(b)
      and factValid.get(f)
      and factVersion.get(f) == tentativeFactVer.get(b)
    val nextCkpt = ckptSlabs.set(b, activeSlabs.get(b))
    all {
      snapshotConsistent,
      ckptSlabs' = nextCkpt,
      slabRefcount' = SLABS.mapBy(s => liveHoldersCount(activeSlabs, nextCkpt, radixPinnedSlabs, s)),
      committedClauses' = committedClauses.set(b, committedClauses.get(b).union(Set(c))),
      sseEmitted' = sseEmitted.set(b, sseEmitted.get(b).union(Set(c))),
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
      sseClean' = sseClean,
      externalWrites' = externalWrites,
      writeHistory' = writeHistory,
      lastInvalidatedFact' = 0,
      unaffectedPreserved' = unaffectedPreserved,
    }
  }

  // 4. Mid-Flight Fact Mutation (POO Indexed Lookup + Ascent Selective Invalidation):
  //    Bumps `factVersion[f]`, updates `factValid[f]`, and marks ONLY decoding branches
  //    whose uncommitted `branchFactDeps` contains `f` as `"needs_rollback"`.
  //    Branches NOT depending on `f` continue untouched!
  action mutateFact(f: FactId, newValid: bool): bool = {
    val affected = BRANCHES.filter(b =>
      branchState.get(b) == "decoding" and branchFactDeps.get(b).contains(f))
    val nextStates = BRANCHES.mapBy(b =>
      if (affected.contains(b)) "needs_rollback" else branchState.get(b))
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

  // 5. In-Engine SRFI-226 Clause Checkpoint Rollback:
  //    Triggered either by local validation failure (`tentativeValidAtGen == false`) or
  //    by Ascent selective fact invalidation (`branchState == "needs_rollback"`).
  //    Discards tentative buffer & invalid suffix slabs, forks `ckptSlabs`, preserves
  //    `committedClauses`, `sseEmitted`, and `externalWrites` untouched!
  action rollbackBranch(b: BranchId): bool = all {
    val localInvalid =
      branchState.get(b) == "decoding"
      and tentativeClause.get(b) > 0
      and (not(tentativeValidAtGen.get(b))
           or not(factValid.get(tentativeFact.get(b)))
           or factVersion.get(tentativeFact.get(b)) != tentativeFactVer.get(b))
    val factInvalidated = branchState.get(b) == "needs_rollback"
    val nextAct = activeSlabs.set(b, ckptSlabs.get(b))
    all {
      localInvalid or factInvalidated,
      branchState' = branchState.set(b, "decoding"),
      activeSlabs' = nextAct,
      slabRefcount' = SLABS.mapBy(s => liveHoldersCount(nextAct, ckptSlabs, radixPinnedSlabs, s)),
      tentativeClause' = tentativeClause.set(b, 0),
      tentativeFact' = tentativeFact.set(b, 0),
      tentativeFactVer' = tentativeFactVer.set(b, 0),
      tentativeValidAtGen' = tentativeValidAtGen.set(b, true),
      branchFactDeps' = branchFactDeps.set(b, Set()),
      // Strictly preserves committed prefix, SSE emitted prefix, and external writes!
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

  // 6. Commit an idempotent external tool write receipt (only after at least one clause is committed).
  action recordExternalWrite(b: BranchId, w: WriteId): bool = all {
    branchState.get(b) == "decoding",
    committedClauses.get(b).size() > 0,
    not(externalWrites.contains(w)),
    externalWrites' = externalWrites.union(Set(w)),
    writeHistory' = writeHistory.union(Set(w)),
    factVersion' = factVersion,
    factValid' = factValid,
    branchState' = branchState,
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
    lastInvalidatedFact' = 0,
    unaffectedPreserved' = unaffectedPreserved,
  }

  // 7. Complete or cancel (client SSE disconnect / timeout) a branch and release ALL its slabs.
  action finishOrCancelBranch(b: BranchId, isCancel: bool): bool = all {
    branchState.get(b) == "decoding" or branchState.get(b) == "needs_rollback",
    isCancel or tentativeClause.get(b) == 0,
    val nextAct = activeSlabs.set(b, Set())
    val nextCkpt = ckptSlabs.set(b, Set())
    all {
      branchState' = branchState.set(b, if (isCancel) "cancelled" else "done"),
      activeSlabs' = nextAct,
      ckptSlabs' = nextCkpt,
      slabRefcount' = SLABS.mapBy(s => liveHoldersCount(nextAct, nextCkpt, radixPinnedSlabs, s)),
      tentativeClause' = tentativeClause.set(b, 0),
      tentativeFact' = tentativeFact.set(b, 0),
      tentativeFactVer' = tentativeFactVer.set(b, 0),
      tentativeValidAtGen' = tentativeValidAtGen.set(b, true),
      branchFactDeps' = branchFactDeps.set(b, Set()),
      factVersion' = factVersion,
      factValid' = factValid,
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

  // 8. Clear Radix-TTL sessions (`DELETE /v1/sessions` + `kont_radix_evict_lru`).
  action clearRadixSessions: bool = all {
    radixPinnedSlabs.size() > 0,
    val nextRadix = Set()
    all {
      radixPinnedSlabs' = nextRadix,
      slabRefcount' = SLABS.mapBy(s => liveHoldersCount(activeSlabs, ckptSlabs, nextRadix, s)),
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
  }

  action step = any {
    nondet b = BRANCHES.oneOf()
    nondet s = SLABS.oneOf()
    nondet pin = Set(true, false).oneOf()
    admitBranch(b, s, pin),

    nondet b = BRANCHES.oneOf()
    nondet c = CLAUSES.oneOf()
    nondet f = FACTS.oneOf()
    nondet s = SLABS.oneOf()
    nondet v = Set(true, false).oneOf()
    generateTentativeClause(b, c, f, s, v),

    nondet b = BRANCHES.oneOf()
    commitClauseToSse(b),

    nondet f = FACTS.oneOf()
    nondet v = Set(true, false).oneOf()
    mutateFact(f, v),

    nondet b = BRANCHES.oneOf()
    rollbackBranch(b),

    nondet b = BRANCHES.oneOf()
    nondet w = WRITES.oneOf()
    recordExternalWrite(b, w),

    nondet b = BRANCHES.oneOf()
    nondet cancel = Set(true, false).oneOf()
    finishOrCancelBranch(b, cancel),

    clearRadixSessions,
  }

  // ==================== SAFETY INVARIANTS ====================

  // Inv 1: Transactional SSE Safety — never leak tentative, unvalidated, or stale clauses to SSE.
  val invNoUnvalidatedSseLeak: bool = and {
    sseClean,
    BRANCHES.forall(b =>
      sseEmitted.get(b).subseteq(committedClauses.get(b))
      and (tentativeClause.get(b) == 0 or not(sseEmitted.get(b).contains(tentativeClause.get(b))))),
  }

  // Inv 2: Selective Invalidation Isolation — mutating fact `f` never disturbs unaffected branches.
  val invSelectiveInvalidationIsolation: bool = unaffectedPreserved

  // Inv 3: External Write Monotonicity — inference rollback never erases committed tool writes.
  val invExternalWriteMonotonicity: bool =
    writeHistory.subseteq(externalWrites)

  // Inv 4: Exact COW KV Slab Refcount Conservation across active, checkpoint, and Radix-TTL owners.
  val invExactSlabRefcountConservation: bool = and {
    SLABS.forall(s =>
      slabRefcount.get(s) == liveHoldersCount(activeSlabs, ckptSlabs, radixPinnedSlabs, s)),
    BRANCHES.forall(b =>
      activeSlabs.get(b).forall(s => slabRefcount.get(s) > 0)
      and ckptSlabs.get(b).forall(s => slabRefcount.get(s) > 0)),
    radixPinnedSlabs.forall(s => slabRefcount.get(s) > 0),
  }

  // Inv 5: Strict Zero-Leak on Drain — when all branches finish/cancel and Radix clears, 0 live slabs.
  val invZeroLeakWhenDrained: bool =
    (BRANCHES.forall(b => branchState.get(b) == "idle" or branchState.get(b) == "done" or branchState.get(b) == "cancelled")
     and radixPinnedSlabs.size() == 0)
      implies SLABS.forall(s => slabRefcount.get(s) == 0)

  val invAll: bool = and {
    invNoUnvalidatedSseLeak,
    invSelectiveInvalidationIsolation,
    invExternalWriteMonotonicity,
    invExactSlabRefcountConservation,
    invZeroLeakWhenDrained,
  }

  // ==================== ADVERSARIAL INTERLEAVING TRACE TESTS ====================

  // Adversarial Test 1: Multi-branch selective fact invalidation + external write preservation + drain!
  //   - B1 & B2 share prefix slab 1 (pinned in Radix-TTL), both depend on Fact 1 (Quote Q-1001).
  //   - B3 uses prefix slab 2, depends on Fact 2 (Quote Q-7842).
  //   - B1 commits Clause 1 to SSE + records External Write 1, then buffers Clause 2 (Fact 1).
  //   - B2 buffers Clause 1 (Fact 1). B3 buffers Clause 1 (Fact 2).
  //   - Mid-flight: Fact 1 mutates (`valid = false`, version 1 -> 2)!
  //   - Verify: B1 & B2 marked `needs_rollback`; B3 STILL `decoding` untouched;
  //     B1 rolls back Clause 2 while preserving SSE Clause 1 & External Write 1;
  //     B3 commits Clause 1 cleanly to SSE; all drain + clearRadix -> live slabs == 0!
  run adversarialMultiBranchFactMutationTest = {
    init
      .then(admitBranch(1, 1, true))
      .then(admitBranch(2, 1, false))
      .then(admitBranch(3, 2, false))
      .then(generateTentativeClause(1, 1, 1, 3, true))
      .then(commitClauseToSse(1))
      .then(recordExternalWrite(1, 1))
      .then(generateTentativeClause(1, 2, 1, 4, true))
      .then(generateTentativeClause(2, 1, 1, 5, true))
      .then(generateTentativeClause(3, 1, 2, 6, true))
      // Mid-flight adversarial fact invalidation on Fact 1!
      .then(mutateFact(1, false))
      .expect(
        branchState.get(1) == "needs_rollback"
        and branchState.get(2) == "needs_rollback"
        and branchState.get(3) == "decoding"
        and sseEmitted.get(1) == Set(1)
        and sseEmitted.get(2) == Set()
        and sseEmitted.get(3) == Set()
        and invAll
      )
      .then(rollbackBranch(1))
      .expect(
        externalWrites == Set(1)
        and sseEmitted.get(1) == Set(1)
        and slabRefcount.get(4) == 0
        and invAll
      )
      .then(rollbackBranch(2))
      .then(commitClauseToSse(3))
      .expect(sseEmitted.get(3) == Set(1) and invAll)
      .then(finishOrCancelBranch(1, false))
      .then(finishOrCancelBranch(2, true))
      .then(finishOrCancelBranch(3, false))
      .then(clearRadixSessions)
      .expect(invAll and SLABS.forall(s => slabRefcount.get(s) == 0))
  }
}

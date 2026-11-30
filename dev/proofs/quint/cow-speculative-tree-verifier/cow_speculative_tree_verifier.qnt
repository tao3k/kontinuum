// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Bounded Quint formal model of Kontinuum Step D / ADR-0009:
//   Multi-Branch COW Speculative Tree + 152k Bitset Co-Verification Protocol:
//   - Zero-copy O(1) COW fork of M parallel candidate draft branches from base prefix
//   - Single-pass batched 0-ULP verification respecting active grammar/semantic bitset mask
//   - Unique winning-branch selection matching serial masked B=1 0-ULP oracle
//   - Instant O(1) pruning & slab reclamation of all (M - 1) losing sibling branches
//   - Zero cross-branch KV contamination on shared ancestor slabs
module cow_speculative_tree_verifier {
  type BranchId = int   // 1..3 parallel candidate branches
  type SlabId = int     // 1=BasePrefixSlab, 2..6=Per-Branch Private/Tail Slabs

  pure val BRANCHES: Set[BranchId] = Set(1, 2, 3)
  pure val SLABS: Set[SlabId] = Set(1, 2, 3, 4, 5, 6)
  pure val BASE_SLAB: SlabId = 1
  pure val TAIL_SLABS: Set[SlabId] = Set(2, 3, 4, 5, 6)

  var treePhase: str                    // "idle" | "staged" | "committed"
  var baseActive: bool
  var baseSlabs: Set[SlabId]
  var branchActive: BranchId -> bool
  var branchSlabs: BranchId -> Set[SlabId]
  var branchMaskCompliant: BranchId -> bool
  var branchMatchesOracle: BranchId -> bool
  var committedOracleMatch: bool
  var committedMaskSafe: bool
  var slabRefcount: SlabId -> int

  pure def expectedSlabRefs(
    bAct: bool,
    bSlabs: Set[SlabId],
    brAct: BranchId -> bool,
    brSlabs: BranchId -> Set[SlabId],
    s: SlabId
  ): int =
    (if (bAct and s.in(bSlabs)) 1 else 0)
    + BRANCHES.filter(b => brAct.get(b) and s.in(brSlabs.get(b))).size()

  action init = all {
    treePhase' = "idle",
    baseActive' = true,
    baseSlabs' = Set(BASE_SLAB),
    branchActive' = BRANCHES.mapBy(_ => false),
    branchSlabs' = BRANCHES.mapBy(_ => Set()),
    branchMaskCompliant' = BRANCHES.mapBy(_ => true),
    branchMatchesOracle' = BRANCHES.mapBy(_ => false),
    committedOracleMatch' = true,
    committedMaskSafe' = true,
    slabRefcount' = SLABS.mapBy(s => if (s == BASE_SLAB) 1 else 0),
  }

  // 1. Fork a candidate draft branch via O(1) COW share of `baseSlabs` plus a fresh private tail slab.
  action forkDraftBranch(b: BranchId, tailSlab: SlabId, maskOk: bool, matches: bool): bool = all {
    baseActive,
    treePhase != "committed",
    not(branchActive.get(b)),
    tailSlab.in(TAIL_SLABS),
    not(tailSlab.in(baseSlabs)),
    slabRefcount.get(tailSlab) == 0,
    // At most ONE candidate branch can match the unique deterministic 0-ULP greedy oracle!
    (not(matches) or BRANCHES.forall(other => not(branchActive.get(other) and branchMatchesOracle.get(other)))),
    // An oracle-matching branch under an active bitset MUST be mask-compliant.
    (not(matches) or maskOk),
    treePhase' = "staged",
    baseActive' = baseActive,
    baseSlabs' = baseSlabs,
    branchActive' = branchActive.set(b, true),
    branchSlabs' = branchSlabs.set(b, baseSlabs.union(Set(tailSlab))),
    branchMaskCompliant' = branchMaskCompliant.set(b, maskOk),
    branchMatchesOracle' = branchMatchesOracle.set(b, matches),
    committedOracleMatch' = committedOracleMatch,
    committedMaskSafe' = committedMaskSafe,
    slabRefcount' = SLABS.mapBy(s =>
      if (s.in(baseSlabs)) slabRefcount.get(s) + 1
      else if (s == tailSlab) 1
      else slabRefcount.get(s)),
  }

  // 2a. Verify batched tree: commit the UNIQUE winning oracle branch and prune ALL losing siblings!
  action verifyCommitWinner(win: BranchId): bool = all {
    baseActive,
    treePhase == "staged",
    branchActive.get(win),
    branchMatchesOracle.get(win),
    branchMaskCompliant.get(win),
    val winSlabs = branchSlabs.get(win)
    all {
      treePhase' = "idle",
      baseActive' = true,
      baseSlabs' = winSlabs,
      branchActive' = BRANCHES.mapBy(_ => false),
      branchSlabs' = BRANCHES.mapBy(_ => Set()),
      branchMaskCompliant' = BRANCHES.mapBy(_ => true),
      branchMatchesOracle' = BRANCHES.mapBy(_ => false),
      committedOracleMatch' = true,
      committedMaskSafe' = true,
      // Winning branch transfers its ownership directly to `baseSlabs`; all prior base & sibling refs drop!
      slabRefcount' = SLABS.mapBy(s => if (s.in(winSlabs)) 1 else 0),
    }
  }

  // 2b. Verify batched tree when NO draft branch matches: rollback ALL branches in O(1), keep base + bonus token!
  action verifyRollbackAllBranches: bool = all {
    baseActive,
    treePhase == "staged",
    BRANCHES.exists(b => branchActive.get(b)),
    BRANCHES.forall(b => not(branchActive.get(b) and branchMatchesOracle.get(b))),
    treePhase' = "idle",
    baseActive' = true,
    baseSlabs' = baseSlabs,
    branchActive' = BRANCHES.mapBy(_ => false),
    branchSlabs' = BRANCHES.mapBy(_ => Set()),
    branchMaskCompliant' = BRANCHES.mapBy(_ => true),
    branchMatchesOracle' = BRANCHES.mapBy(_ => false),
    committedOracleMatch' = true,
    committedMaskSafe' = true,
    slabRefcount' = SLABS.mapBy(s => if (s.in(baseSlabs)) 1 else 0),
  }

  // 3. Finish or cancel request: release base & any staged branches completely to refcount 0!
  action closeTreeSession: bool = all {
    baseActive,
    treePhase' = "committed",
    baseActive' = false,
    baseSlabs' = Set(),
    branchActive' = BRANCHES.mapBy(_ => false),
    branchSlabs' = BRANCHES.mapBy(_ => Set()),
    branchMaskCompliant' = BRANCHES.mapBy(_ => true),
    branchMatchesOracle' = BRANCHES.mapBy(_ => false),
    committedOracleMatch' = committedOracleMatch,
    committedMaskSafe' = committedMaskSafe,
    slabRefcount' = SLABS.mapBy(_ => 0),
  }

  action step = any {
    nondet b = BRANCHES.oneOf()
    nondet tailSlab = TAIL_SLABS.oneOf()
    nondet maskOk = Set(true, false).oneOf()
    nondet matches = Set(true, false).oneOf()
    forkDraftBranch(b, tailSlab, maskOk, matches),
    nondet win = BRANCHES.oneOf()
    verifyCommitWinner(win),
    verifyRollbackAllBranches,
    closeTreeSession,
  }

  val invExactTreeSlabConservation: bool =
    SLABS.forall(s =>
      slabRefcount.get(s) == expectedSlabRefs(baseActive, baseSlabs, branchActive, branchSlabs, s))

  val invNoTreeSlabUaf: bool =
    SLABS.forall(s =>
      ((baseActive and s.in(baseSlabs)) or BRANCHES.exists(b => branchActive.get(b) and s.in(branchSlabs.get(b))))
      implies slabRefcount.get(s) > 0)

  val invUniqueOracleWinner: bool =
    BRANCHES.filter(b => branchActive.get(b) and branchMatchesOracle.get(b)).size() <= 1

  val invBranchPrivateTailIsolated: bool =
    BRANCHES.forall(b1 =>
      BRANCHES.forall(b2 =>
        (b1 != b2 and branchActive.get(b1) and branchActive.get(b2))
        implies (branchSlabs.get(b1).exclude(baseSlabs)).intersect(branchSlabs.get(b2).exclude(baseSlabs)) == Set()))

  val invCommittedMaskAndOracleSafe: bool =
    committedOracleMatch and committedMaskSafe

  val invZeroLeakOnTreeClose: bool =
    not(baseActive) implies (
      BRANCHES.forall(b => not(branchActive.get(b)))
      and SLABS.forall(s => slabRefcount.get(s) == 0))

  val invAll: bool = all {
    invExactTreeSlabConservation,
    invNoTreeSlabUaf,
    invUniqueOracleWinner,
    invBranchPrivateTailIsolated,
    invCommittedMaskAndOracleSafe,
    invZeroLeakOnTreeClose,
  }

  run cleanMultiBranchTreeTest = {
    init
      .then(forkDraftBranch(1, 2, true, false))
      .then(forkDraftBranch(2, 3, true, true))
      .then(forkDraftBranch(3, 4, false, false))
      .then(verifyCommitWinner(2))
      .then(forkDraftBranch(1, 5, true, false))
      .then(verifyRollbackAllBranches)
      .then(closeTreeSession)
      .expect(invAll and SLABS.forall(s => slabRefcount.get(s) == 0))
  }
}

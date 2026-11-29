// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial Fault-Injection Negative-Control Suite (6 Mutants) for
// Kontinuum Quint Spec #8 (`cow_speculative_tree_verifier.qnt`).
module cow_speculative_tree_verifier_adversarial {
  import cow_speculative_tree_verifier.* from "./cow_speculative_tree_verifier"

  // Mutant 1: Committing winner forgets to release losing sibling branch's tail slab -> leak!
  action buggyCommitWinnerLeaksSibling(win: BranchId): bool = all {
    baseActive,
    treePhase == "staged",
    branchActive.get(win),
    branchMatchesOracle.get(win),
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
      slabRefcount' = slabRefcount, // BUG: sibling tail slab refcount stays 1!
    }
  }

  // Mutant 2: Committing a bitset-violating branch -> violates 152k grammar mask safety!
  action buggyCommitMaskedViolation(win: BranchId): bool = all {
    baseActive,
    treePhase == "staged",
    branchActive.get(win),
    not(branchMaskCompliant.get(win)),
    val winSlabs = branchSlabs.get(win)
    all {
      treePhase' = "idle",
      baseActive' = true,
      baseSlabs' = winSlabs,
      branchActive' = BRANCHES.mapBy(_ => false),
      branchSlabs' = BRANCHES.mapBy(_ => Set()),
      branchMaskCompliant' = BRANCHES.mapBy(_ => true),
      branchMatchesOracle' = BRANCHES.mapBy(_ => false),
      committedOracleMatch' = false,
      committedMaskSafe' = false, // BUG: committed banned token!
      slabRefcount' = SLABS.mapBy(s => if (s.in(winSlabs)) 1 else 0),
    }
  }

  // Mutant 3: Two branches alias the SAME writable tail slab -> cross-branch KV corruption!
  action buggyAliasWritableTail(b: BranchId, sharedTail: SlabId): bool = all {
    baseActive,
    not(branchActive.get(b)),
    sharedTail.in(TAIL_SLABS),
    slabRefcount.get(sharedTail) > 0,
    treePhase' = "staged",
    baseActive' = baseActive,
    baseSlabs' = baseSlabs,
    branchActive' = branchActive.set(b, true),
    branchSlabs' = branchSlabs.set(b, baseSlabs.union(Set(sharedTail))), // BUG: aliased writable tail!
    branchMaskCompliant' = branchMaskCompliant.set(b, true),
    branchMatchesOracle' = branchMatchesOracle.set(b, false),
    committedOracleMatch' = committedOracleMatch,
    committedMaskSafe' = committedMaskSafe,
    slabRefcount' = SLABS.mapBy(s =>
      if (s.in(baseSlabs) or s == sharedTail) slabRefcount.get(s) + 1 else slabRefcount.get(s)),
  }

  // Mutant 4: Pruning sibling accidentally zeros shared BASE_SLAB refcount -> UAF!
  action buggyPruneZerosBaseSlab: bool = all {
    baseActive,
    treePhase == "staged",
    treePhase' = "idle",
    baseActive' = true,
    baseSlabs' = baseSlabs,
    branchActive' = BRANCHES.mapBy(_ => false),
    branchSlabs' = BRANCHES.mapBy(_ => Set()),
    branchMaskCompliant' = BRANCHES.mapBy(_ => true),
    branchMatchesOracle' = BRANCHES.mapBy(_ => false),
    committedOracleMatch' = true,
    committedMaskSafe' = true,
    slabRefcount' = SLABS.mapBy(_ => 0), // BUG: freed BASE_SLAB still owned by baseSlabs!
  }

  // Mutant 5: Two distinct branches both marked oracle-matching -> non-deterministic divergence!
  action buggyDualOracleWinners(b: BranchId, tailSlab: SlabId): bool = all {
    baseActive,
    not(branchActive.get(b)),
    tailSlab.in(TAIL_SLABS),
    slabRefcount.get(tailSlab) == 0,
    treePhase' = "staged",
    baseActive' = baseActive,
    baseSlabs' = baseSlabs,
    branchActive' = branchActive.set(b, true),
    branchSlabs' = branchSlabs.set(b, baseSlabs.union(Set(tailSlab))),
    branchMaskCompliant' = branchMaskCompliant.set(b, true),
    branchMatchesOracle' = branchMatchesOracle.set(b, true), // BUG: duplicate oracle winner!
    committedOracleMatch' = committedOracleMatch,
    committedMaskSafe' = committedMaskSafe,
    slabRefcount' = SLABS.mapBy(s =>
      if (s.in(baseSlabs)) slabRefcount.get(s) + 1 else if (s == tailSlab) 1 else slabRefcount.get(s)),
  }

  // Mutant 6: Closing tree session leaves staged branch slabs leaked!
  action buggyCloseTreeLeaksBranch: bool = all {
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
    slabRefcount' = slabRefcount, // BUG: leaked slabs on close!
  }

  run mutant1SiblingLeakCaughtTest = {
    init
      .then(forkDraftBranch(1, 2, true, false))
      .then(forkDraftBranch(2, 3, true, true))
      .then(buggyCommitWinnerLeaksSibling(2))
      .expect(not(invExactTreeSlabConservation))
  }

  run mutant2MaskViolationCaughtTest = {
    init
      .then(forkDraftBranch(1, 2, false, false))
      .then(buggyCommitMaskedViolation(1))
      .expect(not(invCommittedMaskAndOracleSafe))
  }

  run mutant3AliasedTailCaughtTest = {
    init
      .then(forkDraftBranch(1, 2, true, false))
      .then(buggyAliasWritableTail(2, 2))
      .expect(not(invBranchPrivateTailIsolated))
  }

  run mutant4PruneBaseUafCaughtTest = {
    init
      .then(forkDraftBranch(1, 2, true, false))
      .then(buggyPruneZerosBaseSlab)
      .expect(not(invNoTreeSlabUaf))
  }

  run mutant5DualWinnerCaughtTest = {
    init
      .then(forkDraftBranch(1, 2, true, true))
      .then(buggyDualOracleWinners(2, 3))
      .expect(not(invUniqueOracleWinner))
  }

  run mutant6CloseLeakCaughtTest = {
    init
      .then(forkDraftBranch(1, 2, true, false))
      .then(buggyCloseTreeLeaksBranch)
      .expect(not(invZeroLeakOnTreeClose))
  }
}

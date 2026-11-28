// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial Fault-Injection Negative-Control Suite for ADR-0007 (Quint Spec #6).
// Every one of the 5 mutants injects a real literature-documented KV cache bug
// and proves the exact invariant in `c4_graph_kv_cache` catches it deterministically:
//   Mutant 1: Dropping Stratum-0 Attention-Sink anchor -> caught by `invSinkAnchorPinned`
//   Mutant 2: Permuting C4 suffix spine prefix -> caught by `invC4SuffixPrefixStable`
//   Mutant 3: Tombstone-masking mutated node 2 while leaving dependent node 3 live -> caught by `invNoStaleStatePoisoning`
//   Mutant 4: Admitting causally coupled node 3 into Tier-2 PIC -> caught by `invTier2IndependenceGate`
//   Mutant 5: Epoch Rebase forgetting to release superseded dead slabs -> caught by `invEpochRebaseZeroLeak`
module c4_graph_kv_cache_adversarial {
  import c4_graph_kv_cache.* from "./c4_graph_kv_cache"

  // Mutant 1: Evict/overwrite Stratum-0 Attention-Sink anchor during compaction.
  action buggyDropSinkAnchor(v: ViewId): bool = all {
    viewActive.get(v),
    viewActive' = viewActive,
    viewSinkAtZero' = viewSinkAtZero.set(v, false),
    viewSpinePrefixIntact' = viewSpinePrefixIntact,
    viewNodes' = viewNodes.set(v, viewNodes.get(v).exclude(Set(0))),
    viewNodeSlab' = viewNodeSlab,
    viewSlabs' = viewSlabs,
    viewDirtyNodes' = viewDirtyNodes,
    viewDeadOverrides' = viewDeadOverrides,
    viewPicNodes' = viewPicNodes,
    slabRefcount' = slabRefcount,
    nodeMutated' = nodeMutated,
    rebaseCount' = rebaseCount,
  }

  // Mutant 2: Caller reordering breaks reversed C4 `suffix: #t` spine prefix.
  action buggyPermuteSpinePrefix(v: ViewId): bool = all {
    viewActive.get(v),
    viewActive' = viewActive,
    viewSinkAtZero' = viewSinkAtZero,
    viewSpinePrefixIntact' = viewSpinePrefixIntact.set(v, false),
    viewNodes' = viewNodes,
    viewNodeSlab' = viewNodeSlab,
    viewSlabs' = viewSlabs,
    viewDirtyNodes' = viewDirtyNodes,
    viewDeadOverrides' = viewDeadOverrides,
    viewPicNodes' = viewPicNodes,
    slabRefcount' = slabRefcount,
    nodeMutated' = nodeMutated,
    rebaseCount' = rebaseCount,
  }

  // Mutant 3: Unsafe FlashGQA tombstone mask hides mutated node 2 WITHOUT rewinding
  //           downstream causally dependent node 3 (silent Stale State Poisoning!).
  action buggyTombstoneWithDependentTail(v: ViewId): bool = all {
    viewActive.get(v),
    2.in(viewNodes.get(v)),
    3.in(viewNodes.get(v)),
    viewActive' = viewActive,
    viewSinkAtZero' = viewSinkAtZero,
    viewSpinePrefixIntact' = viewSpinePrefixIntact,
    viewNodes' = viewNodes.set(v, viewNodes.get(v).exclude(Set(2))),
    viewNodeSlab' = viewNodeSlab,
    viewSlabs' = viewSlabs,
    viewDirtyNodes' = viewDirtyNodes.set(v, Set(3)),
    viewDeadOverrides' = viewDeadOverrides,
    viewPicNodes' = viewPicNodes,
    slabRefcount' = slabRefcount,
    nodeMutated' = nodeMutated.set(2, true),
    rebaseCount' = rebaseCount,
  }

  // Mutant 4: Admit causally dependent node 3 (depends on 2) into Tier-2 PIC splicing.
  action buggyTier2PicOnDependentNode(v: ViewId): bool = all {
    viewActive.get(v),
    viewActive' = viewActive,
    viewSinkAtZero' = viewSinkAtZero,
    viewSpinePrefixIntact' = viewSpinePrefixIntact,
    viewNodes' = viewNodes,
    viewNodeSlab' = viewNodeSlab,
    viewSlabs' = viewSlabs,
    viewDirtyNodes' = viewDirtyNodes,
    viewDeadOverrides' = viewDeadOverrides,
    viewPicNodes' = viewPicNodes.set(v, viewPicNodes.get(v).union(Set(3))),
    slabRefcount' = slabRefcount,
    nodeMutated' = nodeMutated,
    rebaseCount' = rebaseCount,
  }

  // Mutant 5: Epoch Rebase installs clean slab 6 but forgets to decrement dead slab 2 refcount.
  action buggyEpochRebaseLeaksDeadSlab(v: ViewId, cleanSlab: SlabId): bool = all {
    viewActive.get(v),
    viewDeadOverrides.get(v) >= 1,
    cleanSlab.in(DYN_SLABS),
    not(cleanSlab.in(viewSlabs.get(v))),
    slabRefcount.get(cleanSlab) == 0,
    val keptNodes = SPINE_NODES.union(Set(5))
    val nextMap = emptyNodeMap.set(0, SPINE_SLAB).set(1, SPINE_SLAB).set(5, cleanSlab)
    val nextVSlabs = Set(SPINE_SLAB, cleanSlab)
    all {
      viewActive' = viewActive,
      viewSinkAtZero' = viewSinkAtZero,
      viewSpinePrefixIntact' = viewSpinePrefixIntact,
      viewNodes' = viewNodes.set(v, keptNodes),
      viewNodeSlab' = viewNodeSlab.set(v, nextMap),
      viewSlabs' = viewSlabs.set(v, nextVSlabs),
      viewDirtyNodes' = viewDirtyNodes,
      viewDeadOverrides' = viewDeadOverrides.set(v, 0),
      viewPicNodes' = viewPicNodes,
      // BUG: forgets to decrement refcount of dropped slabs (leaves slab 2 leaked at 1!)
      slabRefcount' = slabRefcount.set(cleanSlab, 1),
      nodeMutated' = nodeMutated,
      rebaseCount' = rebaseCount + 1,
    }
  }

  run mutant1DropSinkAnchorCaughtTest =
    init
      .then(openView(1))
      .expect(invAll)
      .then(buggyDropSinkAnchor(1))
      .expect(not(invSinkAnchorPinned) and not(invAll))

  run mutant2PermuteSpineCaughtTest =
    init
      .then(openView(1))
      .expect(invAll)
      .then(buggyPermuteSpinePrefix(1))
      .expect(not(invC4SuffixPrefixStable) and not(invAll))

  run mutant3StaleStatePoisoningCaughtTest =
    init
      .then(openView(1))
      .then(appendMixinNode(1, 2, 2))
      .then(appendMixinNode(1, 3, 3))
      .expect(invAll)
      .then(buggyTombstoneWithDependentTail(1))
      .expect(not(invNoStaleStatePoisoning) and not(invAll))

  run mutant4Tier2PicDependentCaughtTest =
    init
      .then(openView(1))
      .expect(invAll)
      .then(buggyTier2PicOnDependentNode(1))
      .expect(not(invTier2IndependenceGate) and not(invAll))

  run mutant5EpochRebaseLeakCaughtTest =
    init
      .then(openView(1))
      .then(appendMixinNode(1, 2, 2))
      .then(appendOverrideDelta(1, 5))
      .expect(invAll)
      .then(buggyEpochRebaseLeaksDeadSlab(1, 6))
      .expect(not(invEpochRebaseZeroLeak) and not(invAll))
}

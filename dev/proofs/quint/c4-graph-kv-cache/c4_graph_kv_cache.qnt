// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Bounded Quint formal model of Kontinuum ADR-0007:
//   Agent-Core Co-Designed C4-Linearized Graph-Native KV Cache Protocol:
//   - Immutable Stratum-0 Attention-Sink Anchor & Single-Chain C4 Suffix Spine
//   - Monotonic `birth_epoch` Mixins & Bounded `overrideBy` Tail Appends
//   - Lossless Epoch Rebase with Exact COW Slab Conservation (Zero LLM Compaction)
//   - Tier-1 Exact Dependency-Driven Selective Rollback (Zero Stale State Poisoning)
//   - Tier-2 Position-Independent Leaf Splicing Gated on DAG Causal Independence
module c4_graph_kv_cache {
  type ViewId = int   // 1..2
  type NodeId = int   // 0=Sink, 1=PolicySpine, 2=FactA, 3=FactB(dep 2), 4=IndepLeafC, 5=OverrideA(dep 2)
  type SlabId = int   // 1=SpineSlab, 2..6=Dynamic/Rebased Slabs

  pure val VIEWS: Set[ViewId] = Set(1, 2)
  pure val NODES: Set[NodeId] = Set(0, 1, 2, 3, 4, 5)
  pure val SPINE_NODES: Set[NodeId] = Set(0, 1)
  pure val MIXIN_NODES: Set[NodeId] = Set(2, 3, 4)
  pure val SLABS: Set[SlabId] = Set(1, 2, 3, 4, 5, 6)
  pure val DYN_SLABS: Set[SlabId] = Set(2, 3, 4, 5, 6)
  pure val SPINE_SLAB: SlabId = 1
  pure val MAX_DEAD_OVERRIDES: int = 2

  // Explicit Agent-Core DAG causal dependency edges:
  //   0 (Sink) <- 1 (PolicySpine) <- 2 (FactA) <- 3 (FactB) & 5 (OverrideA)
  //   4 (IndepLeafC) has NO causal edges -> eligible for Tier-2 PIC
  pure val NODE_DEPS: NodeId -> Set[NodeId] = Map(
    0 -> Set(),
    1 -> Set(0),
    2 -> Set(1),
    3 -> Set(2),
    4 -> Set(),
    5 -> Set(2)
  )

  var viewActive: ViewId -> bool
  var viewSinkAtZero: ViewId -> bool
  var viewSpinePrefixIntact: ViewId -> bool
  var viewNodes: ViewId -> Set[NodeId]
  var viewNodeSlab: ViewId -> (NodeId -> SlabId) // 0 = not mapped
  var viewSlabs: ViewId -> Set[SlabId]
  var viewDirtyNodes: ViewId -> Set[NodeId]
  var viewDeadOverrides: ViewId -> int
  var viewPicNodes: ViewId -> Set[NodeId]
  var slabRefcount: SlabId -> int
  var nodeMutated: NodeId -> bool
  var rebaseCount: int

  pure def expectedSlabRefs(
    active: ViewId -> bool,
    slabs: ViewId -> Set[SlabId],
    s: SlabId
  ): int =
    VIEWS.filter(v => active.get(v) and s.in(slabs.get(v))).size()

  pure def isCausalIndependent(n: NodeId): bool =
    n.in(MIXIN_NODES)
    and NODE_DEPS.get(n) == Set()
    and NODES.forall(other => not(n.in(NODE_DEPS.get(other))))

  pure def affectedByMutation(n: NodeId): Set[NodeId] =
    NODES.filter(w => w == n or n.in(NODE_DEPS.get(w)))

  pure def slabsOfNodes(mapping: NodeId -> SlabId, ns: Set[NodeId]): Set[SlabId] =
    ns.fold(Set(), (acc, n) =>
      if (mapping.get(n) > 0) acc.union(Set(mapping.get(n))) else acc)

  pure def emptyNodeMap: NodeId -> SlabId = NODES.mapBy(_ => 0)

  action init = all {
    viewActive' = VIEWS.mapBy(_ => false),
    viewSinkAtZero' = VIEWS.mapBy(_ => false),
    viewSpinePrefixIntact' = VIEWS.mapBy(_ => false),
    viewNodes' = VIEWS.mapBy(_ => Set()),
    viewNodeSlab' = VIEWS.mapBy(_ => emptyNodeMap),
    viewSlabs' = VIEWS.mapBy(_ => Set()),
    viewDirtyNodes' = VIEWS.mapBy(_ => Set()),
    viewDeadOverrides' = VIEWS.mapBy(_ => 0),
    viewPicNodes' = VIEWS.mapBy(_ => Set()),
    slabRefcount' = SLABS.mapBy(_ => 0),
    nodeMutated' = NODES.mapBy(_ => false),
    rebaseCount' = 0,
  }

  // 1. Open a new Agent-Core C4 Graph view sharing the immutable Spine COW slab (Stratum 0 + 1).
  action openView(v: ViewId): bool = all {
    not(viewActive.get(v)),
    viewActive' = viewActive.set(v, true),
    viewSinkAtZero' = viewSinkAtZero.set(v, true),
    viewSpinePrefixIntact' = viewSpinePrefixIntact.set(v, true),
    viewNodes' = viewNodes.set(v, SPINE_NODES),
    viewNodeSlab' = viewNodeSlab.set(v, emptyNodeMap.set(0, SPINE_SLAB).set(1, SPINE_SLAB)),
    viewSlabs' = viewSlabs.set(v, Set(SPINE_SLAB)),
    viewDirtyNodes' = viewDirtyNodes.set(v, Set()),
    viewDeadOverrides' = viewDeadOverrides.set(v, 0),
    viewPicNodes' = viewPicNodes.set(v, Set()),
    slabRefcount' = slabRefcount.set(SPINE_SLAB, slabRefcount.get(SPINE_SLAB) + 1),
    nodeMutated' = nodeMutated,
    rebaseCount' = rebaseCount,
  }

  // 2. Append a canonical C4 mixin node (`suffix: #f`) in topological dependency order.
  action appendMixinNode(v: ViewId, n: NodeId, s: SlabId): bool = all {
    viewActive.get(v),
    n.in(MIXIN_NODES),
    not(n.in(viewNodes.get(v))),
    not(nodeMutated.get(n)),
    NODE_DEPS.get(n).subseteq(viewNodes.get(v)),
    s.in(DYN_SLABS),
    not(s.in(viewSlabs.get(v))),
    slabRefcount.get(s) == 0,
    viewActive' = viewActive,
    viewSinkAtZero' = viewSinkAtZero,
    viewSpinePrefixIntact' = viewSpinePrefixIntact,
    viewNodes' = viewNodes.set(v, viewNodes.get(v).union(Set(n))),
    viewNodeSlab' = viewNodeSlab.set(v, viewNodeSlab.get(v).set(n, s)),
    viewSlabs' = viewSlabs.set(v, viewSlabs.get(v).union(Set(s))),
    viewDirtyNodes' = viewDirtyNodes,
    viewDeadOverrides' = viewDeadOverrides,
    viewPicNodes' = viewPicNodes,
    slabRefcount' = slabRefcount.set(s, 1),
    nodeMutated' = nodeMutated,
    rebaseCount' = rebaseCount,
  }

  // 3. Append a tail `overrideBy` delta (Node 5 superseding Node 2) within bounded Context Rot budget.
  action appendOverrideDelta(v: ViewId, s: SlabId): bool = all {
    viewActive.get(v),
    2.in(viewNodes.get(v)),
    not(5.in(viewNodes.get(v))),
    viewDeadOverrides.get(v) < MAX_DEAD_OVERRIDES,
    s.in(DYN_SLABS),
    not(s.in(viewSlabs.get(v))),
    slabRefcount.get(s) == 0,
    viewActive' = viewActive,
    viewSinkAtZero' = viewSinkAtZero,
    viewSpinePrefixIntact' = viewSpinePrefixIntact,
    viewNodes' = viewNodes.set(v, viewNodes.get(v).union(Set(5))),
    viewNodeSlab' = viewNodeSlab.set(v, viewNodeSlab.get(v).set(5, s)),
    viewSlabs' = viewSlabs.set(v, viewSlabs.get(v).union(Set(s))),
    viewDirtyNodes' = viewDirtyNodes,
    viewDeadOverrides' = viewDeadOverrides.set(v, viewDeadOverrides.get(v) + 1),
    viewPicNodes' = viewPicNodes,
    slabRefcount' = slabRefcount.set(s, 1),
    nodeMutated' = nodeMutated,
    rebaseCount' = rebaseCount,
  }

  // 4. Tier-1 Exact Dependency-Driven Selective Rollback on Fact Mutation:
  //    Mutating node 2 atomically rewinds EVERY view containing 2 back before 2,
  //    evicting 2 and all causally dependent downstream nodes {3, 5} and releasing their slabs,
  //    while leaving the immutable C4 Spine (slab 1) and unaffected views untouched.
  action mutateFactSelectiveRollback(target: NodeId): bool = all {
    target == 2,
    val dropped = affectedByMutation(target)
    val nextNodes = VIEWS.mapBy(v =>
      if (viewActive.get(v) and viewNodes.get(v).intersect(dropped) != Set())
        viewNodes.get(v).exclude(dropped)
      else
        viewNodes.get(v)
    )
    val nextNodeSlab = VIEWS.mapBy(v =>
      if (viewActive.get(v) and viewNodes.get(v).intersect(dropped) != Set())
        NODES.mapBy(n => if (n.in(dropped)) 0 else viewNodeSlab.get(v).get(n))
      else
        viewNodeSlab.get(v)
    )
    val nextSlabs = VIEWS.mapBy(v =>
      if (viewActive.get(v) and viewNodes.get(v).intersect(dropped) != Set())
        slabsOfNodes(nextNodeSlab.get(v), nextNodes.get(v))
      else
        viewSlabs.get(v)
    )
    val nextDead = VIEWS.mapBy(v =>
      if (viewActive.get(v) and viewNodes.get(v).intersect(dropped) != Set()) 0 else viewDeadOverrides.get(v)
    )
    all {
      viewActive' = viewActive,
      viewSinkAtZero' = viewSinkAtZero,
      viewSpinePrefixIntact' = viewSpinePrefixIntact,
      viewNodes' = nextNodes,
      viewNodeSlab' = nextNodeSlab,
      viewSlabs' = nextSlabs,
      viewDirtyNodes' = viewDirtyNodes,
      viewDeadOverrides' = nextDead,
      viewPicNodes' = viewPicNodes,
      slabRefcount' = SLABS.mapBy(s => expectedSlabRefs(viewActive, nextSlabs, s)),
      nodeMutated' = nodeMutated.set(target, true),
      rebaseCount' = rebaseCount,
    }
  }

  // 5. Lossless Epoch Rebase (zero LLM compaction!):
  //    When dead overrides accumulate, deterministically re-project a clean minimal view
  //    retaining the immutable C4 Spine slab (slab 1), dropping dead/superseded slabs cleanly,
  //    and allocating a fresh compacted slab for the clean live projection.
  action epochRebase(v: ViewId, cleanSlab: SlabId): bool = all {
    viewActive.get(v),
    viewDeadOverrides.get(v) >= 1,
    cleanSlab.in(DYN_SLABS),
    not(cleanSlab.in(viewSlabs.get(v))),
    slabRefcount.get(cleanSlab) == 0,
    val keptNodes = SPINE_NODES.union(viewPicNodes.get(v)).union(Set(5))
    val nextMap = NODES.mapBy(n =>
      if (n.in(SPINE_NODES)) SPINE_SLAB
      else if (n.in(viewPicNodes.get(v))) viewNodeSlab.get(v).get(n)
      else if (n == 5) cleanSlab
      else 0
    )
    val nextVSlabs = slabsOfNodes(nextMap, keptNodes)
    val nextAllSlabs = viewSlabs.set(v, nextVSlabs)
    all {
      viewActive' = viewActive,
      viewSinkAtZero' = viewSinkAtZero,
      viewSpinePrefixIntact' = viewSpinePrefixIntact,
      viewNodes' = viewNodes.set(v, keptNodes),
      viewNodeSlab' = viewNodeSlab.set(v, nextMap),
      viewSlabs' = nextAllSlabs,
      viewDirtyNodes' = viewDirtyNodes.set(v, Set()),
      viewDeadOverrides' = viewDeadOverrides.set(v, 0),
      viewPicNodes' = viewPicNodes,
      slabRefcount' = SLABS.mapBy(s => expectedSlabRefs(viewActive, nextAllSlabs, s)),
      nodeMutated' = nodeMutated,
      rebaseCount' = rebaseCount + 1,
    }
  }

  // 6. Tier-2 Opt-In Position-Independent Leaf Splicing (`assurance.pic-recomposed`):
  //    Statically gated on DAG causal independence (`isCausalIndependent(n)`) and pinned Sink Anchor.
  action admitTier2PicLeaf(v: ViewId, n: NodeId, s: SlabId): bool = all {
    viewActive.get(v),
    viewSinkAtZero.get(v),
    isCausalIndependent(n),
    not(n.in(viewNodes.get(v))),
    s.in(DYN_SLABS),
    not(s.in(viewSlabs.get(v))),
    slabRefcount.get(s) == 0,
    viewActive' = viewActive,
    viewSinkAtZero' = viewSinkAtZero,
    viewSpinePrefixIntact' = viewSpinePrefixIntact,
    viewNodes' = viewNodes.set(v, viewNodes.get(v).union(Set(n))),
    viewNodeSlab' = viewNodeSlab.set(v, viewNodeSlab.get(v).set(n, s)),
    viewSlabs' = viewSlabs.set(v, viewSlabs.get(v).union(Set(s))),
    viewDirtyNodes' = viewDirtyNodes,
    viewDeadOverrides' = viewDeadOverrides,
    viewPicNodes' = viewPicNodes.set(v, viewPicNodes.get(v).union(Set(n))),
    slabRefcount' = slabRefcount.set(s, 1),
    nodeMutated' = nodeMutated,
    rebaseCount' = rebaseCount,
  }

  // 7. Close view and reclaim all COW slab references cleanly.
  action closeView(v: ViewId): bool = all {
    viewActive.get(v),
    val nextActive = viewActive.set(v, false)
    val nextSlabs = viewSlabs.set(v, Set())
    all {
      viewActive' = nextActive,
      viewSinkAtZero' = viewSinkAtZero.set(v, false),
      viewSpinePrefixIntact' = viewSpinePrefixIntact.set(v, false),
      viewNodes' = viewNodes.set(v, Set()),
      viewNodeSlab' = viewNodeSlab.set(v, emptyNodeMap),
      viewSlabs' = nextSlabs,
      viewDirtyNodes' = viewDirtyNodes.set(v, Set()),
      viewDeadOverrides' = viewDeadOverrides.set(v, 0),
      viewPicNodes' = viewPicNodes.set(v, Set()),
      slabRefcount' = SLABS.mapBy(s => expectedSlabRefs(nextActive, nextSlabs, s)),
      nodeMutated' = nodeMutated,
      rebaseCount' = rebaseCount,
    }
  }

  action step = any {
    nondet v = oneOf(VIEWS)
    openView(v),
    nondet v = oneOf(VIEWS)
    nondet n = oneOf(MIXIN_NODES)
    nondet s = oneOf(DYN_SLABS)
    appendMixinNode(v, n, s),
    nondet v = oneOf(VIEWS)
    nondet s = oneOf(DYN_SLABS)
    appendOverrideDelta(v, s),
    mutateFactSelectiveRollback(2),
    nondet v = oneOf(VIEWS)
    nondet s = oneOf(DYN_SLABS)
    epochRebase(v, s),
    nondet v = oneOf(VIEWS)
    nondet n = oneOf(MIXIN_NODES)
    nondet s = oneOf(DYN_SLABS)
    admitTier2PicLeaf(v, n, s),
    nondet v = oneOf(VIEWS)
    closeView(v),
  }

  // =========================================================================
  // Five Mandatory Safety Invariants (ADR-0007)
  // =========================================================================

  // 1. Stratum-0 Attention-Sink anchor is permanently pinned at index 0.
  val invSinkAnchorPinned: bool =
    VIEWS.forall(v =>
      not(viewActive.get(v)) or (viewSinkAtZero.get(v) and 0.in(viewNodes.get(v))))

  // 2. Reversed C4 `suffix: #t` spine {0, 1} on SPINE_SLAB remains an exact physical prefix.
  val invC4SuffixPrefixStable: bool =
    VIEWS.forall(v =>
      not(viewActive.get(v)) or (
        viewSpinePrefixIntact.get(v)
        and SPINE_NODES.subseteq(viewNodes.get(v))
        and SPINE_SLAB.in(viewSlabs.get(v))
      ))

  // 3. Zero Stale State Poisoning: no active view retains contaminated KV nodes after dependency mutation.
  val invNoStaleStatePoisoning: bool =
    VIEWS.forall(v =>
      not(viewActive.get(v)) or (
        viewDirtyNodes.get(v) == Set()
        and viewNodes.get(v).forall(w =>
          not(nodeMutated.get(w))
          and NODE_DEPS.get(w).forall(dep => not(nodeMutated.get(dep))))
      ))

  // 4. Tier-2 Position-Independent KV Splicing strictly admits only causally independent leaf nodes.
  val invTier2IndependenceGate: bool =
    VIEWS.forall(v =>
      viewPicNodes.get(v).forall(n => isCausalIndependent(n)))

  // 5. Exact COW Slab Refcount Conservation across C4 sharing, selective rollback, Epoch Rebase & drain.
  val invEpochRebaseZeroLeak: bool = all {
    SLABS.forall(s => slabRefcount.get(s) == expectedSlabRefs(viewActive, viewSlabs, s)),
    not(VIEWS.exists(v => viewActive.get(v))) implies SLABS.forall(s => slabRefcount.get(s) == 0),
  }

  val invAll: bool = all {
    invSinkAnchorPinned,
    invC4SuffixPrefixStable,
    invNoStaleStatePoisoning,
    invTier2IndependenceGate,
    invEpochRebaseZeroLeak,
  }

  run cleanC4GraphKvLifecycleTest =
    init
      .then(openView(1))
      .then(openView(2))
      .expect(slabRefcount.get(SPINE_SLAB) == 2)
      .then(appendMixinNode(1, 2, 2))
      .then(appendMixinNode(1, 3, 3))
      .then(admitTier2PicLeaf(1, 4, 4))
      .then(appendOverrideDelta(1, 5))
      .then(epochRebase(1, 6))
      .expect(rebaseCount == 1 and invAll)
      .then(appendMixinNode(2, 2, 2))
      .then(appendMixinNode(2, 3, 3))
      .then(mutateFactSelectiveRollback(2))
      .expect(not(2.in(viewNodes.get(2))) and not(3.in(viewNodes.get(2))) and invAll)
      .then(closeView(1))
      .then(closeView(2))
      .expect(SLABS.forall(s => slabRefcount.get(s) == 0) and invAll)
}

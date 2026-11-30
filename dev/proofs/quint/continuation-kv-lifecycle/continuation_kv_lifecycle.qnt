// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Bounded Quint model of Kontinuum's Continuation <-> COW KV Block Lifecycle
// extended with Multi-Node Prefix-Affine Spillover Migration (Phase 0.5) and
// Structured Fiber Nursery Cooperative Cancellation (Phase 1B).
// Verifies concurrency safety across Fork, Append, Suspend/Offload, Prefetch,
// Cross-Node Migration, Resume, Prune, and Nursery Batch Cancellation.
module continuation_kv_lifecycle {
  type ContId = int
  type BlockId = int
  type NodeId = int
  type Status = str // "ready" | "suspended" | "pruned"
  type Tier = str   // "hbm" | "dram" | "rdma"

  pure val CONT_IDS: Set[ContId] = Set(1, 2, 3)
  pure val BLOCK_IDS: Set[BlockId] = Set(1, 2, 3, 4)
  pure val NODE_IDS: Set[NodeId] = Set(1, 2)

  var contStatus: ContId -> Status
  var contBlocks: ContId -> Set[BlockId]
  var contNode: ContId -> NodeId
  var blockRefcount: BlockId -> int
  var blockTier: BlockId -> Tier
  var blockNode: BlockId -> NodeId

  action init = all {
    contStatus' = CONT_IDS.mapBy(c => if (c == 1) "ready" else "pruned"),
    contBlocks' = CONT_IDS.mapBy(c => if (c == 1) Set(1) else Set()),
    contNode' = CONT_IDS.mapBy(_ => 1),
    blockRefcount' = BLOCK_IDS.mapBy(b => if (b == 1) 1 else 0),
    blockTier' = BLOCK_IDS.mapBy(_ => "hbm"),
    blockNode' = BLOCK_IDS.mapBy(_ => 1),
  }

  // O(1) Copy-on-Write Fork: parent shares all its blocks on the same node.
  action forkCont(parent: ContId, child: ContId): bool = all {
    parent != child,
    contStatus.get(parent) == "ready",
    contStatus.get(child) == "pruned",
    contBlocks.get(child) == Set(),
    val shared = contBlocks.get(parent)
    all {
      contStatus' = contStatus.set(child, "ready"),
      contBlocks' = contBlocks.set(child, shared),
      contNode' = contNode.set(child, contNode.get(parent)),
      blockRefcount' = BLOCK_IDS.mapBy(b =>
        if (shared.contains(b)) blockRefcount.get(b) + 1 else blockRefcount.get(b)),
      blockTier' = blockTier,
      blockNode' = blockNode,
    }
  }

  // Append a newly allocated HBM block on the continuation's resident node.
  action appendBlock(cid: ContId, bid: BlockId): bool = all {
    contStatus.get(cid) == "ready",
    blockRefcount.get(bid) == 0,
    not(contBlocks.get(cid).contains(bid)),
    contStatus' = contStatus,
    contBlocks' = contBlocks.set(cid, contBlocks.get(cid).union(Set(bid))),
    contNode' = contNode,
    blockRefcount' = blockRefcount.set(bid, 1),
    blockTier' = blockTier.set(bid, "hbm"),
    blockNode' = blockNode.set(bid, contNode.get(cid)),
  }

  // Partial-block Copy-on-Write split (`kont_seq_ensure_writable_block`):
  // When a ready continuation writes into a shared partial block (`refcount > 1`),
  // allocate a private HBM slab `newBid`, copy the single slab, swap `oldBid -> newBid`,
  // and release `oldBid` without mutating any sibling branch's view.
  action cowSplitSharedBlock(cid: ContId, oldBid: BlockId, newBid: BlockId): bool = all {
    oldBid != newBid,
    contStatus.get(cid) == "ready",
    contBlocks.get(cid).contains(oldBid),
    blockRefcount.get(oldBid) > 1,
    blockRefcount.get(newBid) == 0,
    not(contBlocks.get(cid).contains(newBid)),
    contStatus' = contStatus,
    contBlocks' = contBlocks.set(cid, contBlocks.get(cid).exclude(Set(oldBid)).union(Set(newBid))),
    contNode' = contNode,
    blockRefcount' = blockRefcount.set(oldBid, blockRefcount.get(oldBid) - 1).set(newBid, 1),
    blockTier' = blockTier.set(newBid, "hbm"),
    blockNode' = blockNode.set(newBid, contNode.get(cid)),
  }

  // Suspend a ready continuation for an external tool call (Fiber <-> Actor RPC).
  action suspendCont(cid: ContId): bool = all {
    contStatus.get(cid) == "ready",
    contStatus' = contStatus.set(cid, "suspended"),
    contBlocks' = contBlocks,
    contNode' = contNode,
    blockRefcount' = blockRefcount,
    blockTier' = blockTier,
    blockNode' = blockNode,
  }

  // Offload a block held exclusively by suspended continuations from HBM to DRAM/RDMA.
  action offloadBlock(bid: BlockId): bool = all {
    blockRefcount.get(bid) > 0,
    blockTier.get(bid) == "hbm",
    CONT_IDS.forall(c => contBlocks.get(c).contains(bid) implies contStatus.get(c) == "suspended"),
    contStatus' = contStatus,
    contBlocks' = contBlocks,
    contNode' = contNode,
    blockRefcount' = blockRefcount,
    blockTier' = blockTier.set(bid, "dram"),
    blockNode' = blockNode,
  }

  // Spillover migration: move a suspended continuation (with unshared blocks) to a spare node via RDMA.
  action migrateSuspendedCont(cid: ContId, dst: NodeId): bool = all {
    contStatus.get(cid) == "suspended",
    contNode.get(cid) != dst,
    val owned = contBlocks.get(cid)
    all {
      // Only migrate exclusively owned blocks in-place (shared blocks use COW clone).
      owned.forall(b => blockRefcount.get(b) == 1),
      contStatus' = contStatus,
      contBlocks' = contBlocks,
      contNode' = contNode.set(cid, dst),
      blockRefcount' = blockRefcount,
      blockTier' = BLOCK_IDS.mapBy(b => if (owned.contains(b)) "rdma" else blockTier.get(b)),
      blockNode' = BLOCK_IDS.mapBy(b => if (owned.contains(b)) dst else blockNode.get(b)),
    }
  }

  // Predictive prefetch: pull an offloaded/RDMA block back to HBM before tool resume.
  action prefetchBlock(bid: BlockId): bool = all {
    blockRefcount.get(bid) > 0,
    blockTier.get(bid) != "hbm",
    contStatus' = contStatus,
    contBlocks' = contBlocks,
    contNode' = contNode,
    blockRefcount' = blockRefcount,
    blockTier' = blockTier.set(bid, "hbm"),
    blockNode' = blockNode,
  }

  // Resume a suspended continuation only when all its KV blocks are resident in HBM on its node.
  action resumeCont(cid: ContId): bool = all {
    contStatus.get(cid) == "suspended",
    contBlocks.get(cid).forall(b =>
      blockTier.get(b) == "hbm" and blockNode.get(b) == contNode.get(cid)),
    contStatus' = contStatus.set(cid, "ready"),
    contBlocks' = contBlocks,
    contNode' = contNode,
    blockRefcount' = blockRefcount,
    blockTier' = blockTier,
    blockNode' = blockNode,
  }

  // Backtrack / prune a single continuation and release all its block references.
  action pruneCont(cid: ContId): bool = all {
    contStatus.get(cid) != "pruned",
    val released = contBlocks.get(cid)
    all {
      contStatus' = contStatus.set(cid, "pruned"),
      contBlocks' = contBlocks.set(cid, Set()),
      contNode' = contNode,
      blockRefcount' = BLOCK_IDS.mapBy(b =>
        if (released.contains(b)) blockRefcount.get(b) - 1 else blockRefcount.get(b)),
      blockTier' = blockTier,
      blockNode' = blockNode,
    }
  }

  // Structured Fiber Nursery Cooperative Cancellation (Phase 1B):
  // Cancels a subset of sibling continuations belonging to a failing or aborted
  // nursery scope on a given node, deterministically reclaiming all their KV refs.
  action cancelNurseryOnNode(nid: NodeId): bool = all {
    val victims = CONT_IDS.filter(c => contStatus.get(c) != "pruned" and contNode.get(c) == nid)
    all {
      victims.size() > 0,
      contStatus' = CONT_IDS.mapBy(c => if (victims.contains(c)) "pruned" else contStatus.get(c)),
      contBlocks' = CONT_IDS.mapBy(c => if (victims.contains(c)) Set() else contBlocks.get(c)),
      contNode' = contNode,
      blockRefcount' = BLOCK_IDS.mapBy(b =>
        blockRefcount.get(b) - victims.filter(c => contBlocks.get(c).contains(b)).size()),
      blockTier' = blockTier,
      blockNode' = blockNode,
    }
  }

  action step = any {
    nondet p = CONT_IDS.oneOf()
    nondet c = CONT_IDS.oneOf()
    forkCont(p, c),
    nondet c = CONT_IDS.oneOf()
    nondet b = BLOCK_IDS.oneOf()
    appendBlock(c, b),
    nondet c = CONT_IDS.oneOf()
    nondet ob = BLOCK_IDS.oneOf()
    nondet nb = BLOCK_IDS.oneOf()
    cowSplitSharedBlock(c, ob, nb),
    nondet c = CONT_IDS.oneOf()
    suspendCont(c),
    nondet b = BLOCK_IDS.oneOf()
    offloadBlock(b),
    nondet c = CONT_IDS.oneOf()
    nondet d = NODE_IDS.oneOf()
    migrateSuspendedCont(c, d),
    nondet b = BLOCK_IDS.oneOf()
    prefetchBlock(b),
    nondet c = CONT_IDS.oneOf()
    resumeCont(c),
    nondet c = CONT_IDS.oneOf()
    pruneCont(c),
    nondet n = NODE_IDS.oneOf()
    cancelNurseryOnNode(n),
  }

  // Invariant 1: No Use-After-Free — every referenced block has positive refcount.
  val invNoUseAfterFree: bool =
    CONT_IDS.forall(c => contBlocks.get(c).forall(b => blockRefcount.get(b) > 0))

  // Invariant 2: Exact Refcount Conservation (No Block Leak, No Underflow).
  val invExactRefcountConservation: bool =
    BLOCK_IDS.forall(b =>
      blockRefcount.get(b) == CONT_IDS.filter(c => contBlocks.get(c).contains(b)).size())

  // Invariant 3: Every ready continuation has 100% of its KV blocks resident in HBM.
  val invReadyResidentInHbm: bool =
    CONT_IDS.forall(c =>
      contStatus.get(c) == "ready" implies contBlocks.get(c).forall(b => blockTier.get(b) == "hbm"))

  // Invariant 4: Node Locality — every ready continuation's blocks are co-located on its assigned node.
  val invReadyCoLocatedOnNode: bool =
    CONT_IDS.forall(c =>
      contStatus.get(c) == "ready" implies contBlocks.get(c).forall(b => blockNode.get(b) == contNode.get(c)))

  val invAll: bool = and {
    invNoUseAfterFree,
    invExactRefcountConservation,
    invReadyResidentInHbm,
    invReadyCoLocatedOnNode,
  }
}

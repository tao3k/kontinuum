// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Negative-Mutant Red-Team Suite for
// Unified Single-Atom CAS-COW Inference Context Stores:
//   1. `ics-mvcc-qsbr-store`       (single `state-box` eliminating QSBR UAF)
//   2. `ics-org-gql-store`         (single `state-box` + rank guard eliminating SCC!=0 cycles)
//   3. `epistemic-chat-ics-bridge` (single `state-box` eliminating poisoned tail & torn stats)
//
// Strictly disjoint from Lean 4 (`UnifiedAtomicIcsStoresSafety.lean` proves unbounded
// acyclicity, arbitrary-reader QSBR safety, and C4-MOP / Patch isolation).

module ics_unified_atomic_stores_negative_mutants {

  type ReaderId = int
  type SlabId = int
  type NodeId = int
  type Edge = { src: NodeId, dst: NodeId }

  // ---------------------------------------------------------------------------
  // State variables for the unified single-atom stores
  // ---------------------------------------------------------------------------

  // 1. Single-atom MVCC/QSBR state
  var qsbrEpoch: int
  var qsbrReaders: ReaderId -> int        // active pinned reader -> pinnedEpoch
  var qsbrRetired: SlabId -> int          // retired slab -> retireEpoch
  var qsbrReclaimed: SlabId -> int        // reclaimed slab -> retireEpoch
  var nextSlabId: int

  // 2. Single-atom OrgGqlStore state
  var gqlRanks: NodeId -> int             // nodeId -> c4Rank
  var gqlEdges: Set[Edge]                 // admitted directed edges

  // 3. Single-atom EpistemicChatIcsBridge state
  var bridgeTurnSeq: int
  var bridgeTailId: int
  var bridgeAtomIds: Set[int]
  var bridgeAuditEpoch: int

  // ---------------------------------------------------------------------------
  // Pure helpers & inductive safety invariants
  // ---------------------------------------------------------------------------

  pure def canReclaimSlab(retireEp: int, curEpoch: int, readers: ReaderId -> int): bool =
    and {
      retireEp < curEpoch,
      readers.keys().forall(r => retireEp < readers.get(r))
    }

  pure def incidentEdgesPreserveRank(
    ranks: NodeId -> int,
    edges: Set[Edge],
    nid: NodeId,
    newRank: int
  ): bool =
    edges.forall(e =>
      and {
        (e.src == nid) implies (newRank < ranks.get(e.dst)),
        (e.dst == nid) implies (ranks.get(e.src) < newRank)
      }
    )

  val invQsbrZeroUaf: bool = and {
    qsbrEpoch >= 1,
    qsbrReaders.keys().forall(r => qsbrReaders.get(r) <= qsbrEpoch),
    qsbrRetired.keys().forall(s => qsbrRetired.get(s) <= qsbrEpoch),
    qsbrReclaimed.keys().forall(s => qsbrReclaimed.get(s) < qsbrEpoch),
    qsbrReaders.keys().forall(r =>
      qsbrReclaimed.keys().forall(s => qsbrReclaimed.get(s) < qsbrReaders.get(r))
    )
  }

  val invGqlSccZero: bool = and {
    gqlEdges.forall(e =>
      and {
        e.src.in(gqlRanks.keys()),
        e.dst.in(gqlRanks.keys()),
        gqlRanks.get(e.src) < gqlRanks.get(e.dst)
      }
    ),
    // Explicit 1-cycle & 2-cycle absence witness
    gqlEdges.forall(e => e.src != e.dst),
    gqlEdges.forall(e1 =>
      gqlEdges.forall(e2 => not(e1.src == e2.dst and e1.dst == e2.src))
    )
  }

  val invBridgeConsistent: bool = and {
    bridgeTurnSeq >= 0,
    bridgeTailId.in(bridgeAtomIds),
    bridgeAtomIds.size() == bridgeTurnSeq * 2 + 1,
    bridgeTailId == bridgeTurnSeq * 2
  }

  val invAll: bool = and {
    invQsbrZeroUaf,
    invGqlSccZero,
    invBridgeConsistent
  }

  // ---------------------------------------------------------------------------
  // Initial state & positive single-atom CAS-COW transitions
  // ---------------------------------------------------------------------------

  action init = all {
    qsbrEpoch' = 1,
    qsbrReaders' = Map(),
    qsbrRetired' = Map(),
    qsbrReclaimed' = Map(),
    nextSlabId' = 1,
    gqlRanks' = Map(1 -> 1, 2 -> 2, 3 -> 3),
    gqlEdges' = Set(),
    bridgeTurnSeq' = 0,
    bridgeTailId' = 0,
    bridgeAtomIds' = Set(0),
    bridgeAuditEpoch' = 0
  }

  action keepGqlAndBridge = all {
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch
  }

  action keepQsbrAndBridge = all {
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch
  }

  action keepQsbrAndGql = all {
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges
  }

  // Single-atom MVCC/QSBR actions
  action mvccCommit = all {
    qsbrEpoch < 12,
    qsbrEpoch' = qsbrEpoch + 1,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    keepGqlAndBridge
  }

  action mvccPinReader(rid: ReaderId): bool = all {
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders.put(rid, qsbrEpoch),
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    keepGqlAndBridge
  }

  action mvccUnpinReader(rid: ReaderId): bool = all {
    rid.in(qsbrReaders.keys()),
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders.keys().exclude(Set(rid)).mapBy(k => qsbrReaders.get(k)),
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    keepGqlAndBridge
  }

  action qsbrRetireSlab = all {
    nextSlabId <= 10,
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired.put(nextSlabId, qsbrEpoch),
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId + 1,
    keepGqlAndBridge
  }

  action qsbrReclaimSafe = {
    val safeIds = qsbrRetired.keys().filter(s =>
      canReclaimSlab(qsbrRetired.get(s), qsbrEpoch, qsbrReaders)
    )
    val keepIds = qsbrRetired.keys().exclude(safeIds)
    val newReclaimedKeys = qsbrReclaimed.keys().union(safeIds)
    all {
      safeIds.size() > 0,
      qsbrEpoch' = qsbrEpoch,
      qsbrReaders' = qsbrReaders,
      qsbrRetired' = keepIds.mapBy(k => qsbrRetired.get(k)),
      qsbrReclaimed' = newReclaimedKeys.mapBy(k =>
        if (k.in(safeIds)) qsbrRetired.get(k) else qsbrReclaimed.get(k)
      ),
      nextSlabId' = nextSlabId,
      keepGqlAndBridge
    }
  }

  // Single-atom OrgGqlStore actions
  action gqlAddEdge(u: NodeId, v: NodeId): bool = all {
    u.in(gqlRanks.keys()),
    v.in(gqlRanks.keys()),
    gqlRanks.get(u) < gqlRanks.get(v),
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges.union(Set({ src: u, dst: v })),
    keepQsbrAndBridge
  }

  action gqlUpsertNodeGuarded(nid: NodeId, newRank: int): bool = all {
    newRank >= 1 and newRank <= 8,
    incidentEdgesPreserveRank(gqlRanks, gqlEdges, nid, newRank),
    gqlRanks' = gqlRanks.put(nid, newRank),
    gqlEdges' = gqlEdges,
    keepQsbrAndBridge
  }

  // Single-atom EpistemicChatIcsBridge actions
  action bridgeIngestTurnSuccess = {
    val nt = bridgeTurnSeq + 1
    val qid = nt * 2 - 1
    val aid = nt * 2
    all {
      bridgeTurnSeq < 8,
      bridgeTurnSeq' = nt,
      bridgeTailId' = aid,
      bridgeAtomIds' = bridgeAtomIds.union(Set(qid, aid)),
      bridgeAuditEpoch' = bridgeAuditEpoch,
      keepQsbrAndGql
    }
  }

  action bridgeIngestTurnFailClosed = all {
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
    keepQsbrAndGql
  }

  action bridgeLiveAudit = all {
    bridgeAuditEpoch < 12,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch + 1,
    keepQsbrAndGql
  }

  action step = any {
    mvccCommit,
    nondet r = Set(1, 2, 3).oneOf()
    mvccPinReader(r),
    nondet r = Set(1, 2, 3).oneOf()
    mvccUnpinReader(r),
    qsbrRetireSlab,
    qsbrReclaimSafe,
    nondet u = Set(1, 2, 3).oneOf()
    nondet v = Set(1, 2, 3).oneOf()
    gqlAddEdge(u, v),
    nondet nid = Set(1, 2, 3).oneOf()
    nondet rk = Set(1, 2, 3, 4, 5, 6).oneOf()
    gqlUpsertNodeGuarded(nid, rk),
    bridgeIngestTurnSuccess,
    bridgeIngestTurnFailClosed,
    bridgeLiveAudit
  }

  // ---------------------------------------------------------------------------
  // Positive deterministic trace test
  // ---------------------------------------------------------------------------
  run positiveUnifiedAtomicTest =
    init
      .then(mvccPinReader(1))
      .then(qsbrRetireSlab)
      .then(mvccCommit)
      .then(mvccUnpinReader(1))
      .then(qsbrReclaimSafe)
      .then(gqlAddEdge(1, 2))
      .then(gqlUpsertNodeGuarded(3, 5))
      .then(gqlAddEdge(2, 3))
      .then(bridgeIngestTurnSuccess)
      .then(bridgeIngestTurnFailClosed)
      .then(bridgeLiveAudit)
      .expect(invAll)

  // ---------------------------------------------------------------------------
  // 6 Surgical Negative Mutants reproducing the exact split-box bugs
  // ---------------------------------------------------------------------------

  // MUT-1: Split-box QSBR pin reads stale ep=1 before retire+commit+reclaim -> UAF
  action mut1SplitQsbrStalePin = all {
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders.put(1, 1), // stale cached ep=1 after slab(ep=1) reclaimed
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    keepGqlAndBridge
  }

  run negMut1SplitQsbrStalePinTest =
    init
      .then(qsbrRetireSlab)
      .then(mvccCommit)
      .then(qsbrReclaimSafe)
      .then(mut1SplitQsbrStalePin)
      .expect(not(invQsbrZeroUaf))

  // MUT-2: Reclaimer reads empty readers outside CAS loop while reader pins ep=1 -> UAF
  action mut2StaleReaderReclaim = all {
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = Map(),
    qsbrReclaimed' = qsbrReclaimed.put(1, 1), // reclaimed despite reader 1 pinned at ep=1
    nextSlabId' = nextSlabId,
    keepGqlAndBridge
  }

  run negMut2StaleReaderReclaimTest =
    init
      .then(mvccPinReader(1))
      .then(qsbrRetireSlab)
      .then(mvccCommit)
      .then(mut2StaleReaderReclaim)
      .expect(not(invQsbrZeroUaf))

  // MUT-3: Split-box GQL concurrent addEdge(1->2) + upsertNode(1,5) + addEdge(2->1) -> 2-cycle
  action mut3SplitGqlStaleAddEdge = all {
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges.union(Set({ src: 1, dst: 2 })), // stale rank check committed after rank(1)=5
    keepQsbrAndBridge
  }

  run negMut3SplitGqlConcurrentCycleTest =
    init
      .then(gqlUpsertNodeGuarded(1, 5))
      .then(gqlAddEdge(2, 1))
      .then(mut3SplitGqlStaleAddEdge)
      .expect(not(invGqlSccZero))

  // MUT-4: Single-thread unchecked upsertNode mutates rank(1) to 5 while 1->2 exists
  action mut4UncheckedRankUpsert = all {
    gqlRanks' = gqlRanks.put(1, 5), // bypasses incidentEdgesPreserveRank
    gqlEdges' = gqlEdges,
    keepQsbrAndBridge
  }

  run negMut4UncheckedRankUpsertTest =
    init
      .then(gqlAddEdge(1, 2))
      .then(mut4UncheckedRankUpsert)
      .expect(not(invGqlSccZero))

  // MUT-5: Split-box Bridge concurrent turn rolls back tailId to stale turn 1
  action mut5SplitBridgeTailRollback = all {
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = 2, // stale thread overwrites tail-id-box from 4 back to 2
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
    keepQsbrAndGql
  }

  run negMut5SplitBridgeTailRollbackTest =
    init
      .then(bridgeIngestTurnSuccess)
      .then(bridgeIngestTurnSuccess)
      .then(mut5SplitBridgeTailRollback)
      .expect(not(invBridgeConsistent))

  // MUT-6: Split-box Bridge failed ok1 unconditionally overwrites tailId with nonexistent aid
  action mut6FailedIngestPoisonedTail = all {
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = 2, // atom 2 was never inserted into bridgeAtomIds
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
    keepQsbrAndGql
  }

  run negMut6FailedIngestPoisonedTailTest =
    init
      .then(mut6FailedIngestPoisonedTail)
      .expect(not(invBridgeConsistent))
}

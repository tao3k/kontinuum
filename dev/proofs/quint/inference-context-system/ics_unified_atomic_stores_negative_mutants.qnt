// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Generated deterministically from `dev/proofs/lean/QuintProjection/UnifiedAtomicIcsSpec.lean`
// via `LeanPoo.Quint` (`QntSpec.product` + `QntSpec.deriveMutant` + `emitDeltaSuite`).
// Zero manual cross-subsystem frame boilerplate; zero shadow drift.

module ics_unified_atomic_stores_base {
  type ReaderId = int
  type SlabId = int
  type NodeId = int
  type Edge = { src: NodeId, dst: NodeId }

  var qsbrEpoch: int
  var qsbrReaders: ReaderId -> int
  var qsbrRetired: SlabId -> int
  var qsbrReclaimed: SlabId -> int
  var nextSlabId: int
  var gqlRanks: NodeId -> int
  var gqlEdges: Set[Edge]
  var bridgeTurnSeq: int
  var bridgeTailId: int
  var bridgeAtomIds: Set[int]
  var bridgeAuditEpoch: int

  pure def canReclaimSlab(retireEp: int, curEpoch: int, readers: ReaderId -> int): bool =
    and {
    (retireEp < curEpoch),
    readers.keys().forall(r => (retireEp < readers.get(r)))
  }

  pure def incidentEdgesPreserveRank(ranks: NodeId -> int, edges: Set[Edge], nid: NodeId, newRank: int): bool =
    edges.forall(e => and {
    ((e.src == nid) implies (newRank < ranks.get(e.dst))),
    ((e.dst == nid) implies (ranks.get(e.src) < newRank))
  })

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
    bridgeAuditEpoch' = 0,
  }

  action mvccCommit: bool = all {
    (qsbrEpoch < 12),
    qsbrEpoch' = (qsbrEpoch + 1),
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action mvccPinReader(rid: ReaderId): bool = all {
    qsbrReaders' = qsbrReaders.put(rid, qsbrEpoch),
    qsbrEpoch' = qsbrEpoch,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action mvccUnpinReader(rid: ReaderId): bool = all {
    rid.in(qsbrReaders.keys()),
    qsbrReaders' = qsbrReaders.keys().exclude(Set(rid)).mapBy(k => qsbrReaders.get(k)),
    qsbrEpoch' = qsbrEpoch,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action qsbrRetireSlab: bool = all {
    (nextSlabId <= 10),
    qsbrRetired' = qsbrRetired.put(nextSlabId, qsbrEpoch),
    nextSlabId' = (nextSlabId + 1),
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrReclaimed' = qsbrReclaimed,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action qsbrReclaimSafe: bool = {
    val safeIds = qsbrRetired.keys().filter(s => canReclaimSlab(qsbrRetired.get(s), qsbrEpoch, qsbrReaders))
    val keepIds = qsbrRetired.keys().exclude(safeIds)
    val newReclaimedKeys = qsbrReclaimed.keys().union(safeIds)
    all {
      (safeIds.size() > 0),
      qsbrRetired' = keepIds.mapBy(k => qsbrRetired.get(k)),
      qsbrReclaimed' = newReclaimedKeys.mapBy(k => (if (k.in(safeIds)) qsbrRetired.get(k) else qsbrReclaimed.get(k))),
      qsbrEpoch' = qsbrEpoch,
      qsbrReaders' = qsbrReaders,
      nextSlabId' = nextSlabId,
      gqlRanks' = gqlRanks,
      gqlEdges' = gqlEdges,
      bridgeTurnSeq' = bridgeTurnSeq,
      bridgeTailId' = bridgeTailId,
      bridgeAtomIds' = bridgeAtomIds,
      bridgeAuditEpoch' = bridgeAuditEpoch,
    }
  }

  action gqlAddEdge(u: NodeId, v: NodeId): bool = all {
    u.in(gqlRanks.keys()),
    v.in(gqlRanks.keys()),
    (gqlRanks.get(u) < gqlRanks.get(v)),
    gqlEdges' = gqlEdges.union(Set({ src: u, dst: v })),
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action gqlUpsertNodeGuarded(nid: NodeId, newRank: int): bool = all {
    ((newRank >= 1) and (newRank <= 8)),
    incidentEdgesPreserveRank(gqlRanks, gqlEdges, nid, newRank),
    gqlRanks' = gqlRanks.put(nid, newRank),
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action bridgeIngestTurnSuccess: bool = {
    val nt = (bridgeTurnSeq + 1)
    val qid = ((nt * 2) - 1)
    val aid = (nt * 2)
    all {
      (bridgeTurnSeq < 8),
      bridgeTurnSeq' = nt,
      bridgeTailId' = aid,
      bridgeAtomIds' = bridgeAtomIds.union(Set(qid, aid)),
      qsbrEpoch' = qsbrEpoch,
      qsbrReaders' = qsbrReaders,
      qsbrRetired' = qsbrRetired,
      qsbrReclaimed' = qsbrReclaimed,
      nextSlabId' = nextSlabId,
      gqlRanks' = gqlRanks,
      gqlEdges' = gqlEdges,
      bridgeAuditEpoch' = bridgeAuditEpoch,
    }
  }

  action bridgeIngestTurnFailClosed: bool = all {
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action bridgeLiveAudit: bool = all {
    (bridgeAuditEpoch < 12),
    bridgeAuditEpoch' = (bridgeAuditEpoch + 1),
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
  }

  action baseStep = any {
    mvccCommit,
    {
      nondet rid = oneOf(Set(1, 2, 3))
      mvccPinReader(rid)
    },
    {
      nondet rid = oneOf(Set(1, 2, 3))
      mvccUnpinReader(rid)
    },
    qsbrRetireSlab,
    qsbrReclaimSafe,
    {
      nondet u = oneOf(Set(1, 2, 3))
      nondet v = oneOf(Set(1, 2, 3))
      gqlAddEdge(u, v)
    },
    {
      nondet nid = oneOf(Set(1, 2, 3))
      nondet newRank = oneOf(Set(1, 2, 3, 4, 5, 6))
      gqlUpsertNodeGuarded(nid, newRank)
    },
    bridgeIngestTurnSuccess,
    bridgeIngestTurnFailClosed,
    bridgeLiveAudit,
  }

  val invQsbrZeroUaf = and {
    (qsbrEpoch >= 1),
    qsbrReaders.keys().forall(r => (qsbrReaders.get(r) <= qsbrEpoch)),
    qsbrRetired.keys().forall(s => (qsbrRetired.get(s) <= qsbrEpoch)),
    qsbrReclaimed.keys().forall(s => (qsbrReclaimed.get(s) < qsbrEpoch)),
    qsbrReaders.keys().forall(r => qsbrReclaimed.keys().forall(s => (qsbrReclaimed.get(s) < qsbrReaders.get(r))))
  }
  val invGqlSccZero = and {
    gqlEdges.forall(e => and {
    e.src.in(gqlRanks.keys()),
    e.dst.in(gqlRanks.keys()),
    (gqlRanks.get(e.src) < gqlRanks.get(e.dst))
  }),
    gqlEdges.forall(e => (e.src != e.dst)),
    gqlEdges.forall(e1 => gqlEdges.forall(e2 => not(((e1.src == e2.dst) and (e1.dst == e2.src)))))
  }
  val invBridgeConsistent = and {
    (bridgeTurnSeq >= 0),
    bridgeTailId.in(bridgeAtomIds),
    (bridgeAtomIds.size() == ((bridgeTurnSeq * 2) + 1)),
    (bridgeTailId == (bridgeTurnSeq * 2))
  }

  val invAll = all {
    invQsbrZeroUaf,
    invGqlSccZero,
    invBridgeConsistent,
  }
}

module ics_unified_atomic_stores_positive {
  import ics_unified_atomic_stores_base.*

  action step = baseStep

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
}

module neg1_split_qsbr_stale_pin {
  import ics_unified_atomic_stores_base.*

  action mut1SplitQsbrStalePin: bool = all {
    qsbrReaders' = qsbrReaders.put(1, 1),
    qsbrEpoch' = qsbrEpoch,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action step = any {
    baseStep,
    mut1SplitQsbrStalePin,
  }

  run negMut1SplitQsbrStalePinTest =
    init
      .then(qsbrRetireSlab)
      .then(mvccCommit)
      .then(qsbrReclaimSafe)
      .then(mut1SplitQsbrStalePin)
      .expect(not(invQsbrZeroUaf))
}

module neg2_stale_reader_reclaim {
  import ics_unified_atomic_stores_base.*

  action mut2StaleReaderReclaim: bool = all {
    1.in(qsbrRetired.keys()),
    qsbrRetired' = Map(),
    qsbrReclaimed' = qsbrReclaimed.put(1, 1),
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action step = any {
    baseStep,
    mut2StaleReaderReclaim,
  }

  run negMut2StaleReaderReclaimTest =
    init
      .then(mvccPinReader(1))
      .then(qsbrRetireSlab)
      .then(mvccCommit)
      .then(mut2StaleReaderReclaim)
      .expect(not(invQsbrZeroUaf))
}

module neg3_split_gql_concurrent_cycle {
  import ics_unified_atomic_stores_base.*

  action mut3SplitGqlStaleAddEdge: bool = all {
    gqlEdges' = gqlEdges.union(Set({ src: 1, dst: 2 })),
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action step = any {
    baseStep,
    mut3SplitGqlStaleAddEdge,
  }

  run negMut3SplitGqlConcurrentCycleTest =
    init
      .then(gqlUpsertNodeGuarded(1, 5))
      .then(gqlAddEdge(2, 1))
      .then(mut3SplitGqlStaleAddEdge)
      .expect(not(invGqlSccZero))
}

module neg4_unchecked_rank_upsert {
  import ics_unified_atomic_stores_base.*

  action mut4UncheckedRankUpsert: bool = all {
    gqlRanks' = gqlRanks.put(1, 5),
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeTailId' = bridgeTailId,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action step = any {
    baseStep,
    mut4UncheckedRankUpsert,
  }

  run negMut4UncheckedRankUpsertTest =
    init
      .then(gqlAddEdge(1, 2))
      .then(mut4UncheckedRankUpsert)
      .expect(not(invGqlSccZero))
}

module neg5_split_bridge_tail_rollback {
  import ics_unified_atomic_stores_base.*

  action mut5SplitBridgeTailRollback: bool = all {
    (bridgeTurnSeq >= 2),
    bridgeTailId' = 2,
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action step = any {
    baseStep,
    mut5SplitBridgeTailRollback,
  }

  run negMut5SplitBridgeTailRollbackTest =
    init
      .then(bridgeIngestTurnSuccess)
      .then(bridgeIngestTurnSuccess)
      .then(mut5SplitBridgeTailRollback)
      .expect(not(invBridgeConsistent))
}

module neg6_failed_ingest_poisoned_tail {
  import ics_unified_atomic_stores_base.*

  action mut6FailedIngestPoisonedTail: bool = all {
    bridgeTailId' = 2,
    qsbrEpoch' = qsbrEpoch,
    qsbrReaders' = qsbrReaders,
    qsbrRetired' = qsbrRetired,
    qsbrReclaimed' = qsbrReclaimed,
    nextSlabId' = nextSlabId,
    gqlRanks' = gqlRanks,
    gqlEdges' = gqlEdges,
    bridgeTurnSeq' = bridgeTurnSeq,
    bridgeAtomIds' = bridgeAtomIds,
    bridgeAuditEpoch' = bridgeAuditEpoch,
  }

  action step = any {
    baseStep,
    mut6FailedIngestPoisonedTail,
  }

  run negMut6FailedIngestPoisonedTailTest =
    init
      .then(mut6FailedIngestPoisonedTail)
      .expect(not(invBridgeConsistent))
}

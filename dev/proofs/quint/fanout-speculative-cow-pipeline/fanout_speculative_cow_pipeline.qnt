// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Bounded Quint formal model of Kontinuum ADR-0008 / Step C:
//   1. Hierarchical Multi-Stratum C4 Prefix-Tree Global COW Pool (`GLOB_SLAB` + `REPO_SLAB`)
//   2. Graph-Guided 0-ULP COW Speculative Verification (accept / partial rollback / exact oracle)
//   3. P4 Actor-Fanout Zero-Bubble Async Post-Step Channel (strict FIFO ordering + cancel zero-leak)
module fanout_speculative_cow_pipeline {
  type SessionId = int   // 1..2
  type SlabId = int      // 1=GlobalSpine, 2=RepoIndex, 3..6=Private/Speculative Slabs

  pure val SESSIONS: Set[SessionId] = Set(1, 2)
  pure val SLABS: Set[SlabId] = Set(1, 2, 3, 4, 5, 6)
  pure val POOL_SLABS: Set[SlabId] = Set(1, 2)
  pure val PRIV_SLABS: Set[SlabId] = Set(3, 4, 5, 6)
  pure val GLOB_SLAB: SlabId = 1
  pure val REPO_SLAB: SlabId = 2
  pure val MAX_COMMITTED: int = 8

  var poolSlabs: Set[SlabId]
  var sessActive: SessionId -> bool
  var sessSlabs: SessionId -> Set[SlabId]
  var sessSpecSlabs: SessionId -> Set[SlabId]
  var sessCommittedLen: SessionId -> int
  var sessOracleLen: SessionId -> int
  var sessSpecMatch: SessionId -> bool
  var chanQueue: SessionId -> List[int]
  var emittedLast: SessionId -> int
  var fifoOrderOk: bool
  var slabRefcount: SlabId -> int

  pure def expectedRefs(
    pool: Set[SlabId],
    active: SessionId -> bool,
    slabs: SessionId -> Set[SlabId],
    spec: SessionId -> Set[SlabId],
    s: SlabId
  ): int =
    (if (s.in(pool)) 1 else 0)
    + SESSIONS.filter(v => active.get(v) and s.in(slabs.get(v))).size()
    + SESSIONS.filter(v => active.get(v) and s.in(spec.get(v))).size()

  pure def listAppend(xs: List[int], v: int): List[int] = xs.append(v)

  pure def listTail(xs: List[int]): List[int] =
    if (xs.length() <= 1) [] else xs.slice(1, xs.length())

  action init = all {
    poolSlabs' = Set(),
    sessActive' = SESSIONS.mapBy(_ => false),
    sessSlabs' = SESSIONS.mapBy(_ => Set()),
    sessSpecSlabs' = SESSIONS.mapBy(_ => Set()),
    sessCommittedLen' = SESSIONS.mapBy(_ => 0),
    sessOracleLen' = SESSIONS.mapBy(_ => 0),
    sessSpecMatch' = SESSIONS.mapBy(_ => true),
    chanQueue' = SESSIONS.mapBy(_ => []),
    emittedLast' = SESSIONS.mapBy(_ => 0),
    fifoOrderOk' = true,
    slabRefcount' = SLABS.mapBy(_ => 0),
  }

  // 1. Pin hierarchical C4 prefix slab into the global COW pool (Stratum 0+1 or Stratum 0+1+2).
  action pinPoolPrefix(s: SlabId): bool = all {
    s.in(POOL_SLABS),
    not(s.in(poolSlabs)),
    (s == GLOB_SLAB or GLOB_SLAB.in(poolSlabs)),
    poolSlabs' = poolSlabs.union(Set(s)),
    slabRefcount' = slabRefcount.set(s, slabRefcount.get(s) + 1),
    sessActive' = sessActive,
    sessSlabs' = sessSlabs,
    sessSpecSlabs' = sessSpecSlabs,
    sessCommittedLen' = sessCommittedLen,
    sessOracleLen' = sessOracleLen,
    sessSpecMatch' = sessSpecMatch,
    chanQueue' = chanQueue,
    emittedLast' = emittedLast,
    fifoOrderOk' = fifoOrderOk,
  }

  // 2. Evict a pool prefix slab safely (decrements pool pin only; live sessions keep their COW refs!).
  action evictPoolPrefix(s: SlabId): bool = all {
    s.in(poolSlabs),
    (s == REPO_SLAB or not(REPO_SLAB.in(poolSlabs))),
    poolSlabs' = poolSlabs.exclude(Set(s)),
    slabRefcount' = slabRefcount.set(s, slabRefcount.get(s) - 1),
    sessActive' = sessActive,
    sessSlabs' = sessSlabs,
    sessSpecSlabs' = sessSpecSlabs,
    sessCommittedLen' = sessCommittedLen,
    sessOracleLen' = sessOracleLen,
    sessSpecMatch' = sessSpecMatch,
    chanQueue' = chanQueue,
    emittedLast' = emittedLast,
    fifoOrderOk' = fifoOrderOk,
  }

  // 3. Open a Sub-Agent session sharing the longest pinned hierarchical C4 prefix (0, 1, or 2 levels).
  action openSessionWithHierPrefix(v: SessionId): bool = all {
    not(sessActive.get(v)),
    GLOB_SLAB.in(poolSlabs),
    val shared = if (REPO_SLAB.in(poolSlabs)) Set(GLOB_SLAB, REPO_SLAB) else Set(GLOB_SLAB)
    all {
      sessActive' = sessActive.set(v, true),
      sessSlabs' = sessSlabs.set(v, shared),
      sessSpecSlabs' = sessSpecSlabs.set(v, Set()),
      sessCommittedLen' = sessCommittedLen.set(v, 0),
      sessOracleLen' = sessOracleLen.set(v, 0),
      sessSpecMatch' = sessSpecMatch.set(v, true),
      chanQueue' = chanQueue.set(v, []),
      emittedLast' = emittedLast.set(v, 0),
      slabRefcount' = SLABS.mapBy(s =>
        if (s.in(shared)) slabRefcount.get(s) + 1 else slabRefcount.get(s)),
      poolSlabs' = poolSlabs,
      fifoOrderOk' = fifoOrderOk,
    }
  }

  // 4. Stage a Graph-Guided COW speculative verification batch using a fresh scratch slab `specSlab`.
  action stageSpecVerify(v: SessionId, specSlab: SlabId): bool = all {
    sessActive.get(v),
    sessSpecSlabs.get(v) == Set(),
    sessCommittedLen.get(v) + 2 <= MAX_COMMITTED,
    specSlab.in(PRIV_SLABS),
    slabRefcount.get(specSlab) == 0,
    sessSpecSlabs' = sessSpecSlabs.set(v, Set(specSlab)),
    slabRefcount' = slabRefcount.set(specSlab, 1),
    poolSlabs' = poolSlabs,
    sessActive' = sessActive,
    sessSlabs' = sessSlabs,
    sessCommittedLen' = sessCommittedLen,
    sessOracleLen' = sessOracleLen,
    sessSpecMatch' = sessSpecMatch,
    chanQueue' = chanQueue,
    emittedLast' = emittedLast,
    fifoOrderOk' = fifoOrderOk,
  }

  // 5a. Speculative verify FULL ACCEPT (+2 exact 0-ULP tokens): promote `specSlab` to committed slabs
  //     and push both sequence indices onto the P4 fan-out FIFO post-step channel!
  action resolveSpecFullAccept(v: SessionId): bool = all {
    sessActive.get(v),
    sessSpecSlabs.get(v).size() == 1,
    val base = sessCommittedLen.get(v)
    val sp = sessSpecSlabs.get(v)
    all {
      sessSlabs' = sessSlabs.set(v, sessSlabs.get(v).union(sp)),
      sessSpecSlabs' = sessSpecSlabs.set(v, Set()),
      sessCommittedLen' = sessCommittedLen.set(v, base + 2),
      sessOracleLen' = sessOracleLen.set(v, base + 2),
      sessSpecMatch' = sessSpecMatch.set(v, true),
      chanQueue' = chanQueue.set(v, listAppend(listAppend(chanQueue.get(v), base + 1), base + 2)),
      slabRefcount' = slabRefcount, // Ownership transfers 1:1 from specSlabs -> sessSlabs
      poolSlabs' = poolSlabs,
      sessActive' = sessActive,
      emittedLast' = emittedLast,
      fifoOrderOk' = fifoOrderOk,
    }
  }

  // 5b. Speculative verify MISMATCH ROLLBACK (+1 exact bonus token): O(1) COW rollback releases
  //     rejected `specSlab` back to refcount 0 and commits only the verified bonus token!
  action resolveSpecRollback(v: SessionId): bool = all {
    sessActive.get(v),
    sessSpecSlabs.get(v).size() == 1,
    val base = sessCommittedLen.get(v)
    val sp = sessSpecSlabs.get(v)
    all {
      sessSpecSlabs' = sessSpecSlabs.set(v, Set()),
      sessCommittedLen' = sessCommittedLen.set(v, base + 1),
      sessOracleLen' = sessOracleLen.set(v, base + 1),
      sessSpecMatch' = sessSpecMatch.set(v, true),
      chanQueue' = chanQueue.set(v, listAppend(chanQueue.get(v), base + 1)),
      slabRefcount' = SLABS.mapBy(s =>
        if (s.in(sp)) slabRefcount.get(s) - 1 else slabRefcount.get(s)),
      poolSlabs' = poolSlabs,
      sessActive' = sessActive,
      sessSlabs' = sessSlabs,
      emittedLast' = emittedLast,
      fifoOrderOk' = fifoOrderOk,
    }
  }

  // 6. P4 fan-out Post-Step Worker pops the head token from the Vyukov channel and emits to SSE in FIFO order.
  action fanoutWorkerEmitNext(v: SessionId): bool = all {
    sessActive.get(v),
    chanQueue.get(v).length() > 0,
    val nextTok = chanQueue.get(v)[0]
    all {
      nextTok == emittedLast.get(v) + 1,
      emittedLast' = emittedLast.set(v, nextTok),
      chanQueue' = chanQueue.set(v, listTail(chanQueue.get(v))),
      fifoOrderOk' = (fifoOrderOk and (nextTok == emittedLast.get(v) + 1)),
      poolSlabs' = poolSlabs,
      sessActive' = sessActive,
      sessSlabs' = sessSlabs,
      sessSpecSlabs' = sessSpecSlabs,
      sessCommittedLen' = sessCommittedLen,
      sessOracleLen' = sessOracleLen,
      sessSpecMatch' = sessSpecMatch,
      slabRefcount' = slabRefcount,
    }
  }

  // 7. Close or cancel a session (structured nursery reclamation): drains channel + releases ALL owned & spec slabs!
  action closeOrCancelSession(v: SessionId): bool = all {
    sessActive.get(v),
    val owned = sessSlabs.get(v)
    val spec = sessSpecSlabs.get(v)
    all {
      sessActive' = sessActive.set(v, false),
      sessSlabs' = sessSlabs.set(v, Set()),
      sessSpecSlabs' = sessSpecSlabs.set(v, Set()),
      sessCommittedLen' = sessCommittedLen.set(v, 0),
      sessOracleLen' = sessOracleLen.set(v, 0),
      sessSpecMatch' = sessSpecMatch.set(v, true),
      chanQueue' = chanQueue.set(v, []),
      emittedLast' = emittedLast.set(v, 0),
      slabRefcount' = SLABS.mapBy(s =>
        slabRefcount.get(s)
        - (if (s.in(owned)) 1 else 0)
        - (if (s.in(spec)) 1 else 0)),
      poolSlabs' = poolSlabs,
      fifoOrderOk' = fifoOrderOk,
    }
  }

  action step = any {
    nondet s = POOL_SLABS.oneOf()
    pinPoolPrefix(s),
    nondet s = POOL_SLABS.oneOf()
    evictPoolPrefix(s),
    nondet v = SESSIONS.oneOf()
    openSessionWithHierPrefix(v),
    nondet v = SESSIONS.oneOf()
    nondet sp = PRIV_SLABS.oneOf()
    stageSpecVerify(v, sp),
    nondet v = SESSIONS.oneOf()
    resolveSpecFullAccept(v),
    nondet v = SESSIONS.oneOf()
    resolveSpecRollback(v),
    nondet v = SESSIONS.oneOf()
    fanoutWorkerEmitNext(v),
    nondet v = SESSIONS.oneOf()
    closeOrCancelSession(v),
  }

  val invHierPrefixRefcountConservation: bool =
    SLABS.forall(s =>
      slabRefcount.get(s) == expectedRefs(poolSlabs, sessActive, sessSlabs, sessSpecSlabs, s))

  val invNoSlabUseAfterFree: bool =
    SLABS.forall(s =>
      (s.in(poolSlabs) or SESSIONS.exists(v => sessActive.get(v) and (s.in(sessSlabs.get(v)) or s.in(sessSpecSlabs.get(v)))))
      implies slabRefcount.get(s) > 0)

  val invSpecMatchesSerialOracle: bool =
    SESSIONS.forall(v =>
      sessActive.get(v) implies (sessSpecMatch.get(v) and sessCommittedLen.get(v) == sessOracleLen.get(v)))

  val invFanoutFifoTokenOrder: bool =
    fifoOrderOk and SESSIONS.forall(v =>
      sessActive.get(v) implies (
        emittedLast.get(v) <= sessCommittedLen.get(v)
        and chanQueue.get(v).indices().forall(i =>
          chanQueue.get(v)[i] == emittedLast.get(v) + i + 1
          and chanQueue.get(v)[i] <= sessCommittedLen.get(v))))

  val invInactiveSessionDrained: bool =
    SESSIONS.forall(v =>
      not(sessActive.get(v)) implies (
        sessSlabs.get(v) == Set()
        and sessSpecSlabs.get(v) == Set()
        and chanQueue.get(v).length() == 0))

  val invZeroLeakWhenDrained: bool =
    (poolSlabs == Set() and SESSIONS.forall(v => not(sessActive.get(v))))
    implies SLABS.forall(s => slabRefcount.get(s) == 0)

  val invAll: bool = all {
    invHierPrefixRefcountConservation,
    invNoSlabUseAfterFree,
    invSpecMatchesSerialOracle,
    invFanoutFifoTokenOrder,
    invInactiveSessionDrained,
    invZeroLeakWhenDrained,
  }

  run cleanEndToEndPipelineTest = {
    init
      .then(pinPoolPrefix(GLOB_SLAB))
      .then(pinPoolPrefix(REPO_SLAB))
      .then(openSessionWithHierPrefix(1))
      .then(openSessionWithHierPrefix(2))
      .then(stageSpecVerify(1, 3))
      .then(resolveSpecFullAccept(1))
      .then(fanoutWorkerEmitNext(1))
      .then(stageSpecVerify(2, 4))
      .then(resolveSpecRollback(2))
      .then(evictPoolPrefix(REPO_SLAB))
      .then(closeOrCancelSession(1))
      .then(closeOrCancelSession(2))
      .then(evictPoolPrefix(GLOB_SLAB))
      .expect(invAll and SLABS.forall(s => slabRefcount.get(s) == 0))
  }
}

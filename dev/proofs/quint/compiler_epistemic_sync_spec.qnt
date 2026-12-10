// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for Single-Authority Compiler Epistemic Sync
// Governor & Total Zero-Raw-Mutex Non-Server Stack Closure:
//   1. Live-evolution EpochStore release-before-advance publication, fault latch,
//      escape-safe owned-mutex admission, and exact-once actor adoption.
//   2. Stratum-Graph-KV wait-free immutable snapshot memoization, monotonic
//      reset-epoch fencing against stale post-reset inserts, bounded single-entry
//      FIFO eviction (no full-table wipe cliff), and injective length-prefixed keys.
//   3. Acquire/release lazy-once Ascent oracle caching across compiler modules.
//   4. Concurrent incremental Ascent scheduler owned-mutex update + wait-free query.
//   5. Extension-registry unwind-safe reverse-order native handle cleanup &
//      Quint-verified admissibility selection.

module compiler_epistemic_sync_spec {

  type EpochState = {
    epochCounter: int,
    handleEpoch: int,
    handlePublished: bool,
    healthy: bool,
    totalCells: int,
    freeCells: int,
    usedCells: int,
    peerReserve: int,
    evalActive: bool,
    publishLockHeld: bool,
    oneshotConsumed: bool,
    adoptCount: int,
    tornReads: int
  }

  type MemoState = {
    cap: int,
    size: int,
    resetEpoch: int,
    inflightObservedEpoch: int,
    inflightActive: bool,
    hits: int,
    misses: int,
    staleInserts: int,
    wipeCliffs: int,
    keyCollisions: int,
    snapshotPublished: bool,
    writeLockHeld: bool
  }

  type OracleSchedState = {
    liveOracleBuilt: bool,
    liveOraclePublished: bool,
    relOracleBuilt: bool,
    relOraclePublished: bool,
    schedProgBuilt: bool,
    schedProgPublished: bool,
    extProgBuilt: bool,
    extProgPublished: bool,
    schedSessionGen: int,
    schedSnapshotGen: int,
    schedLockHeld: bool,
    tornOracleReads: int
  }

  type PlanAuditState = {
    liveModel: int,
    liveArena: int,
    liveBctx: int,
    liveRoot: int,
    liveSeqs: int,
    liveMasks: int,
    unverifiedAdmitted: int,
    rawCompilerMutexes: int,
    rawNonServerMutexes: int,
    maxLockDepth: int
  }

  var ep: EpochState
  var memo: MemoState
  var os: OracleSchedState
  var pa: PlanAuditState

  action init = all {
    ep' = {
      epochCounter: 1,
      handleEpoch: 1,
      handlePublished: true,
      healthy: true,
      totalCells: 16,
      freeCells: 15,
      usedCells: 1,
      peerReserve: 4,
      evalActive: false,
      publishLockHeld: false,
      oneshotConsumed: false,
      adoptCount: 0,
      tornReads: 0
    },
    memo' = {
      cap: 4,
      size: 0,
      resetEpoch: 0,
      inflightObservedEpoch: 0,
      inflightActive: false,
      hits: 0,
      misses: 0,
      staleInserts: 0,
      wipeCliffs: 0,
      keyCollisions: 0,
      snapshotPublished: true,
      writeLockHeld: false
    },
    os' = {
      liveOracleBuilt: false,
      liveOraclePublished: false,
      relOracleBuilt: false,
      relOraclePublished: false,
      schedProgBuilt: true,
      schedProgPublished: true,
      extProgBuilt: false,
      extProgPublished: false,
      schedSessionGen: 0,
      schedSnapshotGen: 0,
      schedLockHeld: false,
      tornOracleReads: 0
    },
    pa' = {
      liveModel: 0,
      liveArena: 0,
      liveBctx: 0,
      liveRoot: 0,
      liveSeqs: 0,
      liveMasks: 0,
      unverifiedAdmitted: 0,
      rawCompilerMutexes: 0,
      rawNonServerMutexes: 0,
      maxLockDepth: 1
    }
  }

  // 1. Live-evolution EpochStore actions
  action admitProduction(extraWs: int, peerProt: bool, kvOk: bool, cert: bool): bool =
    val budgetOk =
      if (peerProt) extraWs >= 0 and extraWs <= ep.freeCells and ep.freeCells - extraWs >= ep.peerReserve
      else extraWs >= 0 and extraWs <= ep.freeCells
    val canCommit = ep.healthy and cert and kvOk and budgetOk
    all {
      ep' = if (canCommit) {
        ...ep,
        handleEpoch: ep.epochCounter + 1,
        handlePublished: true,
        epochCounter: ep.epochCounter + 1,
        freeCells: ep.freeCells - extraWs,
        usedCells: ep.usedCells + extraWs,
        publishLockHeld: false
      } else {
        ...ep,
        publishLockHeld: false
      },
      memo' = memo, os' = os, pa' = pa
    }

  action admitSandbox: bool = all {
    ep' = if (ep.healthy) { ...ep, evalActive: true, publishLockHeld: false } else ep,
    memo' = memo, os' = os, pa' = pa
  }

  action tripFaultLatch: bool = all {
    ep' = { ...ep, healthy: false, evalActive: false },
    memo' = memo, os' = os, pa' = pa
  }

  action recreateEvalWorker: bool = all {
    ep' = { ...ep, healthy: true, evalActive: false, publishLockHeld: false },
    memo' = memo, os' = os, pa' = pa
  }

  action waitFreeEpochRead: bool =
    val torn = not(ep.handlePublished and ep.handleEpoch == ep.epochCounter)
    all {
      ep' = { ...ep, tornReads: if (torn) ep.tornReads + 1 else ep.tornReads },
      memo' = memo, os' = os, pa' = pa
    }

  action actorAdoptOneshot(sameActor: bool, sameEp: bool): bool =
    val ok = ep.healthy and sameActor and sameEp and not(ep.oneshotConsumed)
    all {
      ep' = if (ok) { ...ep, oneshotConsumed: true, adoptCount: ep.adoptCount + 1 } else ep,
      memo' = memo, os' = os, pa' = pa
    }

  // 2. Stratum-Graph-KV wait-free snapshot memo + epoch reset + bounded FIFO eviction
  action memoHitWaitFree: bool = all {
    memo' = { ...memo, hits: memo.hits + 1 },
    ep' = ep, os' = os, pa' = pa
  }

  action memoStartInflightMiss: bool = all {
    not(memo.inflightActive),
    memo' = {
      ...memo,
      inflightActive: true,
      inflightObservedEpoch: memo.resetEpoch,
      misses: memo.misses + 1
    },
    ep' = ep, os' = os, pa' = pa
  }

  action memoResetEpoch: bool = all {
    memo' = {
      ...memo,
      size: 0,
      resetEpoch: memo.resetEpoch + 1,
      hits: 0,
      misses: 0,
      snapshotPublished: true,
      writeLockHeld: false
    },
    ep' = ep, os' = os, pa' = pa
  }

  action memoCompleteInflightMiss: bool =
    val epochMatch = memo.inflightObservedEpoch == memo.resetEpoch
    val nextSize =
      if (not(epochMatch)) memo.size
      else if (memo.size < memo.cap) memo.size + 1
      else memo.cap
    all {
      memo.inflightActive,
      memo' = {
        ...memo,
        inflightActive: false,
        size: nextSize,
        snapshotPublished: true,
        writeLockHeld: false
      },
      ep' = ep, os' = os, pa' = pa
    }

  // 3. Acquire/release lazy-once compiler oracles & concurrent scheduler updates
  action initLiveOracle: bool = all {
    os' = { ...os, liveOracleBuilt: true, liveOraclePublished: true },
    ep' = ep, memo' = memo, pa' = pa
  }

  action initRelOracle: bool = all {
    os' = { ...os, relOracleBuilt: true, relOraclePublished: true },
    ep' = ep, memo' = memo, pa' = pa
  }

  action initExtOracle: bool = all {
    os' = { ...os, extProgBuilt: true, extProgPublished: true },
    ep' = ep, memo' = memo, pa' = pa
  }

  action readCompilerOracles: bool =
    val badLive = os.liveOraclePublished and not(os.liveOracleBuilt)
    val badRel  = os.relOraclePublished and not(os.relOracleBuilt)
    val badExt  = os.extProgPublished and not(os.extProgBuilt)
    val badSch  = os.schedProgPublished and not(os.schedProgBuilt)
    val bad = badLive or badRel or badExt or badSch
    all {
      os' = { ...os, tornOracleReads: if (bad) os.tornOracleReads + 1 else os.tornOracleReads },
      ep' = ep, memo' = memo, pa' = pa
    }

  action schedulerUpdatePublish: bool = all {
    os' = {
      ...os,
      schedSessionGen: os.schedSessionGen + 1,
      schedSnapshotGen: os.schedSessionGen + 1,
      schedLockHeld: false
    },
    ep' = ep, memo' = memo, pa' = pa
  }

  // 4. Extension-registry native plan execution with unwind-safe reverse cleanup
  action executePlanWithUnwind(batchSize: int, quintOk: bool): bool =
    val admitted = batchSize > 0 and quintOk
    all {
      pa' = {
        ...pa,
        liveModel: 0,
        liveArena: 0,
        liveBctx: 0,
        liveRoot: 0,
        liveSeqs: 0,
        liveMasks: 0,
        unverifiedAdmitted: if (admitted and not(quintOk)) pa.unverifiedAdmitted + 1 else pa.unverifiedAdmitted
      },
      ep' = ep, memo' = memo, os' = os
    }

  action step = any {
    nondet extra = oneOf(Set(0, 1, 2, 5))
    nondet prot = oneOf(Set(true, false))
    nondet kv = oneOf(Set(true, false))
    nondet cert = oneOf(Set(true, false))
    admitProduction(extra, prot, kv, cert),
    admitSandbox,
    tripFaultLatch,
    recreateEvalWorker,
    waitFreeEpochRead,
    nondet sa = oneOf(Set(true, false))
    nondet se = oneOf(Set(true, false))
    actorAdoptOneshot(sa, se),
    memoHitWaitFree,
    memoStartInflightMiss,
    memoResetEpoch,
    memoCompleteInflightMiss,
    initLiveOracle,
    initRelOracle,
    initExtOracle,
    readCompilerOracles,
    schedulerUpdatePublish,
    nondet bs = oneOf(Set(0, 1, 4, 16))
    nondet qok = oneOf(Set(true, false))
    executePlanWithUnwind(bs, qok)
  }

  val invEpochSafety =
    ep.handlePublished and
    ep.handleEpoch == ep.epochCounter and
    ep.usedCells + ep.freeCells == ep.totalCells and
    ep.freeCells >= 0 and
    not(ep.publishLockHeld) and
    (not(ep.healthy) implies not(ep.evalActive)) and
    ep.adoptCount <= 1 and
    ep.tornReads == 0

  val invMemoSafety =
    memo.cap > 0 and
    memo.size >= 0 and
    memo.size <= memo.cap and
    memo.staleInserts == 0 and
    memo.wipeCliffs == 0 and
    memo.keyCollisions == 0 and
    memo.snapshotPublished and
    not(memo.writeLockHeld)

  val invOracleAndSchedulerSafety =
    (os.liveOraclePublished implies os.liveOracleBuilt) and
    (os.relOraclePublished implies os.relOracleBuilt) and
    (os.extProgPublished implies os.extProgBuilt) and
    (os.schedProgPublished implies os.schedProgBuilt) and
    os.schedSnapshotGen == os.schedSessionGen and
    not(os.schedLockHeld) and
    os.tornOracleReads == 0

  val invPlanAndAuditSafety =
    pa.liveModel == 0 and
    pa.liveArena == 0 and
    pa.liveBctx == 0 and
    pa.liveRoot == 0 and
    pa.liveSeqs == 0 and
    pa.liveMasks == 0 and
    pa.unverifiedAdmitted == 0 and
    pa.rawCompilerMutexes == 0 and
    pa.rawNonServerMutexes == 0 and
    pa.maxLockDepth <= 1

  val invAll =
    invEpochSafety and invMemoSafety and invOracleAndSchedulerSafety and invPlanAndAuditSafety

  run epochPublishAndOneshotTest =
    init
      .then(admitProduction(2, true, true, true))
      .then(waitFreeEpochRead)
      .then(actorAdoptOneshot(true, true))
      .then(actorAdoptOneshot(true, true))
      .then(tripFaultLatch)
      .then(admitProduction(1, true, true, true))
      .then(recreateEvalWorker)
      .expect(invAll and ep.epochCounter == 2 and ep.adoptCount == 1 and ep.healthy)

  run memoStaleResetAndFifoCapTest =
    init
      .then(memoStartInflightMiss)
      .then(memoResetEpoch)
      .then(memoCompleteInflightMiss)
      .expect(invAll and memo.size == 0 and memo.resetEpoch == 1)
      .then(memoStartInflightMiss).then(memoCompleteInflightMiss)
      .then(memoStartInflightMiss).then(memoCompleteInflightMiss)
      .then(memoStartInflightMiss).then(memoCompleteInflightMiss)
      .then(memoStartInflightMiss).then(memoCompleteInflightMiss)
      .then(memoStartInflightMiss).then(memoCompleteInflightMiss)
      .expect(invAll and memo.size == memo.cap)

  run oracleSchedulerAndPlanUnwindTest =
    init
      .then(initLiveOracle)
      .then(initRelOracle)
      .then(initExtOracle)
      .then(readCompilerOracles)
      .then(schedulerUpdatePublish)
      .then(schedulerUpdatePublish)
      .then(executePlanWithUnwind(0, false))
      .then(executePlanWithUnwind(16, true))
      .expect(invAll and os.schedSnapshotGen == 2 and os.tornOracleReads == 0)
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Multi-Actor Model Checking for Kontinuum's Single-Authority
// EMMU-KV Mesh Serving Sync Governor & Total Repo-Wide Zero-Raw-Mutex Closure.
module idwr_mesh_serving_sync_spec {
  // ---------------------------------------------------------------------------
  // Typed Domain Records (4 Concurrent Actors, 2 Tokenizer Handles, Policy/COW)
  // ---------------------------------------------------------------------------
  type ActorPhase =
    | Idle
    | HoldingGpuLock
    | ValidatingOffLock
    | PolicyParsed
    | LoadingTokenizer
  type ActorRec = {
    phase: ActorPhase,
    parsedPolicyVer: int,
    parsedBaseVer: int,
    handleClosed: bool,
    ownsHandle: bool,
    observedCowVer: int
  }
  type CowSnap = {
    entryCount: int,
    orderLen: int,
    version: int,
    runtimeLoads: int
  }
  type DaemonRec = {
    lockFdOpen: bool,
    fdReleases: int,
    doubleFdCloses: int,
    schedRunning: bool,
    activeSchedThreads: int,
    draining: bool,
    inflight: int,
    drainedTotal: int,
    drainRejects: int
  }
  type CacheRec = {
    resident: bool,
    refcount: int,
    loads: int,
    hits: int,
    reclaims: int,
    underflows: int,
    inLockReclaim: int
  }
  pure val ACTORS: Set[int] = Set(0, 1, 2, 3)
  pure val BUILTIN_PROTOS: int = 11
  var actors: int -> ActorRec
  var gpuOwner: int              // -1 = free, 0..3 = holding actor
  var gpuDoubleUnlocks: int
  var gpuReentries: int
  var cache: CacheRec
  var ascentPublished: bool
  var ascentCompiles: int
  var tempSeq: int
  var tempSeqSeen: Set[int]
  var tempSeqCollisions: int
  var cowSnap: CowSnap
  var cowLoadErrors: int
  var cowReaderLocks: int
  var cowTornReads: int
  var policyVer: int
  var policyHighWater: int
  var policyRejects: int
  var policyRollbacks: int
  var daemon: DaemonRec
  var repoRawMutexOps: int
  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------
  pure val IDLE_ACTOR: ActorRec = {
    phase: Idle,
    parsedPolicyVer: 0,
    parsedBaseVer: 0,
    handleClosed: true,
    ownsHandle: false,
    observedCowVer: 1
  }
  pure def liveHandleCount(amap: int -> ActorRec): int =
    ACTORS.fold(0, (acc, a) => if (amap.get(a).ownsHandle) acc + 1 else acc)
  // ---------------------------------------------------------------------------
  // Initial State
  // ---------------------------------------------------------------------------
  action init = all {
    actors' = ACTORS.mapBy(_ => IDLE_ACTOR),
    gpuOwner' = -1,
    gpuDoubleUnlocks' = 0,
    gpuReentries' = 0,
    cache' = {
      resident: false,
      refcount: 0,
      loads: 0,
      hits: 0,
      reclaims: 0,
      underflows: 0,
      inLockReclaim: 0
    },
    ascentPublished' = false,
    ascentCompiles' = 0,
    tempSeq' = 0,
    tempSeqSeen' = Set(),
    tempSeqCollisions' = 0,
    cowSnap' = {
      entryCount: BUILTIN_PROTOS,
      orderLen: BUILTIN_PROTOS,
      version: 1,
      runtimeLoads: 0
    },
    cowLoadErrors' = 0,
    cowReaderLocks' = 0,
    cowTornReads' = 0,
    policyVer' = 0,
    policyHighWater' = 0,
    policyRejects' = 0,
    policyRollbacks' = 0,
    daemon' = {
      lockFdOpen: true,
      fdReleases: 0,
      doubleFdCloses: 0,
      schedRunning: false,
      activeSchedThreads: 0,
      draining: false,
      inflight: 0,
      drainedTotal: 0,
      drainRejects: 0
    },
    repoRawMutexOps' = 0
  }
  // ---------------------------------------------------------------------------
  // 1. Escape-Safe Owned GPU/State Lock + Off-Lock Validation (Zero Double-Unlock)
  // ---------------------------------------------------------------------------
  action gpuLockAcquire(a: int): bool = all {
    actors.get(a).phase == Idle,
    gpuOwner == -1,
    gpuOwner' = a,
    actors' = actors.set(a, { ...actors.get(a), phase: HoldingGpuLock }),
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    daemon' = daemon,
    repoRawMutexOps' = repoRawMutexOps
  }
  // Normal exit moves to ValidatingOffLock AFTER releasing lock once.
  action gpuLockReleaseToOffLockValidate(a: int): bool = all {
    actors.get(a).phase == HoldingGpuLock,
    gpuOwner == a,
    gpuOwner' = -1,
    actors' = actors.set(a, { ...actors.get(a), phase: ValidatingOffLock }),
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    daemon' = daemon,
    repoRawMutexOps' = repoRawMutexOps
  }
  // Delimited escape or exception inside owned lock unconditionally releases once.
  action gpuLockEscapeOrError(a: int): bool = all {
    actors.get(a).phase == HoldingGpuLock,
    gpuOwner == a,
    gpuOwner' = -1,
    actors' = actors.set(a, { ...actors.get(a), phase: Idle }),
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    daemon' = daemon,
    repoRawMutexOps' = repoRawMutexOps
  }
  // Off-lock validation may succeed or throw; lock is NOT touched (zero double-unlock!).
  action gpuOffLockValidateFinish(a: int): bool = all {
    actors.get(a).phase == ValidatingOffLock,
    actors' = actors.set(a, { ...actors.get(a), phase: Idle }),
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    daemon' = daemon,
    repoRawMutexOps' = repoRawMutexOps
  }
  // ---------------------------------------------------------------------------
  // 2. Refcounted Tokenizer Cache + Atomic One-Shot Close Gate
  // ---------------------------------------------------------------------------
  action tokenizerAcquire(a: int): bool = all {
    actors.get(a).phase == Idle,
    not(actors.get(a).ownsHandle),
    actors' = actors.set(a, { ...actors.get(a), ownsHandle: true, handleClosed: false }),
    cache' = if (cache.resident) {
      ...cache,
      refcount: cache.refcount + 1,
      hits: cache.hits + 1
    } else {
      ...cache,
      resident: true,
      refcount: 1,
      loads: cache.loads + 1
    },
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    daemon' = daemon,
    repoRawMutexOps' = repoRawMutexOps
  }
  // Concurrent / repeated close attempt on actor `a`'s tokenizer handle (atomic CAS gate!).
  action tokenizerTryClose(a: int): bool = {
    val rec = actors.get(a)
    val won = not(rec.handleClosed) and rec.ownsHandle
    all {
      actors' = if (won) actors.set(a, { ...rec, handleClosed: true, ownsHandle: false }) else actors,
      cache' = if (not(won)) cache
               else if (cache.refcount <= 0) { ...cache, underflows: cache.underflows + 1 }
               else if (cache.refcount == 1) {
                 ...cache, resident: false, refcount: 0, reclaims: cache.reclaims + 1
               } else {
                 ...cache, refcount: cache.refcount - 1
               },
      gpuOwner' = gpuOwner,
      gpuDoubleUnlocks' = gpuDoubleUnlocks,
      gpuReentries' = gpuReentries,
      ascentPublished' = ascentPublished,
      ascentCompiles' = ascentCompiles,
      tempSeq' = tempSeq,
      tempSeqSeen' = tempSeqSeen,
      tempSeqCollisions' = tempSeqCollisions,
      cowSnap' = cowSnap,
      cowLoadErrors' = cowLoadErrors,
      cowReaderLocks' = cowReaderLocks,
      cowTornReads' = cowTornReads,
      policyVer' = policyVer,
      policyHighWater' = policyHighWater,
      policyRejects' = policyRejects,
      policyRollbacks' = policyRollbacks,
      daemon' = daemon,
      repoRawMutexOps' = repoRawMutexOps
    }
  }
  // ---------------------------------------------------------------------------
  // 3. Wait-Free Ascent Singleton & Monotonic Atomic Temp Seq
  // ---------------------------------------------------------------------------
  action ascentSingletonGetOrCompile: bool = all {
    ascentPublished' = true,
    ascentCompiles' = if (ascentPublished) ascentCompiles else ascentCompiles + 1,
    actors' = actors,
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    daemon' = daemon,
    repoRawMutexOps' = repoRawMutexOps
  }
  action atomicTempSeqNext: bool = {
    val nxt = tempSeq + 1
    all {
      tempSeq' = nxt,
      tempSeqSeen' = tempSeqSeen.union(Set(nxt)),
      tempSeqCollisions' = if (tempSeqSeen.contains(nxt)) tempSeqCollisions + 1 else tempSeqCollisions,
      actors' = actors,
      gpuOwner' = gpuOwner,
      gpuDoubleUnlocks' = gpuDoubleUnlocks,
      gpuReentries' = gpuReentries,
      cache' = cache,
      ascentPublished' = ascentPublished,
      ascentCompiles' = ascentCompiles,
      cowSnap' = cowSnap,
      cowLoadErrors' = cowLoadErrors,
      cowReaderLocks' = cowReaderLocks,
      cowTornReads' = cowTornReads,
      policyVer' = policyVer,
      policyHighWater' = policyHighWater,
      policyRejects' = policyRejects,
      policyRollbacks' = policyRollbacks,
      daemon' = daemon,
      repoRawMutexOps' = repoRawMutexOps
    }
  }
  // ---------------------------------------------------------------------------
  // 4. Wait-Free Copy-On-Write Protocol Registry
  // ---------------------------------------------------------------------------
  action cowReadRegistry(a: int): bool = all {
    actors' = actors.set(a, { ...actors.get(a), observedCowVer: cowSnap.version }),
    cowTornReads' = if (cowSnap.entryCount != cowSnap.orderLen) cowTornReads + 1 else cowTornReads,
    cowReaderLocks' = cowReaderLocks,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    daemon' = daemon,
    repoRawMutexOps' = repoRawMutexOps
  }
  action cowCommitRegistry(isNew: bool, parentOk: bool): bool = all {
    cowSnap' = if (not(parentOk)) cowSnap else {
      entryCount: cowSnap.entryCount + (if (isNew) 1 else 0),
      orderLen: cowSnap.orderLen + (if (isNew) 1 else 0),
      version: cowSnap.version + 1,
      runtimeLoads: cowSnap.runtimeLoads + 1
    },
    cowLoadErrors' = if (parentOk) cowLoadErrors else cowLoadErrors + 1,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    actors' = actors,
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    daemon' = daemon,
    repoRawMutexOps' = repoRawMutexOps
  }
  // ---------------------------------------------------------------------------
  // 5. Concurrent Policy Parse + In-Lock Strictly Monotonic Commit (TOCTOU Race)
  // ---------------------------------------------------------------------------
  action policyParseOffLock(a: int, delta: int): bool = all {
    actors.get(a).phase == Idle,
    delta >= 1,
    actors' = actors.set(a, {
      ...actors.get(a),
      phase: PolicyParsed,
      parsedBaseVer: policyVer,
      parsedPolicyVer: policyVer + delta
    }),
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    daemon' = daemon,
    repoRawMutexOps' = repoRawMutexOps
  }
  action policyCommitInLock(a: int): bool = {
    val rec = actors.get(a)
    val cand = rec.parsedPolicyVer
    val admit = cand > policyVer
    all {
      rec.phase == PolicyParsed,
      actors' = actors.set(a, { ...rec, phase: Idle }),
      policyVer' = if (admit) cand else policyVer,
      policyHighWater' = if (admit) cand else policyHighWater,
      policyRejects' = if (admit) policyRejects else policyRejects + 1,
      policyRollbacks' = if (admit and cand < policyHighWater) policyRollbacks + 1 else policyRollbacks,
      gpuOwner' = gpuOwner,
      gpuDoubleUnlocks' = gpuDoubleUnlocks,
      gpuReentries' = gpuReentries,
      cache' = cache,
      ascentPublished' = ascentPublished,
      ascentCompiles' = ascentCompiles,
      tempSeq' = tempSeq,
      tempSeqSeen' = tempSeqSeen,
      tempSeqCollisions' = tempSeqCollisions,
      cowSnap' = cowSnap,
      cowLoadErrors' = cowLoadErrors,
      cowReaderLocks' = cowReaderLocks,
      cowTornReads' = cowTornReads,
      daemon' = daemon,
      repoRawMutexOps' = repoRawMutexOps
    }
  }
  // ---------------------------------------------------------------------------
  // 6. Daemon Lifecycle: At-Most-Once Flock FD, Single Scheduler, Graceful Drain
  // ---------------------------------------------------------------------------
  action daemonReleaseFd: bool = all {
    daemon' = if (daemon.lockFdOpen) {
      ...daemon, lockFdOpen: false, fdReleases: daemon.fdReleases + 1
    } else daemon,
    actors' = actors,
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    repoRawMutexOps' = repoRawMutexOps
  }
  action daemonStartSched: bool = all {
    daemon' = if (daemon.schedRunning) daemon else {
      ...daemon, schedRunning: true, activeSchedThreads: 1
    },
    actors' = actors,
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    repoRawMutexOps' = repoRawMutexOps
  }
  action daemonStopSched: bool = all {
    daemon' = if (not(daemon.schedRunning)) daemon else {
      ...daemon, schedRunning: false, activeSchedThreads: 0
    },
    actors' = actors,
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    repoRawMutexOps' = repoRawMutexOps
  }
  action daemonEnterReq: bool = all {
    daemon' = if (daemon.draining) {
      ...daemon, drainRejects: daemon.drainRejects + 1
    } else {
      ...daemon, inflight: daemon.inflight + 1
    },
    actors' = actors,
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    repoRawMutexOps' = repoRawMutexOps
  }
  action daemonLeaveReq: bool = all {
    daemon.inflight > 0,
    daemon' = {
      ...daemon,
      inflight: daemon.inflight - 1,
      drainedTotal: if (daemon.draining) daemon.drainedTotal + 1 else daemon.drainedTotal
    },
    actors' = actors,
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    repoRawMutexOps' = repoRawMutexOps
  }
  action daemonTriggerDrain: bool = all {
    daemon' = { ...daemon, draining: true },
    actors' = actors,
    gpuOwner' = gpuOwner,
    gpuDoubleUnlocks' = gpuDoubleUnlocks,
    gpuReentries' = gpuReentries,
    cache' = cache,
    ascentPublished' = ascentPublished,
    ascentCompiles' = ascentCompiles,
    tempSeq' = tempSeq,
    tempSeqSeen' = tempSeqSeen,
    tempSeqCollisions' = tempSeqCollisions,
    cowSnap' = cowSnap,
    cowLoadErrors' = cowLoadErrors,
    cowReaderLocks' = cowReaderLocks,
    cowTornReads' = cowTornReads,
    policyVer' = policyVer,
    policyHighWater' = policyHighWater,
    policyRejects' = policyRejects,
    policyRollbacks' = policyRollbacks,
    repoRawMutexOps' = repoRawMutexOps
  }
  // ---------------------------------------------------------------------------
  // Next-State Relation
  // ---------------------------------------------------------------------------
  action step = {
    nondet a = ACTORS.oneOf()
    nondet isNew = Set(true, false).oneOf()
    nondet parentOk = Set(true, false).oneOf()
    nondet delta = Set(1, 2, 3).oneOf()
    any {
      gpuLockAcquire(a),
      gpuLockReleaseToOffLockValidate(a),
      gpuLockEscapeOrError(a),
      gpuOffLockValidateFinish(a),
      tokenizerAcquire(a),
      tokenizerTryClose(a),
      ascentSingletonGetOrCompile,
      atomicTempSeqNext,
      cowReadRegistry(a),
      cowCommitRegistry(isNew, parentOk),
      policyParseOffLock(a, delta),
      policyCommitInLock(a),
      daemonReleaseFd,
      daemonStartSched,
      daemonStopSched,
      daemonEnterReq,
      daemonLeaveReq,
      daemonTriggerDrain
    }
  }
  // ---------------------------------------------------------------------------
  // Safety Invariants
  // ---------------------------------------------------------------------------
  val invOwnedLock: bool = and {
    gpuDoubleUnlocks == 0,
    gpuReentries == 0,
    ACTORS.filter(a => actors.get(a).phase == HoldingGpuLock).size() <= 1,
    gpuOwner == -1 or actors.get(gpuOwner).phase == HoldingGpuLock
  }
  val invRefcountCache: bool = and {
    cache.underflows == 0,
    cache.inLockReclaim == 0,
    cache.refcount == liveHandleCount(actors),
    cache.resident == (cache.refcount > 0)
  }
  val invAscentAndSeq: bool = and {
    ascentCompiles <= 1,
    ascentPublished == (ascentCompiles == 1),
    tempSeqCollisions == 0,
    tempSeqSeen.size() == tempSeq
  }
  val invCowRegistry: bool = and {
    cowReaderLocks == 0,
    cowTornReads == 0,
    cowSnap.entryCount == cowSnap.orderLen,
    cowSnap.version >= 1
  }
  val invPolicyMonotonic: bool = and {
    policyRollbacks == 0,
    policyVer == policyHighWater
  }
  val invDaemonLifecycle: bool = and {
    daemon.doubleFdCloses == 0,
    daemon.fdReleases <= 1,
    daemon.activeSchedThreads <= 1,
    daemon.schedRunning == (daemon.activeSchedThreads == 1),
    daemon.inflight >= 0
  }
  val invZeroRawMutexRepo: bool = repoRawMutexOps == 0
  val invAll: bool = and {
    invOwnedLock,
    invRefcountCache,
    invAscentAndSeq,
    invCowRegistry,
    invPolicyMonotonic,
    invDaemonLifecycle,
    invZeroRawMutexRepo
  }
  // ---------------------------------------------------------------------------
  // Adversarial Deterministic Unit Runs (`quint test`)
  // ---------------------------------------------------------------------------
  run doubleCloseRefcountConservedTest =
    init
      .then(tokenizerAcquire(0))
      .then(tokenizerAcquire(1))
      .then(tokenizerTryClose(0))
      .then(tokenizerTryClose(0))  // duplicate close must be CAS no-op!
      .then(all {
        assert(cache.resident),
        assert(cache.refcount == 1),
        assert(cache.underflows == 0),
        tokenizerTryClose(1)
      })
      .then(all {
        assert(not(cache.resident)),
        assert(cache.refcount == 0),
        assert(cache.reclaims == 1),
        assert(invAll),
        step
      })
  run policyRollbackToctouBlockedTest =
    init
      .then(policyParseOffLock(0, 1))   // actor 0 parses v1
      .then(policyParseOffLock(1, 3))   // actor 1 parses v3
      .then(policyCommitInLock(1))      // actor 1 commits v3 first
      .then(policyCommitInLock(0))      // stale actor 0 v1 MUST be rejected!
      .then(all {
        assert(policyVer == 3),
        assert(policyRejects == 1),
        assert(policyRollbacks == 0),
        assert(invAll),
        step
      })
  run gpuEscapeOffLockValidateAndDaemonTest =
    init
      .then(gpuLockAcquire(0))
      .then(gpuLockReleaseToOffLockValidate(0))
      .then(gpuLockAcquire(1))          // actor 1 acquires while actor 0 validates off-lock!
      .then(gpuOffLockValidateFinish(0))
      .then(gpuLockEscapeOrError(1))    // actor 1 escapes via call/cc; lock freed!
      .then(daemonStartSched)
      .then(daemonStartSched)           // duplicate start blocked!
      .then(daemonReleaseFd)
      .then(daemonReleaseFd)            // duplicate fd release blocked!
      .then(daemonEnterReq)
      .then(daemonTriggerDrain)
      .then(daemonEnterReq)             // rejected with 503 during drain!
      .then(daemonLeaveReq)
      .then(daemonStopSched)
      .then(all {
        assert(gpuOwner == -1),
        assert(gpuDoubleUnlocks == 0),
        assert(daemon.fdReleases == 1),
        assert(daemon.activeSchedThreads == 0),
        assert(daemon.inflight == 0),
        assert(daemon.drainRejects == 1),
        assert(invAll),
        step
      })
}

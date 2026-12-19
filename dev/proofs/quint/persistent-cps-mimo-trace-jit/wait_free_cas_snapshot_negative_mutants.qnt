// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & 6 Surgical Negative Mutants for Wait-Free
// CAS-COW Snapshots and SpinLock-Free Core Planes
// (`dev/proofs/quint/persistent-cps-mimo-trace-jit/wait_free_cas_snapshot_negative_mutants.qnt`).
//
// Strictly complements Lean 4 `WaitFreeCasSnapshotSpinlockFreeSafety.lean`:
//   - Lean 4 proves unbounded universal algebraic & C4-MOP safety.
//   - Quint exhaustively simulates multi-thread read-compute-CAS interleavings
//     and verifies 6/6 surgical concurrency bug injections trigger `[violation]`.

module wait_free_cas_snapshot_core {
  // Fault-injection flags (all false in positive model; each mutant flips 1)
  const MUT_EPOCH_BLIND_SET : bool
  const MUT_SCOPE_NON_ATOMIC_DRAIN : bool
  const MUT_CATALOG_BLIND_INSTALL : bool
  const MUT_CAS_PRE_CLEAR_RESURRECT : bool
  const MUT_UNBOUNDED_CACHE : bool
  const MUT_COLD_INIT_BLIND_SET : bool

  // Bounded domain constants
  pure val CACHE_CAP : int = 2
  pure val THREADS : Set[int] = Set(1, 2)
  pure val KEYS : Set[int] = Set(1, 2, 3)

  // 1. CLOS epoch table (`std/protocols/types.ss` `%clos-epoch-table-box`)
  // Maps key -> winning boxId (0 means absent)
  var epochMap : int -> int
  var nextBoxId : int
  // Per-thread in-flight cold registration: (pendingKey, allocatedBoxId)
  var epochPendingKey : int -> int
  var epochPendingBox : int -> int
  // Per-thread observed boxId for key 1 (must agree across all threads!)
  var epochObsKey1 : int -> int

  // 2. GPU buffer scope (`std/contracts/gpu-tape-capability.ss` `gpu-cap-buf-scope`)
  var scopeLiveIds : Set[int]
  var nextBufId : int
  var scopeFreedCount : int -> int
  // For non-atomic drain mutant: snapshot read before clear
  var drainStagedIds : int -> Set[int]

  // 3. Tile engine catalog (`kernel/tile-schedule/tile-dispatch-solver.ss`)
  var catalogExtraDescs : Set[int]
  var nextDescId : int
  // 0 = unbuilt; >0 = snapshot size of extraDescs when index was built
  var catalogIndexBuiltSize : int
  // Thread 1 in-flight index build snapshot size (-1 = idle)
  var builderSnapSize : int

  // 4. Tile-op CAS generation (`tile-op-spec-frontend.ss` `+tile-op-cas-box+`)
  var casGen : int
  var casEntriesGen : Set[int]
  // Thread 1 in-flight synthesis captured generation (-1 = idle)
  var synthSnapGen : int

  // 5. Bounded cache (`profiles/platforms/funcs.ss` & CAKE report cache)
  var boundedCache : Set[int]

  // 6. CAS-once singleton (`runtime/residency/features/crucible-cadence/stage.ss`)
  // 0 = uninit, 100+ = explicit install, 1..99 = cold init
  var coordVal : int
  var coordInstalled : int
  var coldCand : int

  action init = all {
    epochMap' = Map(1 -> 0, 2 -> 0, 3 -> 0),
    nextBoxId' = 1,
    epochPendingKey' = Map(1 -> 0, 2 -> 0),
    epochPendingBox' = Map(1 -> 0, 2 -> 0),
    epochObsKey1' = Map(1 -> 0, 2 -> 0),
    scopeLiveIds' = Set(),
    nextBufId' = 1,
    scopeFreedCount' = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0),
    drainStagedIds' = Map(1 -> Set(), 2 -> Set()),
    catalogExtraDescs' = Set(),
    nextDescId' = 1,
    catalogIndexBuiltSize' = 0,
    builderSnapSize' = -1,
    casGen' = 1,
    casEntriesGen' = Set(),
    synthSnapGen' = -1,
    boundedCache' = Set(),
    coordVal' = 0,
    coordInstalled' = 0,
    coldCand' = 0,
  }

  // --- Subsystem 1: CLOS epoch box cold-start race ---
  action epochBeginCold(t: int, k: int) : bool = all {
    t.in(THREADS),
    k.in(KEYS),
    epochPendingKey.get(t) == 0,
    epochMap.get(k) == 0,
    nextBoxId <= 6,
    epochPendingKey' = epochPendingKey.set(t, k),
    epochPendingBox' = epochPendingBox.set(t, nextBoxId),
    nextBoxId' = nextBoxId + 1,
    epochMap' = epochMap,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  action epochFinishCold(t: int) : bool = {
    val k = epochPendingKey.get(t)
    val b = epochPendingBox.get(t)
    val cur = if (k == 0) 0 else epochMap.get(k)
    val winBox =
      if (MUT_EPOCH_BLIND_SET) b
      else if (cur == 0) b else cur
    val nextMap =
      if (MUT_EPOCH_BLIND_SET) epochMap.set(k, b)
      else if (cur == 0) epochMap.set(k, b) else epochMap
    all {
      t.in(THREADS),
      k != 0,
      epochMap' = nextMap,
      epochObsKey1' = if (k == 1) epochObsKey1.set(t, winBox) else epochObsKey1,
      epochPendingKey' = epochPendingKey.set(t, 0),
      epochPendingBox' = epochPendingBox.set(t, 0),
      nextBoxId' = nextBoxId,
      scopeLiveIds' = scopeLiveIds,
      nextBufId' = nextBufId,
      scopeFreedCount' = scopeFreedCount,
      drainStagedIds' = drainStagedIds,
      catalogExtraDescs' = catalogExtraDescs,
      nextDescId' = nextDescId,
      catalogIndexBuiltSize' = catalogIndexBuiltSize,
      builderSnapSize' = builderSnapSize,
      casGen' = casGen,
      casEntriesGen' = casEntriesGen,
      synthSnapGen' = synthSnapGen,
      boundedCache' = boundedCache,
      coordVal' = coordVal,
      coordInstalled' = coordInstalled,
      coldCand' = coldCand,
    }
  }

  // --- Subsystem 2: GPU scope track & single-shot drain ---
  action scopeTrack : bool = all {
    nextBufId <= 4,
    scopeLiveIds' = scopeLiveIds.union(Set(nextBufId)),
    nextBufId' = nextBufId + 1,
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  action scopeDrainBegin(t: int) : bool = all {
    t.in(THREADS),
    drainStagedIds.get(t) == Set(),
    scopeLiveIds != Set(),
    drainStagedIds' = drainStagedIds.set(t, scopeLiveIds),
    // Atomic swap clears immediately; mutant leaves scopeLiveIds uncleared!
    scopeLiveIds' = if (MUT_SCOPE_NON_ATOMIC_DRAIN) scopeLiveIds else Set(),
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  action scopeDrainCommit(t: int) : bool = {
    val batch = drainStagedIds.get(t)
    all {
      t.in(THREADS),
      batch != Set(),
      scopeFreedCount' =
        Set(1, 2, 3, 4).mapBy(id =>
          scopeFreedCount.get(id) + (if (batch.contains(id)) 1 else 0)
        ),
      drainStagedIds' = drainStagedIds.set(t, Set()),
      scopeLiveIds' = if (MUT_SCOPE_NON_ATOMIC_DRAIN) Set() else scopeLiveIds,
      epochMap' = epochMap,
      nextBoxId' = nextBoxId,
      epochPendingKey' = epochPendingKey,
      epochPendingBox' = epochPendingBox,
      epochObsKey1' = epochObsKey1,
      nextBufId' = nextBufId,
      catalogExtraDescs' = catalogExtraDescs,
      nextDescId' = nextDescId,
      catalogIndexBuiltSize' = catalogIndexBuiltSize,
      builderSnapSize' = builderSnapSize,
      casGen' = casGen,
      casEntriesGen' = casEntriesGen,
      synthSnapGen' = synthSnapGen,
      boundedCache' = boundedCache,
      coordVal' = coordVal,
      coordInstalled' = coordInstalled,
      coldCand' = coldCand,
    }
  }

  // --- Subsystem 3: Tile engine catalog index build vs concurrent register ---
  action catalogBeginIndexBuild : bool = all {
    builderSnapSize == -1,
    catalogIndexBuiltSize == 0,
    catalogExtraDescs.size() > 0,
    builderSnapSize' = catalogExtraDescs.size(),
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  action catalogRegisterDesc : bool = all {
    nextDescId <= 4,
    catalogExtraDescs' = catalogExtraDescs.union(Set(nextDescId)),
    nextDescId' = nextDescId + 1,
    catalogIndexBuiltSize' = 0,
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  action catalogFinishIndexBuild : bool = all {
    builderSnapSize >= 0,
    catalogIndexBuiltSize' =
      if (MUT_CATALOG_BLIND_INSTALL) builderSnapSize
      else if (catalogExtraDescs.size() == builderSnapSize) builderSnapSize
      else catalogIndexBuiltSize,
    builderSnapSize' = -1,
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  // --- Subsystem 4: Tile-op CAS generation insert vs clear ---
  action casBeginSynth : bool = all {
    synthSnapGen == -1,
    synthSnapGen' = casGen,
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  action casClear : bool = all {
    casGen < 5,
    casGen' = casGen + 1,
    casEntriesGen' = Set(),
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  action casFinishSynth : bool = all {
    synthSnapGen >= 1,
    casEntriesGen' =
      if (MUT_CAS_PRE_CLEAR_RESURRECT) casEntriesGen.union(Set(synthSnapGen))
      else if (casGen == synthSnapGen) casEntriesGen.union(Set(synthSnapGen))
      else casEntriesGen,
    synthSnapGen' = -1,
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  // --- Subsystem 5: Bounded CAS-COW cache ---
  action boundedCachePut(k: int) : bool = all {
    k.in(KEYS),
    boundedCache' =
      if (MUT_UNBOUNDED_CACHE) boundedCache.union(Set(k))
      else if (boundedCache.size() >= CACHE_CAP) Set(k)
      else boundedCache.union(Set(k)),
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
    coldCand' = coldCand,
  }

  // --- Subsystem 6: CAS-once singleton vs explicit install ---
  action coordBeginCold : bool = all {
    coordVal == 0,
    coldCand == 0,
    coldCand' = 1,
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coordVal' = coordVal,
    coordInstalled' = coordInstalled,
  }

  action coordExplicitInstall : bool = all {
    coordInstalled == 0,
    coordInstalled' = 100,
    coordVal' = 100,
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coldCand' = coldCand,
  }

  action coordFinishCold : bool = all {
    coldCand != 0,
    coordVal' =
      if (MUT_COLD_INIT_BLIND_SET) coldCand
      else if (coordVal == 0) coldCand
      else coordVal,
    coldCand' = 0,
    epochMap' = epochMap,
    nextBoxId' = nextBoxId,
    epochPendingKey' = epochPendingKey,
    epochPendingBox' = epochPendingBox,
    epochObsKey1' = epochObsKey1,
    scopeLiveIds' = scopeLiveIds,
    nextBufId' = nextBufId,
    scopeFreedCount' = scopeFreedCount,
    drainStagedIds' = drainStagedIds,
    catalogExtraDescs' = catalogExtraDescs,
    nextDescId' = nextDescId,
    catalogIndexBuiltSize' = catalogIndexBuiltSize,
    builderSnapSize' = builderSnapSize,
    casGen' = casGen,
    casEntriesGen' = casEntriesGen,
    synthSnapGen' = synthSnapGen,
    boundedCache' = boundedCache,
    coordInstalled' = coordInstalled,
  }

  action step = any {
    nondet t = THREADS.oneOf()
    nondet k = KEYS.oneOf()
    epochBeginCold(t, k),
    nondet t = THREADS.oneOf()
    epochFinishCold(t),
    scopeTrack,
    nondet t = THREADS.oneOf()
    scopeDrainBegin(t),
    nondet t = THREADS.oneOf()
    scopeDrainCommit(t),
    catalogRegisterDesc,
    catalogBeginIndexBuild,
    catalogFinishIndexBuild,
    casBeginSynth,
    casClear,
    casFinishSynth,
    nondet k = KEYS.oneOf()
    boundedCachePut(k),
    coordBeginCold,
    coordExplicitInstall,
    coordFinishCold,
  }

  // --- Safety Invariants ---
  val invEpochBoxSingleIdentity : bool =
    val o1 = epochObsKey1.get(1)
    val o2 = epochObsKey1.get(2)
    (o1 == 0 or o2 == 0 or o1 == o2)

  val invScopeZeroDoubleFree : bool =
    Set(1, 2, 3, 4).forall(id => scopeFreedCount.get(id) <= 1)

  val invCatalogIndexCoherent : bool =
    catalogIndexBuiltSize == 0 or catalogIndexBuiltSize == catalogExtraDescs.size()

  val invNoPreClearResurrection : bool =
    casEntriesGen.forall(g => g == casGen)

  val invBoundedCacheCap : bool =
    boundedCache.size() <= CACHE_CAP

  val invInstallNotClobberedByColdInit : bool =
    coordInstalled == 0 or coordVal == coordInstalled

  val invAll : bool = and {
    invEpochBoxSingleIdentity,
    invScopeZeroDoubleFree,
    invCatalogIndexCoherent,
    invNoPreClearResurrection,
    invBoundedCacheCap,
    invInstallNotClobberedByColdInit,
  }
}

module wait_free_cas_snapshot_positive {
  import wait_free_cas_snapshot_core(
    MUT_EPOCH_BLIND_SET = false,
    MUT_SCOPE_NON_ATOMIC_DRAIN = false,
    MUT_CATALOG_BLIND_INSTALL = false,
    MUT_CAS_PRE_CLEAR_RESURRECT = false,
    MUT_UNBOUNDED_CACHE = false,
    MUT_COLD_INIT_BLIND_SET = false
  ).*

  run positiveEndToEndTest =
    init
      .then(epochBeginCold(1, 1))
      .then(epochBeginCold(2, 1))
      .then(epochFinishCold(1))
      .then(epochFinishCold(2))
      .then(scopeTrack)
      .then(scopeDrainBegin(1))
      .then(scopeDrainCommit(1))
      .then(catalogRegisterDesc)
      .then(catalogBeginIndexBuild)
      .then(catalogRegisterDesc)
      .then(catalogFinishIndexBuild)
      .then(casBeginSynth)
      .then(casClear)
      .then(casFinishSynth)
      .then(boundedCachePut(1))
      .then(boundedCachePut(2))
      .then(boundedCachePut(3))
      .then(coordBeginCold)
      .then(coordExplicitInstall)
      .then(coordFinishCold)
      .expect(invAll)
}

module neg_mutant_1_epoch_blind_overwrite {
  import wait_free_cas_snapshot_core(
    MUT_EPOCH_BLIND_SET = true,
    MUT_SCOPE_NON_ATOMIC_DRAIN = false,
    MUT_CATALOG_BLIND_INSTALL = false,
    MUT_CAS_PRE_CLEAR_RESURRECT = false,
    MUT_UNBOUNDED_CACHE = false,
    MUT_COLD_INIT_BLIND_SET = false
  ).*
}

module neg_mutant_2_scope_non_atomic_drain {
  import wait_free_cas_snapshot_core(
    MUT_EPOCH_BLIND_SET = false,
    MUT_SCOPE_NON_ATOMIC_DRAIN = true,
    MUT_CATALOG_BLIND_INSTALL = false,
    MUT_CAS_PRE_CLEAR_RESURRECT = false,
    MUT_UNBOUNDED_CACHE = false,
    MUT_COLD_INIT_BLIND_SET = false
  ).*
}

module neg_mutant_3_catalog_blind_index_install {
  import wait_free_cas_snapshot_core(
    MUT_EPOCH_BLIND_SET = false,
    MUT_SCOPE_NON_ATOMIC_DRAIN = false,
    MUT_CATALOG_BLIND_INSTALL = true,
    MUT_CAS_PRE_CLEAR_RESURRECT = false,
    MUT_UNBOUNDED_CACHE = false,
    MUT_COLD_INIT_BLIND_SET = false
  ).*
}

module neg_mutant_4_cas_blind_post_clear_write {
  import wait_free_cas_snapshot_core(
    MUT_EPOCH_BLIND_SET = false,
    MUT_SCOPE_NON_ATOMIC_DRAIN = false,
    MUT_CATALOG_BLIND_INSTALL = false,
    MUT_CAS_PRE_CLEAR_RESURRECT = true,
    MUT_UNBOUNDED_CACHE = false,
    MUT_COLD_INIT_BLIND_SET = false
  ).*
}

module neg_mutant_5_unbounded_cache_insert {
  import wait_free_cas_snapshot_core(
    MUT_EPOCH_BLIND_SET = false,
    MUT_SCOPE_NON_ATOMIC_DRAIN = false,
    MUT_CATALOG_BLIND_INSTALL = false,
    MUT_CAS_PRE_CLEAR_RESURRECT = false,
    MUT_UNBOUNDED_CACHE = true,
    MUT_COLD_INIT_BLIND_SET = false
  ).*
}

module neg_mutant_6_cold_init_blind_set {
  import wait_free_cas_snapshot_core(
    MUT_EPOCH_BLIND_SET = false,
    MUT_SCOPE_NON_ATOMIC_DRAIN = false,
    MUT_CATALOG_BLIND_INSTALL = false,
    MUT_CAS_PRE_CLEAR_RESURRECT = false,
    MUT_UNBOUNDED_CACHE = false,
    MUT_COLD_INIT_BLIND_SET = true
  ).*
}

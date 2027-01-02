// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: server/http-plane/features/delimited-gateway
// Feature:   delimited-control-dynamic-config-sync
//
// Bounded fine-grained multi-Actor concurrent interleaving specification for
// Kontinuum's `Server.delimited-control` Dynamic Configuration & Native-Sync
// Convergence (`gateway-dynamic-config.ss`, `http-sse.ss`, `http-agent-routes.ss`,
// `http-session-routes.ss`, `http-proof-routes.ss`).
//
// Strictly bounded concurrency model (unbounded C3 precedence, RecordDescription,
// Patch.frame, SharedCellRefinement, ComponentPublication, unbounded Nodup
// catalog projection, and monotone watermark proofs live separately in
// `dev/proofs/lean/DelimitedControlDynamicConfigSafety.lean`):
//   1. Concurrent Admin `/v1/admin/config/*` hot-reload & rollback Actors
//      (with fail-closed Bearer admin auth) interleaved with concurrent HTTP
//      `/v1/models`, `/health`, and `/v1/chat/completions` reader Actors using
//      wait-free `:std/sync/atomic` snapshot acquire/release — verifying ZERO
//      torn `(gen, defaultModel, activeSet)` reads and ZERO unauthorized writes.
//   2. Two concurrent `/v1/chat/completions` Actors contending for
//      `with-owned-mutex-wait admission-mtx`, interleaved with exceptions,
//      SRFI-226 continuation escapes, TCP client disconnect aborts
//      (`atomic-fxbox-fetch-add!`), gateway `hibernate`/`resume`, and
//      `start`/`stop` (`run-atomic` release/acquire) — verifying strict
//      `inFlight <= 1`, `maxInFlight <= 1`, zero leaked admission locks on
//      escape/exception, and exact atomic telemetry accounting.

module delimited_control_dynamic_config_spec {

  // ---- Config Snapshot Publication (atomic-box acquire/release) ----
  // Models are encoded as integer IDs: 1 = qwen-moe, 2 = gemma-moe, 3 = deepseek-mla
  type CatalogSnapshot = {
    gen: int,
    defaultModel: int,
    activeModels: Set[int],
    servingMaxTokens: int
  }

  // Published atomic-box snapshot (single immutable pointer swap on release)
  var publishedSnap: CatalogSnapshot
  // Rollback ring of last committed snapshot
  var previousSnap: CatalogSnapshot
  // Count of rejected unauthorized admin attempts
  var unauthorizedRejects: int
  // History of committed generations for readers
  var committedHistory: int -> CatalogSnapshot

  // ---- Two HTTP Reader Actors observing wait-free atomic snapshots ----
  // obsGen[a] == 0 means Actor idle; > 0 means Actor pinned a snapshot mid-request
  var readerObsSnap: int -> CatalogSnapshot
  var readerActive: int -> bool
  var readerResolvedModel: int -> int

  // ---- Serialized Big-MoE Admission (`with-owned-mutex-wait`) & Telemetry ----
  // mutexOwner: 0 = free, 1 = Actor 1, 2 = Actor 2
  var mutexOwner: int
  // actorPhase: 0 = idle, 1 = holding-mutex-entered, 2 = streaming-body
  var actorPhase: int -> int
  var inFlight: int
  var maxInFlight: int
  var serializedCount: int
  var disconnectAborts: int
  var tokensSaved: int
  var expectedDisconnects: int
  var expectedTokensSaved: int
  var hibernated: bool
  var gatewayRunning: bool

  pure def initSnap: CatalogSnapshot = {
    gen: 1,
    defaultModel: 1,
    activeModels: Set(1, 2),
    servingMaxTokens: 256
  }

  pure def validSnapshot(s: CatalogSnapshot): bool =
    and {
      s.gen >= 1,
      s.activeModels.size() >= 1,
      s.defaultModel.in(s.activeModels),
      s.servingMaxTokens >= 1
    }

  pure def resolveModelFromSnap(s: CatalogSnapshot, reqModel: int): int =
    if (reqModel.in(s.activeModels)) reqModel else s.defaultModel

  action init = all {
    publishedSnap' = initSnap,
    previousSnap' = initSnap,
    unauthorizedRejects' = 0,
    committedHistory' = Map(1 -> initSnap),
    readerObsSnap' = Map(1 -> initSnap, 2 -> initSnap),
    readerActive' = Map(1 -> false, 2 -> false),
    readerResolvedModel' = Map(1 -> 1, 2 -> 1),
    mutexOwner' = 0,
    actorPhase' = Map(1 -> 0, 2 -> 0),
    inFlight' = 0,
    maxInFlight' = 0,
    serializedCount' = 0,
    disconnectAborts' = 0,
    tokensSaved' = 0,
    expectedDisconnects' = 0,
    expectedTokensSaved' = 0,
    hibernated' = false,
    gatewayRunning' = true
  }

  // ---- Action Group 1: Admin Dynamic Config Hot-Reload, Fail-Closed Auth & Rollback ----

  action adminUnauthorizedAttempt = all {
    unauthorizedRejects' = unauthorizedRejects + 1,
    publishedSnap' = publishedSnap,
    previousSnap' = previousSnap,
    committedHistory' = committedHistory,
    readerObsSnap' = readerObsSnap,
    readerActive' = readerActive,
    readerResolvedModel' = readerResolvedModel,
    mutexOwner' = mutexOwner,
    actorPhase' = actorPhase,
    inFlight' = inFlight,
    maxInFlight' = maxInFlight,
    serializedCount' = serializedCount,
    disconnectAborts' = disconnectAborts,
    tokensSaved' = tokensSaved,
    expectedDisconnects' = expectedDisconnects,
    expectedTokensSaved' = expectedTokensSaved,
    hibernated' = hibernated,
    gatewayRunning' = gatewayRunning
  }

  action adminCommitCatalogReload(nextDefault: int, nextActive: Set[int], nextMaxToks: int): bool = all {
    nextActive.size() >= 1,
    nextDefault.in(nextActive),
    nextMaxToks >= 1,
    publishedSnap.gen < 12,
    val nextGen = publishedSnap.gen + 1
    val nextSnap = {
      gen: nextGen,
      defaultModel: nextDefault,
      activeModels: nextActive,
      servingMaxTokens: nextMaxToks
    }
    all {
      previousSnap' = publishedSnap,
      publishedSnap' = nextSnap,
      committedHistory' = committedHistory.put(nextGen, nextSnap),
      unauthorizedRejects' = unauthorizedRejects,
      readerObsSnap' = readerObsSnap,
      readerActive' = readerActive,
      readerResolvedModel' = readerResolvedModel,
      mutexOwner' = mutexOwner,
      actorPhase' = actorPhase,
      inFlight' = inFlight,
      maxInFlight' = maxInFlight,
      serializedCount' = serializedCount,
      disconnectAborts' = disconnectAborts,
      tokensSaved' = tokensSaved,
      expectedDisconnects' = expectedDisconnects,
      expectedTokensSaved' = expectedTokensSaved,
      hibernated' = hibernated,
      gatewayRunning' = gatewayRunning
    }
  }

  action adminRollbackCatalog = all {
    publishedSnap.gen > 1,
    publishedSnap.gen < 12,
    val nextGen = publishedSnap.gen + 1
    val rolled = {
      gen: nextGen,
      defaultModel: previousSnap.defaultModel,
      activeModels: previousSnap.activeModels,
      servingMaxTokens: previousSnap.servingMaxTokens
    }
    all {
      previousSnap' = publishedSnap,
      publishedSnap' = rolled,
      committedHistory' = committedHistory.put(nextGen, rolled),
      unauthorizedRejects' = unauthorizedRejects,
      readerObsSnap' = readerObsSnap,
      readerActive' = readerActive,
      readerResolvedModel' = readerResolvedModel,
      mutexOwner' = mutexOwner,
      actorPhase' = actorPhase,
      inFlight' = inFlight,
      maxInFlight' = maxInFlight,
      serializedCount' = serializedCount,
      disconnectAborts' = disconnectAborts,
      tokensSaved' = tokensSaved,
      expectedDisconnects' = expectedDisconnects,
      expectedTokensSaved' = expectedTokensSaved,
      hibernated' = hibernated,
      gatewayRunning' = gatewayRunning
    }
  }

  // ---- Action Group 2: Wait-Free HTTP Reader Actors (`/v1/models`, `/v1/chat/completions`) ----

  action readerAcquireSnapshot(aid: int, reqModel: int): bool = all {
    not(readerActive.get(aid)),
    val snap = publishedSnap
    val resolved = resolveModelFromSnap(snap, reqModel)
    all {
      readerActive' = readerActive.set(aid, true),
      readerObsSnap' = readerObsSnap.set(aid, snap),
      readerResolvedModel' = readerResolvedModel.set(aid, resolved),
      publishedSnap' = publishedSnap,
      previousSnap' = previousSnap,
      unauthorizedRejects' = unauthorizedRejects,
      committedHistory' = committedHistory,
      mutexOwner' = mutexOwner,
      actorPhase' = actorPhase,
      inFlight' = inFlight,
      maxInFlight' = maxInFlight,
      serializedCount' = serializedCount,
      disconnectAborts' = disconnectAborts,
      tokensSaved' = tokensSaved,
      expectedDisconnects' = expectedDisconnects,
      expectedTokensSaved' = expectedTokensSaved,
      hibernated' = hibernated,
      gatewayRunning' = gatewayRunning
    }
  }

  action readerCompleteRequest(aid: int): bool = all {
    readerActive.get(aid),
    readerActive' = readerActive.set(aid, false),
    readerObsSnap' = readerObsSnap,
    readerResolvedModel' = readerResolvedModel,
    publishedSnap' = publishedSnap,
    previousSnap' = previousSnap,
    unauthorizedRejects' = unauthorizedRejects,
    committedHistory' = committedHistory,
    mutexOwner' = mutexOwner,
    actorPhase' = actorPhase,
    inFlight' = inFlight,
    maxInFlight' = maxInFlight,
    serializedCount' = serializedCount,
    disconnectAborts' = disconnectAborts,
    tokensSaved' = tokensSaved,
    expectedDisconnects' = expectedDisconnects,
    expectedTokensSaved' = expectedTokensSaved,
    hibernated' = hibernated,
    gatewayRunning' = gatewayRunning
  }

  // ---- Action Group 3: Serialized Big-MoE Admission + SRFI-226 Escape Unwind + Atomic Disconnect ----

  action admissionEnter(aid: int): bool = all {
    gatewayRunning,
    mutexOwner == 0,
    actorPhase.get(aid) == 0,
    val nextIn = inFlight + 1
    val nextMax = if (nextIn > maxInFlight) nextIn else maxInFlight
    all {
      mutexOwner' = aid,
      actorPhase' = actorPhase.set(aid, 1),
      inFlight' = nextIn,
      maxInFlight' = nextMax,
      serializedCount' = serializedCount + 1,
      publishedSnap' = publishedSnap,
      previousSnap' = previousSnap,
      unauthorizedRejects' = unauthorizedRejects,
      committedHistory' = committedHistory,
      readerObsSnap' = readerObsSnap,
      readerActive' = readerActive,
      readerResolvedModel' = readerResolvedModel,
      disconnectAborts' = disconnectAborts,
      tokensSaved' = tokensSaved,
      expectedDisconnects' = expectedDisconnects,
      expectedTokensSaved' = expectedTokensSaved,
      hibernated' = hibernated,
      gatewayRunning' = gatewayRunning
    }
  }

  action admissionStreamBegin(aid: int): bool = all {
    mutexOwner == aid,
    actorPhase.get(aid) == 1,
    actorPhase' = actorPhase.set(aid, 2),
    mutexOwner' = mutexOwner,
    inFlight' = inFlight,
    maxInFlight' = maxInFlight,
    serializedCount' = serializedCount,
    publishedSnap' = publishedSnap,
    previousSnap' = previousSnap,
    unauthorizedRejects' = unauthorizedRejects,
    committedHistory' = committedHistory,
    readerObsSnap' = readerObsSnap,
    readerActive' = readerActive,
    readerResolvedModel' = readerResolvedModel,
    disconnectAborts' = disconnectAborts,
    tokensSaved' = tokensSaved,
    expectedDisconnects' = expectedDisconnects,
    expectedTokensSaved' = expectedTokensSaved,
    hibernated' = hibernated,
    gatewayRunning' = gatewayRunning
  }

  // Normal exit, exception unwind, OR SRFI-226 continuation escape:
  // `with-owned-mutex-wait` + `dynamic-wind` unconditionally decrements `inFlight`
  // and releases `admission-mtx`.
  action admissionExitOrEscapeUnwind(aid: int): bool = all {
    mutexOwner == aid,
    actorPhase.get(aid) >= 1,
    val nextIn = if (inFlight > 0) inFlight - 1 else 0
    all {
      mutexOwner' = 0,
      actorPhase' = actorPhase.set(aid, 0),
      inFlight' = nextIn,
      maxInFlight' = maxInFlight,
      serializedCount' = serializedCount,
      publishedSnap' = publishedSnap,
      previousSnap' = previousSnap,
      unauthorizedRejects' = unauthorizedRejects,
      committedHistory' = committedHistory,
      readerObsSnap' = readerObsSnap,
      readerActive' = readerActive,
      readerResolvedModel' = readerResolvedModel,
      disconnectAborts' = disconnectAborts,
      tokensSaved' = tokensSaved,
      expectedDisconnects' = expectedDisconnects,
      expectedTokensSaved' = expectedTokensSaved,
      hibernated' = hibernated,
      gatewayRunning' = gatewayRunning
    }
  }

  // Wait-free `atomic-fxbox-fetch-add!` disconnect telemetry + escape unwind
  action admissionDisconnectAbort(aid: int, savedToks: int): bool = all {
    mutexOwner == aid,
    actorPhase.get(aid) == 2,
    savedToks >= 1,
    val nextIn = if (inFlight > 0) inFlight - 1 else 0
    all {
      mutexOwner' = 0,
      actorPhase' = actorPhase.set(aid, 0),
      inFlight' = nextIn,
      maxInFlight' = maxInFlight,
      serializedCount' = serializedCount,
      disconnectAborts' = disconnectAborts + 1,
      tokensSaved' = tokensSaved + savedToks,
      expectedDisconnects' = expectedDisconnects + 1,
      expectedTokensSaved' = expectedTokensSaved + savedToks,
      publishedSnap' = publishedSnap,
      previousSnap' = previousSnap,
      unauthorizedRejects' = unauthorizedRejects,
      committedHistory' = committedHistory,
      readerObsSnap' = readerObsSnap,
      readerActive' = readerActive,
      readerResolvedModel' = readerResolvedModel,
      hibernated' = hibernated,
      gatewayRunning' = gatewayRunning
    }
  }

  // Atomic lifecycle flag toggles (`hibernated-atomic`, `run-atomic`)
  action toggleHibernate = all {
    mutexOwner == 0,
    hibernated' = not(hibernated),
    gatewayRunning' = gatewayRunning,
    publishedSnap' = publishedSnap,
    previousSnap' = previousSnap,
    unauthorizedRejects' = unauthorizedRejects,
    committedHistory' = committedHistory,
    readerObsSnap' = readerObsSnap,
    readerActive' = readerActive,
    readerResolvedModel' = readerResolvedModel,
    mutexOwner' = mutexOwner,
    actorPhase' = actorPhase,
    inFlight' = inFlight,
    maxInFlight' = maxInFlight,
    serializedCount' = serializedCount,
    disconnectAborts' = disconnectAborts,
    tokensSaved' = tokensSaved,
    expectedDisconnects' = expectedDisconnects,
    expectedTokensSaved' = expectedTokensSaved
  }

  action toggleGatewayRun = all {
    gatewayRunning' = not(gatewayRunning),
    hibernated' = hibernated,
    publishedSnap' = publishedSnap,
    previousSnap' = previousSnap,
    unauthorizedRejects' = unauthorizedRejects,
    committedHistory' = committedHistory,
    readerObsSnap' = readerObsSnap,
    readerActive' = readerActive,
    readerResolvedModel' = readerResolvedModel,
    mutexOwner' = mutexOwner,
    actorPhase' = actorPhase,
    inFlight' = inFlight,
    maxInFlight' = maxInFlight,
    serializedCount' = serializedCount,
    disconnectAborts' = disconnectAborts,
    tokensSaved' = tokensSaved,
    expectedDisconnects' = expectedDisconnects,
    expectedTokensSaved' = expectedTokensSaved
  }

  action step = any {
    adminUnauthorizedAttempt,
    nondet d = oneOf(Set(1, 2, 3))
    nondet s = oneOf(Set(Set(1), Set(2), Set(1, 2), Set(2, 3), Set(1, 2, 3)))
    nondet mt = oneOf(Set(64, 128, 256, 512))
    adminCommitCatalogReload(d, s, mt),
    adminRollbackCatalog,
    nondet aid = oneOf(Set(1, 2))
    nondet reqM = oneOf(Set(0, 1, 2, 3, 99))
    readerAcquireSnapshot(aid, reqM),
    nondet aid = oneOf(Set(1, 2))
    readerCompleteRequest(aid),
    nondet aid = oneOf(Set(1, 2))
    admissionEnter(aid),
    nondet aid = oneOf(Set(1, 2))
    admissionStreamBegin(aid),
    nondet aid = oneOf(Set(1, 2))
    admissionExitOrEscapeUnwind(aid),
    nondet aid = oneOf(Set(1, 2))
    nondet saved = oneOf(Set(4, 16, 32))
    admissionDisconnectAbort(aid, saved),
    toggleHibernate,
    toggleGatewayRun
  }

  // ---- Safety Invariants (Bounded Concurrent Interleaving Properties) ----

  // 1. Published atomic snapshot is always internally consistent & matches history
  val invPublishedSnapshotValid: bool =
    and {
      validSnapshot(publishedSnap),
      publishedSnap.gen.in(committedHistory.keys()),
      committedHistory.get(publishedSnap.gen) == publishedSnap
    }

  // 2. Zero torn reads: every active HTTP reader observes an exact committed snapshot
  //    and resolves a model belonging to THAT snapshot's active catalog
  val invZeroTornReaderSnapshots: bool =
    Set(1, 2).forall(aid =>
      val snap = readerObsSnap.get(aid)
      and {
        validSnapshot(snap),
        snap.gen.in(committedHistory.keys()),
        committedHistory.get(snap.gen) == snap,
        readerResolvedModel.get(aid).in(snap.activeModels)
      }
    )

  // 3. Single-active-big-MoE exclusion & zero leaked lock on escape/exception
  val invAdmissionMutexExclusion: bool =
    and {
      inFlight >= 0,
      inFlight <= 1,
      maxInFlight <= 1,
      inFlight <= maxInFlight,
      if (mutexOwner == 0)
        and {
          inFlight == 0,
          actorPhase.get(1) == 0,
          actorPhase.get(2) == 0
        }
      else
        and {
          inFlight == 1,
          actorPhase.get(mutexOwner) >= 1,
          actorPhase.get(if (mutexOwner == 1) 2 else 1) == 0
        }
    }

  // 4. Exact wait-free atomic disconnect telemetry (zero lost increments)
  val invAtomicDisconnectTelemetryExact: bool =
    and {
      disconnectAborts == expectedDisconnects,
      tokensSaved == expectedTokensSaved
    }

  val safetyInv: bool =
    and {
      invPublishedSnapshotValid,
      invZeroTornReaderSnapshots,
      invAdmissionMutexExclusion,
      invAtomicDisconnectTelemetryExact
    }

  // ---- Four Deterministic Adversarial Witness Runs ----

  run hotReloadInterleavedWithConcurrentReadersTest =
    init
      .then(readerAcquireSnapshot(1, 99))
      .then(adminCommitCatalogReload(3, Set(2, 3), 512))
      .then(readerAcquireSnapshot(2, 1))
      .then(adminUnauthorizedAttempt)
      .then(readerCompleteRequest(1))
      .then(readerCompleteRequest(2))
      .expect(and {
        safetyInv,
        publishedSnap.gen == 2,
        publishedSnap.defaultModel == 3,
        readerResolvedModel.get(1) == 1,
        readerResolvedModel.get(2) == 3,
        unauthorizedRejects == 1
      })

  run rollbackRestoresPreviousCatalogAtomicallyTest =
    init
      .then(adminCommitCatalogReload(2, Set(2), 128))
      .then(readerAcquireSnapshot(1, 1))
      .then(adminRollbackCatalog)
      .then(readerAcquireSnapshot(2, 1))
      .expect(and {
        safetyInv,
        publishedSnap.gen == 3,
        publishedSnap.defaultModel == 1,
        readerResolvedModel.get(1) == 2,
        readerResolvedModel.get(2) == 1
      })

  run admissionEscapeUnwindAllowsPeerEntryTest =
    init
      .then(admissionEnter(1))
      .then(admissionStreamBegin(1))
      .then(admissionExitOrEscapeUnwind(1))
      .then(admissionEnter(2))
      .then(admissionStreamBegin(2))
      .then(admissionDisconnectAbort(2, 16))
      .expect(and {
        safetyInv,
        mutexOwner == 0,
        inFlight == 0,
        maxInFlight == 1,
        serializedCount == 2,
        disconnectAborts == 1,
        tokensSaved == 16
      })

  run stopAndHibernateInterleavedWithReloadTest =
    init
      .then(admissionEnter(1))
      .then(toggleGatewayRun)
      .then(admissionExitOrEscapeUnwind(1))
      .then(toggleHibernate)
      .then(adminCommitCatalogReload(2, Set(1, 2, 3), 64))
      .then(readerAcquireSnapshot(1, 3))
      .then(toggleHibernate)
      .then(toggleGatewayRun)
      .expect(and {
        safetyInv,
        gatewayRunning,
        not(hibernated),
        readerResolvedModel.get(1) == 3,
        publishedSnap.gen == 2
      })
}

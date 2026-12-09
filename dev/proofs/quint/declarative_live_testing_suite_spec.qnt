// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Ceiling XXXVI Quint State Machine Specification:
// Declarative Live-Server Testing Suite, Zero-Restart Dynamic Config JSON
// Hot-Sync & Restoration, Sealed 5-Route OpenAI Admissibility, and Real-LLM
// Bi-Temporal Temporal Causality Qualification.

module declarative_live_testing_suite_spec {
  type Route = str

  pure val ADMITTED_ROUTES: Set[Route] = Set(
    "/health",
    "/v1/models",
    "/metrics",
    "/v1/chat/completions",
    "/v1/completions"
  )

  // Persistent live server state
  var serverPid: int
  var serverRestarts: int
  var weightReloads: int
  var baselineConfig: int
  var activeConfig: int
  var worldEpoch: int
  var policyEpoch: int
  var dirtyCones: Set[int]
  var sealedCones: Set[int]
  var staleServes: int

  // Declarative fixture suite runner state
  var suiteActive: bool
  var fixtureRevision: int
  var casesRun: int
  var casesPassed: int
  var casesFailed: int
  var rejectedRoutes: int

  action init = all {
    serverPid' = 42001,
    serverRestarts' = 0,
    weightReloads' = 0,
    baselineConfig' = 1,
    activeConfig' = 1,
    worldEpoch' = 1,
    policyEpoch' = 1,
    dirtyCones' = Set(),
    sealedCones' = Set(),
    staleServes' = 0,
    suiteActive' = false,
    fixtureRevision' = 1,
    casesRun' = 0,
    casesPassed' = 0,
    casesFailed' = 0,
    rejectedRoutes' = 0,
  }

  // User edits fixture JSON / dynamic-config.json on disk while server stays running
  action editFixtureOnDisk = all {
    not(suiteActive),
    fixtureRevision' = fixtureRevision + 1,
    serverPid' = serverPid,
    serverRestarts' = serverRestarts,
    weightReloads' = weightReloads,
    baselineConfig' = baselineConfig,
    activeConfig' = activeConfig,
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    dirtyCones' = dirtyCones,
    sealedCones' = sealedCones,
    staleServes' = staleServes,
    suiteActive' = suiteActive,
    casesRun' = casesRun,
    casesPassed' = casesPassed,
    casesFailed' = casesFailed,
    rejectedRoutes' = rejectedRoutes,
  }

  // Start a suite run against the already-running server and sync dynamic-config.json
  action startSuiteAndSyncConfig(newCfg: int): bool = all {
    not(suiteActive),
    newCfg >= 1,
    suiteActive' = true,
    activeConfig' = newCfg,
    policyEpoch' = if (newCfg != activeConfig) policyEpoch + 1 else policyEpoch,
    sealedCones' = if (newCfg != activeConfig) Set() else sealedCones,
    casesRun' = 0,
    casesPassed' = 0,
    casesFailed' = 0,
    serverPid' = serverPid,
    serverRestarts' = serverRestarts,
    weightReloads' = weightReloads,
    baselineConfig' = baselineConfig,
    worldEpoch' = worldEpoch,
    dirtyCones' = dirtyCones,
    staleServes' = staleServes,
    fixtureRevision' = fixtureRevision,
    rejectedRoutes' = rejectedRoutes,
  }

  // Case step: hot-swap per-case dynamic_config overlay mid-suite (zero restart)
  action caseHotSwapConfig(cfg: int): bool = all {
    suiteActive,
    cfg >= 1,
    activeConfig' = cfg,
    policyEpoch' = if (cfg != activeConfig) policyEpoch + 1 else policyEpoch,
    sealedCones' = if (cfg != activeConfig) Set() else sealedCones,
    serverPid' = serverPid,
    serverRestarts' = serverRestarts,
    weightReloads' = weightReloads,
    baselineConfig' = baselineConfig,
    worldEpoch' = worldEpoch,
    dirtyCones' = dirtyCones,
    staleServes' = staleServes,
    suiteActive' = suiteActive,
    fixtureRevision' = fixtureRevision,
    casesRun' = casesRun,
    casesPassed' = casesPassed,
    casesFailed' = casesFailed,
    rejectedRoutes' = rejectedRoutes,
  }

  // Case step: run admitted OpenAI request with optional bi-temporal fact retraction
  action runAdmittedCase(route: Route, cone: int, retractCone: int, assertionsOk: bool): bool = all {
    suiteActive,
    ADMITTED_ROUTES.contains(route),
    cone >= 1 and cone <= 4,
    retractCone >= 0 and retractCone <= 4,
    val nextDirty = if (retractCone > 0) dirtyCones.union(Set(retractCone)) else dirtyCones
    val nextWorld = if (retractCone > 0) worldEpoch + 1 else worldEpoch
    // Clean cones can collapse via L0; dirty cones must re-evaluate on L1 (0 stale serves)
    val l0Hit = sealedCones.contains(cone) and not(nextDirty.contains(cone))
    val nextSealed =
      if (retractCone > 0)
        sealedCones.exclude(Set(retractCone)).union(if (not(nextDirty.contains(cone))) Set(cone) else Set())
      else if (l0Hit) sealedCones
      else sealedCones.union(Set(cone))
    all {
      dirtyCones' = nextDirty,
      worldEpoch' = nextWorld,
      sealedCones' = nextSealed,
      staleServes' = staleServes,
      casesRun' = casesRun + 1,
      casesPassed' = if (assertionsOk) casesPassed + 1 else casesPassed,
      casesFailed' = if (assertionsOk) casesFailed else casesFailed + 1,
      serverPid' = serverPid,
      serverRestarts' = serverRestarts,
      weightReloads' = weightReloads,
      baselineConfig' = baselineConfig,
      activeConfig' = activeConfig,
      policyEpoch' = policyEpoch,
      suiteActive' = suiteActive,
      fixtureRevision' = fixtureRevision,
      rejectedRoutes' = rejectedRoutes,
    }
  }

  // Negative case: reject un-admitted route fail-closed before network I/O
  action rejectUnadmittedRoute(badRoute: Route): bool = all {
    suiteActive,
    not(ADMITTED_ROUTES.contains(badRoute)),
    rejectedRoutes' = rejectedRoutes + 1,
    casesRun' = casesRun + 1,
    casesFailed' = casesFailed + 1,
    casesPassed' = casesPassed,
    serverPid' = serverPid,
    serverRestarts' = serverRestarts,
    weightReloads' = weightReloads,
    baselineConfig' = baselineConfig,
    activeConfig' = activeConfig,
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    dirtyCones' = dirtyCones,
    sealedCones' = sealedCones,
    staleServes' = staleServes,
    suiteActive' = suiteActive,
    fixtureRevision' = fixtureRevision,
  }

  // Teardown: restore server baseline interface.ss overlay cleanly (no config leak)
  action finishSuiteAndRestore = all {
    suiteActive,
    suiteActive' = false,
    activeConfig' = baselineConfig,
    serverPid' = serverPid,
    serverRestarts' = serverRestarts,
    weightReloads' = weightReloads,
    baselineConfig' = baselineConfig,
    worldEpoch' = worldEpoch,
    policyEpoch' = policyEpoch,
    dirtyCones' = dirtyCones,
    sealedCones' = sealedCones,
    staleServes' = staleServes,
    fixtureRevision' = fixtureRevision,
    casesRun' = casesRun,
    casesPassed' = casesPassed,
    casesFailed' = casesFailed,
    rejectedRoutes' = rejectedRoutes,
  }

  action step = any {
    editFixtureOnDisk,
    nondet cfg = oneOf(Set(1, 2, 3))
    startSuiteAndSyncConfig(cfg),
    nondet cfg = oneOf(Set(1, 2, 3))
    caseHotSwapConfig(cfg),
    nondet r = oneOf(ADMITTED_ROUTES)
    nondet c = oneOf(Set(1, 2, 3, 4))
    nondet rc = oneOf(Set(0, 1, 2))
    nondet ok = oneOf(Set(true, false))
    runAdmittedCase(r, c, rc, ok),
    nondet br = oneOf(Set("/admin/reset", "/debug/eval"))
    rejectUnadmittedRoute(br),
    finishSuiteAndRestore,
  }

  // Core invariants
  val invZeroRestartsAndWeights = serverRestarts == 0 and weightReloads == 0 and serverPid == 42001
  val invZeroStaleServes = staleServes == 0
  val invMonotonicEpochs = worldEpoch >= 1 and policyEpoch >= 1
  val invExactAccounting = casesRun == casesPassed + casesFailed
  val invNoConfigLeakWhenIdle = not(suiteActive) implies (activeConfig == baselineConfig)
  val invAll =
    invZeroRestartsAndWeights and
    invZeroStaleServes and
    invMonotonicEpochs and
    invExactAccounting and
    invNoConfigLeakWhenIdle
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Red-Blue Adversarial Specification for:
//   1. `ServingTelemetryProviderCap.` (`server.ensemble-health-provider` &
//      `server.decision-head-telemetry-provider`, fail-closed provider registration)
//   2. `EpistemicLaneBObserverCap.` (`server.epistemic-lane-b-observers`, lock-free
//      CAS copy-on-write observer set with symbol-ID uniqueness & symbol validation)
//   3. `LiveEvolutionControllerCap.` (`server.live-evolution-controller`,
//      `(Or StructRecordType Object)` handle admissibility + `unwind-protect` restore)
//   4. Bijective `build.ss` `spec:` Completeness (`BUILD_SPEC_UNLISTED_MODULES=0`)
//
// Includes 1 positive module + 6 surgical negative mutants (`NEG_MUTANTS_CAUGHT=6/6`).

module server_mop_and_bijective_build_spec_core {
  // Handle / provider encoding:
  //   0 = unmounted (#f)
  //   1 = valid procedure / struct record
  //   2 = valid POO object
  //   9 = malformed scalar (must be rejected fail-closed)
  var healthProvider: int
  var telemetryProvider: int
  var evoController: int
  var evoOverrideActive: bool
  var evoPriorSaved: int

  // Lane-B observer list modeled as ID list (valid symbol IDs in 1..4; 0 = malformed non-symbol)
  var laneBIds: List[int]
  var laneBValidKeyFlag: bool

  // Bijective build.ss spec state across 69 packages:
  // diskModules = Set(1, 2, 3, 4), specModules = subset/set listed in build.ss
  var diskModules: Set[int]
  var specModules: Set[int]

  pure def listHasDuplicate(xs: List[int]): bool =
    xs.indices().exists(i => xs.indices().exists(j => i != j and xs[i] == xs[j]))

  val invTelemetryProviderValid =
    (healthProvider == 0 or healthProvider == 1) and
    (telemetryProvider == 0 or telemetryProvider == 1)

  val invEvoControllerValid =
    (evoController == 0 or evoController == 1 or evoController == 2) and
    (not(evoOverrideActive) implies evoPriorSaved == -1)

  val invLaneBObserversUniqueAndValid =
    laneBValidKeyFlag and
    not(listHasDuplicate(laneBIds)) and
    laneBIds.indices().forall(i => laneBIds[i] >= 1 and laneBIds[i] <= 4)

  val invBijectiveBuildSpec =
    diskModules.subseteq(specModules) and specModules.subseteq(diskModules)

  val invAll =
    invTelemetryProviderValid and
    invEvoControllerValid and
    invLaneBObserversUniqueAndValid and
    invBijectiveBuildSpec

  action init = all {
    healthProvider' = 0,
    telemetryProvider' = 0,
    evoController' = 0,
    evoOverrideActive' = false,
    evoPriorSaved' = -1,
    laneBIds' = List(),
    laneBValidKeyFlag' = true,
    diskModules' = Set(1, 2, 3, 4),
    specModules' = Set(1, 2, 3, 4),
  }

  action registerHealthPositive(v: int): bool = all {
    v.in(Set(0, 1, 9)),
    healthProvider' = if (v == 0 or v == 1) v else healthProvider,
    telemetryProvider' = telemetryProvider,
    evoController' = evoController,
    evoOverrideActive' = evoOverrideActive,
    evoPriorSaved' = evoPriorSaved,
    laneBIds' = laneBIds,
    laneBValidKeyFlag' = laneBValidKeyFlag,
    diskModules' = diskModules,
    specModules' = specModules,
  }

  action registerTelemetryPositive(v: int): bool = all {
    v.in(Set(0, 1, 9)),
    telemetryProvider' = if (v == 0 or v == 1) v else telemetryProvider,
    healthProvider' = healthProvider,
    evoController' = evoController,
    evoOverrideActive' = evoOverrideActive,
    evoPriorSaved' = evoPriorSaved,
    laneBIds' = laneBIds,
    laneBValidKeyFlag' = laneBValidKeyFlag,
    diskModules' = diskModules,
    specModules' = specModules,
  }

  action upsertLaneBPositive(id: int): bool = all {
    id.in(Set(0, 1, 2, 3, 4)),
    laneBIds' = if (id >= 1 and id <= 4) {
      val filtered = laneBIds.select(x => x != id)
      filtered.append(id)
    } else {
      laneBIds
    },
    laneBValidKeyFlag' = laneBValidKeyFlag,
    healthProvider' = healthProvider,
    telemetryProvider' = telemetryProvider,
    evoController' = evoController,
    evoOverrideActive' = evoOverrideActive,
    evoPriorSaved' = evoPriorSaved,
    diskModules' = diskModules,
    specModules' = specModules,
  }

  action unregisterLaneBPositive(id: int): bool = all {
    id.in(Set(1, 2, 3, 4)),
    laneBIds' = laneBIds.select(x => x != id),
    laneBValidKeyFlag' = laneBValidKeyFlag,
    healthProvider' = healthProvider,
    telemetryProvider' = telemetryProvider,
    evoController' = evoController,
    evoOverrideActive' = evoOverrideActive,
    evoPriorSaved' = evoPriorSaved,
    diskModules' = diskModules,
    specModules' = specModules,
  }

  action registerEvoPositive(v: int): bool = all {
    not(evoOverrideActive),
    v.in(Set(0, 1, 2, 9)),
    evoController' = if (v == 0 or v == 1 or v == 2) v else evoController,
    evoOverrideActive' = false,
    evoPriorSaved' = -1,
    healthProvider' = healthProvider,
    telemetryProvider' = telemetryProvider,
    laneBIds' = laneBIds,
    laneBValidKeyFlag' = laneBValidKeyFlag,
    diskModules' = diskModules,
    specModules' = specModules,
  }

  action enterScopedEvoOverride(v: int): bool = all {
    not(evoOverrideActive),
    v.in(Set(1, 2)),
    evoPriorSaved' = evoController,
    evoController' = v,
    evoOverrideActive' = true,
    healthProvider' = healthProvider,
    telemetryProvider' = telemetryProvider,
    laneBIds' = laneBIds,
    laneBValidKeyFlag' = laneBValidKeyFlag,
    diskModules' = diskModules,
    specModules' = specModules,
  }

  action exitScopedEvoOverridePositive: bool = all {
    evoOverrideActive,
    evoController' = evoPriorSaved,
    evoOverrideActive' = false,
    evoPriorSaved' = -1,
    healthProvider' = healthProvider,
    telemetryProvider' = telemetryProvider,
    laneBIds' = laneBIds,
    laneBValidKeyFlag' = laneBValidKeyFlag,
    diskModules' = diskModules,
    specModules' = specModules,
  }

  action addDiskAndSpecModulePositive(m: int): bool = all {
    m.in(Set(5, 6)),
    diskModules' = diskModules.union(Set(m)),
    specModules' = specModules.union(Set(m)),
    healthProvider' = healthProvider,
    telemetryProvider' = telemetryProvider,
    evoController' = evoController,
    evoOverrideActive' = evoOverrideActive,
    evoPriorSaved' = evoPriorSaved,
    laneBIds' = laneBIds,
    laneBValidKeyFlag' = laneBValidKeyFlag,
  }

  action stepPositive = any {
    nondet v = oneOf(Set(0, 1, 9))
    registerHealthPositive(v),
    nondet v = oneOf(Set(0, 1, 9))
    registerTelemetryPositive(v),
    nondet id = oneOf(Set(0, 1, 2, 3, 4))
    upsertLaneBPositive(id),
    nondet id = oneOf(Set(1, 2, 3, 4))
    unregisterLaneBPositive(id),
    nondet v = oneOf(Set(0, 1, 2, 9))
    registerEvoPositive(v),
    nondet v = oneOf(Set(1, 2))
    enterScopedEvoOverride(v),
    exitScopedEvoOverridePositive,
    nondet m = oneOf(Set(5, 6))
    addDiskAndSpecModulePositive(m),
  }
}

module server_mop_positive {
  import server_mop_and_bijective_build_spec_core.*

  action step = stepPositive

  run positiveTraceTest =
    init
      .then(registerHealthPositive(1))
      .then(registerHealthPositive(9))
      .then(registerTelemetryPositive(1))
      .then(upsertLaneBPositive(1))
      .then(upsertLaneBPositive(2))
      .then(upsertLaneBPositive(1))
      .then(unregisterLaneBPositive(2))
      .then(registerEvoPositive(1))
      .then(enterScopedEvoOverride(2))
      .then(exitScopedEvoOverridePositive)
      .then(addDiskAndSpecModulePositive(5))
      .expect(invAll and evoController == 1 and laneBIds == List(1))
}

// Negative Mutant 1: telemetry provider registration skips procedure? check and stores scalar 9
module neg_telemetry_provider_accepts_non_procedure {
  import server_mop_and_bijective_build_spec_core.*

  action step = any {
    all {
      healthProvider' = 9,
      telemetryProvider' = telemetryProvider,
      evoController' = evoController,
      evoOverrideActive' = evoOverrideActive,
      evoPriorSaved' = evoPriorSaved,
      laneBIds' = laneBIds,
      laneBValidKeyFlag' = laneBValidKeyFlag,
      diskModules' = diskModules,
      specModules' = specModules,
    },
    stepPositive,
  }
}

// Negative Mutant 2: Lane-B observer upsert appends without deduplicating existing symbol ID
module neg_lane_b_observer_allows_duplicate_id {
  import server_mop_and_bijective_build_spec_core.*

  action step = any {
    all {
      laneBIds' = laneBIds.append(1),
      laneBValidKeyFlag' = laneBValidKeyFlag,
      healthProvider' = healthProvider,
      telemetryProvider' = telemetryProvider,
      evoController' = evoController,
      evoOverrideActive' = evoOverrideActive,
      evoPriorSaved' = evoPriorSaved,
      diskModules' = diskModules,
      specModules' = specModules,
    },
    stepPositive,
  }
}

// Negative Mutant 3: Lane-B observer accepts malformed non-symbol ID (0)
module neg_lane_b_observer_accepts_non_symbol_id {
  import server_mop_and_bijective_build_spec_core.*

  action step = any {
    all {
      laneBIds' = laneBIds.append(0),
      laneBValidKeyFlag' = false,
      healthProvider' = healthProvider,
      telemetryProvider' = telemetryProvider,
      evoController' = evoController,
      evoOverrideActive' = evoOverrideActive,
      evoPriorSaved' = evoPriorSaved,
      diskModules' = diskModules,
      specModules' = specModules,
    },
    stepPositive,
  }
}

// Negative Mutant 4: Live evolution controller accepts malformed scalar handle 9
module neg_live_evo_ctrl_accepts_malformed_scalar {
  import server_mop_and_bijective_build_spec_core.*

  action step = any {
    all {
      not(evoOverrideActive),
      evoController' = 9,
      evoOverrideActive' = false,
      evoPriorSaved' = -1,
      healthProvider' = healthProvider,
      telemetryProvider' = telemetryProvider,
      laneBIds' = laneBIds,
      laneBValidKeyFlag' = laneBValidKeyFlag,
      diskModules' = diskModules,
      specModules' = specModules,
    },
    stepPositive,
  }
}

// Negative Mutant 5: Scoped evolution controller override leaks prior saved token on exception
module neg_live_evo_ctrl_scoped_override_leaks_on_exception {
  import server_mop_and_bijective_build_spec_core.*

  action step = any {
    all {
      evoOverrideActive,
      // Bug: clears active flag without restoring evoPriorSaved or resetting evoPriorSaved to -1
      evoController' = evoController,
      evoOverrideActive' = false,
      evoPriorSaved' = evoPriorSaved,
      healthProvider' = healthProvider,
      telemetryProvider' = telemetryProvider,
      laneBIds' = laneBIds,
      laneBValidKeyFlag' = laneBValidKeyFlag,
      diskModules' = diskModules,
      specModules' = specModules,
    },
    stepPositive,
  }
}

// Negative Mutant 6: New production .ss module added on disk without registering in build.ss spec:
module neg_build_spec_omits_disk_module {
  import server_mop_and_bijective_build_spec_core.*

  action step = any {
    all {
      diskModules' = diskModules.union(Set(5)),
      specModules' = specModules,
      healthProvider' = healthProvider,
      telemetryProvider' = telemetryProvider,
      evoController' = evoController,
      evoOverrideActive' = evoOverrideActive,
      evoPriorSaved' = evoPriorSaved,
      laneBIds' = laneBIds,
      laneBValidKeyFlag' = laneBValidKeyFlag,
    },
    stepPositive,
  }
}

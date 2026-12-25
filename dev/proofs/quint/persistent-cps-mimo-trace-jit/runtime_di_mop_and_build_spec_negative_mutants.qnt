// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Positive & Surgical Negative-Mutant Verification for:
//   1. CAS-deduplicated `ModelLifecycleCap.` load/destroy hook registry & scoped isolation.
//   2. Atomic release-acquire `ProfileBundleKdtInstallerCap.`, `CausalExpertAnalyzerCap.`,
//      and `OverclockTelemetryCap.` publication & `unwind-protect` scoped restoration.
//   3. Topological Yuanxu `build.ss` `spec:` integrity (`BUILD_SPEC_INTEGRITY_VIOLATIONS=0`).
//   4. Pure `models/*` tier closure below `{models/mtl-graph, runtime, server}`
//      (`MODELS_PURE_IMPORTS_HIGHER=0`).

module runtime_di_mop_build_spec_core {
  type Pkg = str
  type Edge = { src: Pkg, dst: Pkg }

  val PURE_MODEL_PKGS: Set[Pkg] = Set(
    "models/gemma", "models/hybrid-ssm", "models/llama", "models/looped-depth",
    "models/mla-moe", "models/oracles", "models/profile", "models/qwen", "models/spec"
  )

  val HIGHER_PKGS: Set[Pkg] = Set(
    "models/mtl-graph", "runtime/decode", "runtime/inference-engine",
    "runtime/residency", "server/http-plane"
  )

  // ModelLifecycleCap CAS-deduplicated registry
  var loadHooksCount: int
  var loadHooksUnique: Set[int]
  var destroyHooksCount: int
  var destroyHooksUnique: Set[int]
  var lifecycleScopedActive: bool

  // Atomic DI capabilities (ProfileBundleKdtInstallerCap / CausalExpertAnalyzerCap / OverclockTelemetryCap)
  var kdtEpoch: int
  var kdtValid: bool
  var causalEpoch: int
  var causalValid: bool
  var telemetryEpoch: int
  var telemetryAtomic: bool
  var telemetryRaceObserved: bool
  var scopedLeaked: bool

  // Declarative build.ss topological spec model: modules 0..3 with deps 0 <- 1 <- 2 <- 3
  var specOrder: List[int]
  var buildSpecValid: bool

  // Pure model package edges
  var pkgEdges: Set[Edge]
  var stepCount: int

  pure def idxOf(xs: List[int], v: int): int =
    if (xs.length() > 0 and xs[0] == v) 0
    else if (xs.length() > 1 and xs[1] == v) 1
    else if (xs.length() > 2 and xs[2] == v) 2
    else if (xs.length() > 3 and xs[3] == v) 3
    else -1

  // Required intra-package edges: (1 depends on 0), (2 depends on 1), (3 depends on 2)
  pure def specIsTopoOrdered(xs: List[int]): bool =
    idxOf(xs, 0) >= 0 and idxOf(xs, 1) >= 0 and idxOf(xs, 2) >= 0 and idxOf(xs, 3) >= 0 and
    idxOf(xs, 0) < idxOf(xs, 1) and
    idxOf(xs, 1) < idxOf(xs, 2) and
    idxOf(xs, 2) < idxOf(xs, 3)

  val invModelLifecycleDedup: bool =
    loadHooksCount == loadHooksUnique.size() and
    destroyHooksCount == destroyHooksUnique.size()

  val invAtomicDiNoRaceNoLeak: bool =
    not(telemetryRaceObserved) and
    not(scopedLeaked) and
    telemetryAtomic and
    kdtValid and
    causalValid

  val invBuildSpecTopological: bool =
    buildSpecValid and specIsTopoOrdered(specOrder)

  val invPureModelsClosed: bool =
    pkgEdges.forall(e =>
      not(e.src.in(PURE_MODEL_PKGS) and e.dst.in(HIGHER_PKGS))
    )

  val invAll: bool =
    invModelLifecycleDedup and
    invAtomicDiNoRaceNoLeak and
    invBuildSpecTopological and
    invPureModelsClosed

  action initBase = all {
    loadHooksCount' = 1,
    loadHooksUnique' = Set(101),
    destroyHooksCount' = 1,
    destroyHooksUnique' = Set(201),
    lifecycleScopedActive' = false,
    kdtEpoch' = 1,
    kdtValid' = true,
    causalEpoch' = 1,
    causalValid' = true,
    telemetryEpoch' = 1,
    telemetryAtomic' = true,
    telemetryRaceObserved' = false,
    scopedLeaked' = false,
    specOrder' = [0, 1, 2, 3],
    buildSpecValid' = true,
    pkgEdges' = Set(
      { src: "models/qwen", dst: "std/contracts" },
      { src: "models/gemma", dst: "profiles/inference" },
      { src: "models/spec", dst: "kernel/tile-lang" },
      { src: "models/mtl-graph", dst: "runtime/decode" }
    ),
    stepCount' = 0
  }

  action registerLoadHookDedup(hid: int): bool = all {
    not(lifecycleScopedActive),
    if (hid.in(loadHooksUnique)) all {
      loadHooksCount' = loadHooksCount,
      loadHooksUnique' = loadHooksUnique
    } else all {
      loadHooksCount' = loadHooksCount + 1,
      loadHooksUnique' = loadHooksUnique.union(Set(hid))
    },
    destroyHooksCount' = destroyHooksCount,
    destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }

  action registerDestroyHookDedup(hid: int): bool = all {
    not(lifecycleScopedActive),
    loadHooksCount' = loadHooksCount,
    loadHooksUnique' = loadHooksUnique,
    if (hid.in(destroyHooksUnique)) all {
      destroyHooksCount' = destroyHooksCount,
      destroyHooksUnique' = destroyHooksUnique
    } else all {
      destroyHooksCount' = destroyHooksCount + 1,
      destroyHooksUnique' = destroyHooksUnique.union(Set(hid))
    },
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }

  action scopedLifecycleEnterExit = all {
    loadHooksCount' = loadHooksCount,
    loadHooksUnique' = loadHooksUnique,
    destroyHooksCount' = destroyHooksCount,
    destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = false,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }

  action publishAtomicDiCaps = all {
    loadHooksCount' = loadHooksCount,
    loadHooksUnique' = loadHooksUnique,
    destroyHooksCount' = destroyHooksCount,
    destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch + 1, kdtValid' = true,
    causalEpoch' = causalEpoch + 1, causalValid' = true,
    telemetryEpoch' = telemetryEpoch + 1, telemetryAtomic' = true,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }

  action rejectMalformedDiCap = all {
    loadHooksCount' = loadHooksCount,
    loadHooksUnique' = loadHooksUnique,
    destroyHooksCount' = destroyHooksCount,
    destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }

  action addValidPureModelEdge(src: Pkg, dst: Pkg): bool = all {
    src.in(PURE_MODEL_PKGS),
    not(dst.in(HIGHER_PKGS)),
    pkgEdges' = pkgEdges.union(Set({ src: src, dst: dst })),
    loadHooksCount' = loadHooksCount, loadHooksUnique' = loadHooksUnique,
    destroyHooksCount' = destroyHooksCount, destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    stepCount' = stepCount + 1
  }

  action stepBase = any {
    nondet hid = oneOf(Set(101, 102, 103))
    registerLoadHookDedup(hid),
    nondet did = oneOf(Set(201, 202, 203))
    registerDestroyHookDedup(did),
    scopedLifecycleEnterExit,
    publishAtomicDiCaps,
    rejectMalformedDiCap,
    nondet m = oneOf(PURE_MODEL_PKGS)
    nondet t = oneOf(Set("std/contracts", "profiles/inference", "kernel/tile-lang"))
    addValidPureModelEdge(m, t)
  }
}

module runtime_di_build_spec_positive {
  import runtime_di_mop_build_spec_core.*
  action init = initBase
  action step = stepBase
  run positiveTraceTest =
    init
      .then(registerLoadHookDedup(101))
      .then(registerLoadHookDedup(102))
      .then(registerDestroyHookDedup(202))
      .then(scopedLifecycleEnterExit)
      .then(publishAtomicDiCaps)
      .then(rejectMalformedDiCap)
      .then(addValidPureModelEdge("models/llama", "std/contracts"))
      .expect(invAll)
}

// Negative Mutant 1: Legacy non-deduplicated `(set! *model-load-hooks* (cons fn ...))`
module neg_model_lifecycle_duplicate_non_atomic_cons {
  import runtime_di_mop_build_spec_core.*
  action init = initBase
  action step = all {
    loadHooksCount' = loadHooksCount + 1,
    loadHooksUnique' = loadHooksUnique.union(Set(101)),
    destroyHooksCount' = destroyHooksCount, destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }
}

// Negative Mutant 2: Legacy non-atomic `(box #f)` overclock telemetry write race
module neg_overclock_telemetry_non_atomic_box_race {
  import runtime_di_mop_build_spec_core.*
  action init = initBase
  action step = all {
    loadHooksCount' = loadHooksCount, loadHooksUnique' = loadHooksUnique,
    destroyHooksCount' = destroyHooksCount, destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch + 1,
    telemetryAtomic' = false,
    telemetryRaceObserved' = true,
    scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }
}

// Negative Mutant 3: Scoped DI override leaks without `unwind-protect` restoration
module neg_scoped_di_override_leaks_on_exception {
  import runtime_di_mop_build_spec_core.*
  action init = initBase
  action step = all {
    loadHooksCount' = loadHooksCount, loadHooksUnique' = loadHooksUnique,
    destroyHooksCount' = destroyHooksCount, destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = true,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved,
    scopedLeaked' = true,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }
}

// Negative Mutant 4: Malformed runtime DI capability bypasses CLOS-MOP procedure guard
module neg_malformed_runtime_di_bypasses_mop {
  import runtime_di_mop_build_spec_core.*
  action init = initBase
  action step = all {
    loadHooksCount' = loadHooksCount, loadHooksUnique' = loadHooksUnique,
    destroyHooksCount' = destroyHooksCount, destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch + 1,
    kdtValid' = false,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }
}

// Negative Mutant 5: Package `build.ss` `spec:` contains an intra-package topological inversion
module neg_build_spec_topological_inversion {
  import runtime_di_mop_build_spec_core.*
  action init = initBase
  action step = all {
    loadHooksCount' = loadHooksCount, loadHooksUnique' = loadHooksUnique,
    destroyHooksCount' = destroyHooksCount, destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = [0, 2, 1, 3],
    buildSpecValid' = true,
    pkgEdges' = pkgEdges, stepCount' = stepCount + 1
  }
}

// Negative Mutant 6: Pure model package imports `models/mtl-graph` or `runtime/`
module neg_pure_model_imports_mtl_graph_or_runtime {
  import runtime_di_mop_build_spec_core.*
  action init = initBase
  action step = all {
    loadHooksCount' = loadHooksCount, loadHooksUnique' = loadHooksUnique,
    destroyHooksCount' = destroyHooksCount, destroyHooksUnique' = destroyHooksUnique,
    lifecycleScopedActive' = lifecycleScopedActive,
    kdtEpoch' = kdtEpoch, kdtValid' = kdtValid,
    causalEpoch' = causalEpoch, causalValid' = causalValid,
    telemetryEpoch' = telemetryEpoch, telemetryAtomic' = telemetryAtomic,
    telemetryRaceObserved' = telemetryRaceObserved, scopedLeaked' = scopedLeaked,
    specOrder' = specOrder, buildSpecValid' = buildSpecValid,
    pkgEdges' = pkgEdges.union(Set({ src: "models/qwen", dst: "models/mtl-graph" })),
    stepCount' = stepCount + 1
  }
}

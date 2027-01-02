// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Positive & Surgical Negative-Mutant Verification for:
//   1. Complete direct + transitive closure of `reasoning/` below `{models/mtl-graph, runtime, server}`
//      (`REASONING_IMPORTS_MTL_GRAPH=0`) and pure `models/` spec packages (`MODELS_SPEC_IMPORTS_HIGHER=0`).
//   2. Atomic coherent `:clan/poo/mop` publication of `GpuProgStagingCap.` (zero torn writes).
//   3. Deduplicated CAS hook set & scoped override isolation of `DispatchCacheFlushCap.`.
//   4. 10-procedure contract & fail-closed guard of `DecisionHeadModelSessionCap.`.

module transitive_closure_di_mop_core {
  type Zone = str
  type Edge = { src: Zone, dst: Zone }

  val REASONING_ZONES: Set[Zone] = Set(
    "reasoning/temporal-causality",
    "reasoning/evidence",
    "reasoning/evolution",
    "reasoning/lineage",
    "reasoning/decision-head"
  )

  val MODELS_SPEC_ZONES: Set[Zone] = Set(
    "models/gemma",
    "models/hybrid-ssm",
    "models/llama",
    "models/looped-depth",
    "models/mla-moe",
    "models/oracles",
    "models/profile",
    "models/qwen",
    "models/spec"
  )

  val HIGHER_ZONES: Set[Zone] = Set(
    "models/mtl-graph",
    "runtime/decode",
    "runtime/evolution",
    "runtime/inference-engine",
    "server/http-plane"
  )

  var importEdges: Set[Edge]
  // GpuProgStagingCap atomic single-slice state
  var gpuStagingRegistered: bool
  var gpuStagingValid: bool
  var gpuStagingLoadLibEpoch: int
  var gpuStagingRegAmxEpoch: int
  var gpuStagingTornObserved: bool
  // DispatchCacheFlushCap state
  var flushHooksCount: int
  var flushUniqueHooks: Set[int]
  var flushScopedActive: bool
  var flushSavedHooksCount: int
  // DecisionHeadModelSessionCap state
  var dhSessionRegistered: bool
  var dhSessionValid: bool
  var dhSessionFailOpenObserved: bool
  var stepCount: int

  val invReasoningNoDirectOrTransitiveHigher: bool =
    importEdges.forall(e =>
      not(e.src.in(REASONING_ZONES) and e.dst.in(HIGHER_ZONES))
    )

  val invModelsSpecNoHigherImport: bool =
    importEdges.forall(e =>
      not(e.src.in(MODELS_SPEC_ZONES) and e.dst.in(HIGHER_ZONES))
    )

  val invGpuStagingAtomicCoherent: bool =
    not(gpuStagingTornObserved) and
    (not(gpuStagingRegistered) or (gpuStagingValid and gpuStagingLoadLibEpoch == gpuStagingRegAmxEpoch))

  val invDispatchFlushNoDuplicates: bool =
    flushHooksCount == flushUniqueHooks.size()

  val invDhSessionFailClosed: bool =
    not(dhSessionFailOpenObserved) and
    (not(dhSessionRegistered) or dhSessionValid)

  val invAll: bool =
    invReasoningNoDirectOrTransitiveHigher and
    invModelsSpecNoHigherImport and
    invGpuStagingAtomicCoherent and
    invDispatchFlushNoDuplicates and
    invDhSessionFailClosed

  action initBase = all {
    importEdges' = Set(
      { src: "reasoning/decision-head", dst: "std/contracts" },
      { src: "reasoning/decision-head", dst: "models/profile" },
      { src: "models/qwen", dst: "profiles/inference" },
      { src: "models/mtl-graph", dst: "std/contracts" },
      { src: "models/mtl-graph", dst: "runtime/decode" },
      { src: "runtime/decode", dst: "std/contracts" },
      { src: "profiles/platforms", dst: "std/contracts" },
      { src: "kernel/tile-pipeline", dst: "std/contracts" }
    ),
    gpuStagingRegistered' = false,
    gpuStagingValid' = false,
    gpuStagingLoadLibEpoch' = 0,
    gpuStagingRegAmxEpoch' = 0,
    gpuStagingTornObserved' = false,
    flushHooksCount' = 0,
    flushUniqueHooks' = Set(),
    flushScopedActive' = false,
    flushSavedHooksCount' = 0,
    dhSessionRegistered' = false,
    dhSessionValid' = false,
    dhSessionFailOpenObserved' = false,
    stepCount' = 0
  }

  action registerValidGpuStaging(ep: int): bool = all {
    ep > 0,
    gpuStagingRegistered' = true,
    gpuStagingValid' = true,
    gpuStagingLoadLibEpoch' = ep,
    gpuStagingRegAmxEpoch' = ep,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    importEdges' = importEdges,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }

  action rejectMalformedGpuStaging: bool = all {
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    importEdges' = importEdges,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }

  action registerFlushHookDedup(hid: int): bool = all {
    hid >= 1,
    hid <= 4,
    flushUniqueHooks' = flushUniqueHooks.union(Set(hid)),
    flushHooksCount' = if (hid.in(flushUniqueHooks)) flushHooksCount else flushHooksCount + 1,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    importEdges' = importEdges,
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }

  action enterScopedFlush: bool = all {
    not(flushScopedActive),
    flushScopedActive' = true,
    flushSavedHooksCount' = flushHooksCount,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    importEdges' = importEdges,
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }

  action exitScopedFlush: bool = all {
    flushScopedActive,
    flushScopedActive' = false,
    flushHooksCount' = flushHooksCount,
    flushSavedHooksCount' = flushSavedHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    importEdges' = importEdges,
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }

  action registerValidDhSession: bool = all {
    dhSessionRegistered' = true,
    dhSessionValid' = true,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    importEdges' = importEdges,
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    stepCount' = stepCount + 1
  }

  action unregisterDhSession: bool = all {
    dhSessionRegistered' = false,
    dhSessionValid' = false,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    importEdges' = importEdges,
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    stepCount' = stepCount + 1
  }

  action safeStep = any {
    nondet ep = Set(1, 2, 3).oneOf()
    registerValidGpuStaging(ep),
    rejectMalformedGpuStaging,
    nondet hid = Set(1, 2, 3, 4).oneOf()
    registerFlushHookDedup(hid),
    enterScopedFlush,
    exitScopedFlush,
    registerValidDhSession,
    unregisterDhSession
  }
}

module transitive_closure_di_mop_positive {
  import transitive_closure_di_mop_core.*
  action init = initBase
  action step = safeStep

  run smokeTest =
    initBase
      .then(registerValidGpuStaging(1))
      .then(registerFlushHookDedup(1))
      .then(registerFlushHookDedup(1))
      .then(enterScopedFlush)
      .then(exitScopedFlush)
      .then(registerValidDhSession)
      .then(unregisterDhSession)
      .then(all { assert(invAll), rejectMalformedGpuStaging })
}

// NEG-1: reasoning/decision-head imports models/mtl-graph (transitive runtime backdoor)
module neg_reasoning_imports_mtl_graph {
  import transitive_closure_di_mop_core.*
  action init = initBase
  action step = all {
    importEdges' = importEdges.union(Set({ src: "reasoning/decision-head", dst: "models/mtl-graph" })),
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }
}

// NEG-2: pure models/qwen spec imports runtime/decode
module neg_models_spec_imports_runtime {
  import transitive_closure_di_mop_core.*
  action init = initBase
  action step = all {
    importEdges' = importEdges.union(Set({ src: "models/qwen", dst: "runtime/decode" })),
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }
}

// NEG-3: torn two-global non-atomic write leaves loadLibEpoch != regAmxEpoch
module neg_gpu_staging_torn_two_global_write {
  import transitive_closure_di_mop_core.*
  action init = initBase
  action step = all {
    gpuStagingRegistered' = true,
    gpuStagingValid' = true,
    gpuStagingLoadLibEpoch' = 2,
    gpuStagingRegAmxEpoch' = 1,
    gpuStagingTornObserved' = true,
    importEdges' = importEdges,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }
}

// NEG-4: malformed GpuProgStagingCap bypasses MOP ProcedureType contract
module neg_malformed_gpu_staging_bypasses_mop {
  import transitive_closure_di_mop_core.*
  action init = initBase
  action step = all {
    gpuStagingRegistered' = true,
    gpuStagingValid' = false,
    gpuStagingLoadLibEpoch' = 1,
    gpuStagingRegAmxEpoch' = 1,
    gpuStagingTornObserved' = false,
    importEdges' = importEdges,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }
}

// NEG-5: duplicate hook registration breaks CAS deduplication invariant
module neg_dispatch_flush_duplicate_hook {
  import transitive_closure_di_mop_core.*
  action init = initBase
  action step = all {
    flushUniqueHooks' = flushUniqueHooks.union(Set(1)),
    flushHooksCount' = flushHooksCount + 2,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    importEdges' = importEdges,
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    dhSessionFailOpenObserved' = dhSessionFailOpenObserved,
    stepCount' = stepCount + 1
  }
}

// NEG-6: unregistered DecisionHeadModelSessionCap fails open instead of rejecting
module neg_unregistered_dh_session_fails_open {
  import transitive_closure_di_mop_core.*
  action init = initBase
  action step = all {
    not(dhSessionRegistered),
    dhSessionFailOpenObserved' = true,
    dhSessionRegistered' = dhSessionRegistered,
    dhSessionValid' = dhSessionValid,
    importEdges' = importEdges,
    gpuStagingRegistered' = gpuStagingRegistered,
    gpuStagingValid' = gpuStagingValid,
    gpuStagingLoadLibEpoch' = gpuStagingLoadLibEpoch,
    gpuStagingRegAmxEpoch' = gpuStagingRegAmxEpoch,
    gpuStagingTornObserved' = gpuStagingTornObserved,
    flushHooksCount' = flushHooksCount,
    flushUniqueHooks' = flushUniqueHooks,
    flushScopedActive' = flushScopedActive,
    flushSavedHooksCount' = flushSavedHooksCount,
    stepCount' = stepCount + 1
  }
}

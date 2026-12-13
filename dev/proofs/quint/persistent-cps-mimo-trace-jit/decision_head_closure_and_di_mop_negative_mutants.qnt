// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Positive Model & 6 Surgical Negative Mutants for:
//   - Full 5-subsystem `reasoning/` closure below `{runtime, server}`
//     (`REASONING_IMPORTS_RUNTIME=0`, closing `reasoning/decision-head/`),
//   - Dual-slice `DecisionHeadGdnPoolCap.` + `DecisionHeadDeviceProgramCap.`
//     MOP contract gating & fail-closed unregistered behavior,
//   - `AscentEffectDispatcherCap.` passthrough-default & unregister hygiene,
//   - `ProcessMajfltProbeCap.` wait-free cross-actor visibility (zero thread-local drift).

module decision_head_di_mop_core {
  // Architectural closure counters
  var dhImportsRuntimeGdnPool: int
  var dhBackendImportsRuntimeDeviceProg: int

  // DecisionHead DeviceProgram MOP slice state
  var devProgRegistered: bool
  var devProgContractValid: bool
  var devProgUnregPredReturnsTrue: bool
  var devProgScopedDepth: int
  var devProgScopedLeaked: bool

  // AscentEffectDispatcher MOP slice state
  var effectRegistered: bool
  var effectStaleAfterUnregister: bool

  // ProcessMajfltProbe MOP slice state (cross-actor wait-free visibility)
  var majfltGlobalRegistered: bool
  var majfltActorBVisible: bool

  val invFullReasoningClosure =
    dhImportsRuntimeGdnPool == 0 and dhBackendImportsRuntimeDeviceProg == 0

  val invDevProgContractSound =
    (not(devProgRegistered) or devProgContractValid) and
    not(devProgUnregPredReturnsTrue) and
    not(devProgScopedLeaked)

  val invEffectUnregisterClean =
    not(effectStaleAfterUnregister)

  val invMajfltCrossActorVisible =
    not(majfltGlobalRegistered) or majfltActorBVisible

  val invAll =
    invFullReasoningClosure and
    invDevProgContractSound and
    invEffectUnregisterClean and
    invMajfltCrossActorVisible

  action initClean = all {
    dhImportsRuntimeGdnPool' = 0,
    dhBackendImportsRuntimeDeviceProg' = 0,
    devProgRegistered' = false,
    devProgContractValid' = true,
    devProgUnregPredReturnsTrue' = false,
    devProgScopedDepth' = 0,
    devProgScopedLeaked' = false,
    effectRegistered' = false,
    effectStaleAfterUnregister' = false,
    majfltGlobalRegistered' = false,
    majfltActorBVisible' = false,
  }

  action registerValidDevProg = all {
    devProgRegistered' = true,
    devProgContractValid' = true,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }

  action rejectMalformedDevProg = all {
    // Malformed registration rejected: state unchanged
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }

  action evalUnregPredFailClosed = all {
    not(devProgRegistered),
    devProgUnregPredReturnsTrue' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }

  action scopedDevProgEnterExit = all {
    devProgScopedDepth' = 0,
    devProgScopedLeaked' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }

  action registerEffectDispatcher = all {
    effectRegistered' = true,
    effectStaleAfterUnregister' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }

  action unregisterEffectDispatcherClean = all {
    effectRegistered' = false,
    effectStaleAfterUnregister' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }

  action registerMajfltWaitFree = all {
    majfltGlobalRegistered' = true,
    majfltActorBVisible' = true,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
  }

  action stepClean = any {
    registerValidDevProg,
    rejectMalformedDevProg,
    evalUnregPredFailClosed,
    scopedDevProgEnterExit,
    registerEffectDispatcher,
    unregisterEffectDispatcherClean,
    registerMajfltWaitFree,
  }
}

module decision_head_di_mop_positive {
  import decision_head_di_mop_core.*
  action init = initClean
  action step = stepClean

  run happyPathTest =
    initClean
      .then(evalUnregPredFailClosed)
      .then(rejectMalformedDevProg)
      .then(registerValidDevProg)
      .then(scopedDevProgEnterExit)
      .then(registerEffectDispatcher)
      .then(unregisterEffectDispatcherClean)
      .then(registerMajfltWaitFree)
      .expect(invAll)
}

// Negative Mutant 1: `reasoning/decision-head/decision-head.ss` re-imports `runtime/decode/gdn-lineage-pool`
module neg_decision_head_imports_runtime_gdn_pool {
  import decision_head_di_mop_core.*
  action init = initClean
  action step = all {
    dhImportsRuntimeGdnPool' = 1,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }
}

// Negative Mutant 2: `reasoning/decision-head/decision-head-backend.ss` re-imports `runtime/decode/device-program`
module neg_decision_head_backend_imports_runtime_device_program {
  import decision_head_di_mop_core.*
  action init = initClean
  action step = all {
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = 1,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }
}

// Negative Mutant 3: malformed DeviceProgram capability bypasses CLOS `contract-and` gate
module neg_malformed_dh_device_prog_bypasses_mop_contract {
  import decision_head_di_mop_core.*
  action init = initClean
  action step = all {
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = true,
    devProgContractValid' = false,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }
}

// Negative Mutant 4: unregistered `dh-gpu-program?` predicate fails open (`#t`)
module neg_unregistered_dh_gpu_predicate_fails_open {
  import decision_head_di_mop_core.*
  action init = initClean
  action step = all {
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = false,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = true,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }
}

// Negative Mutant 5: unregistering AscentEffectDispatcher leaves stale handler active
module neg_ascent_effect_unregister_leaves_stale_handler {
  import decision_head_di_mop_core.*
  action init = initClean
  action step = all {
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = false,
    effectStaleAfterUnregister' = true,
    majfltGlobalRegistered' = majfltGlobalRegistered,
    majfltActorBVisible' = majfltActorBVisible,
  }
}

// Negative Mutant 6: thread-local `make-parameter` hides global majflt probe registration from Actor B
module neg_majflt_probe_thread_local_drift_hides_registration {
  import decision_head_di_mop_core.*
  action init = initClean
  action step = all {
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg,
    devProgRegistered' = devProgRegistered,
    devProgContractValid' = devProgContractValid,
    devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue,
    devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister,
    majfltGlobalRegistered' = true,
    majfltActorBVisible' = false,
  }
}

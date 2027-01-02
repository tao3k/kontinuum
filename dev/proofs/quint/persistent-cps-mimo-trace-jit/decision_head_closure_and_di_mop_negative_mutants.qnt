// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/DecisionHeadDiMopSpec.lean`.
// Positive Model & 6 Oracle-Preserving Negative Mutants for Decision-Head DI-MOP Closure.

module decision_head_di_mop_core {
  var dhImportsRuntimeGdnPool: int
  var dhBackendImportsRuntimeDeviceProg: int
  var devProgRegistered: bool
  var devProgContractValid: bool
  var devProgUnregPredReturnsTrue: bool
  var devProgScopedDepth: int
  var devProgScopedLeaked: bool
  var effectRegistered: bool
  var effectStaleAfterUnregister: bool
  var majfltGlobalRegistered: bool
  var majfltActorBVisible: bool

  action init = all {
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

  action registerValidDevProg: bool = all {
    devProgRegistered' = true,
    devProgContractValid' = true,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth, devProgScopedLeaked' = devProgScopedLeaked, effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action rejectMalformedDevProg: bool = all {
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked, effectRegistered' = effectRegistered, effectStaleAfterUnregister' = effectStaleAfterUnregister, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action evalUnregPredFailClosed: bool = all {
    not(devProgRegistered),
    devProgUnregPredReturnsTrue' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgScopedDepth' = devProgScopedDepth, devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered, effectStaleAfterUnregister' = effectStaleAfterUnregister, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action scopedDevProgEnterExit: bool = all {
    devProgScopedDepth' = 0,
    devProgScopedLeaked' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action registerEffectDispatcher: bool = all {
    effectRegistered' = true,
    effectStaleAfterUnregister' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action unregisterEffectDispatcherClean: bool = all {
    effectRegistered' = false,
    effectStaleAfterUnregister' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action registerMajfltWaitFree: bool = all {
    majfltGlobalRegistered' = true,
    majfltActorBVisible' = true,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked, effectRegistered' = effectRegistered, effectStaleAfterUnregister' = effectStaleAfterUnregister,
  }

  action baseStep = any {
    registerValidDevProg,
    rejectMalformedDevProg,
    evalUnregPredFailClosed,
    scopedDevProgEnterExit,
    registerEffectDispatcher,
    unregisterEffectDispatcherClean,
    registerMajfltWaitFree,
  }

  val invFullReasoningClosure = ((dhImportsRuntimeGdnPool == 0) and (dhBackendImportsRuntimeDeviceProg == 0))
  val invDevProgContractSound = and {
    (not(devProgRegistered) or devProgContractValid),
    not(devProgUnregPredReturnsTrue),
    not(devProgScopedLeaked)
  }
  val invEffectUnregisterClean = not(effectStaleAfterUnregister)
  val invMajfltCrossActorVisible = (not(majfltGlobalRegistered) or majfltActorBVisible)

  val invAll = all {
    invFullReasoningClosure,
    invDevProgContractSound,
    invEffectUnregisterClean,
    invMajfltCrossActorVisible,
  }
}

module decision_head_di_mop_positive {
  import decision_head_di_mop_core.*
  export decision_head_di_mop_core.*

  action step = baseStep

  run happyPathTest =
    init
      .then(evalUnregPredFailClosed)
      .then(rejectMalformedDevProg)
      .then(registerValidDevProg)
      .then(scopedDevProgEnterExit)
      .then(registerEffectDispatcher)
      .then(unregisterEffectDispatcherClean)
      .then(registerMajfltWaitFree)
      .expect(invAll)
}

module neg_decision_head_imports_runtime_gdn_pool {
  import decision_head_di_mop_core.*

  action bugImportsGdnPool: bool = all {
    dhImportsRuntimeGdnPool' = 1,
    dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth, devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered, effectStaleAfterUnregister' = effectStaleAfterUnregister, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action step = any {
    baseStep,
    bugImportsGdnPool,
  }

  run happyPathTest =
    init
      .then(evalUnregPredFailClosed)
      .then(rejectMalformedDevProg)
      .then(registerValidDevProg)
      .then(scopedDevProgEnterExit)
      .then(registerEffectDispatcher)
      .then(unregisterEffectDispatcherClean)
      .then(registerMajfltWaitFree)
      .expect(invAll)
}

module neg_decision_head_backend_imports_runtime_device_program {
  import decision_head_di_mop_core.*

  action bugImportsDeviceProg: bool = all {
    dhBackendImportsRuntimeDeviceProg' = 1,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth, devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered, effectStaleAfterUnregister' = effectStaleAfterUnregister, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action step = any {
    baseStep,
    bugImportsDeviceProg,
  }

  run happyPathTest =
    init
      .then(evalUnregPredFailClosed)
      .then(rejectMalformedDevProg)
      .then(registerValidDevProg)
      .then(scopedDevProgEnterExit)
      .then(registerEffectDispatcher)
      .then(unregisterEffectDispatcherClean)
      .then(registerMajfltWaitFree)
      .expect(invAll)
}

module neg_malformed_dh_device_prog_bypasses_mop_contract {
  import decision_head_di_mop_core.*

  action rejectMalformedDevProg__mut: bool = all {
    devProgRegistered' = true,
    devProgContractValid' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth, devProgScopedLeaked' = devProgScopedLeaked, effectRegistered' = effectRegistered,
    effectStaleAfterUnregister' = effectStaleAfterUnregister, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action step = any {
    registerValidDevProg,
    rejectMalformedDevProg__mut,
    evalUnregPredFailClosed,
    scopedDevProgEnterExit,
    registerEffectDispatcher,
    unregisterEffectDispatcherClean,
    registerMajfltWaitFree,
  }

  run happyPathTest =
    init
      .then(evalUnregPredFailClosed)
      .then(rejectMalformedDevProg)
      .then(registerValidDevProg)
      .then(scopedDevProgEnterExit)
      .then(registerEffectDispatcher)
      .then(unregisterEffectDispatcherClean)
      .then(registerMajfltWaitFree)
      .expect(invAll)
}

module neg_unregistered_dh_gpu_predicate_fails_open {
  import decision_head_di_mop_core.*

  action evalUnregPredFailClosed__mut: bool = all {
    not(devProgRegistered),
    devProgUnregPredReturnsTrue' = true,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgScopedDepth' = devProgScopedDepth, devProgScopedLeaked' = devProgScopedLeaked,
    effectRegistered' = effectRegistered, effectStaleAfterUnregister' = effectStaleAfterUnregister, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action step = any {
    registerValidDevProg,
    rejectMalformedDevProg,
    evalUnregPredFailClosed__mut,
    scopedDevProgEnterExit,
    registerEffectDispatcher,
    unregisterEffectDispatcherClean,
    registerMajfltWaitFree,
  }

  run happyPathTest =
    init
      .then(evalUnregPredFailClosed)
      .then(rejectMalformedDevProg)
      .then(registerValidDevProg)
      .then(scopedDevProgEnterExit)
      .then(registerEffectDispatcher)
      .then(unregisterEffectDispatcherClean)
      .then(registerMajfltWaitFree)
      .expect(invAll)
}

module neg_ascent_effect_unregister_leaves_stale_handler {
  import decision_head_di_mop_core.*

  action unregisterEffectDispatcherClean__mut: bool = all {
    effectRegistered' = false,
    effectStaleAfterUnregister' = true,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked, majfltGlobalRegistered' = majfltGlobalRegistered, majfltActorBVisible' = majfltActorBVisible,
  }

  action step = any {
    registerValidDevProg,
    rejectMalformedDevProg,
    evalUnregPredFailClosed,
    scopedDevProgEnterExit,
    registerEffectDispatcher,
    unregisterEffectDispatcherClean__mut,
    registerMajfltWaitFree,
  }

  run happyPathTest =
    init
      .then(evalUnregPredFailClosed)
      .then(rejectMalformedDevProg)
      .then(registerValidDevProg)
      .then(scopedDevProgEnterExit)
      .then(registerEffectDispatcher)
      .then(unregisterEffectDispatcherClean)
      .then(registerMajfltWaitFree)
      .expect(invAll)
}

module neg_majflt_probe_thread_local_drift_hides_registration {
  import decision_head_di_mop_core.*

  action registerMajfltWaitFree__mut: bool = all {
    majfltGlobalRegistered' = true,
    majfltActorBVisible' = false,
    dhImportsRuntimeGdnPool' = dhImportsRuntimeGdnPool, dhBackendImportsRuntimeDeviceProg' = dhBackendImportsRuntimeDeviceProg, devProgRegistered' = devProgRegistered, devProgContractValid' = devProgContractValid, devProgUnregPredReturnsTrue' = devProgUnregPredReturnsTrue, devProgScopedDepth' = devProgScopedDepth,
    devProgScopedLeaked' = devProgScopedLeaked, effectRegistered' = effectRegistered, effectStaleAfterUnregister' = effectStaleAfterUnregister,
  }

  action step = any {
    registerValidDevProg,
    rejectMalformedDevProg,
    evalUnregPredFailClosed,
    scopedDevProgEnterExit,
    registerEffectDispatcher,
    unregisterEffectDispatcherClean,
    registerMajfltWaitFree__mut,
  }

  run happyPathTest =
    init
      .then(evalUnregPredFailClosed)
      .then(rejectMalformedDevProg)
      .then(registerValidDevProg)
      .then(scopedDevProgEnterExit)
      .then(registerEffectDispatcher)
      .then(unregisterEffectDispatcherClean)
      .then(registerMajfltWaitFree)
      .expect(invAll)
}

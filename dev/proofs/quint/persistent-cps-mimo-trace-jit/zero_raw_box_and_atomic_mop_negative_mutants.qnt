// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ZeroRawBoxAtomicMopSpec.lean`.
// Positive state machine + 6 oracle-preserving red-team delta mutants.

module zero_raw_box_base {
  var cfgHandle: int
  var cfgInvalidRejected: bool
  var cfgScopedRestored: bool
  var tunerCurRegime: int
  var tunerLastPatch: int
  var tunerLastSwapMs: int
  var tunerStepClock: int
  var cadenceInstalled: bool
  var cadenceUnregCount: int
  var cadenceStopCount: int
  var fifoFront: List[int]
  var fifoBack: List[int]
  var fifoModel: List[int]
  var fifoNextId: int
  var rawBoxCounts: List[int]

  pure def revList(xs: List[int]): List[int] =
    xs.foldl([], (acc, x) => [x].concat(acc))

  pure def fifoLogical(f: List[int], b: List[int]): List[int] =
    f.concat(revList(b))

  pure def sumCounts(xs: List[int]): int =
    xs.foldl(0, (acc, x) => (acc + x))

  action init = all {
    cfgHandle' = 0,
    cfgInvalidRejected' = true,
    cfgScopedRestored' = true,
    tunerCurRegime' = 0,
    tunerLastPatch' = 0,
    tunerLastSwapMs' = 0,
    tunerStepClock' = 1,
    cadenceInstalled' = true,
    cadenceUnregCount' = 0,
    cadenceStopCount' = 0,
    fifoFront' = [],
    fifoBack' = [],
    fifoModel' = [],
    fifoNextId' = 1,
    rawBoxCounts' = [0, 0, 0, 0, 0, 0, 0, 0],
  }

  action installValidCfg(h: int): bool = all {
    (h >= 1),
    (h <= 3),
    cfgHandle' = h,
    cfgInvalidRejected' = cfgInvalidRejected, cfgScopedRestored' = cfgScopedRestored, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs, tunerStepClock' = tunerStepClock,
    cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount, cadenceStopCount' = cadenceStopCount, fifoFront' = fifoFront, fifoBack' = fifoBack, fifoModel' = fifoModel,
    fifoNextId' = fifoNextId, rawBoxCounts' = rawBoxCounts,
  }

  action rejectMalformedCfg: bool = all {
    cfgInvalidRejected' = (cfgHandle >= 0),
    cfgHandle' = cfgHandle, cfgScopedRestored' = cfgScopedRestored, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs, tunerStepClock' = tunerStepClock,
    cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount, cadenceStopCount' = cadenceStopCount, fifoFront' = fifoFront, fifoBack' = fifoBack, fifoModel' = fifoModel,
    fifoNextId' = fifoNextId, rawBoxCounts' = rawBoxCounts,
  }

  action scopedCfgOverride(h: int, threw: bool): bool = all {
    (h >= 1),
    (h <= 3),
    cfgScopedRestored' = (threw or not(threw)),
    cfgHandle' = cfgHandle, cfgInvalidRejected' = cfgInvalidRejected, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs, tunerStepClock' = tunerStepClock,
    cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount, cadenceStopCount' = cadenceStopCount, fifoFront' = fifoFront, fifoBack' = fifoBack, fifoModel' = fifoModel,
    fifoNextId' = fifoNextId, rawBoxCounts' = rawBoxCounts,
  }

  action tunerAtomicHotswap(target: int): bool = all {
    (target >= 0),
    (target <= 4),
    tunerCurRegime' = target,
    tunerLastPatch' = target,
    tunerLastSwapMs' = tunerStepClock,
    tunerStepClock' = (tunerStepClock + 1),
    cfgHandle' = cfgHandle, cfgInvalidRejected' = cfgInvalidRejected, cfgScopedRestored' = cfgScopedRestored, cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount, cadenceStopCount' = cadenceStopCount,
    fifoFront' = fifoFront, fifoBack' = fifoBack, fifoModel' = fifoModel, fifoNextId' = fifoNextId, rawBoxCounts' = rawBoxCounts,
  }

  action cadenceAtomicShutdown: bool = all {
    cadenceInstalled' = false,
    cadenceUnregCount' = (if (cadenceInstalled) (cadenceUnregCount + 1) else cadenceUnregCount),
    cadenceStopCount' = (if (cadenceInstalled) (cadenceStopCount + 1) else cadenceStopCount),
    cfgHandle' = cfgHandle, cfgInvalidRejected' = cfgInvalidRejected, cfgScopedRestored' = cfgScopedRestored, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs,
    tunerStepClock' = tunerStepClock, fifoFront' = fifoFront, fifoBack' = fifoBack, fifoModel' = fifoModel, fifoNextId' = fifoNextId, rawBoxCounts' = rawBoxCounts,
  }

  action fifoPushBounded: bool = {
    val id = fifoNextId
    val curLen = fifoModel.length()
    val revBack = revList(fifoBack)
    val poppedFront = (if ((fifoFront.length() > 0)) slice(fifoFront, 1, fifoFront.length()) else (if ((revBack.length() > 0)) slice(revBack, 1, revBack.length()) else []))
    val poppedBack = (if ((fifoFront.length() > 0)) fifoBack else [])
    all {
      fifoFront' = (if ((curLen < 3)) fifoFront else poppedFront),
      fifoBack' = (if ((curLen < 3)) [id].concat(fifoBack) else [id].concat(poppedBack)),
      fifoModel' = (if ((curLen < 3)) fifoModel.concat([id]) else slice(fifoModel, 1, curLen).concat([id])),
      fifoNextId' = (id + 1),
      cfgHandle' = cfgHandle, cfgInvalidRejected' = cfgInvalidRejected, cfgScopedRestored' = cfgScopedRestored, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs,
      tunerStepClock' = tunerStepClock, cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount, cadenceStopCount' = cadenceStopCount, rawBoxCounts' = rawBoxCounts,
    }
  }

  action baseStep = any {
    {
      nondet h = oneOf(Set(1, 2, 3))
      installValidCfg(h)
    },
    rejectMalformedCfg,
    {
      nondet h = oneOf(Set(1, 2, 3))
      nondet threw = oneOf(Set(false, true))
      scopedCfgOverride(h, threw)
    },
    {
      nondet target = oneOf(Set(0, 1, 2, 3, 4))
      tunerAtomicHotswap(target)
    },
    cadenceAtomicShutdown,
    fifoPushBounded,
  }

  val invCfgValid = and {
    (cfgHandle >= 0),
    cfgInvalidRejected,
    cfgScopedRestored
  }
  val invTunerTearFree = (tunerLastPatch == tunerCurRegime)
  val invCadenceExactlyOnce = and {
    (cadenceUnregCount <= 1),
    (cadenceStopCount <= 1),
    (not(cadenceInstalled) implies ((cadenceUnregCount == 1) and (cadenceStopCount == 1)))
  }
  val invFifoExact = ((fifoModel.length() <= 3) and (fifoLogical(fifoFront, fifoBack) == fifoModel))
  val invZeroRawBoxes = (sumCounts(rawBoxCounts) == 0)

  val invAll = all {
    invCfgValid,
    invTunerTearFree,
    invCadenceExactlyOnce,
    invFifoExact,
    invZeroRawBoxes,
  }
}

module zero_raw_box_positive {
  import zero_raw_box_base.*
  export zero_raw_box_base.*

  action step = baseStep

  run positiveLifecycleTest =
    init
      .then(installValidCfg(2))
      .then(scopedCfgOverride(3, true))
      .then(tunerAtomicHotswap(3))
      .then(cadenceAtomicShutdown)
      .then(cadenceAtomicShutdown)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .expect(and {
    invAll,
    (cfgHandle == 2),
    (cadenceStopCount == 1),
    (fifoModel == [2, 3, 4])
  })
}

module neg_dynamic_config_accepts_malformed_scalar {
  import zero_raw_box_base.*

  action installValidCfg__mut(h: int): bool = all {
    cfgHandle' = h,
    cfgInvalidRejected' = cfgInvalidRejected, cfgScopedRestored' = cfgScopedRestored, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs, tunerStepClock' = tunerStepClock,
    cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount, cadenceStopCount' = cadenceStopCount, fifoFront' = fifoFront, fifoBack' = fifoBack, fifoModel' = fifoModel,
    fifoNextId' = fifoNextId, rawBoxCounts' = rawBoxCounts,
  }

  action step = any {
    {
      nondet h = oneOf(Set(-1, 1))
      installValidCfg__mut(h)
    },
    rejectMalformedCfg,
    {
      nondet h = oneOf(Set(1, 2, 3))
      nondet threw = oneOf(Set(false, true))
      scopedCfgOverride(h, threw)
    },
    {
      nondet target = oneOf(Set(0, 1, 2, 3, 4))
      tunerAtomicHotswap(target)
    },
    cadenceAtomicShutdown,
    fifoPushBounded,
  }

  run positiveLifecycleTest =
    init
      .then(installValidCfg(2))
      .then(scopedCfgOverride(3, true))
      .then(tunerAtomicHotswap(3))
      .then(cadenceAtomicShutdown)
      .then(cadenceAtomicShutdown)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .expect(and {
    invAll,
    (cfgHandle == 2),
    (cadenceStopCount == 1),
    (fifoModel == [2, 3, 4])
  })
}

module neg_dynamic_config_scoped_override_leaks_on_exception {
  import zero_raw_box_base.*

  action scopedCfgOverride__mut(h: int, threw: bool): bool = all {
    (h >= 1),
    (h <= 3),
    cfgScopedRestored' = not(threw),
    cfgHandle' = cfgHandle, cfgInvalidRejected' = cfgInvalidRejected, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs, tunerStepClock' = tunerStepClock,
    cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount, cadenceStopCount' = cadenceStopCount, fifoFront' = fifoFront, fifoBack' = fifoBack, fifoModel' = fifoModel,
    fifoNextId' = fifoNextId, rawBoxCounts' = rawBoxCounts,
  }

  action step = any {
    {
      nondet h = oneOf(Set(1, 2, 3))
      installValidCfg(h)
    },
    rejectMalformedCfg,
    {
      nondet h = oneOf(Set(1, 2, 3))
      nondet threw = oneOf(Set(false, true))
      scopedCfgOverride__mut(h, threw)
    },
    {
      nondet target = oneOf(Set(0, 1, 2, 3, 4))
      tunerAtomicHotswap(target)
    },
    cadenceAtomicShutdown,
    fifoPushBounded,
  }

  run positiveLifecycleTest =
    init
      .then(installValidCfg(2))
      .then(scopedCfgOverride(3, true))
      .then(tunerAtomicHotswap(3))
      .then(cadenceAtomicShutdown)
      .then(cadenceAtomicShutdown)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .expect(and {
    invAll,
    (cfgHandle == 2),
    (cadenceStopCount == 1),
    (fifoModel == [2, 3, 4])
  })
}

module neg_tuner_non_atomic_torn_regime_and_patch_read {
  import zero_raw_box_base.*

  action tunerAtomicHotswap__mut(target: int): bool = all {
    (target >= 0),
    (target <= 4),
    tunerCurRegime' = target,
    tunerLastSwapMs' = tunerStepClock,
    tunerStepClock' = (tunerStepClock + 1),
    cfgHandle' = cfgHandle, cfgInvalidRejected' = cfgInvalidRejected, cfgScopedRestored' = cfgScopedRestored, tunerLastPatch' = tunerLastPatch, cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount,
    cadenceStopCount' = cadenceStopCount, fifoFront' = fifoFront, fifoBack' = fifoBack, fifoModel' = fifoModel, fifoNextId' = fifoNextId, rawBoxCounts' = rawBoxCounts,
  }

  action step = any {
    {
      nondet h = oneOf(Set(1, 2, 3))
      installValidCfg(h)
    },
    rejectMalformedCfg,
    {
      nondet h = oneOf(Set(1, 2, 3))
      nondet threw = oneOf(Set(false, true))
      scopedCfgOverride(h, threw)
    },
    {
      nondet target = oneOf(Set(0, 1, 2, 3, 4))
      tunerAtomicHotswap__mut(target)
    },
    cadenceAtomicShutdown,
    fifoPushBounded,
  }

  run positiveLifecycleTest =
    init
      .then(installValidCfg(2))
      .then(scopedCfgOverride(3, true))
      .then(tunerAtomicHotswap(3))
      .then(cadenceAtomicShutdown)
      .then(cadenceAtomicShutdown)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .expect(and {
    invAll,
    (cfgHandle == 2),
    (cadenceStopCount == 1),
    (fifoModel == [2, 3, 4])
  })
}

module neg_cadence_teardown_double_invokes_stop_hook {
  import zero_raw_box_base.*

  action cadenceAtomicShutdown__mut: bool = all {
    cadenceInstalled' = false,
    cadenceUnregCount' = (if (cadenceInstalled) (cadenceUnregCount + 1) else cadenceUnregCount),
    cadenceStopCount' = (cadenceStopCount + 1),
    cfgHandle' = cfgHandle, cfgInvalidRejected' = cfgInvalidRejected, cfgScopedRestored' = cfgScopedRestored, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs,
    tunerStepClock' = tunerStepClock, fifoFront' = fifoFront, fifoBack' = fifoBack, fifoModel' = fifoModel, fifoNextId' = fifoNextId, rawBoxCounts' = rawBoxCounts,
  }

  action step = any {
    {
      nondet h = oneOf(Set(1, 2, 3))
      installValidCfg(h)
    },
    rejectMalformedCfg,
    {
      nondet h = oneOf(Set(1, 2, 3))
      nondet threw = oneOf(Set(false, true))
      scopedCfgOverride(h, threw)
    },
    {
      nondet target = oneOf(Set(0, 1, 2, 3, 4))
      tunerAtomicHotswap(target)
    },
    cadenceAtomicShutdown__mut,
    fifoPushBounded,
  }

  run positiveLifecycleTest =
    init
      .then(installValidCfg(2))
      .then(scopedCfgOverride(3, true))
      .then(tunerAtomicHotswap(3))
      .then(cadenceAtomicShutdown)
      .then(cadenceAtomicShutdown)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .expect(and {
    invAll,
    (cfgHandle == 2),
    (cadenceStopCount == 1),
    (fifoModel == [2, 3, 4])
  })
}

module neg_fifo_eviction_drops_newest_instead_of_oldest {
  import zero_raw_box_base.*

  action fifoPushBounded__mut: bool = {
    val id = fifoNextId
    val curLen = fifoModel.length()
    val revBack = revList(fifoBack)
    val poppedFront = (if ((fifoFront.length() > 0)) slice(fifoFront, 1, fifoFront.length()) else (if ((revBack.length() > 0)) slice(revBack, 1, revBack.length()) else []))
    val poppedBack = (if ((fifoFront.length() > 0)) fifoBack else [])
    all {
      fifoFront' = (if ((curLen < 3)) fifoFront else poppedFront),
      fifoBack' = (if ((curLen < 3)) [id].concat(fifoBack) else fifoBack),
      fifoModel' = (if ((curLen < 3)) fifoModel.concat([id]) else slice(fifoModel, 1, curLen).concat([id])),
      fifoNextId' = (id + 1),
      cfgHandle' = cfgHandle, cfgInvalidRejected' = cfgInvalidRejected, cfgScopedRestored' = cfgScopedRestored, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs,
      tunerStepClock' = tunerStepClock, cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount, cadenceStopCount' = cadenceStopCount, rawBoxCounts' = rawBoxCounts,
    }
  }

  action step = any {
    {
      nondet h = oneOf(Set(1, 2, 3))
      installValidCfg(h)
    },
    rejectMalformedCfg,
    {
      nondet h = oneOf(Set(1, 2, 3))
      nondet threw = oneOf(Set(false, true))
      scopedCfgOverride(h, threw)
    },
    {
      nondet target = oneOf(Set(0, 1, 2, 3, 4))
      tunerAtomicHotswap(target)
    },
    cadenceAtomicShutdown,
    fifoPushBounded__mut,
  }

  run positiveLifecycleTest =
    init
      .then(installValidCfg(2))
      .then(scopedCfgOverride(3, true))
      .then(tunerAtomicHotswap(3))
      .then(cadenceAtomicShutdown)
      .then(cadenceAtomicShutdown)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .expect(and {
    invAll,
    (cfgHandle == 2),
    (cadenceStopCount == 1),
    (fifoModel == [2, 3, 4])
  })
}

module neg_raw_box_global_gate_ignores_server_module {
  import zero_raw_box_base.*

  action bugInstallServerRawBox: bool = all {
    rawBoxCounts' = [0, 0, 0, 0, 0, 0, 0, 1],
    cfgHandle' = cfgHandle, cfgInvalidRejected' = cfgInvalidRejected, cfgScopedRestored' = cfgScopedRestored, tunerCurRegime' = tunerCurRegime, tunerLastPatch' = tunerLastPatch, tunerLastSwapMs' = tunerLastSwapMs,
    tunerStepClock' = tunerStepClock, cadenceInstalled' = cadenceInstalled, cadenceUnregCount' = cadenceUnregCount, cadenceStopCount' = cadenceStopCount, fifoFront' = fifoFront, fifoBack' = fifoBack,
    fifoModel' = fifoModel, fifoNextId' = fifoNextId,
  }

  action step = any {
    baseStep,
    bugInstallServerRawBox,
  }

  run positiveLifecycleTest =
    init
      .then(installValidCfg(2))
      .then(scopedCfgOverride(3, true))
      .then(tunerAtomicHotswap(3))
      .then(cadenceAtomicShutdown)
      .then(cadenceAtomicShutdown)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .then(fifoPushBounded)
      .expect(and {
    invAll,
    (cfgHandle == 2),
    (cadenceStopCount == 1),
    (fifoModel == [2, 3, 4])
  })
}

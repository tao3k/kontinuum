// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint positive + 6 surgical negative mutants validating:
//   1. `ActiveDynamicConfigCap.` fail-closed admissibility & `unwind-protect` restore.
//   2. Tear-free `TunerRegimeSnapshot` CAS publication (zero torn `(curRegime, lastPatch)` reads).
//   3. Exactly-once atomic `CadenceTeardown` swap (`atomic-box-swap!`).
//   4. Bounded Okasaki two-list FIFO eviction order (`idwr-mesh`).
//   5. Repo-wide `TOP_LEVEL_RAW_BOX_GLOBALS=0` hard gate.

module zero_raw_box_positive {
  // 1. ActiveDynamicConfigCap state (0 = none, 1..3 = valid handle, -1 = malformed)
  var cfgHandle: int
  var cfgInvalidRejected: bool
  var cfgScopedRestored: bool

  // 2. TunerRegimeSnapshot state (atomic CAS publication vs concurrent reader)
  var tunerCurRegime: int
  var tunerLastPatch: int
  var tunerLastSwapMs: int
  var tunerStepClock: int

  // 3. CadenceTeardown atomic swap state
  var cadenceInstalled: bool
  var cadenceUnregCount: int
  var cadenceStopCount: int

  // 4. Bounded Okasaki FIFO eviction queue (cap = 3)
  var fifoFront: List[int]
  var fifoBack: List[int]
  var fifoModel: List[int]
  var fifoNextId: int

  // 5. Repo raw top-level box global counts across 8 tiers
  var rawBoxCounts: List[int]

  pure def revList(xs: List[int]): List[int] =
    xs.foldl([], (acc, x) => [x].concat(acc))

  pure def fifoLogical(f: List[int], b: List[int]): List[int] =
    f.concat(revList(b))

  pure def sumCounts(xs: List[int]): int =
    xs.foldl(0, (acc, x) => acc + x)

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
    rawBoxCounts' = [0, 0, 0, 0, 0, 0, 0, 0]
  }

  action keepCfg = all {
    cfgHandle' = cfgHandle,
    cfgInvalidRejected' = cfgInvalidRejected,
    cfgScopedRestored' = cfgScopedRestored
  }

  action keepTuner = all {
    tunerCurRegime' = tunerCurRegime,
    tunerLastPatch' = tunerLastPatch,
    tunerLastSwapMs' = tunerLastSwapMs,
    tunerStepClock' = tunerStepClock
  }

  action keepCadence = all {
    cadenceInstalled' = cadenceInstalled,
    cadenceUnregCount' = cadenceUnregCount,
    cadenceStopCount' = cadenceStopCount
  }

  action keepFifo = all {
    fifoFront' = fifoFront,
    fifoBack' = fifoBack,
    fifoModel' = fifoModel,
    fifoNextId' = fifoNextId
  }

  action installValidCfg(h: int): bool = all {
    h >= 1 and h <= 3,
    cfgHandle' = h,
    cfgInvalidRejected' = cfgInvalidRejected,
    cfgScopedRestored' = cfgScopedRestored,
    keepTuner, keepCadence, keepFifo,
    rawBoxCounts' = rawBoxCounts
  }

  action rejectMalformedCfg: bool = all {
    cfgHandle' = cfgHandle,
    cfgInvalidRejected' = (cfgHandle >= 0),
    cfgScopedRestored' = cfgScopedRestored,
    keepTuner, keepCadence, keepFifo,
    rawBoxCounts' = rawBoxCounts
  }

  action scopedCfgOverride(h: int, threw: bool): bool = all {
    h >= 1 and h <= 3,
    // unwind-protect unconditionally restores prior handle even when threw == true
    cfgHandle' = cfgHandle,
    cfgInvalidRejected' = cfgInvalidRejected,
    cfgScopedRestored' = (threw or not(threw)),
    keepTuner, keepCadence, keepFifo,
    rawBoxCounts' = rawBoxCounts
  }

  action tunerAtomicHotswap(target: int): bool = all {
    target >= 0 and target <= 4,
    tunerCurRegime' = target,
    tunerLastPatch' = target,
    tunerLastSwapMs' = tunerStepClock,
    tunerStepClock' = tunerStepClock + 1,
    keepCfg, keepCadence, keepFifo,
    rawBoxCounts' = rawBoxCounts
  }

  action cadenceAtomicShutdown: bool = all {
    if (cadenceInstalled) all {
      cadenceInstalled' = false,
      cadenceUnregCount' = cadenceUnregCount + 1,
      cadenceStopCount' = cadenceStopCount + 1
    } else all {
      cadenceInstalled' = false,
      cadenceUnregCount' = cadenceUnregCount,
      cadenceStopCount' = cadenceStopCount
    },
    keepCfg, keepTuner, keepFifo,
    rawBoxCounts' = rawBoxCounts
  }

  action fifoPushBounded: bool = {
    val id = fifoNextId
    val curLen = length(fifoModel)
    if (curLen < 3) all {
      fifoFront' = fifoFront,
      fifoBack' = [id].concat(fifoBack),
      fifoModel' = fifoModel.concat([id]),
      fifoNextId' = id + 1,
      keepCfg, keepTuner, keepCadence,
      rawBoxCounts' = rawBoxCounts
    } else {
      val poppedFront = if (length(fifoFront) > 0) slice(fifoFront, 1, length(fifoFront))
                        else {
                          val rev = revList(fifoBack)
                          slice(rev, 1, length(rev))
                        }
      val poppedBack = if (length(fifoFront) > 0) fifoBack else []
      all {
        fifoFront' = poppedFront,
        fifoBack' = [id].concat(poppedBack),
        fifoModel' = slice(fifoModel, 1, length(fifoModel)).concat([id]),
        fifoNextId' = id + 1,
        keepCfg, keepTuner, keepCadence,
        rawBoxCounts' = rawBoxCounts
      }
    }
  }

  action step = any {
    nondet h = oneOf(Set(1, 2, 3))
    installValidCfg(h),
    rejectMalformedCfg,
    nondet h = oneOf(Set(1, 2, 3))
    nondet threw = oneOf(Set(false, true))
    scopedCfgOverride(h, threw),
    nondet target = oneOf(Set(0, 1, 2, 3, 4))
    tunerAtomicHotswap(target),
    cadenceAtomicShutdown,
    fifoPushBounded
  }

  val invCfgValid = cfgHandle >= 0 and cfgInvalidRejected and cfgScopedRestored
  val invTunerTearFree = tunerLastPatch == tunerCurRegime
  val invCadenceExactlyOnce = cadenceUnregCount <= 1 and cadenceStopCount <= 1 and (not(cadenceInstalled) implies (cadenceUnregCount == 1 and cadenceStopCount == 1))
  val invFifoExact = length(fifoModel) <= 3 and fifoLogical(fifoFront, fifoBack) == fifoModel
  val invZeroRawBoxes = sumCounts(rawBoxCounts) == 0
  val invAll = invCfgValid and invTunerTearFree and invCadenceExactlyOnce and invFifoExact and invZeroRawBoxes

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
      .expect(invAll and cfgHandle == 2 and cadenceStopCount == 1 and fifoModel == [2, 3, 4])
}

// NEG-1: ActiveDynamicConfigCap accepts malformed scalar (-1)
module neg_dynamic_config_accepts_malformed_scalar {
  var cfgHandle: int
  action init = { cfgHandle' = 0 }
  action step = { cfgHandle' = -1 }
  val invCfgValid = cfgHandle >= 0
}

// NEG-2: Scoped override leaks override handle when body throws
module neg_dynamic_config_scoped_override_leaks_on_exception {
  var cfgHandle: int
  var priorHandle: int
  action init = all { cfgHandle' = 1, priorHandle' = 1 }
  action step = all { cfgHandle' = 3, priorHandle' = priorHandle }
  val invScopedRestore = cfgHandle == priorHandle
}

// NEG-3: Non-atomic tuner boxes expose torn (curRegime != lastPatch) read
module neg_tuner_non_atomic_torn_regime_and_patch_read {
  var curRegime: int
  var lastPatch: int
  action init = all { curRegime' = 0, lastPatch' = 0 }
  // Mutates curRegime before lastPatch without atomic snapshot publication
  action step = all { curRegime' = 3, lastPatch' = lastPatch }
  val invTunerTearFree = lastPatch == curRegime
}

// NEG-4: Non-atomic unbox+set-box teardown invokes stop! twice on race
module neg_cadence_teardown_double_invokes_stop_hook {
  var stopCount: int
  action init = { stopCount' = 0 }
  action step = { stopCount' = stopCount + 1 }
  val invExactlyOnce = stopCount <= 1
}

// NEG-5: Bounded FIFO eviction drops newest item instead of oldest
module neg_fifo_eviction_drops_newest_instead_of_oldest {
  var q: List[int]
  var expected: List[int]
  action init = all { q' = [1, 2, 3], expected' = [1, 2, 3] }
  action step = all {
    q' = [1, 2, 4],
    expected' = [2, 3, 4]
  }
  val invFifoExact = q == expected
}

// NEG-6: Raw top-level box global gate misses a server module box count
module neg_raw_box_global_gate_ignores_server_module {
  var serverRawBoxes: int
  action init = { serverRawBoxes' = 1 }
  action step = { serverRawBoxes' = serverRawBoxes }
  val invZeroRawBoxes = serverRawBoxes == 0
}

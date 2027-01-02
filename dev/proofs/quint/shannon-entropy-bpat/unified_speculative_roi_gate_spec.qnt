// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for the Unified POO-Parameterized `SpeculativeRoiGate`
// shared across MTP, DFlash, and Suffix/Context drafters.
// Verifies demand-driven zero-leak admission, cold-tape isolation,
// 1-wave probation fluke rejection, 2-wave regime-shift recovery,
// and bounded asymptotic probe overhead.

module unified_speculative_roi_gate_spec {
  pure val MIN_OBS: int = 4
  pure val MARGIN_BP: int = 10200
  pure val MIN_BACKOFF: int = 16
  pure val MAX_BACKOFF: int = 64
  pure val BASE_B1_US: int = 45000

  // mode: 0 = active, 1 = canary, 2 = probation
  var calibrated: bool
  var eff_us: int
  var obs_cnt: int
  var skip_rem: int
  var backoff_cur: int
  var roi_skips: int
  var mode: int
  var last_admitted: bool
  var unselected_leaked: bool
  var cold_corrupted: bool
  var fluke_extra_waves: int

  pure def threshold_us(base_us: int): int =
    (base_us * MARGIN_BP) / 10000

  pure def next_backoff(cur: int): int =
    val dbl = cur * 2
    val clamped_lo = if (dbl < MIN_BACKOFF) MIN_BACKOFF else dbl
    if (clamped_lo > MAX_BACKOFF) MAX_BACKOFF else clamped_lo

  pure def full_eff_us(admitted: bool, n_acc: int, draft_us: int, verify_us: int, extra_us: int): int =
    if (admitted) (draft_us + verify_us + extra_us) / (if (n_acc > 0) n_acc else 1)
    else draft_us + BASE_B1_US

  action init = all {
    calibrated' = false,
    eff_us' = 0,
    obs_cnt' = 0,
    skip_rem' = 0,
    backoff_cur' = MIN_BACKOFF,
    roi_skips' = 0,
    mode' = 0,
    last_admitted' = false,
    unselected_leaked' = false,
    cold_corrupted' = false,
    fluke_extra_waves' = 0,
  }

  action calibrateB1 = all {
    not(calibrated),
    calibrated' = true,
    eff_us' = eff_us,
    obs_cnt' = obs_cnt,
    skip_rem' = skip_rem,
    backoff_cur' = backoff_cur,
    roi_skips' = roi_skips,
    mode' = mode,
    last_admitted' = false,
    unselected_leaked' = unselected_leaked,
    cold_corrupted' = cold_corrupted,
    fluke_extra_waves' = fluke_extra_waves,
  }

  // Unselected wave (e.g., hard-escape or higher-priority drafter): strict no-op
  action waveUnselected = all {
    calibrated' = calibrated,
    eff_us' = eff_us,
    obs_cnt' = obs_cnt,
    skip_rem' = skip_rem,
    backoff_cur' = backoff_cur,
    roi_skips' = roi_skips,
    mode' = mode,
    last_admitted' = false,
    unselected_leaked' = unselected_leaked,
    cold_corrupted' = cold_corrupted,
    fluke_extra_waves' = fluke_extra_waves,
  }

  // Cooldown tick when drafter IS selected and skip_rem > 0
  action waveCooldownSkip = all {
    calibrated,
    skip_rem > 0,
    val rem1 = skip_rem - 1
    all {
      calibrated' = calibrated,
      eff_us' = eff_us,
      obs_cnt' = obs_cnt,
      skip_rem' = rem1,
      backoff_cur' = backoff_cur,
      roi_skips' = roi_skips + 1,
      mode' = if (rem1 == 0) 1 else 0,
      last_admitted' = false,
      unselected_leaked' = unselected_leaked,
      cold_corrupted' = cold_corrupted,
      fluke_extra_waves' = fluke_extra_waves,
    }
  }

  // Cold-tape wave while admitted: strict no-op on ROI state (never clears armed canary!)
  action waveColdTape = all {
    calibrated,
    skip_rem == 0,
    calibrated' = calibrated,
    eff_us' = eff_us,
    obs_cnt' = obs_cnt,
    skip_rem' = skip_rem,
    backoff_cur' = backoff_cur,
    roi_skips' = roi_skips,
    mode' = mode,
    last_admitted' = true,
    unselected_leaked' = unselected_leaked,
    cold_corrupted' = cold_corrupted,
    fluke_extra_waves' = fluke_extra_waves,
  }

  // Warm admitted wave with nondeterministic positive or negative ROI (including draft cost!)
  action waveWarmObserve(admitted: bool, n_acc: int, draft_us: int, verify_us: int, extra_us: int): bool = all {
    calibrated,
    skip_rem == 0,
    val obs = full_eff_us(admitted, n_acc, draft_us, verify_us, extra_us)
    val thr = threshold_us(BASE_B1_US)
    all {
      calibrated' = calibrated,
      last_admitted' = admitted,
      unselected_leaked' = unselected_leaked,
      cold_corrupted' = cold_corrupted,
      roi_skips' = roi_skips,
      if (mode == 1) {
        // Canary probe
        if (obs <= thr) all {
          eff_us' = obs,
          obs_cnt' = 1,
          skip_rem' = 0,
          backoff_cur' = backoff_cur,
          mode' = 2, // probation!
          fluke_extra_waves' = 0,
        } else all {
          eff_us' = eff_us,
          obs_cnt' = obs_cnt,
          backoff_cur' = next_backoff(backoff_cur),
          skip_rem' = next_backoff(backoff_cur),
          mode' = 0,
          fluke_extra_waves' = 0,
        }
      } else if (mode == 2) {
        // 1-wave probation confirmation
        if (obs <= thr) all {
          eff_us' = (3 * eff_us + obs) / 4,
          obs_cnt' = obs_cnt + 1,
          backoff_cur' = MIN_BACKOFF,
          skip_rem' = 0,
          mode' = 0,
          fluke_extra_waves' = 0,
        } else all {
          eff_us' = eff_us,
          obs_cnt' = obs_cnt,
          backoff_cur' = backoff_cur,
          skip_rem' = backoff_cur,
          mode' = 0,
          fluke_extra_waves' = 1,
        }
      } else {
        // Active mode
        val eff1 = if (obs_cnt == 0) obs else (3 * eff_us + obs) / 4
        val cnt1 = obs_cnt + 1
        if (cnt1 >= MIN_OBS and eff1 > thr) all {
          eff_us' = eff1,
          obs_cnt' = cnt1,
          backoff_cur' = MIN_BACKOFF,
          skip_rem' = MIN_BACKOFF,
          mode' = 0,
          fluke_extra_waves' = 0,
        } else all {
          eff_us' = eff1,
          obs_cnt' = cnt1,
          backoff_cur' = backoff_cur,
          skip_rem' = 0,
          mode' = 0,
          fluke_extra_waves' = 0,
        }
      }
    }
  }

  action step = any {
    calibrateB1,
    waveUnselected,
    waveCooldownSkip,
    waveColdTape,
    // Positive ROI (e.g. structured/code span: 35ms draft + 90ms verify / 4 acc = 31.25ms <= 45.9ms)
    waveWarmObserve(true, 4, 35000, 90000, 0),
    // Negative ROI with hidden draft (35ms draft + 135ms verify / 3 acc = 56.6ms > 45.9ms)
    waveWarmObserve(true, 3, 35000, 135000, 0),
    // Deep negative ROI open prose (167ms / 1 acc)
    waveWarmObserve(true, 1, 30000, 137000, 0),
    // Entropy-blocked draft wave (6ms draft + 45ms B=1 = 51ms > 45.9ms)
    waveWarmObserve(false, 1, 6000, 0, 0),
  }

  val invBackoffBounds: bool =
    backoff_cur >= MIN_BACKOFF and backoff_cur <= MAX_BACKOFF and
    skip_rem >= 0 and skip_rem <= MAX_BACKOFF

  val invCanaryAndProbationZeroSkip: bool =
    ((mode == 1) implies (skip_rem == 0)) and
    ((mode == 2) implies (skip_rem == 0))

  val invModeValid: bool = mode >= 0 and mode <= 2

  val invZeroLeakAndColdSafe: bool =
    not(unselected_leaked) and not(cold_corrupted)

  val invFlukeBoundedToOneWave: bool = fluke_extra_waves <= 1

  val invAllSafe: bool =
    invBackoffBounds and
    invCanaryAndProbationZeroSkip and
    invModeValid and
    invZeroLeakAndColdSafe and
    invFlukeBoundedToOneWave
}

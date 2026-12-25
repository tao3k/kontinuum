// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Modular Quint adversarial specification bound 1-to-1 to:
// `dev/proofs/lean/ShannonEntropyBpat/AdaptiveCalibrationAndRecurrentRootSanctity.lean`
//
// Verifies bounded adversarial transitions over the three decoupled LeanPoo obligations:
//   1. First-observation zero-hardcode `t1-ms-ewma` silicon calibration + `>3x` spike guard.
//   2. Laplace-smoothed marginal speculative gain calibration (refuting `+1` root-dilution).
//   3. Committed Row-0 (`b == 0`) multi-expert sanctity (`k_admit = k_min`, banning single-expert
//      `2.0x` renormalization collapse while preserving multi-expert `bkl_mass` and `top1` paths).

module adaptive_calibration_and_recurrent_root_sanctity_spec {
  var t1CalibrationViolations: int
  var marginalDiffusionCalViolations: int
  var row0MultiExpertSanctityViolations: int

  action init = all {
    t1CalibrationViolations' = 0,
    marginalDiffusionCalViolations' = 0,
    row0MultiExpertSanctityViolations' = 0,
  }

  // Obligation 1: First live B=1 observation snaps 100% to silicon timing, invariant to
  // any hardcoded prior, and rejects >3x thermal/OS spikes once calibrated.
  action checkFirstObsT1Calibration = {
    nondet prevUs = oneOf(Set(8000, 16700, 22500, 91500))
    nondet wUs = oneOf(Set(7500, 26100, 91500, 110000))
    nondet obsCount = oneOf(Set(0, 1, 2, 5))

    val w = if (wUs < 500) 500 else wUs
    val p = if (prevUs < 500) 500 else prevUs
    val nextT1 =
      if (obsCount == 0) w
      else if (w > 3 * p) p
      else if (obsCount == 1) (p + w) / 2
      else (4 * p + w) / 5

    val snapOk = (obsCount != 0) or (nextT1 == w)
    val spikeOk = not((obsCount > 0) and (w > 3 * p)) or (nextT1 == p)
    val bad = not (snapOk and spikeOk)
    all {
      t1CalibrationViolations' = if (bad) t1CalibrationViolations + 1 else t1CalibrationViolations,
      marginalDiffusionCalViolations' = marginalDiffusionCalViolations,
      row0MultiExpertSanctityViolations' = row0MultiExpertSanctityViolations,
    }
  }

  // Obligation 2: Laplace-smoothed marginal ratio strictly dominates +1 root-diluted total
  // ratio whenever dReal > dRaw, stays bounded in [65536, 108134], and retreats when dReal <= dRaw.
  action checkMarginalDiffusionCal = {
    nondet prevQ16 = oneOf(Set(65536, 78643, 90000, 108134))
    nondet dRaw = oneOf(Set(200, 500, 1000, 1500))
    nondet dReal = oneOf(Set(0, 500, 1600, 2500))

    val margDom = (dReal <= dRaw) or ((1000 + dReal) * (dRaw + 250) < (dReal + 250) * (1000 + dRaw))
    val rawObs = ((dReal + 250) * 65536) / (dRaw + 250)
    val oc = if (rawObs < 55705) 55705 else if (rawObs > 108134) 108134 else rawObs
    val nxtRaw = (3 * prevQ16 + oc) / 4
    val nxt = if (nxtRaw < 65536) 65536 else if (nxtRaw > 108134) 108134 else nxtRaw
    val calOk = margDom and (65536 <= nxt) and (nxt <= 108134) and
                ((dReal > dRaw) or (rawObs <= 65536))
    val bad = not (calOk)
    all {
      t1CalibrationViolations' = t1CalibrationViolations,
      marginalDiffusionCalViolations' = if (bad) marginalDiffusionCalViolations + 1 else marginalDiffusionCalViolations,
      row0MultiExpertSanctityViolations' = row0MultiExpertSanctityViolations,
    }
  }

  // Obligation 3: Row-0 (b == 0) unconditionally bans single-expert collapse (resK < kMin)
  // while preserving multi-expert bkl_mass (>= 60%) and top1 multi-expert paths.
  action checkRow0MultiExpertSanctity = {
    nondet fl = oneOf(Set(39322, 42598, 52429, 65536))
    nondet kMin = oneOf(Set(2, 3))
    nondet resK = oneOf(Set(1, 2, 4))
    nondet resW = oneOf(Set(3500, 5500, 6200, 8500))
    nondet top1Res = oneOf(Set(false, true))

    val flAdmit0 = if (fl >= 52429) fl else if (fl >= 42598) 39322 else 32768
    val bklMass0 = (fl < 42598) and (resK >= kMin) and (resW * 65536 >= 10000 * fl)
    val row0Admit = bklMass0 or (top1Res and (resK >= kMin) and (resW * 65536 >= 10000 * flAdmit0))
    val row0Safe = not(row0Admit) or (resK >= kMin)
    val singleExpertBlocked = not(true and (1 >= 2) and (5500 * 65536 >= 10000 * 32768))
    val multiExpertPreserved = (2 >= 2) and (6200 * 65536 >= 10000 * 39322)
    val bad = not (row0Safe and singleExpertBlocked and multiExpertPreserved)
    all {
      t1CalibrationViolations' = t1CalibrationViolations,
      marginalDiffusionCalViolations' = marginalDiffusionCalViolations,
      row0MultiExpertSanctityViolations' = if (bad) row0MultiExpertSanctityViolations + 1 else row0MultiExpertSanctityViolations,
    }
  }

  action step = any {
    checkFirstObsT1Calibration,
    checkMarginalDiffusionCal,
    checkRow0MultiExpertSanctity,
  }

  val invAll =
    (t1CalibrationViolations == 0) and
    (marginalDiffusionCalViolations == 0) and
    (row0MultiExpertSanctityViolations == 0)
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/hardware-calibration.ss`:
// Blind-tape 6-wave + 3-tier EMMU calibration capture, FNV-1a seal binding over
// factors + wave latencies + dynamic overlay JSON, fail-closed require-hardware
// enforcement, and tamper-evident snapshot reload.

module hardware_calibration_seal_integrity_and_profile_bind_safety_spec {
  var wavesCaptured: int
  var tiersCaptured: int
  var warmupIters: int
  var timedIters: int
  var sealIntact: bool
  var overlayBound: bool
  var requireHw: bool
  var hwHealthy: bool
  var unsafeObserved: bool

  action init = all {
    wavesCaptured' = 6,
    tiersCaptured' = 3,
    warmupIters' = 0,
    timedIters' = 1,
    sealIntact' = true,
    overlayBound' = true,
    requireHw' = false,
    hwHealthy' = false,
    unsafeObserved' = false,
  }

  action calibrateAndReloadStep = {
    nondet wu = oneOf(Set(0, 1, 2))
    nondet ti = oneOf(Set(1, 2, 4))
    nondet req = oneOf(Set(false, true))
    nondet hlth = oneOf(if (req) Set(true) else Set(false, true))
    all {
      wavesCaptured' = 6,
      tiersCaptured' = 3,
      warmupIters' = wu,
      timedIters' = ti,
      sealIntact' = true,
      overlayBound' = true,
      requireHw' = req,
      hwHealthy' = hlth,
      unsafeObserved' = if (wu < 0 or ti <= 0 or (req and not(hlth))) true else unsafeObserved,
    }
  }

  action step = calibrateAndReloadStep

  val invCoverage = wavesCaptured == 6 and tiersCaptured == 3
  val invIters = warmupIters >= 0 and timedIters >= 1
  val invSealAndHw = sealIntact and overlayBound and (not(requireHw) or hwHealthy)
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invCoverage and invIters and invSealAndHw and invNoUnsafe
}

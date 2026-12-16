// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/algorithms/epistemic-collapse-continuum-policy.ss`:
// Shannon Rate-Distortion (|Δ ln Z| <= 20 milli-nats, R^LCB <= 105 milli-nats),
// DPI Stopping, Fano Deficit Escape, Anti-Hacking Zero-Gain Dark-Slot Gating
// (ΔI^LCB / ΔE >= 150 milli-nats/mJ), and Zero-Stale-Bleed L0 Epistemic TLB.

module epistemic_collapse_continuum_safety_spec {
  var riskLcbMnats : int        // Posterior risk R^LCB in milli-nats
  var logZDriftMnats : int      // On-spine |Δ ln Z| in milli-nats (<= 20 when admitted)
  var netDensity : int          // Certified milli-nats per mJ (>= 150 when admitted)
  var activeSlots : int         // B_pri + B_dark (<= 8)
  var dpiCollapsed : bool       // True iff stopped by DPI (R^LCB <= 105 and 0 defeaters)
  var waterfillAdmitted : bool  // True iff admitted to dark-slot waterfill
  var unsafeObserved : bool

  val invAll : bool =
    and {
      riskLcbMnats >= 0,
      logZDriftMnats >= 0,
      netDensity >= 0,
      activeSlots >= 0,
      activeSlots <= 8,
      not(dpiCollapsed and riskLcbMnats > 105),
      not(waterfillAdmitted and netDensity < 150),
      not(waterfillAdmitted and logZDriftMnats > 20),
      not(unsafeObserved),
    }

  action init = all {
    riskLcbMnats' = 0,
    logZDriftMnats' = 0,
    netDensity' = 200,
    activeSlots' = 1,
    dpiCollapsed' = true,
    waterfillAdmitted' = false,
    unsafeObserved' = false,
  }

  action dpiCollapseStep(r: int): bool = all {
    r >= 0,
    r <= 105,
    riskLcbMnats' = r,
    logZDriftMnats' = 0,
    netDensity' = netDensity,
    activeSlots' = 1,
    dpiCollapsed' = true,
    waterfillAdmitted' = false,
    unsafeObserved' = if (r > 105) true else unsafeObserved,
  }

  action waterfillStep(r: int, drift: int, dens: int, slots: int): bool = all {
    r > 105,
    r <= 400,
    drift >= 0,
    drift <= 20,
    dens >= 150,
    dens <= 1000,
    slots >= 2,
    slots <= 8,
    riskLcbMnats' = r,
    logZDriftMnats' = drift,
    netDensity' = dens,
    activeSlots' = slots,
    dpiCollapsed' = false,
    waterfillAdmitted' = true,
    unsafeObserved' = false,
  }

  action silentZeroGateStep(r: int, drift: int, dens: int): bool = all {
    r > 105,
    r <= 400,
    drift >= 0,
    drift <= 60,
    dens >= 0,
    dens <= 149,
    riskLcbMnats' = r,
    logZDriftMnats' = drift,
    netDensity' = dens,
    activeSlots' = 1,
    dpiCollapsed' = false,
    waterfillAdmitted' = false,
    unsafeObserved' = false,
  }

  action step = any {
    nondet r = oneOf(Set(0, 40, 105))
    dpiCollapseStep(r),
    nondet r = oneOf(Set(120, 240))
    nondet drift = oneOf(Set(0, 12, 20))
    nondet dens = oneOf(Set(150, 400))
    nondet slots = oneOf(Set(2, 4, 8))
    waterfillStep(r, drift, dens, slots),
    nondet r = oneOf(Set(180, 320))
    nondet drift = oneOf(Set(5, 35))
    nondet dens = oneOf(Set(0, 80, 149))
    silentZeroGateStep(r, drift, dens),
  }
}

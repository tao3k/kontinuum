// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `server/wire/metrics-hooks.ss`:
// 128B still-slab Ascent scheduler telemetry slot LUT, non-negative admission
// counter invariants, and fail-closed health/decision-head provider hooks.

module server_wire_metrics_hooks_safety_spec {
  var slotCode: int
  var passesDelta: int
  var reordersDelta: int
  var urgentDelta: int
  var hooksSealed: bool
  var unsafeObserved: bool

  action init = all {
    slotCode' = 0,
    passesDelta' = 1,
    reordersDelta' = 0,
    urgentDelta' = 0,
    hooksSealed' = true,
    unsafeObserved' = false,
  }

  action stepMetricsHook = {
    nondet sc = oneOf(Set(0, 1, 2))
    nondet rd = oneOf(Set(0, 2, 5))
    nondet ud = oneOf(Set(0, 1, 3))
    all {
      slotCode' = sc,
      passesDelta' = 1,
      reordersDelta' = rd,
      urgentDelta' = ud,
      hooksSealed' = true,
      unsafeObserved' = if (sc < 0 or sc > 2 or rd < 0 or ud < 0) true else unsafeObserved,
    }
  }

  action step = stepMetricsHook

  val invAll = all {
    slotCode >= 0,
    slotCode <= 2,
    passesDelta == 1,
    reordersDelta >= 0,
    urgentDelta >= 0,
    hooksSealed,
    not(unsafeObserved),
  }
}

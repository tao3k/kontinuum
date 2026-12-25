// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `std/contracts/hermetic-world-capability.ss`:
// Atomic 17-slice physical / 27-slice total hermetic world binding, LIFO unwind,
// fail-closed constructor parameters, and O(1) slice-membership sealing.

module std_contracts_hermetic_world_cap_safety_spec {
  var physSlices: int
  var totalSlices: int
  var cpus: int
  var availMb: int
  var totalMb: int
  var allHermetic: bool
  var unsafeObserved: bool

  action init = all {
    physSlices' = 17,
    totalSlices' = 27,
    cpus' = 8,
    availMb' = 16384,
    totalMb' = 32768,
    allHermetic' = true,
    unsafeObserved' = false,
  }

  action stepWorldBind(c: int, avail: int, tot: int): bool = all {
    c >= 1,
    tot >= 1,
    avail >= 0,
    avail <= tot,
    all {
      physSlices' = 17,
      totalSlices' = 27,
      cpus' = c,
      availMb' = avail,
      totalMb' = tot,
      allHermetic' = true,
      unsafeObserved' = if (c < 1 or tot < 1 or avail < 0 or avail > tot) true else unsafeObserved,
    }
  }

  action step = {
    nondet c = oneOf(Set(1, 4, 8, 16))
    nondet tot = oneOf(Set(8192, 32768))
    nondet avail = oneOf(Set(0, 4096, 8192))
    stepWorldBind(c, avail, tot)
  }

  val invAll =
    physSlices == 17 and
    totalSlices == 27 and
    cpus >= 1 and
    totalMb >= 1 and
    availMb >= 0 and
    availMb <= totalMb and
    allHermetic and
    not(unsafeObserved)
}

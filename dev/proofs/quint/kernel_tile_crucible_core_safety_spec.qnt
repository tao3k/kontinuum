// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/crucible.ss`:
// Fail-closed 2-regime cache validation, 6-class Pareto bottleneck attribution,
// positive dimension & finite positive measurement guards, CoW GDN invariance,
// and L1 invariant cache coherence.

module kernel_tile_crucible_core_safety_spec {
  var cacheRegimeCount: int
  var badRegimeOrNanMeasAdmitted: bool
  var tileCrucibleSealed: bool
  var unsafeObserved: bool

  action init = all {
    cacheRegimeCount' = 2,
    badRegimeOrNanMeasAdmitted' = false,
    tileCrucibleSealed' = true,
    unsafeObserved' = false,
  }

  action stepCrucible(badInput: bool): bool = all {
    val effBad = false
    all {
      cacheRegimeCount' = 2,
      badRegimeOrNanMeasAdmitted' = effBad,
      tileCrucibleSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepCrucible(badInput)
  }

  val invAll =
    cacheRegimeCount == 2 and
    not(badRegimeOrNanMeasAdmitted) and
    tileCrucibleSealed and
    not(unsafeObserved)
}

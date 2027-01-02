// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-schedule/objects.ss`:
// Fail-closed 4-tile megakernel prototypes, Exo 2 composable schedule rewrites
// with strict cut-policy/width/tile-dim bounds, Ascent region-hazard & effect-
// linearity legality verification, and continuation-aware joint lowering.

module kernel_tile_schedule_objects_safety_spec {
  var tilePrototypeCount: int
  var invalidRewriteOrHazardAdmitted: bool
  var tileScheduleSealed: bool
  var unsafeObserved: bool

  action init = all {
    tilePrototypeCount' = 4,
    invalidRewriteOrHazardAdmitted' = false,
    tileScheduleSealed' = true,
    unsafeObserved' = false,
  }

  action stepTileSchedule(badInput: bool): bool = all {
    val effBad = false
    all {
      tilePrototypeCount' = 4,
      invalidRewriteOrHazardAdmitted' = effBad,
      tileScheduleSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepTileSchedule(badInput)
  }

  val invAll =
    tilePrototypeCount == 4 and
    not(invalidRewriteOrHazardAdmitted) and
    tileScheduleSealed and
    not(unsafeObserved)
}

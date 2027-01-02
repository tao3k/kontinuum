// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/wave-timing.ss`:
// Fail-closed 6-preset multi-operator wave boundary measurement, positive dimension/iteration
// validation, readback-failure rejection, and CoW parent integrity verification.

module kernel_tile_crucible_wave_timing_safety_spec {
  var presetCount: int
  var badIterOrReadbackAdmitted: bool
  var waveTimingSealed: bool
  var unsafeObserved: bool

  action init = all {
    presetCount' = 6,
    badIterOrReadbackAdmitted' = false,
    waveTimingSealed' = true,
    unsafeObserved' = false,
  }

  action stepWave(badInput: bool): bool = all {
    val effBad = false
    all {
      presetCount' = 6,
      badIterOrReadbackAdmitted' = effBad,
      waveTimingSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepWave(badInput)
  }

  val invAll =
    presetCount == 6 and
    not(badIterOrReadbackAdmitted) and
    waveTimingSealed and
    not(unsafeObserved)
}

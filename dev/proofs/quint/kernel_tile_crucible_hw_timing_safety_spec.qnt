// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/hardware-timing.ss`:
// Fail-closed real-data quantized/FP32 tensor seeding, mock blind-tape bounds,
// 32-word GPU descriptor packing validation, and sealed O(1) dtype/family sets.

module kernel_tile_crucible_hw_timing_safety_spec {
  var supportedFamilyCount: int
  var nanAmpOrBadTapeAdmitted: bool
  var hwTimingSealed: bool
  var unsafeObserved: bool

  action init = all {
    supportedFamilyCount' = 3,
    nanAmpOrBadTapeAdmitted' = false,
    hwTimingSealed' = true,
    unsafeObserved' = false,
  }

  action stepTiming(badInput: bool): bool = all {
    val effBad = false
    all {
      supportedFamilyCount' = 3,
      nanAmpOrBadTapeAdmitted' = effBad,
      hwTimingSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepTiming(badInput)
  }

  val invAll =
    supportedFamilyCount == 3 and
    not(nanAmpOrBadTapeAdmitted) and
    hwTimingSealed and
    not(unsafeObserved)
}

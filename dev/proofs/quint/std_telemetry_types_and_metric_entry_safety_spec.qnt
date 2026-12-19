// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module std_telemetry_types_and_metric_entry_safety_spec {
  var sampleCount: int
  var sumVal: int
  var maxVal: int
  var lastVal: int
  var alistMask: int
  var unsafeObserved: bool

  action init = all {
    sampleCount' = 0,
    sumVal' = 0,
    maxVal' = 0,
    lastVal' = 0,
    alistMask' = 15,
    unsafeObserved' = false,
  }

  action stepMetric(c: int, s: int, mx: int, lv: int, mk: int): bool = all {
    sampleCount' = c,
    sumVal' = s,
    maxVal' = mx,
    lastVal' = lv,
    alistMask' = mk,
    unsafeObserved' = if (c < 0 or (c == 0 and (s != 0 or mx != 0 or lv != 0)) or (c > 0 and mx < lv) or mk != 15) true else unsafeObserved,
  }

  action step = any {
    stepMetric(0, 0, 0, 0, 15),
    stepMetric(2, 100, 60, 40, 15),
    stepMetric(4, 240, 90, 90, 15),
  }

  val invZero = sampleCount == 0 implies (sumVal == 0 and maxVal == 0 and lastVal == 0)
  val invPos = sampleCount > 0 implies maxVal >= lastVal
  val invBounds = sampleCount >= 0 and alistMask == 15
  val invAll = invZero and invPos and invBounds and not(unsafeObserved)
}

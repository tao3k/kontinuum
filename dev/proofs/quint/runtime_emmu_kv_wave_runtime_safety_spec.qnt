// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module runtime_emmu_kv_wave_runtime_safety_spec {
  var vocabSize: int
  var rootTok: int
  var proposedSteps: int
  var seedBounded: bool
  var unsafeObserved: bool

  action init: bool = all {
    vocabSize' = 64,
    rootTok' = 5,
    proposedSteps' = 1,
    seedBounded' = true,
    unsafeObserved' = false,
  }

  action stepValid(v: int, r: int, steps: int, sb: bool): bool = all {
    v >= 8,
    v <= 256,
    r >= 0,
    r < v,
    steps >= 1,
    steps <= 4,
    sb == true,
    vocabSize' = v,
    rootTok' = r,
    proposedSteps' = steps,
    seedBounded' = sb,
    unsafeObserved' = if (v < 8 or r < 0 or r >= v or steps < 1 or not(sb)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(32, 0, 1, true),
    stepValid(64, 7, 2, true),
    stepValid(128, 19, 3, true),
    stepValid(256, 42, 4, true),
  }

  val invAll: bool =
    vocabSize >= 8 and
    rootTok >= 0 and rootTok < vocabSize and
    proposedSteps >= 1 and proposedSteps <= 4 and
    seedBounded and
    not(unsafeObserved)
}

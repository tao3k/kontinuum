// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module runtime_emmu_kv_logits_sampler_safety_spec {
  var tempX100: int
  var biasClamped: int
  var topN: int
  var paramsFinite: bool
  var logprobValid: bool
  var unsafeObserved: bool

  action init: bool = all {
    tempX100' = 0,
    biasClamped' = 0,
    topN' = 0,
    paramsFinite' = true,
    logprobValid' = true,
    unsafeObserved' = false,
  }

  action stepValid(t: int, b: int, tn: int, fin: bool): bool = all {
    t >= 0,
    t <= 200,
    b >= -100,
    b <= 100,
    tn >= 0,
    tn <= 20,
    fin == true,
    tempX100' = t,
    biasClamped' = b,
    topN' = tn,
    paramsFinite' = fin,
    logprobValid' = true,
    unsafeObserved' = if (t < 0 or b < -100 or b > 100 or tn < 0 or tn > 20 or not(fin)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(0, 0, 0, true),
    stepValid(80, 100, 5, true),
    stepValid(100, -100, 20, true),
    stepValid(150, 25, 3, true),
  }

  val invAll: bool =
    tempX100 >= 0 and
    biasClamped >= -100 and
    biasClamped <= 100 and
    topN >= 0 and
    topN <= 20 and
    paramsFinite and
    logprobValid and
    not(unsafeObserved)
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module profiles_inference_deepseek_mla_safety_spec {
  var variantIdx: int
  var nLayers: int
  var generation: int
  var mlaCoherent: bool
  var unsafeObserved: bool

  action init: bool = all {
    variantIdx' = 0,
    nLayers' = 1,
    generation' = 1,
    mlaCoherent' = true,
    unsafeObserved' = false,
  }

  action stepValid(vi: int, nl: int, gen: int, ok: bool): bool = all {
    vi >= 0,
    vi <= 2,
    nl >= 1,
    nl <= 61,
    gen >= 1,
    gen <= 8,
    ok == true,
    variantIdx' = vi,
    nLayers' = nl,
    generation' = gen,
    mlaCoherent' = ok,
    unsafeObserved' = if (vi < 0 or vi > 2 or nl < 1 or nl > 61 or gen < 1 or not(ok)) true else unsafeObserved,
  }

  action step: bool = any {
    stepValid(0, 1, 1, true),
    stepValid(1, 3, 2, true),
    stepValid(2, 4, 3, true),
    stepValid(2, 61, 4, true),
  }

  val invAll: bool =
    variantIdx >= 0 and variantIdx <= 2 and
    nLayers >= 1 and nLayers <= 61 and
    generation >= 1 and
    mlaCoherent and
    not(unsafeObserved)
}

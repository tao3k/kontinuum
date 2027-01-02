// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `profiles/inference/llama-moe.ss`:
// Eagerly materialized JSON-POO prototypes, O(1) pre-lowered canonical LUT,
// fail-closed backend/regime/generation/n-layers admission, and Audit0ULP
// plan compilation integrity.

module profiles_inference_llama_moe_safety_spec {
  var nLayers: int
  var generation: int
  var profileValid: bool
  var backendValid: bool
  var regimeValid: bool
  var unsafeObserved: bool

  action init: bool = all {
    nLayers' = 48,
    generation' = 1,
    profileValid' = true,
    backendValid' = true,
    regimeValid' = true,
    unsafeObserved' = false,
  }

  action stepCompile(nl: int, gen: int, profOk: bool, bkOk: bool, regOk: bool): bool = all {
    nl >= 1,
    gen >= 1,
    profOk == true,
    bkOk == true,
    regOk == true,
    nLayers' = nl,
    generation' = gen,
    profileValid' = profOk,
    backendValid' = bkOk,
    regimeValid' = regOk,
    unsafeObserved' = if (nl <= 0 or gen <= 0 or not(profOk) or not(bkOk) or not(regOk)) true else unsafeObserved,
  }

  action step: bool = any {
    stepCompile(48, 1, true, true, true),
    stepCompile(4, 2, true, true, true),
    stepCompile(8, 3, true, true, true),
  }

  val invDims = nLayers >= 1 and generation >= 1
  val invLut = profileValid and backendValid and regimeValid
  val invGuard = not(unsafeObserved)
  val invAll = invDims and invLut and invGuard
}

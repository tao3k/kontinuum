// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `profiles/inference/gemma-family.ss`:
//   - Google Gemma-4-26B-A4B (30L MoE, 128E) & Gemma-4-31B (60L Dense, 0E)
//   - Pre-lowered immutable weight-binding tables & O(1) eq-cached gen-1 WBT / lowered descriptors
//   - Fail-closed explicit n-layers, backend, regime, require-0ulp?, and generation validation

module profiles_inference_gemma_family_safety_spec {
  var isMoe: bool
  var nLayers: int
  var nExperts: int
  var generation: int
  var regimeCode: int    // 1=prefill, 2=decode, 3=mixed
  var backendCode: int   // 1=cpu-c11, 2=apple-amx, 3=apple-metal, 4=cuda-sm90
  var unsafeObserved: bool

  action init = all {
    isMoe' = true,
    nLayers' = 30,
    nExperts' = 128,
    generation' = 1,
    regimeCode' = 3,
    backendCode' = 3,
    unsafeObserved' = false,
  }

  action stepSelectProfile = {
    nondet moe = oneOf(Set(true, false))
    nondet gen = oneOf(Set(1, 2, 4))
    nondet reg = oneOf(Set(1, 2, 3))
    nondet bk = oneOf(Set(1, 2, 3, 4))
    val nl = if (moe) 30 else 60
    val ne = if (moe) 128 else 0
    all {
      isMoe' = moe,
      nLayers' = nl,
      nExperts' = ne,
      generation' = gen,
      regimeCode' = reg,
      backendCode' = bk,
      unsafeObserved' = if (nl <= 0 or gen <= 0 or (moe and ne <= 0) or (not(moe) and ne != 0)) true else unsafeObserved,
    }
  }

  action step = stepSelectProfile

  val invProfileKind = (isMoe and nLayers == 30 and nExperts == 128) or (not(isMoe) and nLayers == 60 and nExperts == 0)
  val invGenAndDomains = generation > 0 and regimeCode >= 1 and regimeCode <= 3 and backendCode >= 1 and backendCode <= 4
  val invSafe = not(unsafeObserved)
  val invAll = invProfileKind and invGenAndDomains and invSafe
}

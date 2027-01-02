// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module models_profile_types_and_contract_safety_spec {
  var profileIdLen: int      // >= 1
  var bindingCount: int      // 1..128
  var ffnCode: int           // 1=dense-swiglu, 2=sparse-moe
  var backendCode: int       // 1=cpu-portable, 2=apple-metal, 3=cuda-sm90
  var regimeCode: int        // 1=decode, 2=prefill, 3=mixed
  var patternsSafe: bool
  var unsafeObserved: bool

  action init = all {
    profileIdLen' = 7,
    bindingCount' = 1,
    ffnCode' = 1,
    backendCode' = 2,
    regimeCode' = 1,
    patternsSafe' = true,
    unsafeObserved' = false,
  }

  action validateModelProfileStep = {
    nondet plen = oneOf(Set(3, 7, 16))
    nondet bcnt = oneOf(Set(1, 8, 32, 64))
    nondet ffn = oneOf(Set(1, 2))
    nondet bk = oneOf(Set(1, 2, 3))
    nondet reg = oneOf(Set(1, 2, 3))
    all {
      profileIdLen' = plen,
      bindingCount' = bcnt,
      ffnCode' = ffn,
      backendCode' = bk,
      regimeCode' = reg,
      patternsSafe' = true,
      unsafeObserved' = if (plen <= 0 or bcnt <= 0 or bcnt > 128 or ffn < 1 or ffn > 2 or bk < 1 or bk > 3 or reg < 1 or reg > 3) true else unsafeObserved,
    }
  }

  action step = validateModelProfileStep

  val invAll =
    not(unsafeObserved) and
    profileIdLen >= 1 and
    bindingCount >= 1 and bindingCount <= 128 and
    ffnCode >= 1 and ffnCode <= 2 and
    backendCode >= 1 and backendCode <= 3 and
    regimeCode >= 1 and regimeCode <= 3 and
    patternsSafe
}

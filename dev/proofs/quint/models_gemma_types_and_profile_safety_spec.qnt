// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module models_gemma_types_and_profile_safety_spec {
  var profileIdx: int
  var nLayers: int
  var globalEvery: int
  var globalLayers: int
  var slidingLayers: int
  var tieLmHead: bool
  var spmClean: bool
  var gdnNk: int
  var gdnNv: int
  var unsafeObserved: bool

  action init = all {
    profileIdx' = 0,
    nLayers' = 30,
    globalEvery' = 6,
    globalLayers' = 5,
    slidingLayers' = 25,
    tieLmHead' = true,
    spmClean' = true,
    gdnNk' = 16,
    gdnNv' = 32,
    unsafeObserved' = false,
  }

  action selectProfile(pi: int, nl: int, ge: int, nk: int, nv: int): bool = all {
    pi >= 0,
    pi <= 1,
    nl > 0,
    ge > 0,
    ge <= nl,
    nk > 0,
    nv > 0,
    nv % nk == 0,
    val gl = nl / ge
    val sl = nl - gl
    all {
      profileIdx' = pi,
      nLayers' = nl,
      globalEvery' = ge,
      globalLayers' = gl,
      slidingLayers' = sl,
      tieLmHead' = true,
      spmClean' = true,
      gdnNk' = nk,
      gdnNv' = nv,
      unsafeObserved' = if (gl + sl != nl or nv % nk != 0 or ge <= 0 or ge > nl) true else unsafeObserved,
    }
  }

  action step = any {
    selectProfile(0, 30, 6, 16, 32),
    selectProfile(1, 60, 6, 16, 32),
    selectProfile(0, 30, 5, 8, 32),
    selectProfile(1, 60, 10, 16, 64),
  }

  val invLayerConservation = nLayers > 0 and globalEvery > 0 and globalEvery <= nLayers and globalLayers + slidingLayers == nLayers
  val invGemmaFlags = tieLmHead and spmClean
  val invGdnDivisibility = gdnNk > 0 and gdnNv > 0 and gdnNv % gdnNk == 0
  val invNoUnsafe = not(unsafeObserved)
  val invAll = invLayerConservation and invGemmaFlags and invGdnDivisibility and invNoUnsafe
}

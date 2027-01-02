// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/extension-registry/objects.ss`:
// Ascent extension admissibility gate, unique ext-id anti-collision guard,
// deterministic tie-breaking, and fail-closed regime/manifest bounds.

module compiler_extension_registry_admissibility_and_tiebreak_safety_spec {
  var batchSize: int
  var deviceCode: int
  var deterministicMode: bool
  var kvTier: int
  var selectedExtId: int
  var admittedCount: int
  var unsafeObserved: bool

  action init = all {
    batchSize' = 1,
    deviceCode' = 1,
    deterministicMode' = false,
    kvTier' = 0,
    selectedExtId' = 2,
    admittedCount' = 2,
    unsafeObserved' = false,
  }

  action evaluateRegime = {
    nondet bs = oneOf(Set(1, 3, 4, 16, 128))
    nondet det = oneOf(Set(false, true))
    nondet tier = oneOf(Set(0, 1))
    val dev = 1
    // Matches default-kernel-manifests() on +dev-amx+ (1):
    //   1: [4,128], det=#f, maxTier=1, cost=161
    //   2: [1,3],   det=#f, maxTier=0, cost=1310
    //   3: [1,128], det=#t, maxTier=1, cost=1850
    //   4: CUDA (rejected), 5: unverified (rejected)
    val a1 = bs >= 4 and bs <= 128 and not(det) and tier <= 1
    val a2 = bs >= 1 and bs <= 3 and not(det) and tier <= 0
    val a3 = bs >= 1 and bs <= 128 and tier <= 1
    val cnt = (if (a1) 1 else 0) + (if (a2) 1 else 0) + (if (a3) 1 else 0)
    val best = if (a1) 1 else if (a2) 2 else if (a3) 3 else 0
    all {
      batchSize' = bs,
      deviceCode' = dev,
      deterministicMode' = det,
      kvTier' = tier,
      selectedExtId' = best,
      admittedCount' = cnt,
      unsafeObserved' = if (bs <= 0 or dev < 1 or dev > 3 or tier < 0 or best == 4 or best == 5 or (det and best != 3)) true else unsafeObserved,
    }
  }

  action step = evaluateRegime

  val invDomain = batchSize >= 1 and deviceCode == 1 and kvTier >= 0 and kvTier <= 1
  val invSelection =
    admittedCount >= 1 and admittedCount <= 2 and
    selectedExtId != 4 and selectedExtId != 5 and
    (not(deterministicMode) or selectedExtId == 3)
  val invAll = invDomain and invSelection and not(unsafeObserved)
}

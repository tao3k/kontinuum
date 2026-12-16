// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/inference/profile-records.ss`.

module inference_profile_record_contract_and_decode_safety_spec {
  var ruleCount : int      // >= 0
  var packedWords : int    // == ruleCount * 8
  var minB : int           // >= 1
  var maxB : int           // >= minB
  var maxSramBytes : int   // >= 0
  var digestNonZero : bool
  var unsafeObserved : bool

  val invAll : bool =
    and {
      ruleCount >= 0,
      packedWords == ruleCount * 8,
      minB >= 1,
      minB <= maxB,
      maxSramBytes >= 0,
      digestNonZero,
      not(unsafeObserved),
    }

  action init = all {
    ruleCount' = 0,
    packedWords' = 0,
    minB' = 1,
    maxB' = 65536,
    maxSramBytes' = 32768,
    digestNonZero' = true,
    unsafeObserved' = false,
  }

  action packAndDigestStep(rc: int, loB: int, hiB: int, sram: int): bool = all {
    rc >= 1,
    rc <= 8,
    loB >= 1,
    loB <= hiB,
    sram >= 0,
    ruleCount' = rc,
    packedWords' = rc * 8,
    minB' = loB,
    maxB' = hiB,
    maxSramBytes' = sram,
    digestNonZero' = true,
    unsafeObserved' = if (maxSramBytes < 0) true else unsafeObserved,
  }

  action step = any {
    nondet rc = oneOf(Set(1, 2, 4))
    nondet loB = oneOf(Set(1, 4, 16))
    nondet hiB = oneOf(Set(16, 256, 65536))
    nondet sram = oneOf(Set(0, 16384, 32768))
    packAndDigestStep(rc, loB, hiB, sram),
  }
}

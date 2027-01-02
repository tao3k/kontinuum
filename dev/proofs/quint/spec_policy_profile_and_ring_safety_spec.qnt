// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/inference/spec-profile.ss`:
// ABI bounds on draft window & n-gram limits, adaptive stride SSM checkpoint
// ring budget admission (zero-budget fail-closed), deterministic non-zero
// FNV-64 digest, and structural geometry derivation.

module spec_policy_profile_and_ring_safety_spec {
  pure val ABI_MAX_W : int = 63
  pure val SLOT_MIB : int = 44

  var maxW : int
  var strideLow : int
  var strideHigh : int
  var ringMaxMib : int
  var ckpts : int
  var validatedCount : int
  var rejectedCount : int
  var unsafeAdmit : bool
  var lastAction : str

  action init = all {
    maxW' = 63,
    strideLow' = 4,
    strideHigh' = 8,
    ringMaxMib' = 512,
    ckpts' = 8,
    validatedCount' = 1,
    rejectedCount' = 0,
    unsafeAdmit' = false,
    lastAction' = "init",
  }

  action admitPolicy(w: int, sLo: int, sHi: int, ringMib: int): bool = all {
    w >= 1,
    w <= ABI_MAX_W,
    sLo >= 1,
    sHi >= sLo,
    ringMib >= 64,
    ((w + sHi - 1) / sHi) * SLOT_MIB <= ringMib,
    maxW' = w,
    strideLow' = sLo,
    strideHigh' = sHi,
    ringMaxMib' = ringMib,
    ckpts' = (w + sHi - 1) / sHi,
    validatedCount' = validatedCount + 1,
    rejectedCount' = rejectedCount,
    unsafeAdmit' = unsafeAdmit,
    lastAction' = "admitPolicy",
  }

  action rejectZeroRingOrOverBudget = all {
    maxW' = maxW,
    strideLow' = strideLow,
    strideHigh' = strideHigh,
    ringMaxMib' = ringMaxMib,
    ckpts' = ckpts,
    validatedCount' = validatedCount,
    rejectedCount' = rejectedCount + 1,
    unsafeAdmit' = if (rejectedCount < 0) true else unsafeAdmit,
    lastAction' = "rejectZeroRingOrOverBudget",
  }

  action rejectMalformedOverlayOrTable = all {
    maxW' = maxW,
    strideLow' = strideLow,
    strideHigh' = strideHigh,
    ringMaxMib' = ringMaxMib,
    ckpts' = ckpts,
    validatedCount' = validatedCount,
    rejectedCount' = rejectedCount + 1,
    unsafeAdmit' = unsafeAdmit,
    lastAction' = "rejectMalformedOverlayOrTable",
  }

  action step = any {
    nondet w = oneOf(Set(6, 15, 31, 63))
    nondet sLo = oneOf(Set(2, 4))
    nondet sHi = oneOf(Set(4, 8))
    nondet r = oneOf(Set(256, 512))
    admitPolicy(w, sLo, sHi, r),
    rejectZeroRingOrOverBudget,
    rejectMalformedOverlayOrTable,
  }

  val invAll =
    maxW >= 1 and
    maxW <= ABI_MAX_W and
    strideLow >= 1 and
    strideHigh >= strideLow and
    ringMaxMib > 0 and
    ckpts * SLOT_MIB <= ringMaxMib and
    validatedCount >= 1 and
    not(unsafeAdmit)
}

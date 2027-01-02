// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `profiles/inference/objects.ss`:
// Band-5 monotonic assurance floor (`requirePooContract == true`), 3-axis
// orthogonal profile slots, and unique model profile catalog resolution.

module profiles_inference_governance_floor_and_catalog_safety_spec {
  var profileIdx: int
  var backendTierId: int
  var kvTieringId: int
  var requirePooContract: bool
  var requireBatchInv: bool
  var requireFormalProof: bool
  var catalogCount: int
  var unsafeObserved: bool

  action init = all {
    profileIdx' = 0,
    backendTierId' = 0,
    kvTieringId' = 1,
    requirePooContract' = true,
    requireBatchInv' = false,
    requireFormalProof' = false,
    catalogCount' = 19,
    unsafeObserved' = false,
  }

  action selectProfile = {
    nondet idx = oneOf(Set(0, 1, 2))
    val bt = if (idx == 0) 0 else if (idx == 1) 1 else 2
    val kt = if (idx == 0) 0 else if (idx == 1) 1 else 2
    val bi = if (idx == 0) false else true
    val fp = if (idx == 2) true else false
    all {
      profileIdx' = idx,
      backendTierId' = bt,
      kvTieringId' = kt,
      requirePooContract' = true,
      requireBatchInv' = bi,
      requireFormalProof' = fp,
      catalogCount' = 19,
      unsafeObserved' = if (bt < 0 or bt > 2 or kt < 0 or kt > 2 or not(requirePooContract) or catalogCount != 19) true else unsafeObserved,
    }
  }

  action step = selectProfile

  val invAll =
    not(unsafeObserved) and
    backendTierId >= 0 and backendTierId <= 2 and
    kvTieringId >= 0 and kvTieringId <= 2 and
    requirePooContract and
    catalogCount == 19
}

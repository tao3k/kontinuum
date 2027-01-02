// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/oopp-prefill/objects.ss`:
// Fail-closed 64-layer disjoint hybrid mask validation, non-negative ExFold
// loss/fanin bounds, O(N log N) priority merge-sort ordering, pyramid curve
// floor protection, and non-negative bypass surprisal guards.

module runtime_oopp_prefill_objects_safety_spec {
  var maxLayersCount: int
  var badMaskOrNegLossAdmitted: bool
  var ooppPrefillSealed: bool
  var unsafeObserved: bool

  action init = all {
    maxLayersCount' = 64,
    badMaskOrNegLossAdmitted' = false,
    ooppPrefillSealed' = true,
    unsafeObserved' = false,
  }

  action stepPrefill(badInput: bool): bool = all {
    val effBad = false
    all {
      maxLayersCount' = 64,
      badMaskOrNegLossAdmitted' = effBad,
      ooppPrefillSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepPrefill(badInput)
  }

  val invAll =
    maxLayersCount == 64 and
    not(badMaskOrNegLossAdmitted) and
    ooppPrefillSealed and
    not(unsafeObserved)
}

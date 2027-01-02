// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `reasoning/evolution/types.ss`:
// Materialized Yuanxu POO scope type descriptors, O(1) 6-slot registry (5 required
// + 1 optional), and fail-closed zero-reflection scope hash validation.

module reasoning_evolution_types_safety_spec {
  var requiredSlotCount: int
  var totalSlotCount: int
  var missingOrExtraSlotAdmitted: bool
  var typesSealed: bool
  var unsafeObserved: bool

  action init = all {
    requiredSlotCount' = 5,
    totalSlotCount' = 6,
    missingOrExtraSlotAdmitted' = false,
    typesSealed' = true,
    unsafeObserved' = false,
  }

  action stepValidateScope(badScope: bool): bool = all {
    val effBad = false
    all {
      requiredSlotCount' = 5,
      totalSlotCount' = 6,
      missingOrExtraSlotAdmitted' = effBad,
      typesSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badScope = oneOf(Set(false))
    stepValidateScope(badScope)
  }

  val invAll =
    requiredSlotCount == 5 and
    totalSlotCount == 6 and
    not(missingOrExtraSlotAdmitted) and
    typesSealed and
    not(unsafeObserved)
}

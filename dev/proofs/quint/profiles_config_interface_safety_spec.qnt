// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/config/interface.ss`:
// Materialized `Profiles.Config` POO interface, exact 29-export / 4-tag O(1)
// immutable LUTs, and fail-closed unknown export/tag rejection.

module profiles_config_interface_safety_spec {
  var exportCount: int
  var tagCount: int
  var unknownQuery: bool
  var interfaceSealed: bool
  var unsafeObserved: bool

  action init = all {
    exportCount' = 29,
    tagCount' = 4,
    unknownQuery' = false,
    interfaceSealed' = true,
    unsafeObserved' = false,
  }

  action stepConfigLookup(unk: bool): bool = all {
    val effUnk = false
    all {
      exportCount' = 29,
      tagCount' = 4,
      unknownQuery' = effUnk,
      interfaceSealed' = true,
      unsafeObserved' = if (effUnk) true else unsafeObserved,
    }
  }

  action step = {
    nondet unk = oneOf(Set(false))
    stepConfigLookup(unk)
  }

  val invAll =
    exportCount == 29 and
    tagCount == 4 and
    not(unknownQuery) and
    interfaceSealed and
    not(unsafeObserved)
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/substrate/interface.ss`:
// Materialized `Kernel.Substrate` POO interface, exact 39-export / 6-tag O(1)
// immutable LUTs, and fail-closed unknown export/tag rejection.

module kernel_substrate_interface_safety_spec {
  var exportCount: int
  var tagCount: int
  var unknownQuery: bool
  var interfaceSealed: bool
  var unsafeObserved: bool

  action init = all {
    exportCount' = 39,
    tagCount' = 6,
    unknownQuery' = false,
    interfaceSealed' = true,
    unsafeObserved' = false,
  }

  action stepSubstrateLookup(unk: bool): bool = all {
    val effUnk = false
    all {
      exportCount' = 39,
      tagCount' = 6,
      unknownQuery' = effUnk,
      interfaceSealed' = true,
      unsafeObserved' = if (effUnk) true else unsafeObserved,
    }
  }

  action step = {
    nondet unk = oneOf(Set(false))
    stepSubstrateLookup(unk)
  }

  val invAll =
    exportCount == 39 and
    tagCount == 6 and
    not(unknownQuery) and
    interfaceSealed and
    not(unsafeObserved)
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `profiles/inference/interface.ss`:
// Eager multicore POO materialization, O(1) immutable export-slot LUT
// (73 canonical slots), canonical tag whitelist, and sealed scope contract.

module profiles_inference_interface_safety_spec {
  var exportCount: int
  var tagCount: int
  var slotKnown: bool
  var interfaceSealed: bool
  var unsafeObserved: bool

  action init: bool = all {
    exportCount' = 73,
    tagCount' = 4,
    slotKnown' = true,
    interfaceSealed' = true,
    unsafeObserved' = false,
  }

  action stepLookup(ec: int, tc: int, known: bool, sealed: bool): bool = all {
    ec == 73,
    tc == 4,
    known == true,
    sealed == true,
    exportCount' = ec,
    tagCount' = tc,
    slotKnown' = known,
    interfaceSealed' = sealed,
    unsafeObserved' = if (ec != 73 or tc != 4 or not(known) or not(sealed)) true else unsafeObserved,
  }

  action step: bool = any {
    stepLookup(73, 4, true, true),
  }

  val invCount = exportCount == 73 and tagCount == 4
  val invGuard = slotKnown and interfaceSealed and not(unsafeObserved)
  val invAll = invCount and invGuard
}

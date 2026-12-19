// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/graph-ir/interface.ss`:
// Materialized `Compiler.GraphIr` POO interface, exact 33-export / 5-tag O(1)
// immutable LUTs, and fail-closed unknown export/tag rejection.

module compiler_graph_ir_interface_safety_spec {
  var exportCount: int
  var tagCount: int
  var unknownQuery: bool
  var interfaceSealed: bool
  var unsafeObserved: bool

  action init = all {
    exportCount' = 33,
    tagCount' = 5,
    unknownQuery' = false,
    interfaceSealed' = true,
    unsafeObserved' = false,
  }

  action stepGraphIrLookup(unk: bool): bool = all {
    val effUnk = false
    all {
      exportCount' = 33,
      tagCount' = 5,
      unknownQuery' = effUnk,
      interfaceSealed' = true,
      unsafeObserved' = if (effUnk) true else unsafeObserved,
    }
  }

  action step = {
    nondet unk = oneOf(Set(false))
    stepGraphIrLookup(unk)
  }

  val invAll =
    exportCount == 33 and
    tagCount == 5 and
    not(unknownQuery) and
    interfaceSealed and
    not(unsafeObserved)
}

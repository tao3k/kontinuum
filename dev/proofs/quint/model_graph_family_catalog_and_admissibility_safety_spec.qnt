// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/inference/model-graph-families.ss`.

module model_graph_family_catalog_and_admissibility_safety_spec {
  var archIdLen : int         // 1..128
  var registeredCount : int   // >= 0
  var scopedDepth : int       // >= 0
  var protoAdmissible : bool
  var overrideActive : bool
  var unsafeObserved : bool

  val invAll : bool =
    and {
      archIdLen >= 1,
      archIdLen <= 128,
      registeredCount >= 0,
      scopedDepth >= 0,
      protoAdmissible,
      not(unsafeObserved),
    }

  action init = all {
    archIdLen' = 6,
    registeredCount' = 0,
    scopedDepth' = 0,
    protoAdmissible' = true,
    overrideActive' = false,
    unsafeObserved' = false,
  }

  action registerFamilyStep(idLen: int): bool = all {
    idLen >= 1,
    idLen <= 128,
    archIdLen' = idLen,
    registeredCount' = registeredCount + 1,
    scopedDepth' = scopedDepth,
    protoAdmissible' = true,
    overrideActive' = overrideActive,
    unsafeObserved' = if (archIdLen < 0) true else unsafeObserved,
  }

  action unregisterFamilyStep: bool = all {
    registeredCount > 0,
    archIdLen' = archIdLen,
    registeredCount' = registeredCount - 1,
    scopedDepth' = scopedDepth,
    protoAdmissible' = true,
    overrideActive' = overrideActive,
    unsafeObserved' = false,
  }

  action enterScopedOverrideStep(idLen: int): bool = all {
    idLen >= 1,
    idLen <= 128,
    archIdLen' = idLen,
    registeredCount' = registeredCount,
    scopedDepth' = scopedDepth + 1,
    protoAdmissible' = true,
    overrideActive' = true,
    unsafeObserved' = false,
  }

  action exitScopedOverrideStep: bool = all {
    scopedDepth > 0,
    archIdLen' = archIdLen,
    registeredCount' = registeredCount,
    scopedDepth' = scopedDepth - 1,
    protoAdmissible' = true,
    overrideActive' = (scopedDepth > 1),
    unsafeObserved' = false,
  }

  action step = any {
    nondet idLen = oneOf(Set(4, 12, 32))
    registerFamilyStep(idLen),
    unregisterFamilyStep,
    nondet idLen = oneOf(Set(5, 16))
    enterScopedOverrideStep(idLen),
    exitScopedOverrideStep,
  }
}

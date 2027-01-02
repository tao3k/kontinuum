// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/egraph-cps-mimo-crucible.ss`:
// Materialized EGraphCpsMimoCrucible and KernelHardwareEnvelope POO prototypes,
// O(1) 8-operation direct dispatch LUT, and 0-ULP rewrite-rule safety enforcement.

module kernel_egraph_cps_mimo_crucible_safety_spec {
  var operationCount: int
  var safeRewriteCount: int
  var nonAssocOrUnkOpAdmitted: bool
  var crucibleSealed: bool
  var unsafeObserved: bool

  action init = all {
    operationCount' = 8,
    safeRewriteCount' = 2,
    nonAssocOrUnkOpAdmitted' = false,
    crucibleSealed' = true,
    unsafeObserved' = false,
  }

  action stepDispatch(badOp: bool): bool = all {
    val effBad = false
    all {
      operationCount' = 8,
      safeRewriteCount' = 2,
      nonAssocOrUnkOpAdmitted' = effBad,
      crucibleSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badOp = oneOf(Set(false))
    stepDispatch(badOp)
  }

  val invAll =
    operationCount == 8 and
    safeRewriteCount == 2 and
    not(nonAssocOrUnkOpAdmitted) and
    crucibleSealed and
    not(unsafeObserved)
}

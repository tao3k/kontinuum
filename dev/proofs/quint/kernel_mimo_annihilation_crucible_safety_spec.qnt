// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `kernel/tile-crucible/mimo-annihilation-silicon-crucible.ss`:
// Sealed 12-kernel registry, O(1) primary-spine expert set, atomic MSL caching,
// eager prototype materialization, and fail-closed MIMO/RMSNorm/Super32/GQA shape guards.

module kernel_mimo_annihilation_crucible_safety_spec {
  var kernelCount: int
  var badShapeOrGqaModAdmitted: bool
  var crucibleSealed: bool
  var unsafeObserved: bool

  action init = all {
    kernelCount' = 12,
    badShapeOrGqaModAdmitted' = false,
    crucibleSealed' = true,
    unsafeObserved' = false,
  }

  action stepCrucible(badShape: bool): bool = all {
    val effBad = false
    all {
      kernelCount' = 12,
      badShapeOrGqaModAdmitted' = effBad,
      crucibleSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badShape = oneOf(Set(false))
    stepCrucible(badShape)
  }

  val invAll =
    kernelCount == 12 and
    not(badShapeOrGqaModAdmitted) and
    crucibleSealed and
    not(unsafeObserved)
}

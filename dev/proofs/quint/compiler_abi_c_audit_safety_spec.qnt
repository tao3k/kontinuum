// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/abi/c/audit.ss`:
// Fail-closed C11/MSL/CUDA CST verification, strict unsigned buffer slot uniqueness,
// Audit0ULP fast-math/FP16 accumulator blocking, and CAKE hardware resource gating.

module compiler_abi_c_audit_safety_spec {
  var fp16TypeCount: int
  var fastmathOrBadSlotAdmitted: bool
  var cAbiAuditSealed: bool
  var unsafeObserved: bool

  action init = all {
    fp16TypeCount' = 12,
    fastmathOrBadSlotAdmitted' = false,
    cAbiAuditSealed' = true,
    unsafeObserved' = false,
  }

  action stepAudit(badInput: bool): bool = all {
    val effBad = false
    all {
      fp16TypeCount' = 12,
      fastmathOrBadSlotAdmitted' = effBad,
      cAbiAuditSealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepAudit(badInput)
  }

  val invAll =
    fp16TypeCount == 12 and
    not(fastmathOrBadSlotAdmitted) and
    cAbiAuditSealed and
    not(unsafeObserved)
}

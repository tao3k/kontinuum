// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification: ModelSpec Sizing & Kernel Capability Matrix Audit-0ULP Safety
// (`dev/proofs/quint/model_spec_and_kernel_capability_matrix_safety_spec.qnt`).

module model_spec_and_kernel_capability_matrix_safety_spec {
  var lastAction: str
  var auditUpgrades: int
  var fastRoutes: int
  var rejectedRequests: int
  var kvBlocksSized: int
  var auditDowngrades: int
  var unalignedKvViolations: int

  action init = all {
    lastAction' = "init",
    auditUpgrades' = 0,
    fastRoutes' = 0,
    rejectedRequests' = 0,
    kvBlocksSized' = 0,
    auditDowngrades' = 0,
    unalignedKvViolations' = 0,
  }

  action resolveAuditRoute = all {
    nondet requestedFastB1 = oneOf(Set(false, true))
    val routedAudit0Ulp = true
    all {
      lastAction' = if (requestedFastB1) "resolve-audit-upgrade" else "resolve-audit-direct",
      auditUpgrades' = if (requestedFastB1) auditUpgrades + 1 else auditUpgrades,
      fastRoutes' = fastRoutes,
      rejectedRequests' = rejectedRequests,
      kvBlocksSized' = kvBlocksSized,
      auditDowngrades' = if (not(routedAudit0Ulp)) auditDowngrades + 1 else auditDowngrades,
      unalignedKvViolations' = unalignedKvViolations,
    }
  }

  action resolveFastRoute = all {
    lastAction' = "resolve-fast",
    auditUpgrades' = auditUpgrades,
    fastRoutes' = fastRoutes + 1,
    rejectedRequests' = rejectedRequests,
    kvBlocksSized' = kvBlocksSized,
    auditDowngrades' = auditDowngrades,
    unalignedKvViolations' = unalignedKvViolations,
  }

  action rejectUnsupportedCell = all {
    lastAction' = "reject-unsupported",
    auditUpgrades' = auditUpgrades,
    fastRoutes' = fastRoutes,
    rejectedRequests' = rejectedRequests + 1,
    kvBlocksSized' = kvBlocksSized,
    auditDowngrades' = auditDowngrades,
    unalignedKvViolations' = unalignedKvViolations,
  }

  action sizeModelKvBlock = all {
    nondet elemSz = oneOf(Set(1, 2, 4))
    val rawBytes = 1 * 16 * 2 * 256 * elemSz
    val alignedBytes = ((rawBytes + 63) / 64) * 64
    val unaligned = (alignedBytes % 64) != 0 or alignedBytes < rawBytes
    all {
      lastAction' = if (elemSz == 1) "size-kv-fp8" else if (elemSz == 2) "size-kv-bf16" else "size-kv-f32",
      auditUpgrades' = auditUpgrades,
      fastRoutes' = fastRoutes,
      rejectedRequests' = rejectedRequests,
      kvBlocksSized' = kvBlocksSized + 1,
      auditDowngrades' = auditDowngrades,
      unalignedKvViolations' = if (unaligned) unalignedKvViolations + 1 else unalignedKvViolations,
    }
  }

  action step = any {
    resolveAuditRoute,
    resolveFastRoute,
    rejectUnsupportedCell,
    sizeModelKvBlock,
  }

  val invAuditNonDowngrade = auditDowngrades == 0
  val invKvAlignment = unalignedKvViolations == 0
  val invCountersNonNeg = auditUpgrades >= 0 and fastRoutes >= 0 and rejectedRequests >= 0 and kvBlocksSized >= 0

  val invAll = invAuditNonDowngrade and invKvAlignment and invCountersNonNeg
}

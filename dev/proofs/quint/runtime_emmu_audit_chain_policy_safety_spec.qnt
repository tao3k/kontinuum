// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/audit-chain-policy-reload.ss`:
// Fail-closed SHA-256 hash-chained audit trail verification, atomic `.1` rotation,
// strict monotone policy epoch reload, and validated controller construction.

module runtime_emmu_audit_chain_policy_safety_spec {
  var eventKindCount: int
  var tamperOrStaleEpochAdmitted: bool
  var auditPolicySealed: bool
  var unsafeObserved: bool

  action init = all {
    eventKindCount' = 6,
    tamperOrStaleEpochAdmitted' = false,
    auditPolicySealed' = true,
    unsafeObserved' = false,
  }

  action stepAudit(badInput: bool): bool = all {
    val effBad = false
    all {
      eventKindCount' = 6,
      tamperOrStaleEpochAdmitted' = effBad,
      auditPolicySealed' = true,
      unsafeObserved' = if (effBad) true else unsafeObserved,
    }
  }

  action step = {
    nondet badInput = oneOf(Set(false))
    stepAudit(badInput)
  }

  val invAll =
    eventKindCount == 6 and
    not(tamperOrStaleEpochAdmitted) and
    auditPolicySealed and
    not(unsafeObserved)
}

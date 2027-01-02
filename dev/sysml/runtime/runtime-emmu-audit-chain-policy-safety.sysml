// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuAuditChainPolicySafety {
  requirement def RuntimeEmmuAuditChainPolicySafetyReq {
    doc /* EMMU SHA-256 hash-chained operational audit trail and SIGHUP policy
           hot-reload enforce validated controller construction, 6-kind closed
           event alphabet, tamper detection, atomic rotation, and strict monotone
           policy epoch advancement. */
  }
  part def AuditChainPolicyReload {
    attribute sourceModule = "runtime/emmu-kv/audit-chain-policy-reload.ss";
    attribute quintSpec = "dev/proofs/quint/runtime_emmu_audit_chain_policy_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/PolicyMerkleAndConjunctiveOracleSafety.lean";
    attribute eventKindCount = 6;
  }
}

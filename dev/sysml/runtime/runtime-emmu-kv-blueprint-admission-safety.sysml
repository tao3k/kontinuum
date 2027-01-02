// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuKvBlueprintAdmissionSafety {
  requirement def BlueprintTierBudgetAndSinglePassAdmissionSafety {
    doc /* runtime/emmu-kv/blueprint-residency-admission.ss enforces fail-closed
         * non-negative per-tier byte budgets, single-pass malformed-alist
         * rejection, exact tier-partition conservation, and O(1) eq?-hash
         * migration-effect whitelist governance. */
  }

  part def BlueprintResidencyAdmissionEngine {
    attribute sourcePath : String = "runtime/emmu-kv/blueprint-residency-admission.ss";
    attribute leanProof  : String = "dev/proofs/lean/RedBlueCeilingBreakAndAdversarialAuditSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/runtime_emmu_kv_blueprint_admission_safety_spec.qnt";
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeSiliconBankPlannerSafety {
  requirement def RuntimeSiliconBankPlannerSafetyReq {
    doc /* Pure-Scheme dual-substrate silicon bank and streaming fabric planner
           enforces fail-closed non-negative cursor/byte/TTL validation, capped
           parked-wave capacity, saturating u64 byte accounting, and sealed action bounds. */
  }
  part def SiliconBankPlanner {
    attribute sourceModule = "runtime/emmu-kv/silicon-bank-planner.ss";
    attribute quintSpec = "dev/proofs/quint/runtime_silicon_bank_planner_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/LeverageGatedSubstrate.lean";
    attribute segmentActionCount = 9;
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ScenariosThreadScenariosTypesSafety {
  requirement def ScenariosThreadScenariosTypesSafetyReq {
    doc /* Thread scenario types enforce fail-closed structural invariants
           across nursery, decode-batch, RPC, and parallel scoring reports
           with eagerly materialized POO type contracts. */
  }
  part def ThreadScenariosTypes {
    attribute sourceModule = "scenarios/thread-scenarios/types.ss";
    attribute quintSpec = "dev/proofs/quint/scenarios_thread_scenarios_types_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/LoopedPlanVmSlicingSafety.lean";
    attribute reportSchemaCount = 4;
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelGraphContractAndMopAdmissibilitySafety {
  part def ModelGraphContractSpec {
    attribute sourceModule = "profiles/inference/model-graph-contract.ss";
    attribute quintSpec = "dev/proofs/quint/model_graph_contract_and_mop_admissibility_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/ActorControlPlaneFaultAccountingAndPrototypeMaterializationSafety.lean";
    attribute defaultHcStreams = 4;
    attribute defaultGdnNk = 16;
    attribute defaultGdnNv = 32;
    attribute defaultGdnDk = 128;
  }

  requirement def ModelGraphMopAdmissibilityReq {
    doc /* ModelGraphBase CLOS-MOP admissibility must enforce closed-enum architectural modes, finite non-negative softcap, non-negative token IDs, divisible GDN head ratios, and non-empty PLE tensor names when enabled. */
  }
}

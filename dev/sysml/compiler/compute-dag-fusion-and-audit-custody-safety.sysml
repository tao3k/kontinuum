// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ComputeDagFusionAndAuditCustodySafety {
  part def ComputeDagLowererContract {
    attribute sourceModule = "compiler/graph-ir/dag-lowerer.ss";
    attribute quintSpec = "dev/proofs/quint/compute_dag_fusion_and_audit_custody_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/ActiveDramFabricSafety.lean";
    attribute maxCpuMinOps = 67108864;
    attribute maxMetalMoeBatch = 256;
    attribute maxCudaGraphBatch = 32;
    attribute audit0UlpNonDowngrade = true;
  }

  requirement def AuditCustodyAndClosedDagReq {
    doc /* Compute DAG lowering and O(1) incremental repair must preserve topological closedness, positive generation, exact saved-dispatch accounting, and Audit0ULP fast-only flag exclusion. */
  }
}

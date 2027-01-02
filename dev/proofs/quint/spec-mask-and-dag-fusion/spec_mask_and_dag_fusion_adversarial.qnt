// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `spec_mask_and_dag_fusion.qnt` (ADR-0051).
// Verifies all 5 injected dual-path mask, DAG fusion & codegen bugs break invariants.

module spec_mask_and_dag_fusion_adversarial {
  import spec_mask_and_dag_fusion.* from "./spec_mask_and_dag_fusion"

  action mutMaskFallbackLeak: bool = all {
    maskFallbackLeak' = true,
    pathDiverged' = pathDiverged,
    danglingEdges' = danglingEdges,
    qkvOpCountError' = qkvOpCountError,
    flagCustodyOverlap' = flagCustodyOverlap,
    stepCount' = stepCount + 1,
  }

  action mutDualPathDiverge: bool = all {
    maskFallbackLeak' = maskFallbackLeak,
    pathDiverged' = true,
    danglingEdges' = danglingEdges,
    qkvOpCountError' = qkvOpCountError,
    flagCustodyOverlap' = flagCustodyOverlap,
    stepCount' = stepCount + 1,
  }

  action mutDanglingFusionEdges: bool = all {
    maskFallbackLeak' = maskFallbackLeak,
    pathDiverged' = pathDiverged,
    danglingEdges' = 4,
    qkvOpCountError' = qkvOpCountError,
    flagCustodyOverlap' = flagCustodyOverlap,
    stepCount' = stepCount + 1,
  }

  action mutQkvPlanIgnored: bool = all {
    maskFallbackLeak' = maskFallbackLeak,
    pathDiverged' = pathDiverged,
    danglingEdges' = danglingEdges,
    qkvOpCountError' = true,
    flagCustodyOverlap' = flagCustodyOverlap,
    stepCount' = stepCount + 1,
  }

  action mutFlagCustodyOverlap: bool = all {
    maskFallbackLeak' = maskFallbackLeak,
    pathDiverged' = pathDiverged,
    danglingEdges' = danglingEdges,
    qkvOpCountError' = qkvOpCountError,
    flagCustodyOverlap' = true,
    stepCount' = stepCount + 1,
  }

  run catchMaskFallbackLeakTest =
    init.then(mutMaskFallbackLeak).expect(not(invNoMaskFallbackLeak))

  run catchDualPathDivergeTest =
    init.then(mutDualPathDiverge).expect(not(invDualPathParity))

  run catchDanglingFusionEdgesTest =
    init.then(mutDanglingFusionEdges).expect(not(invZeroDanglingDeps))

  run catchQkvPlanIgnoredTest =
    init.then(mutQkvPlanIgnored).expect(not(invQkvPlanCountExact))

  run catchFlagCustodyOverlapTest =
    init.then(mutFlagCustodyOverlap).expect(not(invFlagCustodyDisjoint))
}

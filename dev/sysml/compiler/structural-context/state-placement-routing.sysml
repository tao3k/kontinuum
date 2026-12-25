// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Architectural Specification: Cost-Aware Inference State-Placement Routing
// (`dev/sysml/compiler/structural-context/state-placement-routing.sysml`).
//
// Moves distributed placement from naive "idle-node" or "blind KV-affinity"
// heuristics to joint cost estimation combining:
//   - KV prefix reuse benefit (`savedPrefillMs`)
//   - Node queueing wait (`inflight * perSlotQueueMs`)
//   - Branch fan-out budget (`branchCount * branchCostMs`)
// while strictly preserving fail-closed `Audit0ULP` custody and monotonic `clusterEpoch`.

package KontinuumStatePlacementRouting {
  private import ScalarValues::*;
  private import Kontinuum::*;

  part def PlacementCostEstimate {
    attribute nodeId : String;
    attribute kvAffinityHit : Boolean;
    attribute queueWaitMs : Real;
    attribute prefillCostMs : Real;
    attribute branchPenaltyMs : Real;
    attribute totalEstMs : Real;
  }

  part def CostAwarePlacementRouter {
    attribute clusterEpoch : Integer;
    attribute require0Ulp : Boolean;
    part bestEstimate : PlacementCostEstimate;
  }

  requirement def ReqParetoDominantStatePlacement {
    doc /* Cost-aware placement MUST choose the lowest estimated total latency
         * (queueWait + coldPrefill + branchLoad) among admitted healthy workers,
         * dominating both naive idle-node routing and blind KV-affinity pinning. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqPlacementPreservesAuditCustody {
    doc /* Cost-aware placement MUST NEVER select a FastCommodity worker or
         * stale-epoch/unhealthy worker under Audit0ULP regardless of cost score. */
    attribute admitted : Boolean = true;
  }

  part statePlacementRouter : CostAwarePlacementRouter;
  requirement reqPareto : ReqParetoDominantStatePlacement;
  requirement reqAuditCustody : ReqPlacementPreservesAuditCustody;
}

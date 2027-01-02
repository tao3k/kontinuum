// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionCapacityRebalanceSafety {
  requirement def CapacityRebalanceReq {
    doc /* Domain 10 cross-subcluster capacity rebalancing and multi-tenant UCAN
         * quota gate with 10 sealed invariants, O(N+M) prefix overlap/union,
         * sovereign defederation blocking, and eager POO sealing. */
  }
  part def CapacityRebalanceComponent {
    attribute sourcePath  = "reasoning/evolution/capacity-rebalance.ss";
    attribute quintSpec   = "dev/proofs/quint/reasoning_evolution_capacity_rebalance_safety_spec.qnt";
    attribute leanProof   = "dev/proofs/lean/AtomicLifecycleClusterStateAndTimelineDagSafety.lean";
    attribute frozenSlots = 10;
  }
}

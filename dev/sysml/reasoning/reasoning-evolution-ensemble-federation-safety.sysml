// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionEnsembleFederationSafety {
  requirement def EnsembleOverlaySovereigntyAndPartitionSafety {
    doc /* reasoning/evolution/ensemble-federation.ss enforces sealed GossipSub
         * overlay policy bounds, O(1) lifecycle state validation, zero-alloc
         * identifier sanitization, 1-hop explicit sub-cluster bridge isolation,
         * and fail-closed sovereign defederation Stage 0 blocking. */
  }

  part def EnsembleOverlayController {
    attribute sourcePath : String = "reasoning/evolution/ensemble-federation.ss";
    attribute leanProof  : String = "dev/proofs/lean/CoalescedMultiActorLoopedSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/reasoning_evolution_ensemble_federation_safety_spec.qnt";
  }
}

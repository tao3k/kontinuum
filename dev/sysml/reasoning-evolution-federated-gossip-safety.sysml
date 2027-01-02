// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionFederatedGossipSafety {
  requirement def FederatedStrategyGossipReq {
    doc /* Pure-domain federated strategy gossip with O(N log N) lane sorting,
         * O(1) atomic pending-len inbox cap 1024, FNV-64 integrity, non-future freshness,
         * multi-peer LCB pooling, and eager POO sealing. */
  }
  part def FederatedStrategyGossipComponent {
    attribute sourcePath = "reasoning/evolution/federated-strategy-gossip.ss";
    attribute quintSpec  = "dev/proofs/quint/reasoning_evolution_federated_gossip_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/ByzantineMeshStillBitsetAndSeqlockSafety.lean";
    attribute inboxCap   = 1024;
  }
}

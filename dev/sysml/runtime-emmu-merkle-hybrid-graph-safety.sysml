// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuMerkleHybridGraphSafety {
  requirement def MerkleHybridGraphReq {
    doc /* Super32 Merkle-sealed prefix deduplication with strict LCP & slot conservation,
         * division-free periodic GDN/GQA layer schedules, fail-closed execution mode
         * admission, and eager POO contract sealing. */
  }
  part def MerkleHybridGraphComponent {
    attribute sourcePath = "runtime/emmu-kv/merkle-hybrid-graph.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_emmu_merkle_hybrid_graph_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/EmmuSlabDemotionAndTimelineSafety.lean";
    attribute maxLayers  = 128;
  }
}

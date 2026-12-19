// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEpistemicAttentionSixLawRoutingSafety {
  requirement def SixLawRoutingReq {
    doc /* Strict zero-ULP track isolation, single-pass in-bounds kept-blocklist
         * validation, epoch matching, positive Maxwell ROI guard, and eager sealing. */
  }
  part def SixLawRoutingComponent {
    attribute sourcePath = "runtime/epistemic-attention/six-law-routing.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_epistemic_attention_six_law_routing_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/EmmuGradedSparseServingSafety.lean";
    attribute maxRouted  = 5;
  }
}

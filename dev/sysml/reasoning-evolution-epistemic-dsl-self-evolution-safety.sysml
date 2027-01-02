// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionEpistemicDslSelfEvolutionSafety {
  requirement def EpistemicDslSelfEvolutionReq {
    doc /* Live two-mode Proto-Ascent-TC homoiconic rule engine enforcing
         * quarantined shadow isolation, rank>=3 independent endorsement,
         * cross-tenant rule fencing, zero-alloc tag prefix filtering, and
         * eager POO contract sealing. */
  }
  part def EpistemicDslSelfEvolutionComponent {
    attribute sourcePath      = "reasoning/evolution/epistemic-dsl-self-evolution.ss";
    attribute quintSpec       = "dev/proofs/quint/reasoning_evolution_epistemic_dsl_self_evolution_safety_spec.qnt";
    attribute leanProof       = "dev/proofs/lean/CounterfactualCausalRefutationStillBitsetSafety.lean";
    attribute minEndorserRank = 3;
  }
}

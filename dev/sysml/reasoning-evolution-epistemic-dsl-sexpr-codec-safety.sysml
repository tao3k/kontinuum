// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningEvolutionEpistemicDslSexprCodecSafety {
  requirement def EpistemicDslSexprCodecReq {
    doc /* Zero-eval total recursive-descent S-Expression parser with bounded
         * 1..4 missing-paren repair, O(1) section-head LUT, lossless proto-rule
         * bijection, and eager POO contract sealing. */
  }
  part def EpistemicDslSexprCodecComponent {
    attribute sourcePath     = "reasoning/evolution/epistemic-dsl-sexpr-codec.ss";
    attribute quintSpec      = "dev/proofs/quint/reasoning_evolution_epistemic_dsl_sexpr_codec_safety_spec.qnt";
    attribute leanProof      = "dev/proofs/lean/CompilerSafeSubstringPrimitivesAndRemainingHttpHardeningSafety.lean";
    attribute allowedHeads   = 24;
    attribute maxParenRepair = 4;
  }
}

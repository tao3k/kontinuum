// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEpistemicAttentionCoreSafety {
  requirement def RuntimeEpistemicAttentionCoreSafetyReq {
    doc /* Epistemic attention runtime enforces 4 valid head dimensions,
           non-negative finite block admission, finite anchor-first short-circuit
           safety, single-pass epilogue bounds, non-negative spectral replay
           horizon, and fail-closed ExFold-2 eligibility. */
  }
  part def EpistemicAttentionCore {
    attribute sourceModule = "runtime/epistemic-attention/objects.ss";
    attribute quintSpec = "dev/proofs/quint/runtime_epistemic_attention_core_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/SpeculativeCoexecDfaSampling.lean";
    attribute headDimCount = 4;
  }
}

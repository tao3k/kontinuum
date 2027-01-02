// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuAttentionKernelsSafety {
  requirement def EmmuAttentionKernelsReq {
    doc /* Zero-FFI EMMU Super-32 attention, O(1) FP16 LUT, in-place Q8<->Q4
         * migration with anchor immunity and seqlock stride 4, direct-box FFN
         * 2-slot FSM, and eager POO sealing. */
  }
  part def EmmuAttentionKernelsComponent {
    attribute sourcePath = "runtime/emmu-kv/emmu-attention-kernels.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_emmu_attention_kernels_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/EpistemicMmuShortCircuitTranslationSafety.lean";
    attribute f16LutLen  = 32;
    attribute ffnSlots   = 2;
  }
}

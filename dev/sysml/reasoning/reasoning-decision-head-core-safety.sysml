// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ReasoningDecisionHeadCoreSafety {
  requirement def DecisionHeadCoreValidationAndUnrolledKernelSafety {
    doc /* reasoning/decision-head/decision-head-core.ss enforces O(1) kind and
         * activation validation, finite positive temperature/eps checks,
         * 4-way unrolled 0-ULP linear dot, subf32vector-move! packing, and
         * pre-normalized per-head attention weights. */
  }

  part def DecisionHeadCoreEvaluator {
    attribute sourcePath : String = "reasoning/decision-head/decision-head-core.ss";
    attribute leanProof  : String = "dev/proofs/lean/PiecewiseGraphCaptureAndVectorLoad.lean";
    attribute quintSpec  : String = "dev/proofs/quint/reasoning_decision_head_core_safety_spec.qnt";
  }
}

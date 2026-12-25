// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuHalfPrecisionKvExecutorSafety {
  requirement def HalfPrecisionKvExecutorReq {
    doc /* FP16 Plane-B KV 2D plan compilation with even-GQA, finite-threshold,
         * and fail-closed Weaver tenant equality checks, exact 2x FP16->FP32
         * byte conservation, and eager POO contract sealing. */
  }
  part def HalfPrecisionKvExecutorComponent {
    attribute sourcePath   = "runtime/emmu-kv/half-precision-kv-executor.ss";
    attribute quintSpec    = "dev/proofs/quint/runtime_emmu_half_precision_kv_executor_safety_spec.qnt";
    attribute leanProof    = "dev/proofs/lean/ResidualLookaheadMoeRoutingSafety.lean";
    attribute maxBatchSize = 64;
  }
}

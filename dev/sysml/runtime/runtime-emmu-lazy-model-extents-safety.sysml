// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuLazyModelExtentsSafety {
  requirement def LazyModelExtentsSafetyReq {
    doc /* Fail-closed slot bounds, physical floor budget, zero-alloc GGML sizing, and materialized backing prototypes in runtime/emmu-kv/lazy-model-extents.ss. */
  }
  part def LazyModelExtentsSubsystem {
    attribute sourceFile : String = "runtime/emmu-kv/lazy-model-extents.ss";
    attribute leanProof : String = "dev/proofs/lean/EmmuZeroCopyPersistenceRecoverySafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/runtime_emmu_lazy_model_extents_safety_spec.qnt";
    attribute oracle : String = "t/conformance/runtime-emmu-lazy-model-extents-safety-itf-conformance.ss";
  }
}

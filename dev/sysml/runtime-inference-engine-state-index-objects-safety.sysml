// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeInferenceEngineStateIndexObjectsSafety {
  requirement def EngineStateIndexObjectsReq {
    doc /* Wait-free COW-first with POO-slot fallback engine state index,
         * monotonic CAS generation counter, zero-alloc first registration,
         * canonical Yuanxu feature scope contract, and eager POO sealing. */
  }
  part def EngineStateIndexObjectsComponent {
    attribute sourcePath = "runtime/inference-engine/features/engine-state-index/objects.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_inference_engine_state_index_objects_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/ResidentSubspaceHeadServingSafety.lean";
    attribute zeroMutex  = true;
  }
}

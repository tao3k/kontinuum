// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuGracefulDrainCheckpointSafety {
  requirement def RuntimeEmmuGracefulDrainCheckpointSafetyReq {
    doc /* EMMU single-writer graceful drain and checkpoint handoff enforces
           4-state FSM integrity, single-buffer domain-prefixed SHA-256 ticket
           sealing, strict positive epoch/pid/count validation, and bounded
           O(1) state deserialization without unbounded symbol interning. */
  }
  part def GracefulDrainCheckpoint {
    attribute sourceModule = "runtime/emmu-kv/graceful-drain-checkpoint.ss";
    attribute quintSpec = "dev/proofs/quint/runtime_emmu_graceful_drain_checkpoint_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/SlicedPipelinedKvTiering.lean";
    attribute drainStateCount = 4;
  }
}

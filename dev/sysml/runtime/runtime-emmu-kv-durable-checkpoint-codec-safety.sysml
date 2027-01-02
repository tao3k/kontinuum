// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuKvDurableCheckpointCodecSafety {
  requirement def DurableCheckpointCodecSealAndArbitrationSafety {
    doc /* runtime/emmu-kv/durable-checkpoint-codec.ss enforces single-buffer
         * FIPS 180-4 SHA-256 sealing, O(1) exact JSON key set validation,
         * canonical decimal u64 parsing, fail-closed dual-slot A/B recovery
         * arbitration, and poison-proof epoch rotation monotonicity. */
  }

  part def DurableCheckpointCodec {
    attribute sourcePath : String = "runtime/emmu-kv/durable-checkpoint-codec.ss";
    attribute leanProof  : String = "dev/proofs/lean/PortableStateMoeAndCudaParallel.lean";
    attribute quintSpec  : String = "dev/proofs/quint/runtime_emmu_kv_durable_checkpoint_codec_safety_spec.qnt";
  }
}

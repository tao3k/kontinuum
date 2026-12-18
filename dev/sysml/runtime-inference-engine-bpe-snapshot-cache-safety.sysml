// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeInferenceEngineBpeSnapshotCacheSafety {
  requirement def BpeSnapshotCacheReq {
    doc /* Fail-closed O(1) header prefilter before FNV-32 payload verification,
         * single path digest, 32-byte header / 19-field arity contract, and
         * eager POO contract sealing. */
  }
  part def BpeSnapshotCacheComponent {
    attribute sourcePath = "runtime/inference-engine/bpe-snapshot-cache.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_inference_engine_bpe_snapshot_cache_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/SplitLimbFnvSealingSafety.lean";
    attribute headerBytes = 32;
  }
}

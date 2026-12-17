// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuKvSuperwavePureOpsSafety {
  requirement def SuperwavePureOpsMerkleAndTierLutSafety {
    doc /* runtime/emmu-kv/superwave-pure-ops.ss enforces block-compiled
         * fail-closed super-wave plan dimensions (top-k <= n-experts),
         * pre-interned split-Merkle domain constants, bitmask spec-tree DAG
         * verification, and O(1) GDN tier-bytes LUT dispatch. */
  }

  part def EmmuSuperwavePureOps {
    attribute sourcePath : String = "runtime/emmu-kv/superwave-pure-ops.ss";
    attribute leanProof  : String = "dev/proofs/lean/EmmuParallelCoalesceZeroSpillSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/runtime_emmu_kv_superwave_pure_ops_safety_spec.qnt";
  }
}

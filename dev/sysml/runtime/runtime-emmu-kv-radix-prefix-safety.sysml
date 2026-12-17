// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeEmmuKvRadixPrefixSafety {
  requirement def RadixPrefixCacheLivenessAndPinSafety {
    doc /* runtime/emmu-kv/radix-prefix-cache.ss enforces eager POO policy
         * materialization, fast-path u64 validation, fail-closed arena/cache
         * liveness guards, pin-protected LRU eviction, and division-free
         * benchmark stepping. */
  }

  part def RadixPrefixCacheEngine {
    attribute sourcePath : String = "runtime/emmu-kv/radix-prefix-cache.ss";
    attribute leanProof  : String = "dev/proofs/lean/EmmuPackStoreSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/runtime_emmu_kv_radix_prefix_safety_spec.qnt";
  }
}

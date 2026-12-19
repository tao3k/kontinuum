// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdOpsNoncryptoHashSafety {
  requirement def SplitLimbFnvAndFixnumCrc32cSafety {
    doc /* std/ops/noncrypto-hash-ops.ss enforces fail-closed slice bounds
         * (0 <= start <= end <= len), bounded LE byte width (0 <= nbytes <= 8),
         * zero-bignum split-limb FNV-1a, and unboxed fixnum Castagnoli CRC32C. */
  }

  part def NoncryptoHashOpsEngine {
    attribute sourcePath : String = "std/ops/noncrypto-hash-ops.ss";
    attribute leanProof  : String = "dev/proofs/lean/SingleHostSpscRingAndTripleOverlapSafety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/std_ops_noncrypto_hash_safety_spec.qnt";
  }
}

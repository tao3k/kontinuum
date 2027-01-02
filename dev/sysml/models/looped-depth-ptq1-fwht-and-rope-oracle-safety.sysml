// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package LoopedDepthPtq1FwhtAndRopeOracleSafety {
  part def LoopedDepthOracleContract {
    attribute sourceModule = "models/looped-depth/oracles.ss";
    attribute quintSpec = "dev/proofs/quint/looped_depth_ptq1_fwht_and_rope_oracle_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/ActorBranchStealAndPrefixHandoffSafety.lean";
    attribute ptq1BlockElems = 128;
    attribute ptq1BlockBytes = 28;
    attribute ptq1LutEntries = 256;
    attribute ptq1Base3States = 243;
  }

  requirement def LoopedDepthOracleDomainReq {
    doc /* Looped-depth budget solvers, PTQ1_0 ternary block codecs, FWHT Hadamard transforms, workspace/mixer/contrastive oracles, and partial-RoPE/GDN permutation oracles must fail closed on non-positive passes, non-finite inputs, out-of-range bytes, or invalid geometries. */
  }
}

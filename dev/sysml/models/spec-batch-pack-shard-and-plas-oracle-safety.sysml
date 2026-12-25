// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package SpecBatchPackShardAndPlasOracleSafety {
  private import ScalarValues::*;

  part def SpecBatchOracleContract {
    attribute maxBatch : Integer;
    attribute maxSeqLen : Integer;
    attribute draftStride : Integer;
    attribute mxfp4Exp : Integer;
    attribute plasBudget : Integer;
  }

  requirement def <R1> FailClosedPackAndShardGuards {
    doc /* Reject negative draft strides, malformed request vectors, and NUL/control/drive-colon shard filenames fail-closed. */
  }

  requirement def <R2> DeterministicBpePlasAndMxfp4Bounds {
    doc /* Enforce non-negative BPE ranks and PLAS budgets, 64-bit overflow-checked dtype matrix bytes, and MXFP4 E8M0 exponent bounds [0..252]. */
  }

  part specBatchOracle : SpecBatchOracleContract {
    attribute :>> maxBatch = 16;
    attribute :>> maxSeqLen = 128;
    attribute :>> draftStride = 4;
    attribute :>> mxfp4Exp = 127;
    attribute :>> plasBudget = 2;
  }
}

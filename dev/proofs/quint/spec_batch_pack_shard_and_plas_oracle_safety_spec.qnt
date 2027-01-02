// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/oracles/spec-batch-oracles.ss` (ADR-0046..0051).

module spec_batch_pack_shard_and_plas_oracle_safety_spec {
  var maxBatch : int        // > 0
  var maxSeqLen : int       // > 0
  var draftStride : int     // >= 0
  var packedRows : int      // 0 <= packedRows <= maxBatch
  var mxfp4Exp : int        // 0 <= mxfp4Exp <= 252
  var plasBudget : int      // >= 0
  var maskState : int       // 0=unconstrained, 1=ready, 2=unsat, 3=mask-failed
  var shardSafe : bool
  var unsafeObserved : bool

  val invAll : bool =
    and {
      maxBatch > 0,
      maxSeqLen > 0,
      draftStride >= 0,
      packedRows >= 0,
      packedRows <= maxBatch,
      mxfp4Exp >= 0,
      mxfp4Exp <= 252,
      plasBudget >= 0,
      maskState >= 0,
      maskState <= 3,
      shardSafe,
      not(unsafeObserved),
    }

  action init = all {
    maxBatch' = 16,
    maxSeqLen' = 128,
    draftStride' = 4,
    packedRows' = 1,
    mxfp4Exp' = 127,
    plasBudget' = 2,
    maskState' = 0,
    shardSafe' = true,
    unsafeObserved' = false,
  }

  action packWaveStep(mb: int, ms: int, stride: int, rows: int): bool = all {
    mb > 0,
    ms > 0,
    stride >= 0,
    rows >= 1,
    rows <= mb,
    maxBatch' = mb,
    maxSeqLen' = ms,
    draftStride' = stride,
    packedRows' = rows,
    mxfp4Exp' = mxfp4Exp,
    plasBudget' = plasBudget,
    maskState' = maskState,
    shardSafe' = true,
    unsafeObserved' = if (maxBatch < 0) true else unsafeObserved,
  }

  action plasAndMaskStep(budget: int, expCode: int, mState: int): bool = all {
    budget >= 0,
    expCode >= 0,
    expCode <= 252,
    mState >= 0,
    mState <= 3,
    plasBudget' = budget,
    mxfp4Exp' = expCode,
    maskState' = mState,
    maxBatch' = maxBatch,
    maxSeqLen' = maxSeqLen,
    draftStride' = draftStride,
    packedRows' = packedRows,
    shardSafe' = true,
    unsafeObserved' = false,
  }

  action step = any {
    nondet mb = oneOf(Set(8, 16))
    nondet stride = oneOf(Set(0, 4, 15))
    nondet rows = oneOf(Set(1, 4, 8))
    packWaveStep(mb, 128, stride, rows),
    nondet budget = oneOf(Set(0, 1, 3))
    nondet expCode = oneOf(Set(0, 127, 252))
    nondet mState = oneOf(Set(0, 1, 2, 3))
    plasAndMaskStep(budget, expCode, mState),
  }
}

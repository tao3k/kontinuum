// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/Fp16GgufSuper32Spec.lean`.
// Native FP16 (`half`) Token-Major GGUF KV Super32 Annihilation State Machine.

module fp16_gguf_super32_base {
  pure val LAYOUT_F16_TOK_MAJOR = 1
  pure val LAYOUT_F32_HEAD_MAJOR = 2
  pure val SINK_BLKS = 2
  pure val LOCAL_BLKS = 2
  pure val SWA_WINDOW = 256
  pure val KV_CAP = 512

  var kvLayout: int
  var kvWriteEpoch: int
  var kvCompactEpoch: int
  var boundsEpoch: int
  var boundsCompactEpoch: int
  var seqLen: int
  var indexedNKv: int
  var lastWaveBatch: int
  var lastWaveIsTree: int
  var lastWaveUsedF16Super32: bool
  var lastBarrierUniform: bool
  var staleEnvelopeReadCount: int
  var layoutMismatchCount: int
  var nonUniformBarrierCount: int
  var treeOrBatchViolationCount: int

  pure def effWindow(isSwa: bool): int =
    (if (isSwa) SWA_WINDOW else KV_CAP)

  pure def nBlocks(n: int): int =
    ((n + 31) / 32)

  pure def f16Super32Admitted(batch: int, isTree: int, layout: int, sLen: int, isSwa: bool, wEp: int, bEp: int, cEp: int, bcEp: int, idxN: int): bool =
    and {
    (batch == 1),
    (isTree == 0),
    (layout == LAYOUT_F16_TOK_MAJOR),
    (sLen > 0),
    (sLen <= effWindow(isSwa)),
    (wEp == bEp),
    (cEp == bcEp),
    (idxN == sLen),
    (nBlocks(sLen) > (SINK_BLKS + LOCAL_BLKS))
  }

  action init = all {
    kvLayout' = LAYOUT_F16_TOK_MAJOR,
    kvWriteEpoch' = 1,
    kvCompactEpoch' = 1,
    boundsEpoch' = 0,
    boundsCompactEpoch' = 0,
    seqLen' = 192,
    indexedNKv' = 0,
    lastWaveBatch' = 1,
    lastWaveIsTree' = 0,
    lastWaveUsedF16Super32' = false,
    lastBarrierUniform' = true,
    staleEnvelopeReadCount' = 0,
    layoutMismatchCount' = 0,
    nonUniformBarrierCount' = 0,
    treeOrBatchViolationCount' = 0,
  }

  action qkvPrepAppend(delta: int): bool = all {
    (delta >= 1),
    (delta <= 4),
    ((seqLen + delta) <= KV_CAP),
    seqLen' = (seqLen + delta),
    kvWriteEpoch' = (kvWriteEpoch + 1),
    lastWaveUsedF16Super32' = false,
    lastBarrierUniform' = true,
    kvLayout' = kvLayout, kvCompactEpoch' = kvCompactEpoch, boundsEpoch' = boundsEpoch, boundsCompactEpoch' = boundsCompactEpoch, indexedNKv' = indexedNKv, lastWaveBatch' = lastWaveBatch,
    lastWaveIsTree' = lastWaveIsTree, staleEnvelopeReadCount' = staleEnvelopeReadCount, layoutMismatchCount' = layoutMismatchCount, nonUniformBarrierCount' = nonUniformBarrierCount, treeOrBatchViolationCount' = treeOrBatchViolationCount,
  }

  action rollbackOrCompact(newLen: int): bool = all {
    (newLen >= 64),
    (newLen <= seqLen),
    seqLen' = newLen,
    kvWriteEpoch' = (kvWriteEpoch + 1),
    kvCompactEpoch' = (kvCompactEpoch + 1),
    lastWaveUsedF16Super32' = false,
    lastBarrierUniform' = true,
    kvLayout' = kvLayout, boundsEpoch' = boundsEpoch, boundsCompactEpoch' = boundsCompactEpoch, indexedNKv' = indexedNKv, lastWaveBatch' = lastWaveBatch, lastWaveIsTree' = lastWaveIsTree,
    staleEnvelopeReadCount' = staleEnvelopeReadCount, layoutMismatchCount' = layoutMismatchCount, nonUniformBarrierCount' = nonUniformBarrierCount, treeOrBatchViolationCount' = treeOrBatchViolationCount,
  }

  action syncF16Envelopes: bool = all {
    (kvLayout == LAYOUT_F16_TOK_MAJOR),
    boundsEpoch' = kvWriteEpoch,
    boundsCompactEpoch' = kvCompactEpoch,
    indexedNKv' = seqLen,
    lastWaveUsedF16Super32' = false,
    lastBarrierUniform' = true,
    kvLayout' = kvLayout, kvWriteEpoch' = kvWriteEpoch, kvCompactEpoch' = kvCompactEpoch, seqLen' = seqLen, lastWaveBatch' = lastWaveBatch, lastWaveIsTree' = lastWaveIsTree,
    staleEnvelopeReadCount' = staleEnvelopeReadCount, layoutMismatchCount' = layoutMismatchCount, nonUniformBarrierCount' = nonUniformBarrierCount, treeOrBatchViolationCount' = treeOrBatchViolationCount,
  }

  action dispatchWave(batch: int, isTree: int, isSwa: bool): bool = {
    val admitted = f16Super32Admitted(batch, isTree, kvLayout, seqLen, isSwa, kvWriteEpoch, boundsEpoch, kvCompactEpoch, boundsCompactEpoch, indexedNKv)
    all {
      (batch >= 1),
      (batch <= 8),
      (isTree >= 0),
      (isTree <= 2),
      lastWaveBatch' = batch,
      lastWaveIsTree' = isTree,
      lastWaveUsedF16Super32' = admitted,
      lastBarrierUniform' = true,
      kvLayout' = kvLayout, kvWriteEpoch' = kvWriteEpoch, kvCompactEpoch' = kvCompactEpoch, boundsEpoch' = boundsEpoch, boundsCompactEpoch' = boundsCompactEpoch, seqLen' = seqLen,
      indexedNKv' = indexedNKv, staleEnvelopeReadCount' = staleEnvelopeReadCount, layoutMismatchCount' = layoutMismatchCount, nonUniformBarrierCount' = nonUniformBarrierCount, treeOrBatchViolationCount' = treeOrBatchViolationCount,
    }
  }

  action mutantDispatchTreeToF16Super32(batch: int, isTree: int): bool = all {
    or {
    (batch != 1),
    (isTree != 0)
  },
    lastWaveBatch' = batch,
    lastWaveIsTree' = isTree,
    lastWaveUsedF16Super32' = true,
    lastBarrierUniform' = true,
    treeOrBatchViolationCount' = (treeOrBatchViolationCount + 1),
    kvLayout' = kvLayout, kvWriteEpoch' = kvWriteEpoch, kvCompactEpoch' = kvCompactEpoch, boundsEpoch' = boundsEpoch, boundsCompactEpoch' = boundsCompactEpoch, seqLen' = seqLen,
    indexedNKv' = indexedNKv, staleEnvelopeReadCount' = staleEnvelopeReadCount, layoutMismatchCount' = layoutMismatchCount, nonUniformBarrierCount' = nonUniformBarrierCount,
  }

  action mutantLayoutMismatch: bool = all {
    kvLayout' = LAYOUT_F32_HEAD_MAJOR,
    lastWaveBatch' = 1,
    lastWaveIsTree' = 0,
    lastWaveUsedF16Super32' = true,
    lastBarrierUniform' = true,
    layoutMismatchCount' = (layoutMismatchCount + 1),
    kvWriteEpoch' = kvWriteEpoch, kvCompactEpoch' = kvCompactEpoch, boundsEpoch' = boundsEpoch, boundsCompactEpoch' = boundsCompactEpoch, seqLen' = seqLen, indexedNKv' = indexedNKv,
    staleEnvelopeReadCount' = staleEnvelopeReadCount, nonUniformBarrierCount' = nonUniformBarrierCount, treeOrBatchViolationCount' = treeOrBatchViolationCount,
  }

  action mutantNonUniformBarrier: bool = all {
    lastWaveBatch' = 1,
    lastWaveIsTree' = 0,
    lastWaveUsedF16Super32' = true,
    lastBarrierUniform' = false,
    nonUniformBarrierCount' = (nonUniformBarrierCount + 1),
    kvLayout' = kvLayout, kvWriteEpoch' = kvWriteEpoch, kvCompactEpoch' = kvCompactEpoch, boundsEpoch' = boundsEpoch, boundsCompactEpoch' = boundsCompactEpoch, seqLen' = seqLen,
    indexedNKv' = indexedNKv, staleEnvelopeReadCount' = staleEnvelopeReadCount, layoutMismatchCount' = layoutMismatchCount, treeOrBatchViolationCount' = treeOrBatchViolationCount,
  }

  action mutantStaleEnvelopeRead: bool = all {
    or {
    (boundsEpoch != kvWriteEpoch),
    (boundsCompactEpoch != kvCompactEpoch),
    (indexedNKv != seqLen)
  },
    lastWaveBatch' = 1,
    lastWaveIsTree' = 0,
    lastWaveUsedF16Super32' = true,
    lastBarrierUniform' = true,
    staleEnvelopeReadCount' = (staleEnvelopeReadCount + 1),
    kvLayout' = kvLayout, kvWriteEpoch' = kvWriteEpoch, kvCompactEpoch' = kvCompactEpoch, boundsEpoch' = boundsEpoch, boundsCompactEpoch' = boundsCompactEpoch, seqLen' = seqLen,
    indexedNKv' = indexedNKv, layoutMismatchCount' = layoutMismatchCount, nonUniformBarrierCount' = nonUniformBarrierCount, treeOrBatchViolationCount' = treeOrBatchViolationCount,
  }

  action baseStep = any {
    {
      nondet delta = oneOf(Set(1, 2, 4))
      qkvPrepAppend(delta)
    },
    {
      nondet newLen = oneOf(Set(64, 128, 192))
      rollbackOrCompact(newLen)
    },
    syncF16Envelopes,
    {
      nondet batch = oneOf(Set(1, 2, 4))
      nondet isTree = oneOf(Set(0, 1, 2))
      nondet isSwa = oneOf(Set(false, true))
      dispatchWave(batch, isTree, isSwa)
    },
  }

  val invTreeAndBatchFailClosed = and {
    (treeOrBatchViolationCount == 0),
    (lastWaveUsedF16Super32 implies ((lastWaveBatch == 1) and (lastWaveIsTree == 0)))
  }
  val invLayoutConsistency = and {
    (layoutMismatchCount == 0),
    (lastWaveUsedF16Super32 implies (kvLayout == LAYOUT_F16_TOK_MAJOR))
  }
  val invUniformBarrierDeadlockFree = and {
    (nonUniformBarrierCount == 0),
    (lastWaveUsedF16Super32 implies lastBarrierUniform)
  }
  val invEnvelopeFreshnessOnF16Rewrite = and {
    (staleEnvelopeReadCount == 0),
    (lastWaveUsedF16Super32 implies and {
    (boundsEpoch == kvWriteEpoch),
    (boundsCompactEpoch == kvCompactEpoch),
    (indexedNKv == seqLen)
  })
  }

  val invAll = all {
    invTreeAndBatchFailClosed,
    invLayoutConsistency,
    invUniformBarrierDeadlockFree,
    invEnvelopeFreshnessOnF16Rewrite,
  }
}

module fp16_gguf_super32 {
  import fp16_gguf_super32_base.*
  export fp16_gguf_super32_base.*

  action step = baseStep
}

module neg_f16_tree_or_batch_super32 {
  import fp16_gguf_super32_base.*

  action step = any {
    baseStep,
    {
      nondet batch = oneOf(Set(2, 4))
      nondet isTree = oneOf(Set(1, 2))
      mutantDispatchTreeToF16Super32(batch, isTree)
    },
  }
}

module neg_f16_layout_mismatch {
  import fp16_gguf_super32_base.*

  action step = any {
    baseStep,
    mutantLayoutMismatch,
  }
}

module neg_f16_non_uniform_barrier {
  import fp16_gguf_super32_base.*

  action step = any {
    baseStep,
    mutantNonUniformBarrier,
  }
}

module neg_f16_stale_envelope_read {
  import fp16_gguf_super32_base.*

  action step = any {
    baseStep,
    mutantStaleEnvelopeRead,
  }
}

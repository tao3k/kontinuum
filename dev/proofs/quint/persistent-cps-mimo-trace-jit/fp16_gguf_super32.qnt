// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State-Machine Model for Native FP16 (`half`) Token-Major GGUF KV
// Super32 Annihilation Matching `mg_gqa_attn_d128/256/512_b` & `mg_gqa_attn_b`.
//
// Companion to `dev/proofs/lean/persistent-cps-mimo/Super32AnnihilationSafety.lean`
// (`tao3k/lean-poo`) and `fp16_gguf_super32_adversarial.qnt` (`[NEG 19..22]`).

module fp16_gguf_super32 {
  val LAYOUT_F16_TOK_MAJOR: int = 1
  val LAYOUT_F32_HEAD_MAJOR: int = 2
  val SINK_BLKS: int = 2
  val LOCAL_BLKS: int = 2
  val SWA_WINDOW: int = 256
  val KV_CAP: int = 512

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
    if (isSwa) SWA_WINDOW else KV_CAP

  pure def nBlocks(n: int): int =
    (n + 31) / 32

  pure def f16Super32Admitted(
    batch: int,
    isTree: int,
    layout: int,
    sLen: int,
    isSwa: bool,
    wEp: int,
    bEp: int,
    cEp: int,
    bcEp: int,
    idxN: int
  ): bool =
    and {
      batch == 1,
      isTree == 0,
      layout == LAYOUT_F16_TOK_MAJOR,
      sLen > 0,
      sLen <= effWindow(isSwa),
      wEp == bEp,
      cEp == bcEp,
      idxN == sLen,
      nBlocks(sLen) > (SINK_BLKS + LOCAL_BLKS)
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
    treeOrBatchViolationCount' = 0
  }

  // QKV_PREP appends 1..4 tokens in FP16 token-major layout and bumps kvWriteEpoch.
  action qkvPrepAppend(delta: int): bool = all {
    delta >= 1,
    delta <= 4,
    seqLen + delta <= KV_CAP,
    seqLen' = seqLen + delta,
    kvWriteEpoch' = kvWriteEpoch + 1,
    kvLayout' = kvLayout,
    kvCompactEpoch' = kvCompactEpoch,
    boundsEpoch' = boundsEpoch,
    boundsCompactEpoch' = boundsCompactEpoch,
    indexedNKv' = indexedNKv,
    lastWaveBatch' = lastWaveBatch,
    lastWaveIsTree' = lastWaveIsTree,
    lastWaveUsedF16Super32' = false,
    lastBarrierUniform' = true,
    staleEnvelopeReadCount' = staleEnvelopeReadCount,
    layoutMismatchCount' = layoutMismatchCount,
    nonUniformBarrierCount' = nonUniformBarrierCount,
    treeOrBatchViolationCount' = treeOrBatchViolationCount
  }

  // Draft-rejection rollback or KV compaction bumps both epochs and rewinds seqLen.
  action rollbackOrCompact(newLen: int): bool = all {
    newLen >= 64,
    newLen <= seqLen,
    seqLen' = newLen,
    kvWriteEpoch' = kvWriteEpoch + 1,
    kvCompactEpoch' = kvCompactEpoch + 1,
    kvLayout' = kvLayout,
    boundsEpoch' = boundsEpoch,
    boundsCompactEpoch' = boundsCompactEpoch,
    indexedNKv' = indexedNKv,
    lastWaveBatch' = lastWaveBatch,
    lastWaveIsTree' = lastWaveIsTree,
    lastWaveUsedF16Super32' = false,
    lastBarrierUniform' = true,
    staleEnvelopeReadCount' = staleEnvelopeReadCount,
    layoutMismatchCount' = layoutMismatchCount,
    nonUniformBarrierCount' = nonUniformBarrierCount,
    treeOrBatchViolationCount' = treeOrBatchViolationCount
  }

  // Synchronize FP16 token-major envelopes (incremental tail if compaction unchanged & monotonic, else full).
  action syncF16Envelopes: bool = all {
    kvLayout == LAYOUT_F16_TOK_MAJOR,
    boundsEpoch' = kvWriteEpoch,
    boundsCompactEpoch' = kvCompactEpoch,
    indexedNKv' = seqLen,
    kvLayout' = kvLayout,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactEpoch' = kvCompactEpoch,
    seqLen' = seqLen,
    lastWaveBatch' = lastWaveBatch,
    lastWaveIsTree' = lastWaveIsTree,
    lastWaveUsedF16Super32' = false,
    lastBarrierUniform' = true,
    staleEnvelopeReadCount' = staleEnvelopeReadCount,
    layoutMismatchCount' = layoutMismatchCount,
    nonUniformBarrierCount' = nonUniformBarrierCount,
    treeOrBatchViolationCount' = treeOrBatchViolationCount
  }

  // Honest gated dispatch: only uses FP16 Super32 when all admission invariants hold,
  // with strictly uniform threadgroup barrier discipline.
  action dispatchWave(batch: int, isTree: int, isSwa: bool): bool = {
    val admitted = f16Super32Admitted(
      batch, isTree, kvLayout, seqLen, isSwa,
      kvWriteEpoch, boundsEpoch, kvCompactEpoch, boundsCompactEpoch, indexedNKv
    )
    all {
      batch >= 1,
      batch <= 8,
      isTree >= 0,
      isTree <= 2,
      lastWaveBatch' = batch,
      lastWaveIsTree' = isTree,
      lastWaveUsedF16Super32' = admitted,
      lastBarrierUniform' = true,
      kvLayout' = kvLayout,
      kvWriteEpoch' = kvWriteEpoch,
      kvCompactEpoch' = kvCompactEpoch,
      boundsEpoch' = boundsEpoch,
      boundsCompactEpoch' = boundsCompactEpoch,
      seqLen' = seqLen,
      indexedNKv' = indexedNKv,
      staleEnvelopeReadCount' = staleEnvelopeReadCount,
      layoutMismatchCount' = layoutMismatchCount,
      nonUniformBarrierCount' = nonUniformBarrierCount,
      treeOrBatchViolationCount' = treeOrBatchViolationCount
    }
  }

  // [NEG 19] Red-team mutant: dispatches FP16 Super32 during tree/speculative wave.
  action mutantDispatchTreeToF16Super32(batch: int, isTree: int): bool = all {
    or { batch != 1, isTree != 0 },
    lastWaveBatch' = batch,
    lastWaveIsTree' = isTree,
    lastWaveUsedF16Super32' = true,
    lastBarrierUniform' = true,
    treeOrBatchViolationCount' = treeOrBatchViolationCount + 1,
    kvLayout' = kvLayout,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactEpoch' = kvCompactEpoch,
    boundsEpoch' = boundsEpoch,
    boundsCompactEpoch' = boundsCompactEpoch,
    seqLen' = seqLen,
    indexedNKv' = indexedNKv,
    staleEnvelopeReadCount' = staleEnvelopeReadCount,
    layoutMismatchCount' = layoutMismatchCount,
    nonUniformBarrierCount' = nonUniformBarrierCount
  }

  // [NEG 20] Red-team mutant: uses head-major FP32 envelope against token-major FP16 KV.
  action mutantLayoutMismatch: bool = all {
    kvLayout' = LAYOUT_F32_HEAD_MAJOR,
    lastWaveBatch' = 1,
    lastWaveIsTree' = 0,
    lastWaveUsedF16Super32' = true,
    lastBarrierUniform' = true,
    layoutMismatchCount' = layoutMismatchCount + 1,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactEpoch' = kvCompactEpoch,
    boundsEpoch' = boundsEpoch,
    boundsCompactEpoch' = boundsCompactEpoch,
    seqLen' = seqLen,
    indexedNKv' = indexedNKv,
    staleEnvelopeReadCount' = staleEnvelopeReadCount,
    nonUniformBarrierCount' = nonUniformBarrierCount,
    treeOrBatchViolationCount' = treeOrBatchViolationCount
  }

  // [NEG 21] Red-team mutant: updates m_floor_tg behind a divergent per-simdgroup branch barrier.
  action mutantNonUniformBarrier: bool = all {
    lastWaveBatch' = 1,
    lastWaveIsTree' = 0,
    lastWaveUsedF16Super32' = true,
    lastBarrierUniform' = false,
    nonUniformBarrierCount' = nonUniformBarrierCount + 1,
    kvLayout' = kvLayout,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactEpoch' = kvCompactEpoch,
    boundsEpoch' = boundsEpoch,
    boundsCompactEpoch' = boundsCompactEpoch,
    seqLen' = seqLen,
    indexedNKv' = indexedNKv,
    staleEnvelopeReadCount' = staleEnvelopeReadCount,
    layoutMismatchCount' = layoutMismatchCount,
    treeOrBatchViolationCount' = treeOrBatchViolationCount
  }

  // [NEG 22] Red-team mutant: runs FP16 Super32 after QKV_PREP write without re-syncing envelopes.
  action mutantStaleEnvelopeRead: bool = all {
    or { boundsEpoch != kvWriteEpoch, boundsCompactEpoch != kvCompactEpoch, indexedNKv != seqLen },
    lastWaveBatch' = 1,
    lastWaveIsTree' = 0,
    lastWaveUsedF16Super32' = true,
    lastBarrierUniform' = true,
    staleEnvelopeReadCount' = staleEnvelopeReadCount + 1,
    kvLayout' = kvLayout,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactEpoch' = kvCompactEpoch,
    boundsEpoch' = boundsEpoch,
    boundsCompactEpoch' = boundsCompactEpoch,
    seqLen' = seqLen,
    indexedNKv' = indexedNKv,
    layoutMismatchCount' = layoutMismatchCount,
    nonUniformBarrierCount' = nonUniformBarrierCount,
    treeOrBatchViolationCount' = treeOrBatchViolationCount
  }

  action step = any {
    nondet d = oneOf(Set(1, 2, 4))
    qkvPrepAppend(d),
    nondet nl = oneOf(Set(64, 128, 192))
    rollbackOrCompact(nl),
    syncF16Envelopes,
    nondet b = oneOf(Set(1, 2, 4))
    nondet tr = oneOf(Set(0, 1, 2))
    nondet swa = oneOf(Set(false, true))
    dispatchWave(b, tr, swa)
  }

  val invTreeAndBatchFailClosed =
    and {
      treeOrBatchViolationCount == 0,
      lastWaveUsedF16Super32 implies (lastWaveBatch == 1 and lastWaveIsTree == 0)
    }

  val invLayoutConsistency =
    and {
      layoutMismatchCount == 0,
      lastWaveUsedF16Super32 implies (kvLayout == LAYOUT_F16_TOK_MAJOR)
    }

  val invUniformBarrierDeadlockFree =
    and {
      nonUniformBarrierCount == 0,
      lastWaveUsedF16Super32 implies lastBarrierUniform
    }

  val invEnvelopeFreshnessOnF16Rewrite =
    and {
      staleEnvelopeReadCount == 0,
      lastWaveUsedF16Super32 implies (
        boundsEpoch == kvWriteEpoch and
        boundsCompactEpoch == kvCompactEpoch and
        indexedNKv == seqLen
      )
    }

  val invAll = and {
    invTreeAndBatchFailClosed,
    invLayoutConsistency,
    invUniformBarrierDeadlockFree,
    invEnvelopeFreshnessOnF16Rewrite
  }
}

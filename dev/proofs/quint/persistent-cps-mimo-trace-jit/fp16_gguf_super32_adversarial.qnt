// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/Fp16GgufSuper32Spec.lean`.
// Red-Blue Adversarial Tests for Native FP16 Token-Major GGUF KV Super32 Annihilation.

module fp16_gguf_super32_adversarial {
  import fp16_gguf_super32.* from "./fp16_gguf_super32"

  run positiveFreshDecodeAndSwaFailClosedTest =
    init
      .then(syncF16Envelopes)
      .then(dispatchWave(1, 0, true))
      .expect((lastWaveUsedF16Super32 and invAll))

  run positiveSpeculativeAndTreeBypassTest =
    init
      .then(syncF16Envelopes)
      .then(dispatchWave(4, 1, false))
      .expect((not(lastWaveUsedF16Super32) and invAll))

  run positiveRollbackTriggersRebuildTest =
    init
      .then(qkvPrepAppend(4))
      .then(syncF16Envelopes)
      .then(rollbackOrCompact(192))
      .then(dispatchWave(1, 0, false))
      .expect((not(lastWaveUsedF16Super32) and invAll))
      .then(syncF16Envelopes)
      .then(dispatchWave(1, 0, false))
      .expect((lastWaveUsedF16Super32 and invAll))

  run positiveSwaWrapFailsClosedTest =
    init
      .then(qkvPrepAppend(4))
      .then(qkvPrepAppend(4))
      .then(syncF16Envelopes)
      .then(dispatchWave(1, 0, false))
      .expect((lastWaveUsedF16Super32 and invAll))

  run neg19TreeOrBatchToF16Super32CaughtTest =
    init
      .then(syncF16Envelopes)
      .then(mutantDispatchTreeToF16Super32(4, 1))
      .expect((not(invTreeAndBatchFailClosed) and not(invAll)))

  run neg20LayoutMismatchCaughtTest =
    init
      .then(syncF16Envelopes)
      .then(mutantLayoutMismatch)
      .expect((not(invLayoutConsistency) and not(invAll)))

  run neg21NonUniformBarrierCaughtTest =
    init
      .then(syncF16Envelopes)
      .then(mutantNonUniformBarrier)
      .expect((not(invUniformBarrierDeadlockFree) and not(invAll)))

  run neg22StaleEnvelopeReadCaughtTest =
    init
      .then(syncF16Envelopes)
      .then(qkvPrepAppend(1))
      .then(mutantStaleEnvelopeRead)
      .expect((not(invEnvelopeFreshnessOnF16Rewrite) and not(invAll)))
}

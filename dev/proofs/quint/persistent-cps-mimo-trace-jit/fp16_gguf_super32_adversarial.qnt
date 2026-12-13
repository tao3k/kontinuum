// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Tests for Native FP16 (`half`) Token-Major GGUF KV
// Super32 Annihilation (`[NEG 19..22]`).

module fp16_gguf_super32_adversarial {
  import fp16_gguf_super32.* from "./fp16_gguf_super32"

  run positiveFreshDecodeAndSwaFailClosedTest = {
    init
      .then(syncF16Envelopes)
      .then(dispatchWave(1, 0, true))
      .then(all { assert(lastWaveUsedF16Super32), assert(invAll), init })
  }

  run positiveSpeculativeAndTreeBypassTest = {
    init
      .then(syncF16Envelopes)
      .then(dispatchWave(4, 1, false))
      .then(all { assert(not(lastWaveUsedF16Super32)), assert(invAll), init })
  }

  run positiveRollbackTriggersRebuildTest = {
    init
      .then(qkvPrepAppend(4))
      .then(syncF16Envelopes)
      .then(rollbackOrCompact(192))
      .then(dispatchWave(1, 0, false))
      .then(all { assert(not(lastWaveUsedF16Super32)), assert(invAll), syncF16Envelopes })
      .then(dispatchWave(1, 0, false))
      .then(all { assert(lastWaveUsedF16Super32), assert(invAll), init })
  }

  run positiveSwaWrapFailsClosedTest = {
    init
      .then(qkvPrepAppend(4))
      .then(qkvPrepAppend(4))
      .then(syncF16Envelopes)
      .then(dispatchWave(1, 0, false))
      .then(all { assert(lastWaveUsedF16Super32), assert(invAll), init })
  }

  // [NEG 19]: Tree/speculative wave dispatched to FP16 Super32 -> CAUGHT
  run neg19TreeOrBatchToF16Super32CaughtTest = {
    init
      .then(syncF16Envelopes)
      .then(mutantDispatchTreeToF16Super32(4, 1))
      .then(all { assert(not(invTreeAndBatchFailClosed)), assert(not(invAll)), init })
  }

  // [NEG 20]: Layout mismatch (head-major FP32 vs token-major FP16) -> CAUGHT
  run neg20LayoutMismatchCaughtTest = {
    init
      .then(syncF16Envelopes)
      .then(mutantLayoutMismatch)
      .then(all { assert(not(invLayoutConsistency)), assert(not(invAll)), init })
  }

  // [NEG 21]: Divergent non-uniform threadgroup barrier -> CAUGHT
  run neg21NonUniformBarrierCaughtTest = {
    init
      .then(syncF16Envelopes)
      .then(mutantNonUniformBarrier)
      .then(all { assert(not(invUniformBarrierDeadlockFree)), assert(not(invAll)), init })
  }

  // [NEG 22]: Stale envelope read after QKV_PREP append -> CAUGHT
  run neg22StaleEnvelopeReadCaughtTest = {
    init
      .then(syncF16Envelopes)
      .then(qkvPrepAppend(1))
      .then(mutantStaleEnvelopeRead)
      .then(all { assert(not(invEnvelopeFreshnessOnF16Rewrite)), assert(not(invAll)), init })
  }
}

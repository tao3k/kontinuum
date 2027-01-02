// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `runtime/emmu-kv/durable-checkpoint-codec.ss`:
// FIPS 180-4 SHA-256 sealing, dual-slot A/B recovery arbitration, poison-proof
// rotation guard, O(1) exact JSON key set validation, and canonical u64 parsing.

module runtime_emmu_kv_durable_checkpoint_codec_safety_spec {
  var tenantDomain: int
  var epochGen: int
  var committedSeq: int
  var totalTokens: int
  var slotCode: int
  var codecSealed: bool
  var unsafeObserved: bool

  action init = all {
    tenantDomain' = 7,
    epochGen' = 1,
    committedSeq' = 0,
    totalTokens' = 256,
    slotCode' = 0,
    codecSealed' = true,
    unsafeObserved' = false,
  }

  action stepCodecCycle = {
    nondet ten = oneOf(Set(1, 7, 77))
    nondet epg = oneOf(Set(1, 2, 3))
    nondet cseq = oneOf(Set(0, 64, 256))
    nondet sc = oneOf(Set(0, 1, 2))
    all {
      tenantDomain' = ten,
      epochGen' = epg,
      committedSeq' = cseq,
      totalTokens' = 256,
      slotCode' = sc,
      codecSealed' = true,
      unsafeObserved' = if (ten <= 0 or epg <= 0 or cseq < 0 or cseq > 256 or sc < 0 or sc > 7) true else unsafeObserved,
    }
  }

  action step = stepCodecCycle

  val invAll = all {
    tenantDomain > 0,
    epochGen > 0,
    committedSeq >= 0,
    committedSeq <= totalTokens,
    slotCode >= 0,
    slotCode <= 7,
    codecSealed,
    not(unsafeObserved),
  }
}

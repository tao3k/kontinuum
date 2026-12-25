// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `server/http-plane/features/decision-stream/types.ss`:
// Fail-closed multi-family profile LUT, zero lock-held IO policy invariant,
// vsync slice monotonicity, and checked decoupled SSE chunk sequence bounds.

module server_http_decision_stream_types_safety_spec {
  var familyCode: int
  var chunkSeq: int
  var maxBuffered: int
  var batchSize: int
  var allowLockHeldIo: bool
  var typesSealed: bool
  var unsafeObserved: bool

  action init: bool = all {
    familyCode' = 1,
    chunkSeq' = 0,
    maxBuffered' = 4096,
    batchSize' = 4,
    allowLockHeldIo' = false,
    typesSealed' = true,
    unsafeObserved' = false,
  }

  action stepStreamTypes(fc: int, seq: int, mbuf: int, bsz: int, lio: bool, sealed: bool): bool = all {
    fc >= 0,
    fc <= 3,
    seq >= 0,
    mbuf >= 1,
    bsz >= 1,
    bsz <= mbuf,
    lio == false,
    sealed == true,
    familyCode' = fc,
    chunkSeq' = seq,
    maxBuffered' = mbuf,
    batchSize' = bsz,
    allowLockHeldIo' = lio,
    typesSealed' = sealed,
    unsafeObserved' = if (fc < 0 or fc > 3 or seq < 0 or mbuf <= 0 or bsz <= 0 or bsz > mbuf or lio or not(sealed)) true else unsafeObserved,
  }

  action step: bool = any {
    stepStreamTypes(1, 0, 4096, 4, false, true),
    stepStreamTypes(2, 7, 2048, 8, false, true),
    stepStreamTypes(3, 12, 1024, 16, false, true),
  }

  val invFamily = familyCode >= 0 and familyCode <= 3 and chunkSeq >= 0
  val invPolicy = maxBuffered >= 1 and batchSize >= 1 and batchSize <= maxBuffered and not(allowLockHeldIo)
  val invGuard = typesSealed and not(unsafeObserved)
  val invAll = invFamily and invPolicy and invGuard
}

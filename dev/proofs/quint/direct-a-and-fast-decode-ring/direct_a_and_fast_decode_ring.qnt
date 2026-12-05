// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #46 (ADR-0038): Direct-A 64x64 AMX Prefill, FastCommodity B=1
// Zero-SRAM Decode Custody, Lock-Free SPSC Ring & Monotonic Epoch Ledger.

module direct_a_and_fast_decode_ring {
  var ringHead: int
  var ringTail: int
  var ringEpoch: int
  var ledgerEpoch: int
  var ledgerCorrupt: bool
  var lastModeDet: bool
  var lastUsedFast: bool
  var lastUsedDirA: bool
  var lastBatch: int
  var lastAlignOk: bool

  pure val RING_CAP = 4

  action init = all {
    ringHead' = 0,
    ringTail' = 0,
    ringEpoch' = 1,
    ledgerEpoch' = 0,
    ledgerCorrupt' = false,
    lastModeDet' = true,
    lastUsedFast' = false,
    lastUsedDirA' = false,
    lastBatch' = 1,
    lastAlignOk' = true,
  }

  action ringEnqueue = all {
    ringHead - ringTail < RING_CAP,
    ringHead' = ringHead + 1,
    ringTail' = ringTail,
    ringEpoch' = ringEpoch,
    ledgerEpoch' = ledgerEpoch,
    ledgerCorrupt' = ledgerCorrupt,
    lastModeDet' = lastModeDet,
    lastUsedFast' = lastUsedFast,
    lastUsedDirA' = lastUsedDirA,
    lastBatch' = lastBatch,
    lastAlignOk' = lastAlignOk,
  }

  action ringDequeue = all {
    ringTail < ringHead,
    ringHead' = ringHead,
    ringTail' = ringTail + 1,
    ringEpoch' = ringEpoch,
    ledgerEpoch' = ledgerEpoch,
    ledgerCorrupt' = ledgerCorrupt,
    lastModeDet' = lastModeDet,
    lastUsedFast' = lastUsedFast,
    lastUsedDirA' = lastUsedDirA,
    lastBatch' = lastBatch,
    lastAlignOk' = lastAlignOk,
  }

  action ringFenceAndPersist = all {
    not(ledgerCorrupt),
    ringEpoch + 1 > ledgerEpoch,
    ringEpoch' = ringEpoch + 1,
    ledgerEpoch' = ringEpoch + 1,
    ringHead' = ringHead,
    ringTail' = ringTail,
    ledgerCorrupt' = false,
    lastModeDet' = lastModeDet,
    lastUsedFast' = lastUsedFast,
    lastUsedDirA' = lastUsedDirA,
    lastBatch' = lastBatch,
    lastAlignOk' = lastAlignOk,
  }

  action dispatchKernel(det: bool, B: int, aligned64: bool): bool = all {
    B >= 1,
    lastModeDet' = det,
    lastBatch' = B,
    lastAlignOk' = aligned64,
    lastUsedFast' = (not(det) and B == 1),
    lastUsedDirA' = (B >= 64 and aligned64),
    ringHead' = ringHead,
    ringTail' = ringTail,
    ringEpoch' = ringEpoch,
    ledgerEpoch' = ledgerEpoch,
    ledgerCorrupt' = ledgerCorrupt,
  }

  action step = any {
    ringEnqueue,
    ringDequeue,
    ringFenceAndPersist,
    nondet det = oneOf(Set(true, false))
    nondet B = oneOf(Set(1, 4, 8, 64, 65, 128))
    nondet al = oneOf(Set(true, false))
    dispatchKernel(det, B, al),
  }

  val invRingBounded =
    ringTail <= ringHead and ringHead - ringTail <= RING_CAP

  val invLedgerMonotonic =
    ledgerEpoch >= 0 and ledgerEpoch <= ringEpoch

  val invAuditNonDowngrade =
    lastModeDet implies not(lastUsedFast)

  val invFastOnlyB1 =
    lastUsedFast implies (not(lastModeDet) and lastBatch == 1)

  val invDirAAligned =
    lastUsedDirA implies (lastBatch >= 64 and lastAlignOk)

  val invAll =
    invRingBounded and invLedgerMonotonic and
    invAuditNonDowngrade and invFastOnlyB1 and invDirAAligned
}

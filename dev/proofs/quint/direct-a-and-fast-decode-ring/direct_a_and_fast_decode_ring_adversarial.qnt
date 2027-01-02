// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module direct_a_and_fast_decode_ring_adversarial {
  import direct_a_and_fast_decode_ring.* from "./direct_a_and_fast_decode_ring"

  run mutant1AuditDowngradedToFastTest =
    init.then(all {
      ringHead' = ringHead, ringTail' = ringTail, ringEpoch' = ringEpoch,
      ledgerEpoch' = ledgerEpoch, ledgerCorrupt' = ledgerCorrupt,
      lastModeDet' = true, lastUsedFast' = true, lastUsedDirA' = false,
      lastBatch' = 1, lastAlignOk' = true,
    }).expect(not(invAuditNonDowngrade))

  run mutant2FastUsedAtB4Test =
    init.then(all {
      ringHead' = ringHead, ringTail' = ringTail, ringEpoch' = ringEpoch,
      ledgerEpoch' = ledgerEpoch, ledgerCorrupt' = ledgerCorrupt,
      lastModeDet' = false, lastUsedFast' = true, lastUsedDirA' = false,
      lastBatch' = 4, lastAlignOk' = true,
    }).expect(not(invFastOnlyB1))

  run mutant3DirAUnalignedTest =
    init.then(all {
      ringHead' = ringHead, ringTail' = ringTail, ringEpoch' = ringEpoch,
      ledgerEpoch' = ledgerEpoch, ledgerCorrupt' = ledgerCorrupt,
      lastModeDet' = true, lastUsedFast' = false, lastUsedDirA' = true,
      lastBatch' = 65, lastAlignOk' = false,
    }).expect(not(invDirAAligned))

  run mutant4RingOverflowTest =
    init.then(all {
      ringHead' = 5, ringTail' = 0, ringEpoch' = ringEpoch,
      ledgerEpoch' = ledgerEpoch, ledgerCorrupt' = ledgerCorrupt,
      lastModeDet' = lastModeDet, lastUsedFast' = lastUsedFast, lastUsedDirA' = lastUsedDirA,
      lastBatch' = lastBatch, lastAlignOk' = lastAlignOk,
    }).expect(not(invRingBounded))

  run mutant5LedgerAheadOfEpochTest =
    init.then(all {
      ringHead' = ringHead, ringTail' = ringTail, ringEpoch' = 1,
      ledgerEpoch' = 3, ledgerCorrupt' = false,
      lastModeDet' = lastModeDet, lastUsedFast' = lastUsedFast, lastUsedDirA' = lastUsedDirA,
      lastBatch' = lastBatch, lastAlignOk' = lastAlignOk,
    }).expect(not(invLedgerMonotonic))
}

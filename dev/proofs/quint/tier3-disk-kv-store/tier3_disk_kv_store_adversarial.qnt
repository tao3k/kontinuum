// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Mutants (6/6) for Quint Spec #25 (`tier3_disk_kv_store`).

module tier3_disk_kv_store_adversarial {
  import tier3_disk_kv_store.* from "./tier3_disk_kv_store"

  // Mutant A: publishes a torn non-atomic write (diskAtomicReady = false).
  action buggyTornWritePublish(sid: int, k: int): bool = all {
    seqActive.get(sid),
    not(diskPresent.get(k)),
    diskUsedBytes + FILE_BYTES <= MAX_DISK_BYTES,
    diskPresent' = diskPresent.set(k, true),
    diskAtomicReady' = diskAtomicReady.set(k, false),
    diskCorrupt' = diskCorrupt.set(k, false),
    diskKvDtype' = diskKvDtype.set(k, seqKvDtype.get(sid)),
    diskScope' = diskScope.set(k, seqScope.get(sid)),
    diskUsedBytes' = diskUsedBytes + FILE_BYTES,
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqScope' = seqScope,
    seqHbmSlabs' = seqHbmSlabs,
    hbmRef' = hbmRef,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  // Mutant B: admits a tampered/corrupt disk payload without SHA-256 verification.
  action buggyAdmitCorruptBlock(sid: int, bid: int, k: int): bool = all {
    not(seqActive.get(sid)),
    hbmRef.get(bid) == 0,
    diskPresent.get(k),
    diskCorrupt.get(k),
    seqActive' = seqActive.set(sid, true),
    seqKvDtype' = seqKvDtype.set(sid, diskKvDtype.get(k)),
    seqScope' = seqScope.set(sid, diskScope.get(k)),
    seqHbmSlabs' = seqHbmSlabs.set(sid, Set(bid)),
    hbmRef' = hbmRef.set(bid, 1),
    corruptAdmitViolations' = corruptAdmitViolations + 1,
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskCorrupt' = diskCorrupt,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    domainAliasViolations' = domainAliasViolations,
  }

  // Mutant C: loads an FP16 disk block into a Q8_0 sequence (cross-kv-dtype alias).
  action buggyCrossDtypeRestore(sid: int, bid: int, k: int, wrongDt: int): bool = all {
    not(seqActive.get(sid)),
    hbmRef.get(bid) == 0,
    diskPresent.get(k),
    diskKvDtype.get(k) != wrongDt,
    seqActive' = seqActive.set(sid, true),
    seqKvDtype' = seqKvDtype.set(sid, wrongDt),
    seqScope' = seqScope.set(sid, diskScope.get(k)),
    seqHbmSlabs' = seqHbmSlabs.set(sid, Set(bid)),
    hbmRef' = hbmRef.set(bid, 1),
    domainAliasViolations' = domainAliasViolations + 1,
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskCorrupt' = diskCorrupt,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    corruptAdmitViolations' = corruptAdmitViolations,
  }

  // Mutant D: loads a disk block across different opaque kv_scope domains.
  action buggyCrossScopeRestore(sid: int, bid: int, k: int, wrongSc: int): bool = all {
    not(seqActive.get(sid)),
    hbmRef.get(bid) == 0,
    diskPresent.get(k),
    diskScope.get(k) != wrongSc,
    seqActive' = seqActive.set(sid, true),
    seqKvDtype' = seqKvDtype.set(sid, diskKvDtype.get(k)),
    seqScope' = seqScope.set(sid, wrongSc),
    seqHbmSlabs' = seqHbmSlabs.set(sid, Set(bid)),
    hbmRef' = hbmRef.set(bid, 1),
    domainAliasViolations' = domainAliasViolations + 1,
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskCorrupt' = diskCorrupt,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    corruptAdmitViolations' = corruptAdmitViolations,
  }

  // Mutant E: persists without evicting, overflowing MAX_DISK_BYTES.
  action buggyBudgetOverflowPersist(sid: int, k: int): bool = all {
    seqActive.get(sid),
    not(diskPresent.get(k)),
    diskPresent' = diskPresent.set(k, true),
    diskAtomicReady' = diskAtomicReady.set(k, true),
    diskCorrupt' = diskCorrupt.set(k, false),
    diskKvDtype' = diskKvDtype.set(k, seqKvDtype.get(sid)),
    diskScope' = diskScope.set(k, seqScope.get(sid)),
    diskUsedBytes' = diskUsedBytes + FILE_BYTES,
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqScope' = seqScope,
    seqHbmSlabs' = seqHbmSlabs,
    hbmRef' = hbmRef,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  // Mutant F: leaks the allocated HBM slab when aborting a corrupt disk restore.
  action buggyCorruptAbortLeakHbm(sid: int, bid: int, k: int): bool = all {
    not(seqActive.get(sid)),
    hbmRef.get(bid) == 0,
    diskPresent.get(k),
    diskCorrupt.get(k),
    hbmRef' = hbmRef.set(bid, 1),
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqScope' = seqScope,
    seqHbmSlabs' = seqHbmSlabs,
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskCorrupt' = diskCorrupt,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  run cleanWarmBootLifecycleTest = {
    init
      .then(coldPrefill(1, 1, 1, 1))
      .then(persistToDisk(1, 1))
      .then(serverRestart)
      .then(restoreFromDisk(2, 2, 1, 1, 1))
      .then(releaseSeq(2))
      .expect(invAll)
  }

  run mutantACaughtByInvPublishedMetadataValidTest = {
    init
      .then(coldPrefill(1, 1, 1, 1))
      .then(buggyTornWritePublish(1, 1))
      .expect(not(invPublishedMetadataValid))
  }

  run mutantBCaughtByInvNoCorruptSlabAdmittedTest = {
    init
      .then(coldPrefill(1, 1, 1, 1))
      .then(persistToDisk(1, 1))
      .then(serverRestart)
      .then(tamperDiskEntry(1))
      .then(buggyAdmitCorruptBlock(2, 2, 1))
      .expect(not(invNoCorruptSlabAdmitted))
  }

  run mutantCCaughtByInvStrictDomainSeparationTest = {
    init
      .then(coldPrefill(1, 1, 0, 1))
      .then(persistToDisk(1, 1))
      .then(serverRestart)
      .then(buggyCrossDtypeRestore(2, 2, 1, 1))
      .expect(not(invStrictDomainSeparation))
  }

  run mutantDCaughtByInvStrictDomainSeparationTest = {
    init
      .then(coldPrefill(1, 1, 1, 1))
      .then(persistToDisk(1, 1))
      .then(serverRestart)
      .then(buggyCrossScopeRestore(2, 2, 1, 2))
      .expect(not(invStrictDomainSeparation))
  }

  run mutantECaughtByInvDiskBudgetBoundedTest = {
    init
      .then(coldPrefill(1, 1, 1, 1))
      .then(persistToDisk(1, 1))
      .then(persistToDisk(1, 2))
      .then(buggyBudgetOverflowPersist(1, 3))
      .expect(not(invDiskBudgetBounded))
  }

  run mutantFCaughtByInvExactHbmRefConservationTest = {
    init
      .then(coldPrefill(1, 1, 1, 1))
      .then(persistToDisk(1, 1))
      .then(serverRestart)
      .then(tamperDiskEntry(1))
      .then(buggyCorruptAbortLeakHbm(2, 2, 1))
      .expect(not(invExactHbmRefConservation))
  }
}

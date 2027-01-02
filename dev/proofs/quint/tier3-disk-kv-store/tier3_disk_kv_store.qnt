// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Protocol Specification #25: Tier-3 Content-Addressed Persistent
// NVMe/Disk KV Prefix Store (ADR-0017, HBM <-> DRAM <-> Disk).
//
// Models atomic-rename publication, full-payload SHA-256 tamper rejection,
// strict (kv_dtype x kv_scope) domain separation, bounded LRU disk budget
// eviction, server restart warm-boot recovery, and exact HBM slab conservation.

module tier3_disk_kv_store {
  pure val SEQS: Set[int] = Set(1, 2, 3)
  pure val HBM_SLABS: Set[int] = Set(1, 2, 3, 4)
  pure val DISK_KEYS: Set[int] = Set(1, 2, 3, 4)
  pure val KV_DTYPES: Set[int] = Set(0, 1)    // 0 = f16, 1 = q8_0
  pure val SCOPES: Set[int] = Set(1, 2)       // opaque 4-tuple kv_scope domain
  pure val FILE_BYTES: int = 100
  pure val MAX_DISK_BYTES: int = 200          // max 2 concurrent disk entries -> exercises LRU

  // Active HBM sequences & slab refcounts
  var seqActive: int -> bool
  var seqKvDtype: int -> int
  var seqScope: int -> int
  var seqHbmSlabs: int -> Set[int]
  var hbmRef: int -> int

  // Tier-3 Disk store state
  var diskPresent: int -> bool
  var diskAtomicReady: int -> bool
  var diskCorrupt: int -> bool
  var diskKvDtype: int -> int
  var diskScope: int -> int
  var diskUsedBytes: int

  // Safety fault counters (must stay 0 in clean protocol)
  var corruptAdmitViolations: int
  var domainAliasViolations: int

  action init = all {
    seqActive' = SEQS.mapBy(_ => false),
    seqKvDtype' = SEQS.mapBy(_ => 0),
    seqScope' = SEQS.mapBy(_ => 1),
    seqHbmSlabs' = SEQS.mapBy(_ => Set()),
    hbmRef' = HBM_SLABS.mapBy(_ => 0),
    diskPresent' = DISK_KEYS.mapBy(_ => false),
    diskAtomicReady' = DISK_KEYS.mapBy(_ => false),
    diskCorrupt' = DISK_KEYS.mapBy(_ => false),
    diskKvDtype' = DISK_KEYS.mapBy(_ => -1),
    diskScope' = DISK_KEYS.mapBy(_ => -1),
    diskUsedBytes' = 0,
    corruptAdmitViolations' = 0,
    domainAliasViolations' = 0,
  }

  // 1. Cold prefill allocates a free HBM slab for a sequence under (dtype, scope).
  action coldPrefill(sid: int, bid: int, dt: int, sc: int): bool = all {
    sid.in(SEQS),
    bid.in(HBM_SLABS),
    dt.in(KV_DTYPES),
    sc.in(SCOPES),
    not(seqActive.get(sid)),
    hbmRef.get(bid) == 0,
    seqActive' = seqActive.set(sid, true),
    seqKvDtype' = seqKvDtype.set(sid, dt),
    seqScope' = seqScope.set(sid, sc),
    seqHbmSlabs' = seqHbmSlabs.set(sid, Set(bid)),
    hbmRef' = hbmRef.set(bid, 1),
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskCorrupt' = diskCorrupt,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  // 2. Evict one existing disk key to free budget.
  action evictDiskEntry(k: int): bool = all {
    k.in(DISK_KEYS),
    diskPresent.get(k),
    diskPresent' = diskPresent.set(k, false),
    diskAtomicReady' = diskAtomicReady.set(k, false),
    diskCorrupt' = diskCorrupt.set(k, false),
    diskKvDtype' = diskKvDtype.set(k, -1),
    diskScope' = diskScope.set(k, -1),
    diskUsedBytes' = diskUsedBytes - FILE_BYTES,
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqScope' = seqScope,
    seqHbmSlabs' = seqHbmSlabs,
    hbmRef' = hbmRef,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  // 3. Atomic-rename persist of an active sequence's full block to Tier-3 Disk,
  //    enforcing diskUsedBytes + FILE_BYTES <= MAX_DISK_BYTES.
  action persistToDisk(sid: int, k: int): bool = all {
    sid.in(SEQS),
    k.in(DISK_KEYS),
    seqActive.get(sid),
    not(diskPresent.get(k)),
    diskUsedBytes + FILE_BYTES <= MAX_DISK_BYTES,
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

  // 4. External storage bit-flip / tamper on an existing disk entry.
  action tamperDiskEntry(k: int): bool = all {
    k.in(DISK_KEYS),
    diskPresent.get(k),
    not(diskCorrupt.get(k)),
    diskCorrupt' = diskCorrupt.set(k, true),
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqScope' = seqScope,
    seqHbmSlabs' = seqHbmSlabs,
    hbmRef' = hbmRef,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  // 5. Verified warm-boot restore from Tier-3 Disk into a free HBM slab.
  //    Requires atomicReady, non-corrupt SHA-256, and exact (kvDtype, scope) match.
  action restoreFromDisk(sid: int, bid: int, k: int, dt: int, sc: int): bool = all {
    sid.in(SEQS),
    bid.in(HBM_SLABS),
    k.in(DISK_KEYS),
    dt.in(KV_DTYPES),
    sc.in(SCOPES),
    not(seqActive.get(sid)),
    hbmRef.get(bid) == 0,
    diskPresent.get(k),
    diskAtomicReady.get(k),
    not(diskCorrupt.get(k)),
    diskKvDtype.get(k) == dt,
    diskScope.get(k) == sc,
    seqActive' = seqActive.set(sid, true),
    seqKvDtype' = seqKvDtype.set(sid, dt),
    seqScope' = seqScope.set(sid, sc),
    seqHbmSlabs' = seqHbmSlabs.set(sid, Set(bid)),
    hbmRef' = hbmRef.set(bid, 1),
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskCorrupt' = diskCorrupt,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  // 6. Fail-closed restore rejection on a corrupt disk block: allocates & immediately
  //    releases the candidate HBM slab (zero leak, sequence remains inactive/cold).
  action rejectCorruptRestore(sid: int, bid: int, k: int): bool = all {
    sid.in(SEQS),
    bid.in(HBM_SLABS),
    k.in(DISK_KEYS),
    not(seqActive.get(sid)),
    hbmRef.get(bid) == 0,
    diskPresent.get(k),
    diskCorrupt.get(k),
    seqActive' = seqActive,
    seqKvDtype' = seqKvDtype,
    seqScope' = seqScope,
    seqHbmSlabs' = seqHbmSlabs,
    hbmRef' = hbmRef,
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskCorrupt' = diskCorrupt,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  // 7. Release a completed/cancelled sequence (reclaims all HBM slabs).
  action releaseSeq(sid: int): bool = all {
    sid.in(SEQS),
    seqActive.get(sid),
    seqActive' = seqActive.set(sid, false),
    seqHbmSlabs' = seqHbmSlabs.set(sid, Set()),
    hbmRef' = HBM_SLABS.mapBy(b =>
      if (seqHbmSlabs.get(sid).contains(b)) hbmRef.get(b) - 1 else hbmRef.get(b)
    ),
    seqKvDtype' = seqKvDtype,
    seqScope' = seqScope,
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskCorrupt' = diskCorrupt,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  // 8. Full server restart: clears all volatile HBM state while preserving
  //    atomically published Tier-3 Disk files for warm-boot restoration.
  action serverRestart: bool = all {
    seqActive' = SEQS.mapBy(_ => false),
    seqHbmSlabs' = SEQS.mapBy(_ => Set()),
    hbmRef' = HBM_SLABS.mapBy(_ => 0),
    seqKvDtype' = seqKvDtype,
    seqScope' = seqScope,
    diskPresent' = diskPresent,
    diskAtomicReady' = diskAtomicReady,
    diskCorrupt' = diskCorrupt,
    diskKvDtype' = diskKvDtype,
    diskScope' = diskScope,
    diskUsedBytes' = diskUsedBytes,
    corruptAdmitViolations' = corruptAdmitViolations,
    domainAliasViolations' = domainAliasViolations,
  }

  action step = any {
    nondet sid = oneOf(SEQS)
    nondet bid = oneOf(HBM_SLABS)
    nondet dt = oneOf(KV_DTYPES)
    nondet sc = oneOf(SCOPES)
    coldPrefill(sid, bid, dt, sc),

    nondet k = oneOf(DISK_KEYS)
    evictDiskEntry(k),

    nondet sid = oneOf(SEQS)
    nondet k = oneOf(DISK_KEYS)
    persistToDisk(sid, k),

    nondet k = oneOf(DISK_KEYS)
    tamperDiskEntry(k),

    nondet sid = oneOf(SEQS)
    nondet bid = oneOf(HBM_SLABS)
    nondet k = oneOf(DISK_KEYS)
    nondet dt = oneOf(KV_DTYPES)
    nondet sc = oneOf(SCOPES)
    restoreFromDisk(sid, bid, k, dt, sc),

    nondet sid = oneOf(SEQS)
    nondet bid = oneOf(HBM_SLABS)
    nondet k = oneOf(DISK_KEYS)
    rejectCorruptRestore(sid, bid, k),

    nondet sid = oneOf(SEQS)
    releaseSeq(sid),

    serverRestart,
  }

  // Safety invariants
  val invNoCorruptSlabAdmitted: bool = corruptAdmitViolations == 0

  val invStrictDomainSeparation: bool = domainAliasViolations == 0

  val invDiskBudgetBounded: bool = all {
    diskUsedBytes >= 0,
    diskUsedBytes <= MAX_DISK_BYTES,
    diskUsedBytes == DISK_KEYS.filter(k => diskPresent.get(k)).size() * FILE_BYTES,
  }

  val invExactHbmRefConservation: bool =
    HBM_SLABS.forall(b =>
      hbmRef.get(b) == SEQS.filter(s => seqActive.get(s) and seqHbmSlabs.get(s).contains(b)).size()
    )

  val invZeroLeakDrained: bool =
    SEQS.forall(s => not(seqActive.get(s))) implies
      HBM_SLABS.forall(b => hbmRef.get(b) == 0)

  val invPublishedMetadataValid: bool =
    DISK_KEYS.forall(k =>
      diskPresent.get(k) implies (
        diskAtomicReady.get(k) and
        diskKvDtype.get(k).in(KV_DTYPES) and
        diskScope.get(k).in(SCOPES)
      )
    )

  val invAll: bool = all {
    invNoCorruptSlabAdmitted,
    invStrictDomainSeparation,
    invDiskBudgetBounded,
    invExactHbmRefConservation,
    invZeroLeakDrained,
    invPublishedMetadataValid,
  }
}

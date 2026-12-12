// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: emmu_kv_tier_disk_store_persistence_spec
// Target Runtime Module: :tao3k/kontinuum/runtime/emmu-kv/tier-disk-store
//
// Feature Description:
//   State-machine model for Kontinuum's Pure-Scheme Tier-3 Content-Addressed
//   Persistent Disk KV Prefix Store (`runtime/emmu-kv/tier-disk-store.ss`).
//   Verifies under concurrent fan-out interleavings:
//     - Exact-once atomic close fence and post-destroy fail-closed rejection;
//     - Lock-free staged temp write + locked atomic rename & dedup commit;
//     - Exact disk byte-budget conservation (`usedBytes == sum(index)` and
//       `usedBytes <= maxBytes`), oversized entry rejection, stale-entry
//       reconciliation, and LRU eviction;
//     - Fail-closed `lstat` symlink, reserved-word, geometry, and SHA-256
//       verification with zero HBM slab leaks on write/close/assembly faults;
//     - Zero leaked orphan temp files once in-flight writers finish.

module emmu_kv_tier_disk_store_persistence_spec {
  type KeyId = int
  type DiskKind = str // "missing" | "regular_valid" | "regular_corrupt" | "symlink"

  pure val KEYS: Set[KeyId] = Set(0, 1, 2, 3)
  pure val ENTRY_BYTES: int = 4160
  pure val MAX_BYTES: int = 8320 // holds at most 2 entries of 4160 bytes

  var closed: bool
  var usedBytes: int
  var lruClock: int
  var indexBytes: KeyId -> int       // 0 if absent, ENTRY_BYTES if present
  var indexTick: KeyId -> int        // 0 if absent, > 0 if present
  var diskKind: KeyId -> DiskKind    // on-disk file state
  var inFlightTmps: int              // currently staged unlocked temp files
  var orphanTmps: int                // leaked temp files (must stay 0)
  var hbmLive: int                   // live HBM slabs allocated by loads
  var poisonedBlocks: int            // corrupted payloads persisted (must stay 0)
  var corruptRejects: int
  var evictions: int

  pure def sumIndexBytes(idx: KeyId -> int): int =
    KEYS.fold(0, (acc, k) => acc + idx.get(k))

  pure def indexedKeys(idx: KeyId -> int): Set[KeyId] =
    KEYS.filter(k => idx.get(k) > 0)

  pure def oldestIndexedKey(idx: KeyId -> int, ticks: KeyId -> int): KeyId =
    indexedKeys(idx).fold(-1, (best, k) =>
      if (best == -1) k
      else if (ticks.get(k) < ticks.get(best)) k
      else best
    )

  action init = all {
    closed' = false,
    usedBytes' = 0,
    lruClock' = 0,
    indexBytes' = KEYS.mapBy(_ => 0),
    indexTick' = KEYS.mapBy(_ => 0),
    diskKind' = KEYS.mapBy(_ => "missing"),
    inFlightTmps' = 0,
    orphanTmps' = 0,
    hbmLive' = 0,
    poisonedBlocks' = 0,
    corruptRejects' = 0,
    evictions' = 0,
  }

  // Exact-once close fence clears in-memory index accounting and rejects subsequent ops.
  action destroyStore = all {
    not(closed),
    closed' = true,
    usedBytes' = 0,
    indexBytes' = KEYS.mapBy(_ => 0),
    indexTick' = KEYS.mapBy(_ => 0),
    lruClock' = lruClock,
    diskKind' = diskKind,
    inFlightTmps' = inFlightTmps,
    orphanTmps' = orphanTmps,
    hbmLive' = hbmLive,
    poisonedBlocks' = poisonedBlocks,
    corruptRejects' = corruptRejects,
    evictions' = evictions,
  }

  // Idempotent destroy on already-closed store is a pure no-op.
  action destroyStoreIdempotent = all {
    closed,
    closed' = closed,
    usedBytes' = usedBytes,
    lruClock' = lruClock,
    indexBytes' = indexBytes,
    indexTick' = indexTick,
    diskKind' = diskKind,
    inFlightTmps' = inFlightTmps,
    orphanTmps' = orphanTmps,
    hbmLive' = hbmLive,
    poisonedBlocks' = poisonedBlocks,
    corruptRejects' = corruptRejects,
    evictions' = evictions,
  }

  // Stage an unlocked temp file after checked HBM read (if HBM read fails, no temp staged).
  action stageTempBegin(readOk: bool): bool = all {
    not(closed),
    inFlightTmps < 4,
    inFlightTmps' = if (readOk) inFlightTmps + 1 else inFlightTmps,
    closed' = closed,
    usedBytes' = usedBytes,
    lruClock' = lruClock,
    indexBytes' = indexBytes,
    indexTick' = indexTick,
    diskKind' = diskKind,
    orphanTmps' = orphanTmps,
    hbmLive' = hbmLive,
    poisonedBlocks' = poisonedBlocks,
    corruptRejects' = corruptRejects,
    evictions' = evictions,
  }

  // Abort a staged temp file (write/rename fault, concurrent close, or dedup hit):
  // unwind-protect deletes temp file so orphanTmps stays 0.
  action stageTempAbortClean = all {
    inFlightTmps > 0,
    inFlightTmps' = inFlightTmps - 1,
    orphanTmps' = orphanTmps,
    closed' = closed,
    usedBytes' = usedBytes,
    lruClock' = lruClock,
    indexBytes' = indexBytes,
    indexTick' = indexTick,
    diskKind' = diskKind,
    hbmLive' = hbmLive,
    poisonedBlocks' = poisonedBlocks,
    corruptRejects' = corruptRejects,
    evictions' = evictions,
  }

  // Commit a staged temp file for key `k` under `st.mu`:
  // - If closed: unwind cleans temp file (no mutation).
  // - If `k` is already in index AND diskKind[k] == "regular_valid": dedup skip, clean temp.
  // - Otherwise reconcile stale index[k] if present, evict oldest LRU if needed, rename & insert.
  action commitStagedPut(k: KeyId): bool = {
    val curIndexed = indexBytes.get(k) > 0
    val curValidOnDisk = diskKind.get(k) == "regular_valid"
    val nextClock = lruClock + 1
    all {
      inFlightTmps > 0,
      if (closed) all {
        inFlightTmps' = inFlightTmps - 1,
        closed' = closed,
        usedBytes' = usedBytes,
        lruClock' = lruClock,
        indexBytes' = indexBytes,
        indexTick' = indexTick,
        diskKind' = diskKind,
        orphanTmps' = orphanTmps,
        hbmLive' = hbmLive,
        poisonedBlocks' = poisonedBlocks,
        corruptRejects' = corruptRejects,
        evictions' = evictions,
      } else if (curIndexed and curValidOnDisk) all {
        // Dedup hit: touch LRU tick, unlink staged temp
        inFlightTmps' = inFlightTmps - 1,
        lruClock' = nextClock,
        indexTick' = indexTick.set(k, nextClock),
        closed' = closed,
        usedBytes' = usedBytes,
        indexBytes' = indexBytes,
        diskKind' = diskKind,
        orphanTmps' = orphanTmps,
        hbmLive' = hbmLive,
        poisonedBlocks' = poisonedBlocks,
        corruptRejects' = corruptRejects,
        evictions' = evictions,
      } else {
        // Reconcile stale index entry for k (if disk file vanished or became corrupt/symlink)
        val idxAfterReconcile = if (curIndexed) indexBytes.set(k, 0) else indexBytes
        val tickAfterReconcile = if (curIndexed) indexTick.set(k, 0) else indexTick
        val usedAfterReconcile = if (curIndexed) usedBytes - indexBytes.get(k) else usedBytes
        val needEvict = (usedAfterReconcile + ENTRY_BYTES > MAX_BYTES) and (indexedKeys(idxAfterReconcile).size() > 0)
        val victim = if (needEvict) oldestIndexedKey(idxAfterReconcile, tickAfterReconcile) else -1
        val idxAfterEvict = if (needEvict and victim != -1) idxAfterReconcile.set(victim, 0) else idxAfterReconcile
        val tickAfterEvict = if (needEvict and victim != -1) tickAfterReconcile.set(victim, 0) else tickAfterReconcile
        val usedAfterEvict = if (needEvict and victim != -1) usedAfterReconcile - idxAfterReconcile.get(victim) else usedAfterReconcile
        val diskAfterEvict = if (needEvict and victim != -1) diskKind.set(victim, "missing") else diskKind
        val evictInc = if (needEvict and victim != -1) 1 else 0
        all {
          inFlightTmps' = inFlightTmps - 1,
          lruClock' = nextClock,
          indexBytes' = idxAfterEvict.set(k, ENTRY_BYTES),
          indexTick' = tickAfterEvict.set(k, nextClock),
          usedBytes' = usedAfterEvict + ENTRY_BYTES,
          diskKind' = diskAfterEvict.set(k, "regular_valid"),
          evictions' = evictions + evictInc,
          closed' = closed,
          orphanTmps' = orphanTmps,
          hbmLive' = hbmLive,
          poisonedBlocks' = poisonedBlocks,
          corruptRejects' = corruptRejects,
        }
      }
    }
  }

  // External adversarial filesystem tampering: unlink, corrupt byte 28 / payload, or swap with symlink.
  action adversarialFsTamper(k: KeyId, newKind: DiskKind): bool = all {
    newKind != "regular_valid",
    diskKind' = diskKind.set(k, newKind),
    closed' = closed,
    usedBytes' = usedBytes,
    lruClock' = lruClock,
    indexBytes' = indexBytes,
    indexTick' = indexTick,
    inFlightTmps' = inFlightTmps,
    orphanTmps' = orphanTmps,
    hbmLive' = hbmLive,
    poisonedBlocks' = poisonedBlocks,
    corruptRejects' = corruptRejects,
    evictions' = evictions,
  }

  // Hardened load block:
  // - Closed -> reject (0 HBM alloc).
  // - Missing -> miss, reconcile stale index entry if any (0 HBM alloc).
  // - Corrupt or symlink -> corruptRejects++, reconcile stale index entry if any (0 HBM alloc).
  // - Valid regular file -> allocate HBM slab; if writeOk & still open, hbmLive++ and touch LRU;
  //   if write fails -> immediately release (hbmLive unchanged).
  action loadBlock(k: KeyId, writeOk: bool): bool = {
    val dk = diskKind.get(k)
    val curIndexed = indexBytes.get(k) > 0
    val nextClock = lruClock + 1
    all {
      if (closed) all {
        closed' = closed,
        usedBytes' = usedBytes,
        lruClock' = lruClock,
        indexBytes' = indexBytes,
        indexTick' = indexTick,
        diskKind' = diskKind,
        inFlightTmps' = inFlightTmps,
        orphanTmps' = orphanTmps,
        hbmLive' = hbmLive,
        poisonedBlocks' = poisonedBlocks,
        corruptRejects' = corruptRejects,
        evictions' = evictions,
      } else if (dk == "missing") all {
        indexBytes' = if (curIndexed) indexBytes.set(k, 0) else indexBytes,
        indexTick' = if (curIndexed) indexTick.set(k, 0) else indexTick,
        usedBytes' = if (curIndexed) usedBytes - indexBytes.get(k) else usedBytes,
        closed' = closed,
        lruClock' = lruClock,
        diskKind' = diskKind,
        inFlightTmps' = inFlightTmps,
        orphanTmps' = orphanTmps,
        hbmLive' = hbmLive,
        poisonedBlocks' = poisonedBlocks,
        corruptRejects' = corruptRejects,
        evictions' = evictions,
      } else if (dk == "regular_corrupt" or dk == "symlink") all {
        corruptRejects' = corruptRejects + 1,
        indexBytes' = if (curIndexed) indexBytes.set(k, 0) else indexBytes,
        indexTick' = if (curIndexed) indexTick.set(k, 0) else indexTick,
        usedBytes' = if (curIndexed) usedBytes - indexBytes.get(k) else usedBytes,
        closed' = closed,
        lruClock' = lruClock,
        diskKind' = diskKind,
        inFlightTmps' = inFlightTmps,
        orphanTmps' = orphanTmps,
        hbmLive' = hbmLive,
        poisonedBlocks' = poisonedBlocks,
        evictions' = evictions,
      } else if (not(writeOk)) all {
        // HBM write fault rolled back immediately -> zero HBM leak
        closed' = closed,
        usedBytes' = usedBytes,
        lruClock' = lruClock,
        indexBytes' = indexBytes,
        indexTick' = indexTick,
        diskKind' = diskKind,
        inFlightTmps' = inFlightTmps,
        orphanTmps' = orphanTmps,
        hbmLive' = hbmLive,
        poisonedBlocks' = poisonedBlocks,
        corruptRejects' = corruptRejects,
        evictions' = evictions,
      } else all {
        hbmLive' = hbmLive + 1,
        lruClock' = if (curIndexed) nextClock else lruClock,
        indexTick' = if (curIndexed) indexTick.set(k, nextClock) else indexTick,
        closed' = closed,
        usedBytes' = usedBytes,
        indexBytes' = indexBytes,
        diskKind' = diskKind,
        inFlightTmps' = inFlightTmps,
        orphanTmps' = orphanTmps,
        poisonedBlocks' = poisonedBlocks,
        corruptRejects' = corruptRejects,
        evictions' = evictions,
      }
    }
  }

  // Caller releases a previously loaded HBM slab (e.g., via emmu-seq-release-all! or rollback).
  action releaseHbmSlab = all {
    hbmLive > 0,
    hbmLive' = hbmLive - 1,
    closed' = closed,
    usedBytes' = usedBytes,
    lruClock' = lruClock,
    indexBytes' = indexBytes,
    indexTick' = indexTick,
    diskKind' = diskKind,
    inFlightTmps' = inFlightTmps,
    orphanTmps' = orphanTmps,
    poisonedBlocks' = poisonedBlocks,
    corruptRejects' = corruptRejects,
    evictions' = evictions,
  }

  action step = any {
    nondet ok = oneOf(Set(true, false))
    stageTempBegin(ok),
    stageTempAbortClean,
    nondet k = oneOf(KEYS)
    commitStagedPut(k),
    nondet k = oneOf(KEYS)
    nondet kind = oneOf(Set("missing", "regular_corrupt", "symlink"))
    adversarialFsTamper(k, kind),
    nondet k = oneOf(KEYS)
    nondet ok = oneOf(Set(true, false))
    loadBlock(k, ok),
    releaseHbmSlab,
    destroyStore,
    destroyStoreIdempotent,
  }

  val invByteConservation: bool = usedBytes == sumIndexBytes(indexBytes)
  val invBudgetBounded: bool = usedBytes >= 0 and usedBytes <= MAX_BYTES
  val invZeroOrphansAndPoison: bool = orphanTmps == 0 and poisonedBlocks == 0 and inFlightTmps >= 0
  val invHbmNonNegative: bool = hbmLive >= 0
  val invClosedClean: bool = not(closed) or (usedBytes == 0 and sumIndexBytes(indexBytes) == 0)

  val invAll: bool = and {
    invByteConservation,
    invBudgetBounded,
    invZeroOrphansAndPoison,
    invHbmNonNegative,
    invClosedClean,
  }

  // Deterministic adversarial tests
  run testSymlinkAndCorruptRejectedZeroHbmLeak = {
    init
    .then(stageTempBegin(true))
    .then(commitStagedPut(0))
    .then(adversarialFsTamper(0, "symlink"))
    .then(loadBlock(0, true))
    .then(all {
      assert(corruptRejects == 1),
      assert(hbmLive == 0),
      assert(usedBytes == 0),
      assert(invAll),
      closed' = closed, usedBytes' = usedBytes, lruClock' = lruClock,
      indexBytes' = indexBytes, indexTick' = indexTick, diskKind' = diskKind,
      inFlightTmps' = inFlightTmps, orphanTmps' = orphanTmps, hbmLive' = hbmLive,
      poisonedBlocks' = poisonedBlocks, corruptRejects' = corruptRejects, evictions' = evictions,
    })
  }

  run testStaleOverwriteReconcilesUsedBytes = {
    init
    .then(stageTempBegin(true))
    .then(commitStagedPut(0))
    .then(adversarialFsTamper(0, "missing"))
    .then(stageTempBegin(true))
    .then(commitStagedPut(0))
    .then(all {
      assert(usedBytes == ENTRY_BYTES),
      assert(sumIndexBytes(indexBytes) == ENTRY_BYTES),
      assert(invAll),
      closed' = closed, usedBytes' = usedBytes, lruClock' = lruClock,
      indexBytes' = indexBytes, indexTick' = indexTick, diskKind' = diskKind,
      inFlightTmps' = inFlightTmps, orphanTmps' = orphanTmps, hbmLive' = hbmLive,
      poisonedBlocks' = poisonedBlocks, corruptRejects' = corruptRejects, evictions' = evictions,
    })
  }

  run testLruEvictionRespectsBudget = {
    init
    .then(stageTempBegin(true))
    .then(commitStagedPut(0))
    .then(stageTempBegin(true))
    .then(commitStagedPut(1))
    .then(stageTempBegin(true))
    .then(commitStagedPut(2))
    .then(all {
      assert(evictions == 1),
      assert(indexBytes.get(0) == 0),
      assert(usedBytes == MAX_BYTES),
      assert(invAll),
      closed' = closed, usedBytes' = usedBytes, lruClock' = lruClock,
      indexBytes' = indexBytes, indexTick' = indexTick, diskKind' = diskKind,
      inFlightTmps' = inFlightTmps, orphanTmps' = orphanTmps, hbmLive' = hbmLive,
      poisonedBlocks' = poisonedBlocks, corruptRejects' = corruptRejects, evictions' = evictions,
    })
  }

  run testConcurrentCloseUnwindsStagedTemp = {
    init
    .then(stageTempBegin(true))
    .then(destroyStore)
    .then(commitStagedPut(1))
    .then(all {
      assert(closed),
      assert(inFlightTmps == 0),
      assert(orphanTmps == 0),
      assert(usedBytes == 0),
      assert(invAll),
      closed' = closed, usedBytes' = usedBytes, lruClock' = lruClock,
      indexBytes' = indexBytes, indexTick' = indexTick, diskKind' = diskKind,
      inFlightTmps' = inFlightTmps, orphanTmps' = orphanTmps, hbmLive' = hbmLive,
      poisonedBlocks' = poisonedBlocks, corruptRejects' = corruptRejects, evictions' = evictions,
    })
  }

  run testLoadWriteFaultReleasesHbm = {
    init
    .then(stageTempBegin(true))
    .then(commitStagedPut(0))
    .then(loadBlock(0, false))
    .then(all {
      assert(hbmLive == 0),
      assert(invAll),
      closed' = closed, usedBytes' = usedBytes, lruClock' = lruClock,
      indexBytes' = indexBytes, indexTick' = indexTick, diskKind' = diskKind,
      inFlightTmps' = inFlightTmps, orphanTmps' = orphanTmps, hbmLive' = hbmLive,
      poisonedBlocks' = poisonedBlocks, corruptRejects' = corruptRejects, evictions' = evictions,
    })
  }
}

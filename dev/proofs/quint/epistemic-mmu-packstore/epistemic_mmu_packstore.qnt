// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for EMMU Tier-3 Unified Single-mmap
// Content-Addressed Pack-Store (`REQ-EMMU-12`) & Coordinator (`REQ-EMMU-13`).

module epistemic_mmu_packstore {
  // Entry states: 0 = EMPTY, 2 = LIVE, 3 = DRED_RETRACTED
  type Entry = {
    state: int,
    domain: int,
    spine: int,
    crcOk: bool,
    seamOk: bool,
    blobId: int
  }

  type Blob = {
    domain: int,
    tier: int,
    payloadTag: int
  }

  pure val DOMAINS: Set[int] = Set(1, 2)
  pure val SPINES: Set[int] = Set(1, 2, 3, 4)
  pure val TIERS: Set[int] = Set(1, 2, 3)
  pure val PAYLOADS: Set[int] = Set(10, 20, 30)

  var generation: int
  var entries: int -> Entry
  var blobs: int -> Blob
  var nextBlobId: int
  var restoreSyscalls: int
  var lastRestoreOk: bool
  var lastRestoreDomain: int
  var lastRestoreSpine: int
  var lastDedupOk: bool
  var lastDedupDomain: int
  var lastDedupBlobId: int
  var lastDedupPayload: int
  var quarantined: bool
  var lastCoordOk: bool
  var lastCoordQuarantined: bool
  var lastCoordRetracted: bool

  action init = all {
    generation' = 1,
    entries' = Map(),
    blobs' = Map(),
    nextBlobId' = 1,
    restoreSyscalls' = 0,
    lastRestoreOk' = false,
    lastRestoreDomain' = 0,
    lastRestoreSpine' = 0,
    lastDedupOk' = false,
    lastDedupDomain' = 0,
    lastDedupBlobId' = 0,
    lastDedupPayload' = 0,
    quarantined' = false,
    lastCoordOk' = false,
    lastCoordQuarantined' = false,
    lastCoordRetracted' = false,
  }

  // Publish checkpoint with write-once key guard and tenant-scoped exact blob dedup.
  action putCheckpoint = {
    nondet dom = oneOf(DOMAINS)
    nondet sp = oneOf(SPINES)
    nondet tr = oneOf(TIERS)
    nondet pay = oneOf(PAYLOADS)
    val key = dom * 100 + sp
    val alreadyLive = key.in(entries.keys()) and entries.get(key).state == 2
    val matchingBlobs = blobs.keys().filter(bid =>
      blobs.get(bid).domain == dom and
      blobs.get(bid).tier == tr and
      blobs.get(bid).payloadTag == pay
    )
    if (alreadyLive or quarantined) {
      all {
        generation' = generation,
        entries' = entries,
        blobs' = blobs,
        nextBlobId' = nextBlobId,
        restoreSyscalls' = restoreSyscalls,
        lastRestoreOk' = false,
        lastRestoreDomain' = 0,
        lastRestoreSpine' = 0,
        lastDedupOk' = false,
        lastDedupDomain' = 0,
        lastDedupBlobId' = 0,
        lastDedupPayload' = 0,
        quarantined' = quarantined,
        lastCoordOk' = false,
        lastCoordQuarantined' = quarantined,
        lastCoordRetracted' = false,
      }
    } else if (matchingBlobs.size() > 0) {
      nondet bid = oneOf(matchingBlobs)
      val newEntry: Entry = {
        state: 2, domain: dom, spine: sp, crcOk: true, seamOk: true, blobId: bid
      }
      all {
        generation' = generation,
        entries' = entries.put(key, newEntry),
        blobs' = blobs,
        nextBlobId' = nextBlobId,
        restoreSyscalls' = restoreSyscalls,
        lastRestoreOk' = false,
        lastRestoreDomain' = 0,
        lastRestoreSpine' = 0,
        lastDedupOk' = true,
        lastDedupDomain' = dom,
        lastDedupBlobId' = bid,
        lastDedupPayload' = pay,
        quarantined' = quarantined,
        lastCoordOk' = true,
        lastCoordQuarantined' = false,
        lastCoordRetracted' = false,
      }
    } else {
      val bid = nextBlobId
      val newBlob: Blob = { domain: dom, tier: tr, payloadTag: pay }
      val newEntry: Entry = {
        state: 2, domain: dom, spine: sp, crcOk: true, seamOk: true, blobId: bid
      }
      all {
        generation' = generation,
        entries' = entries.put(key, newEntry),
        blobs' = blobs.put(bid, newBlob),
        nextBlobId' = nextBlobId + 1,
        restoreSyscalls' = restoreSyscalls,
        lastRestoreOk' = false,
        lastRestoreDomain' = 0,
        lastRestoreSpine' = 0,
        lastDedupOk' = false,
        lastDedupDomain' = 0,
        lastDedupBlobId' = 0,
        lastDedupPayload' = 0,
        quarantined' = quarantined,
        lastCoordOk' = true,
        lastCoordQuarantined' = false,
        lastCoordRetracted' = false,
      }
    }
  }

  // Zero-syscall O(1) mmap restore with tenant, DRed, CRC, and seam guards.
  action restoreCheckpoint = {
    nondet reqDom = oneOf(DOMAINS)
    nondet entryDom = oneOf(DOMAINS)
    nondet sp = oneOf(SPINES)
    val key = entryDom * 100 + sp
    val keyPresent = key.in(entries.keys())
    val admitted = keyPresent and
                   not(quarantined) and
                   entries.get(key).state == 2 and
                   entries.get(key).domain == reqDom and
                   entries.get(key).spine == sp and
                   entries.get(key).crcOk and
                   entries.get(key).seamOk
    val isRetracted = keyPresent and entries.get(key).state == 3
    all {
      generation' = generation,
      entries' = entries,
      blobs' = blobs,
      nextBlobId' = nextBlobId,
      restoreSyscalls' = restoreSyscalls, // strictly 0 syscalls
      lastRestoreOk' = admitted,
      lastRestoreDomain' = reqDom,
      lastRestoreSpine' = sp,
      lastDedupOk' = lastDedupOk,
      lastDedupDomain' = lastDedupDomain,
      lastDedupBlobId' = lastDedupBlobId,
      lastDedupPayload' = lastDedupPayload,
      quarantined' = quarantined,
      lastCoordOk' = admitted,
      lastCoordQuarantined' = quarantined,
      lastCoordRetracted' = isRetracted,
    }
  }

  // DRed retraction: tenant-scoped, marks LIVE -> RETRACTED (3).
  action dredRetract = {
    nondet reqDom = oneOf(DOMAINS)
    nondet sp = oneOf(SPINES)
    val key = reqDom * 100 + sp
    val canRetract = key.in(entries.keys()) and
                     entries.get(key).state == 2 and
                     entries.get(key).domain == reqDom
    val nextEntries = if (canRetract) {
      val e = entries.get(key)
      entries.put(key, { state: 3, domain: e.domain, spine: e.spine,
                         crcOk: e.crcOk, seamOk: e.seamOk, blobId: e.blobId })
    } else entries
    all {
      generation' = generation,
      entries' = nextEntries,
      blobs' = blobs,
      nextBlobId' = nextBlobId,
      restoreSyscalls' = restoreSyscalls,
      lastRestoreOk' = false,
      lastRestoreDomain' = 0,
      lastRestoreSpine' = 0,
      lastDedupOk' = lastDedupOk,
      lastDedupDomain' = lastDedupDomain,
      lastDedupBlobId' = lastDedupBlobId,
      lastDedupPayload' = lastDedupPayload,
      quarantined' = quarantined,
      lastCoordOk' = false,
      lastCoordQuarantined' = quarantined,
      lastCoordRetracted' = false,
    }
  }

  // Atomic generational compaction: drops all DRed tombstones & unreachable blobs.
  action compactGeneration = {
    val liveKeys = entries.keys().filter(k => entries.get(k).state == 2)
    val liveEntries = liveKeys.mapBy(k => entries.get(k))
    val liveBlobIds = liveKeys.map(k => entries.get(k).blobId)
    val liveBlobs = liveBlobIds.mapBy(bid => blobs.get(bid))
    all {
      generation' = generation + 1,
      entries' = liveEntries,
      blobs' = liveBlobs,
      nextBlobId' = nextBlobId,
      restoreSyscalls' = restoreSyscalls,
      lastRestoreOk' = false,
      lastRestoreDomain' = 0,
      lastRestoreSpine' = 0,
      lastDedupOk' = false,
      lastDedupDomain' = 0,
      lastDedupBlobId' = 0,
      lastDedupPayload' = 0,
      quarantined' = quarantined,
      lastCoordOk' = false,
      lastCoordQuarantined' = quarantined,
      lastCoordRetracted' = false,
    }
  }

  // Toggle Anti-Trap quarantine to verify fail-closed coordinator semantics.
  action toggleQuarantine = all {
    generation' = generation,
    entries' = entries,
    blobs' = blobs,
    nextBlobId' = nextBlobId,
    restoreSyscalls' = restoreSyscalls,
    lastRestoreOk' = false,
    lastRestoreDomain' = 0,
    lastRestoreSpine' = 0,
    lastDedupOk' = lastDedupOk,
    lastDedupDomain' = lastDedupDomain,
    lastDedupBlobId' = lastDedupBlobId,
    lastDedupPayload' = lastDedupPayload,
    quarantined' = not(quarantined),
    lastCoordOk' = false,
    lastCoordQuarantined' = not(quarantined),
    lastCoordRetracted' = false,
  }

  action step = any {
    putCheckpoint,
    restoreCheckpoint,
    dredRetract,
    compactGeneration,
    toggleQuarantine,
  }

  // --- 7 Safety Invariants ---

  val invZeroRestoreSyscalls: bool =
    restoreSyscalls == 0

  val invMonotoneGeneration: bool =
    generation >= 1

  val invBlobTenantIsolation: bool =
    entries.keys().forall(k =>
      entries.get(k).state != 2 or
      (entries.get(k).blobId.in(blobs.keys()) and
       blobs.get(entries.get(k).blobId).domain == entries.get(k).domain)
    )

  val invRestoreExactAndLive: bool =
    not(lastRestoreOk) or (
      val key = lastRestoreDomain * 100 + lastRestoreSpine
      key.in(entries.keys()) and
      entries.get(key).state == 2 and
      entries.get(key).domain == lastRestoreDomain and
      entries.get(key).spine == lastRestoreSpine and
      entries.get(key).crcOk and
      entries.get(key).seamOk
    )

  val invDedupSameTenantAndPayload: bool =
    not(lastDedupOk) or (
      lastDedupBlobId.in(blobs.keys()) and
      blobs.get(lastDedupBlobId).domain == lastDedupDomain and
      blobs.get(lastDedupBlobId).payloadTag == lastDedupPayload
    )

  val invCoordinatorQuarantineFailClosed: bool =
    not(lastCoordOk) or (not(lastCoordQuarantined) and not(lastCoordRetracted))

  val invAllLiveEntriesHaveValidSeamAndCrc: bool =
    entries.keys().forall(k =>
      entries.get(k).state != 2 or (entries.get(k).crcOk and entries.get(k).seamOk)
    )

  val invPackStoreAll: bool =
    invZeroRestoreSyscalls and
    invMonotoneGeneration and
    invBlobTenantIsolation and
    invRestoreExactAndLive and
    invDedupSameTenantAndPayload and
    invCoordinatorQuarantineFailClosed and
    invAllLiveEntriesHaveValidSeamAndCrc
}

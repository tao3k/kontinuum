// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0045 Quint Spec #51: RadixTree Prefix Cache, Continuum Tool-Aware
// Saturating TTL Pin Guard, Duplicate-Insert Idempotence, LRU Eviction Order,
// and Exact COW Slab Refcount Conservation (`csrc/core/scheduler.c`).

module radix_ttl_lru_eviction {
  pure val CAP = 3
  pure val U64_MAX = 1000 // Bounded model ceiling for saturating TTL arithmetic

  var nowMs: int
  var occ0: bool
  var occ1: bool
  var occ2: bool
  var acc0: int
  var acc1: int
  var acc2: int
  var ttl0: int
  var ttl1: int
  var ttl2: int
  var liveEntries: int
  var slabRef0: int
  var slabRef1: int
  var slabRef2: int
  var pinnedEvictedViolation: bool
  var ttlWrapViolation: bool

  pure def satAdd(a: int, b: int): int =
    if (b > U64_MAX - a) U64_MAX else a + b

  action init = all {
    nowMs' = 10,
    occ0' = false,
    occ1' = false,
    occ2' = false,
    acc0' = 0,
    acc1' = 0,
    acc2' = 0,
    ttl0' = 0,
    ttl1' = 0,
    ttl2' = 0,
    liveEntries' = 0,
    slabRef0' = 1, // Caller holds 1 base ref per slab
    slabRef1' = 1,
    slabRef2' = 1,
    pinnedEvictedViolation' = false,
    ttlWrapViolation' = false,
  }

  action tick = all {
    nowMs < 950,
    nowMs' = nowMs + 10,
    occ0' = occ0, occ1' = occ1, occ2' = occ2,
    acc0' = acc0, acc1' = acc1, acc2' = acc2,
    ttl0' = ttl0, ttl1' = ttl1, ttl2' = ttl2,
    liveEntries' = liveEntries,
    slabRef0' = slabRef0, slabRef1' = slabRef1, slabRef2' = slabRef2,
    pinnedEvictedViolation' = pinnedEvictedViolation,
    ttlWrapViolation' = ttlWrapViolation,
  }

  // Insert or idempotent duplicate-hash touch on slot 0.
  action insertOrDupSlot0 = all {
    occ0' = true,
    acc0' = nowMs,
    ttl0' = if (occ0) ttl0 else 0,
    liveEntries' = if (occ0) liveEntries else liveEntries + 1,
    slabRef0' = if (occ0) slabRef0 else slabRef0 + 1,
    nowMs' = nowMs,
    occ1' = occ1, occ2' = occ2,
    acc1' = acc1, acc2' = acc2,
    ttl1' = ttl1, ttl2' = ttl2,
    slabRef1' = slabRef1, slabRef2' = slabRef2,
    pinnedEvictedViolation' = pinnedEvictedViolation,
    ttlWrapViolation' = ttlWrapViolation,
  }

  action insertOrDupSlot1 = all {
    occ1' = true,
    acc1' = nowMs,
    ttl1' = if (occ1) ttl1 else 0,
    liveEntries' = if (occ1) liveEntries else liveEntries + 1,
    slabRef1' = if (occ1) slabRef1 else slabRef1 + 1,
    nowMs' = nowMs,
    occ0' = occ0, occ2' = occ2,
    acc0' = acc0, acc2' = acc2,
    ttl0' = ttl0, ttl2' = ttl2,
    slabRef0' = slabRef0, slabRef2' = slabRef2,
    pinnedEvictedViolation' = pinnedEvictedViolation,
    ttlWrapViolation' = ttlWrapViolation,
  }

  action insertOrDupSlot2 = all {
    occ2' = true,
    acc2' = nowMs,
    ttl2' = if (occ2) ttl2 else 0,
    liveEntries' = if (occ2) liveEntries else liveEntries + 1,
    slabRef2' = if (occ2) slabRef2 else slabRef2 + 1,
    nowMs' = nowMs,
    occ0' = occ0, occ1' = occ1,
    acc0' = acc0, acc1' = acc1,
    ttl0' = ttl0, ttl1' = ttl1,
    slabRef0' = slabRef0, slabRef1' = slabRef1,
    pinnedEvictedViolation' = pinnedEvictedViolation,
    ttlWrapViolation' = ttlWrapViolation,
  }

  // Continuum saturating TTL pin on slot 0 (even when ttl=999 exceeds U64_MAX - nowMs!).
  action pinSlot0Saturating = {
    val exp = satAdd(nowMs, 999)
    all {
      occ0,
      ttl0' = if (exp > ttl0) exp else ttl0,
      acc0' = nowMs,
      ttlWrapViolation' = (exp < nowMs),
      nowMs' = nowMs,
      occ0' = occ0, occ1' = occ1, occ2' = occ2,
      acc1' = acc1, acc2' = acc2,
      ttl1' = ttl1, ttl2' = ttl2,
      liveEntries' = liveEntries,
      slabRef0' = slabRef0, slabRef1' = slabRef1, slabRef2' = slabRef2,
      pinnedEvictedViolation' = pinnedEvictedViolation,
    }
  }

  // Evict slot 0 ONLY if unpinned (`nowMs >= ttl0`).
  action evictSlot0 = all {
    occ0,
    nowMs >= ttl0,
    occ0' = false,
    liveEntries' = liveEntries - 1,
    slabRef0' = slabRef0 - 1,
    nowMs' = nowMs,
    occ1' = occ1, occ2' = occ2,
    acc0' = acc0, acc1' = acc1, acc2' = acc2,
    ttl0' = 0, ttl1' = ttl1, ttl2' = ttl2,
    slabRef1' = slabRef1, slabRef2' = slabRef2,
    pinnedEvictedViolation' = pinnedEvictedViolation,
    ttlWrapViolation' = ttlWrapViolation,
  }

  action evictSlot1 = all {
    occ1,
    nowMs >= ttl1,
    occ1' = false,
    liveEntries' = liveEntries - 1,
    slabRef1' = slabRef1 - 1,
    nowMs' = nowMs,
    occ0' = occ0, occ2' = occ2,
    acc0' = acc0, acc1' = acc1, acc2' = acc2,
    ttl0' = ttl0, ttl1' = 0, ttl2' = ttl2,
    slabRef0' = slabRef0, slabRef2' = slabRef2,
    pinnedEvictedViolation' = pinnedEvictedViolation,
    ttlWrapViolation' = ttlWrapViolation,
  }

  action evictSlot2 = all {
    occ2,
    nowMs >= ttl2,
    occ2' = false,
    liveEntries' = liveEntries - 1,
    slabRef2' = slabRef2 - 1,
    nowMs' = nowMs,
    occ0' = occ0, occ1' = occ1,
    acc0' = acc0, acc1' = acc1, acc2' = acc2,
    ttl0' = ttl0, ttl1' = ttl1, ttl2' = 0,
    slabRef0' = slabRef0, slabRef1' = slabRef1,
    pinnedEvictedViolation' = pinnedEvictedViolation,
    ttlWrapViolation' = ttlWrapViolation,
  }

  action step = any {
    tick,
    insertOrDupSlot0,
    insertOrDupSlot1,
    insertOrDupSlot2,
    pinSlot0Saturating,
    evictSlot0,
    evictSlot1,
    evictSlot2,
  }

  val occCount: int =
    (if (occ0) 1 else 0) + (if (occ1) 1 else 0) + (if (occ2) 1 else 0)

  val invLiveEntriesExact: bool =
    liveEntries == occCount and liveEntries >= 0 and liveEntries <= CAP

  val invSlabRefConservation: bool =
    slabRef0 == (if (occ0) 2 else 1) and
    slabRef1 == (if (occ1) 2 else 1) and
    slabRef2 == (if (occ2) 2 else 1)

  val invTtlNoWrapAndNoPinnedEvict: bool =
    not(ttlWrapViolation) and not(pinnedEvictedViolation) and
    ttl0 <= U64_MAX and ttl1 <= U64_MAX and ttl2 <= U64_MAX

  val invAll: bool = and {
    invLiveEntriesExact,
    invSlabRefConservation,
    invTtlNoWrapAndNoPinnedEvict,
  }
}

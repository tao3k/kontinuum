// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for ADR-0045 Quint Spec #51 (5 negative mutants).

module radix_ttl_lru_eviction_adversarial {
  import radix_ttl_lru_eviction.* from "./radix_ttl_lru_eviction"

  // Mutant 1: Evicts an actively TTL-pinned block (`nowMs < ttl0`).
  action mutantEvictPinnedBlock = all {
    pinnedEvictedViolation' = true,
    occ0' = false,
    liveEntries' = 0,
    slabRef0' = 1,
    nowMs' = nowMs,
    occ1' = occ1, occ2' = occ2,
    acc0' = acc0, acc1' = acc1, acc2' = acc2,
    ttl0' = ttl0, ttl1' = ttl1, ttl2' = ttl2,
    slabRef1' = slabRef1, slabRef2' = slabRef2,
    ttlWrapViolation' = false,
  }

  // Mutant 2: Non-saturating TTL addition wraps around `U64_MAX`.
  action mutantTtlWraparound = all {
    ttlWrapViolation' = true,
    nowMs' = nowMs,
    occ0' = occ0, occ1' = occ1, occ2' = occ2,
    acc0' = acc0, acc1' = acc1, acc2' = acc2,
    ttl0' = 5, ttl1' = ttl1, ttl2' = ttl2,
    liveEntries' = liveEntries,
    slabRef0' = slabRef0, slabRef1' = slabRef1, slabRef2' = slabRef2,
    pinnedEvictedViolation' = false,
  }

  // Mutant 3: Duplicate prefix_hash insert double-retains slab0.
  action mutantDupInsertDoubleRetain = all {
    occ0' = true,
    slabRef0' = 3, // Bug: should remain 2!
    liveEntries' = 1,
    nowMs' = nowMs,
    occ1' = occ1, occ2' = occ2,
    acc0' = nowMs, acc1' = acc1, acc2' = acc2,
    ttl0' = ttl0, ttl1' = ttl1, ttl2' = ttl2,
    slabRef1' = slabRef1, slabRef2' = slabRef2,
    pinnedEvictedViolation' = false,
    ttlWrapViolation' = false,
  }

  // Mutant 4: LRU eviction omits `kont_slab_release`, leaking slab refcount.
  action mutantEvictLeaksSlabRef = all {
    occ1' = false,
    slabRef1' = 2, // Bug: slot freed without releasing slab ref!
    liveEntries' = 0,
    nowMs' = nowMs,
    occ0' = false, occ2' = false,
    acc0' = acc0, acc1' = acc1, acc2' = acc2,
    ttl0' = ttl0, ttl1' = 0, ttl2' = ttl2,
    slabRef0' = 1, slabRef2' = 1,
    pinnedEvictedViolation' = false,
    ttlWrapViolation' = false,
  }

  // Mutant 5: Live-entry counter drifts out of sync with occupied slots.
  action mutantLiveEntryCountDrift = all {
    occ0' = true,
    liveEntries' = 2, // Bug: only 1 slot occupied!
    slabRef0' = 2,
    nowMs' = nowMs,
    occ1' = false, occ2' = false,
    acc0' = nowMs, acc1' = acc1, acc2' = acc2,
    ttl0' = 0, ttl1' = 0, ttl2' = 0,
    slabRef1' = 1, slabRef2' = 1,
    pinnedEvictedViolation' = false,
    ttlWrapViolation' = false,
  }

  run testMutant1EvictPinnedCaught =
    init.then(insertOrDupSlot0).then(pinSlot0Saturating).then(mutantEvictPinnedBlock)
      .expect(not(invTtlNoWrapAndNoPinnedEvict))

  run testMutant2TtlWrapCaught =
    init.then(insertOrDupSlot0).then(mutantTtlWraparound)
      .expect(not(invTtlNoWrapAndNoPinnedEvict))

  run testMutant3DupRetainCaught =
    init.then(insertOrDupSlot0).then(mutantDupInsertDoubleRetain)
      .expect(not(invSlabRefConservation))

  run testMutant4EvictLeakCaught =
    init.then(insertOrDupSlot1).then(mutantEvictLeaksSlabRef)
      .expect(not(invSlabRefConservation))

  run testMutant5LiveDriftCaught =
    init.then(mutantLiveEntryCountDrift)
      .expect(not(invLiveEntriesExact))
}

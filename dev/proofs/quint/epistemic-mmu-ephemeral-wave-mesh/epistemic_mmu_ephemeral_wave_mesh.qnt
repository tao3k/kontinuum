// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Checking Specification for:
//   - REQ-EMMU-26: OS-Page-Aligned QSBR Ephemeral Re-Expansion Arena
//   - REQ-EMMU-27: Lock-Free Speculative Wave Coalescer & Prefetch Deduplicator

module epistemic_mmu_ephemeral_wave_mesh {
  pure val CAP_SLOTS = 4
  pure val NUM_EXPERTS = 6

  var slotExpert : int -> int      // -1 = empty, else expert id
  var slotPins : int -> int
  var slotRetireEpoch : int -> int
  var curEpoch : int
  var cpuSafeEpoch : int
  var gpuFenceEpoch : int
  var arenaHits : int
  var arenaMisses : int
  var coalescedPairs : int
  var coalescedUnique : int
  var prefetchesIssued : int

  action init = all {
    slotExpert' = Map(0 -> -1, 1 -> -1, 2 -> -1, 3 -> -1),
    slotPins' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    slotRetireEpoch' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    curEpoch' = 1,
    cpuSafeEpoch' = 1,
    gpuFenceEpoch' = 1,
    arenaHits' = 0,
    arenaMisses' = 0,
    coalescedPairs' = 0,
    coalescedUnique' = 0,
    prefetchesIssued' = 0,
  }

  // Hit an already re-expanded expert in Ephemeral Arena and pin it
  action arenaHitAndPin(s: int): bool = all {
    0 <= s and s < CAP_SLOTS,
    slotExpert.get(s) >= 0,
    slotPins' = slotPins.set(s, slotPins.get(s) + 1),
    arenaHits' = arenaHits + 1,
    slotExpert' = slotExpert,
    slotRetireEpoch' = slotRetireEpoch,
    curEpoch' = curEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    arenaMisses' = arenaMisses,
    coalescedPairs' = coalescedPairs,
    coalescedUnique' = coalescedUnique,
    prefetchesIssued' = prefetchesIssued,
  }

  // Unpin a finished wave's slot and stamp its retireEpoch
  action arenaUnpin(s: int): bool = all {
    0 <= s and s < CAP_SLOTS,
    slotPins.get(s) > 0,
    slotPins' = slotPins.set(s, slotPins.get(s) - 1),
    slotRetireEpoch' = if (slotPins.get(s) == 1) slotRetireEpoch.set(s, curEpoch) else slotRetireEpoch,
    curEpoch' = curEpoch + 1,
    slotExpert' = slotExpert,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    arenaHits' = arenaHits,
    arenaMisses' = arenaMisses,
    coalescedPairs' = coalescedPairs,
    coalescedUnique' = coalescedUnique,
    prefetchesIssued' = prefetchesIssued,
  }

  // Miss: reuse an unpinned QSBR-retired victim slot for expert eid (zero malloc!)
  action arenaReexpandIntoVictim(s: int, eid: int): bool = {
    val alreadyPresent = 0.to(CAP_SLOTS - 1).exists(k => slotExpert.get(k) == eid)
    val reusable =
      (slotPins.get(s) == 0) and
      ((slotExpert.get(s) == -1) or
       (cpuSafeEpoch > slotRetireEpoch.get(s) and gpuFenceEpoch > slotRetireEpoch.get(s)))
    all {
      0 <= s and s < CAP_SLOTS,
      0 <= eid and eid < NUM_EXPERTS,
      not(alreadyPresent),
      reusable,
      slotExpert' = slotExpert.set(s, eid),
      slotPins' = slotPins.set(s, 1),
      slotRetireEpoch' = slotRetireEpoch.set(s, curEpoch),
      arenaMisses' = arenaMisses + 1,
      curEpoch' = curEpoch + 1,
      cpuSafeEpoch' = cpuSafeEpoch,
      gpuFenceEpoch' = gpuFenceEpoch,
      arenaHits' = arenaHits,
      coalescedPairs' = coalescedPairs,
      coalescedUnique' = coalescedUnique,
      prefetchesIssued' = prefetchesIssued,
    }
  }

  // Advance CPU & GPU QSBR fences monotonically
  action advanceFences: bool = all {
    cpuSafeEpoch' = curEpoch + 1,
    gpuFenceEpoch' = curEpoch + 1,
    curEpoch' = curEpoch + 1,
    slotExpert' = slotExpert,
    slotPins' = slotPins,
    slotRetireEpoch' = slotRetireEpoch,
    arenaHits' = arenaHits,
    arenaMisses' = arenaMisses,
    coalescedPairs' = coalescedPairs,
    coalescedUnique' = coalescedUnique,
    prefetchesIssued' = prefetchesIssued,
  }

  // Coalesce a speculative wave of `pairs` into `uniq <= pairs` experts and prefetch deduped
  action coalesceWave(pairs: int, uniq: int): bool = all {
    pairs >= 1 and pairs <= 64,
    uniq >= 1 and uniq <= pairs,
    coalescedPairs' = coalescedPairs + pairs,
    coalescedUnique' = coalescedUnique + uniq,
    prefetchesIssued' = prefetchesIssued + uniq,
    slotExpert' = slotExpert,
    slotPins' = slotPins,
    slotRetireEpoch' = slotRetireEpoch,
    curEpoch' = curEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    arenaHits' = arenaHits,
    arenaMisses' = arenaMisses,
  }

  action step = any {
    nondet s = 0.to(CAP_SLOTS - 1).oneOf()
    arenaHitAndPin(s),
    nondet s = 0.to(CAP_SLOTS - 1).oneOf()
    arenaUnpin(s),
    nondet s = 0.to(CAP_SLOTS - 1).oneOf()
    nondet e = 0.to(NUM_EXPERTS - 1).oneOf()
    arenaReexpandIntoVictim(s, e),
    advanceFences,
    nondet pairs = Set(8, 16, 32, 64).oneOf()
    nondet uniq = Set(4, 8, 12, 18).oneOf()
    coalesceWave(pairs, uniq),
  }

  // --- Safety Invariants ---

  // Inv 1: No duplicate expert ID occupies two distinct slots simultaneously
  val invUniqueExpertsInArena: bool =
    0.to(CAP_SLOTS - 1).forall(i =>
      0.to(CAP_SLOTS - 1).forall(j =>
        (i == j) or (slotExpert.get(i) == -1) or (slotExpert.get(i) != slotExpert.get(j))
      )
    )

  // Inv 2: Pin counts never negative, empty slot always has 0 pins
  val invPinSafety: bool =
    0.to(CAP_SLOTS - 1).forall(i =>
      slotPins.get(i) >= 0 and (slotExpert.get(i) != -1 or slotPins.get(i) == 0)
    )

  // Inv 3: Wave coalescer strictly bounds unique experts & deduped prefetch traffic <= pairs
  val invCoalesceBounded: bool =
    coalescedUnique <= coalescedPairs and prefetchesIssued <= coalescedUnique

  val invAll: bool = all {
    invUniqueExpertsInArena,
    invPinSafety,
    invCoalesceBounded,
  }
}

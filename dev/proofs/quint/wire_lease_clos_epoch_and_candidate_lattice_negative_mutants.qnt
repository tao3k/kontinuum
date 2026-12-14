// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Quint Model:
//   1. Exclusive Borrow-Lease Still Wire Ring (zero TOCTOU unborrowed access,
//      zero slot leaks on encode overflow).
//   2. Lock-Free Atomic-Epoch CLOS Dispatch Cache (zero reflective hot-path calls,
//      zero stale dispatch after tracked method extension).
//   3. Strict Canonical 3-Tuple Prewarm Candidate Lattice (zero legacy 2-pair
//      coercion into full-pvm).
//
// Five adversarial negative mutants (`stepMut1..stepMut5`) each inject one
// excised legacy shackle and MUST be caught by `quint run --invariant=InvSafe`.

module wire_lease_clos_epoch_and_candidate_lattice_negative_mutants {
  // Plane 1: Still Wire Ring Exclusive Lease
  var slot_owners: int          // 0 = free, 1 = exclusive borrow, >=2 = TOCTOU clobber!
  var active_borrows: int       // atomic counter matching slot_owners when exclusive
  var overflow_leaked: bool
  var unborrowed_acquire_used: bool

  // Plane 2: Lock-Free Atomic-Epoch CLOS Dispatch
  var live_gen: int
  var live_epoch: int
  var cached_gen: int
  var cached_epoch: int
  var reflective_hot_call_used: bool
  var stale_dispatch_observed: bool

  // Plane 3: Strict Canonical 3-Tuple Prewarm Candidate Lattice
  var admitted_count: int
  var legacy_pair_admitted: bool

  val MAX_GEN   = 12
  val MAX_CANDS = 3

  action init = all {
    slot_owners' = 0,
    active_borrows' = 0,
    overflow_leaked' = false,
    unborrowed_acquire_used' = false,

    live_gen' = 1,
    live_epoch' = 1,
    cached_gen' = 1,
    cached_epoch' = 1,
    reflective_hot_call_used' = false,
    stale_dispatch_observed' = false,

    admitted_count' = 0,
    legacy_pair_admitted' = false,
  }

  val InvSafe = and {
    slot_owners >= 0,
    slot_owners <= 1,
    active_borrows == slot_owners,
    not(overflow_leaked),
    not(unborrowed_acquire_used),
    not(reflective_hot_call_used),
    not(stale_dispatch_observed),
    ((live_epoch == cached_epoch) implies (live_gen == cached_gen)),
    admitted_count >= 0,
    admitted_count <= MAX_CANDS,
    not(legacy_pair_admitted),
  }

  // Safe 1: Exclusive CAS 0 -> 1 borrow on free slot
  action borrowSlot = all {
    slot_owners == 0,
    slot_owners' = 1,
    active_borrows' = 1,
    overflow_leaked' = overflow_leaked,
    unborrowed_acquire_used' = unborrowed_acquire_used,
    live_gen' = live_gen,
    live_epoch' = live_epoch,
    cached_gen' = cached_gen,
    cached_epoch' = cached_epoch,
    reflective_hot_call_used' = reflective_hot_call_used,
    stale_dispatch_observed' = stale_dispatch_observed,
    admitted_count' = admitted_count,
    legacy_pair_admitted' = legacy_pair_admitted,
  }

  // Safe 2: Exclusive CAS 1 -> 0 release (or idempotent no-op when free)
  action releaseSlot = all {
    slot_owners' = 0,
    active_borrows' = 0,
    overflow_leaked' = overflow_leaked,
    unborrowed_acquire_used' = unborrowed_acquire_used,
    live_gen' = live_gen,
    live_epoch' = live_epoch,
    cached_gen' = cached_gen,
    cached_epoch' = cached_epoch,
    reflective_hot_call_used' = reflective_hot_call_used,
    stale_dispatch_observed' = stale_dispatch_observed,
    admitted_count' = admitted_count,
    legacy_pair_admitted' = legacy_pair_admitted,
  }

  // Safe 3: Decision-hit encode overflow immediately releases borrowed slot
  action encodeOverflowReleasesSlot = all {
    slot_owners == 0,
    // Borrow 0->1 then overflow triggers immediate 1->0 release
    slot_owners' = 0,
    active_borrows' = 0,
    overflow_leaked' = overflow_leaked,
    unborrowed_acquire_used' = unborrowed_acquire_used,
    live_gen' = live_gen,
    live_epoch' = live_epoch,
    cached_gen' = cached_gen,
    cached_epoch' = cached_epoch,
    reflective_hot_call_used' = reflective_hot_call_used,
    stale_dispatch_observed' = stale_dispatch_observed,
    admitted_count' = admitted_count,
    legacy_pair_admitted' = legacy_pair_admitted,
  }

  // Safe 4: Tracked method registration bumps both live_gen and live_epoch
  action registerTrackedMethod = all {
    live_gen < MAX_GEN,
    slot_owners' = slot_owners,
    active_borrows' = active_borrows,
    overflow_leaked' = overflow_leaked,
    unborrowed_acquire_used' = unborrowed_acquire_used,
    live_gen' = live_gen + 1,
    live_epoch' = live_epoch + 1,
    cached_gen' = cached_gen,
    cached_epoch' = cached_epoch,
    reflective_hot_call_used' = reflective_hot_call_used,
    stale_dispatch_observed' = stale_dispatch_observed,
    admitted_count' = admitted_count,
    legacy_pair_admitted' = legacy_pair_admitted,
  }

  // Safe 5: Lock-free atomic-epoch hot-path dispatch (`clos-gen-cache-call-fast!`)
  action dispatchFast = {
    val aligned = (live_epoch == cached_epoch)
    val nextCachedGen = if (aligned) cached_gen else live_gen
    val nextCachedEp  = if (aligned) cached_epoch else live_epoch
    val stale = (aligned and (cached_gen != live_gen))
    all {
      slot_owners' = slot_owners,
      active_borrows' = active_borrows,
      overflow_leaked' = overflow_leaked,
      unborrowed_acquire_used' = unborrowed_acquire_used,
      live_gen' = live_gen,
      live_epoch' = live_epoch,
      cached_gen' = nextCachedGen,
      cached_epoch' = nextCachedEp,
      reflective_hot_call_used' = reflective_hot_call_used,
      stale_dispatch_observed' = (stale_dispatch_observed or stale),
      admitted_count' = admitted_count,
      legacy_pair_admitted' = legacy_pair_admitted,
    }
  }

  // Safe 6: Strict canonical 3-tuple candidate admission (rejects non-canonical specs)
  action admitCanonicalTriple = {
    nondet is_canonical = oneOf(Set(true, false))
    val nextCount =
      if (is_canonical and admitted_count < MAX_CANDS) admitted_count + 1
      else admitted_count
    all {
      slot_owners' = slot_owners,
      active_borrows' = active_borrows,
      overflow_leaked' = overflow_leaked,
      unborrowed_acquire_used' = unborrowed_acquire_used,
      live_gen' = live_gen,
      live_epoch' = live_epoch,
      cached_gen' = cached_gen,
      cached_epoch' = cached_epoch,
      reflective_hot_call_used' = reflective_hot_call_used,
      stale_dispatch_observed' = stale_dispatch_observed,
      admitted_count' = nextCount,
      legacy_pair_admitted' = legacy_pair_admitted,
    }
  }

  action step = any {
    borrowSlot,
    releaseSlot,
    encodeOverflowReleasesSlot,
    registerTrackedMethod,
    dispatchFast,
    admitCanonicalTriple,
  }

  // =========================================================================
  // Five Adversarial Negative Mutants (MUST ALL BE CAUGHT BY InvSafe!)
  // =========================================================================

  // Mutant 1: Legacy unborrowed wire-slot acquire causes TOCTOU dual ownership
  action mut1_unborrowedAcquireRace = all {
    slot_owners' = 2,
    active_borrows' = active_borrows,
    overflow_leaked' = overflow_leaked,
    unborrowed_acquire_used' = true,
    live_gen' = live_gen,
    live_epoch' = live_epoch,
    cached_gen' = cached_gen,
    cached_epoch' = cached_epoch,
    reflective_hot_call_used' = reflective_hot_call_used,
    stale_dispatch_observed' = stale_dispatch_observed,
    admitted_count' = admitted_count,
    legacy_pair_admitted' = legacy_pair_admitted,
  }

  // Mutant 2: Encode overflow forgets to release borrowed slot (leaks active_borrows)
  action mut2_overflowLeaksBorrowedSlot = all {
    slot_owners == 0,
    slot_owners' = 1,
    active_borrows' = 1,
    overflow_leaked' = true,
    unborrowed_acquire_used' = unborrowed_acquire_used,
    live_gen' = live_gen,
    live_epoch' = live_epoch,
    cached_gen' = cached_gen,
    cached_epoch' = cached_epoch,
    reflective_hot_call_used' = reflective_hot_call_used,
    stale_dispatch_observed' = stale_dispatch_observed,
    admitted_count' = admitted_count,
    legacy_pair_admitted' = legacy_pair_admitted,
  }

  // Mutant 3: Reflective legacy CLOS dispatch (`clos-gen-cache-call!`) on hot path
  action mut3_reflectiveLegacyClosCall = all {
    slot_owners' = slot_owners,
    active_borrows' = active_borrows,
    overflow_leaked' = overflow_leaked,
    unborrowed_acquire_used' = unborrowed_acquire_used,
    live_gen' = live_gen,
    live_epoch' = live_epoch,
    cached_gen' = cached_gen,
    cached_epoch' = cached_epoch,
    reflective_hot_call_used' = true,
    stale_dispatch_observed' = stale_dispatch_observed,
    admitted_count' = admitted_count,
    legacy_pair_admitted' = legacy_pair_admitted,
  }

  // Mutant 4: Untracked method registration bumps live_gen without bumping live_epoch
  action mut4_untrackedMethodWithoutEpochBump = all {
    live_gen < MAX_GEN,
    slot_owners' = slot_owners,
    active_borrows' = active_borrows,
    overflow_leaked' = overflow_leaked,
    unborrowed_acquire_used' = unborrowed_acquire_used,
    live_gen' = live_gen + 1,
    live_epoch' = live_epoch,
    cached_gen' = cached_gen,
    cached_epoch' = cached_epoch,
    reflective_hot_call_used' = reflective_hot_call_used,
    stale_dispatch_observed' = stale_dispatch_observed,
    admitted_count' = admitted_count,
    legacy_pair_admitted' = legacy_pair_admitted,
  }

  // Mutant 5: Legacy `(tg . k)` 2-pair silently coerced into full-pvm candidate
  action mut5_legacyPairCoercion = all {
    slot_owners' = slot_owners,
    active_borrows' = active_borrows,
    overflow_leaked' = overflow_leaked,
    unborrowed_acquire_used' = unborrowed_acquire_used,
    live_gen' = live_gen,
    live_epoch' = live_epoch,
    cached_gen' = cached_gen,
    cached_epoch' = cached_epoch,
    reflective_hot_call_used' = reflective_hot_call_used,
    stale_dispatch_observed' = stale_dispatch_observed,
    admitted_count' = admitted_count,
    legacy_pair_admitted' = true,
  }

  action stepMut1 = any { step, mut1_unborrowedAcquireRace }
  action stepMut2 = any { step, mut2_overflowLeaksBorrowedSlot }
  action stepMut3 = any { step, mut3_reflectiveLegacyClosCall }
  action stepMut4 = any { step, mut4_untrackedMethodWithoutEpochBump }
  action stepMut5 = any { step, mut5_legacyPairCoercion }
}

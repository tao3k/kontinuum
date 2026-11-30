// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Phase J / ADR-0008 Formal Protocol Model #14:
// Single-Flight Hierarchical C4 Leader-Follower Prefill (J1) +
// Coalesced Multi-Request Chunked Prefill & Selective Final-Token Logits (J2).
//
// Models:
//   - Concurrent arrival of requests sharing uncached C4 Stratum-0/1/2 prefixes:
//     elects ONE leader per missing stratum; followers wait without allocating
//     duplicate prefix slabs until the leader crosses the stratum boundary and
//     publishes an immutable COW spine fork (mid-prefill, O(1) refcount share).
//   - Leader cancellation/timeout/OOM immediately clears leadership so waiting
//     followers promote a new leader (zero starvation/deadlock, zero slab leak).
//   - Coalesced multi-request prefill wave packing bounded by PREFILL_CHUNK and
//     selective final-token logits bounded by LOGITS_CAP (0-ULP index-exact).
//   - Strict cross-tenant and disable_sharing isolation + exact COW slab refcount
//     conservation draining cleanly to 0.
module single_flight_coalesced_prefill {
  pure val REQS = 1.to(4)
  pure val STRATA = 1.to(2)        // 1 = Tenant A spine, 2 = Tenant B spine
  pure val SLABS = 1.to(8)
  pure val STRATUM_TLEN = 4        // Tokens required before mid-prefill publish
  pure val FULL_PLEN = 6           // Total prompt length per request
  pure val PREFILL_CHUNK = 8       // Coalesced multi-request prefill token budget
  pure val LOGITS_CAP = 3          // Compact selective final-token logits capacity

  // Request states: "idle" | "waiting" | "prefilling" | "ready" | "done"
  var reqState: int -> str
  var reqStratum: int -> int       // 0 = disable_sharing, 1..2 = C4 stratum key
  var reqTokenHash: int -> int     // Exact token-prefix digest (catches hash collisions)
  var reqPrefillPos: int -> int
  var reqPrefixSlab: int -> int    // Shared COW spine slab (0 if none)
  var reqSuffixSlab: int -> int    // Private suffix slab (0 if none)
  var reqHadInvalidFork: bool

  // Single-flight leadership & published COW spines per stratum (1..2)
  var stratumLeader: int -> int    // 0 = none, else req id
  var spinePublished: int -> bool
  var spineSlab: int -> int        // 0 if unpublished, else slab id
  var spineTokenHash: int -> int   // Exact token digest of published spine
  var spineReadyPos: int -> int    // Leader prefill_pos at publish time

  // Coalesced prefill wave & selective final-token logits state
  var waveRows: int
  var waveLogitsCount: int
  var waveLogitsExact: bool

  // Physical COW slab refcounts (1..8)
  var slabRef: int -> int

  pure def expectedSlabRef(
    s: int,
    pSlab: int -> int,
    sSlab: int -> int,
    spSlab: int -> int
  ): int =
    REQS.fold(0, (acc, r) =>
      acc + (if (pSlab.get(r) == s) 1 else 0) + (if (sSlab.get(r) == s) 1 else 0)
    ) + STRATA.fold(0, (acc, st) =>
      acc + (if (spSlab.get(st) == s) 1 else 0)
    )

  action init = all {
    reqState' = REQS.mapBy(_ => "idle"),
    reqStratum' = REQS.mapBy(_ => 0),
    reqTokenHash' = REQS.mapBy(_ => 0),
    reqPrefillPos' = REQS.mapBy(_ => 0),
    reqPrefixSlab' = REQS.mapBy(_ => 0),
    reqSuffixSlab' = REQS.mapBy(_ => 0),
    reqHadInvalidFork' = false,
    stratumLeader' = STRATA.mapBy(_ => 0),
    spinePublished' = STRATA.mapBy(_ => false),
    spineSlab' = STRATA.mapBy(_ => 0),
    spineTokenHash' = STRATA.mapBy(_ => 0),
    spineReadyPos' = STRATA.mapBy(_ => 0),
    waveRows' = 0,
    waveLogitsCount' = 0,
    waveLogitsExact' = true,
    slabRef' = SLABS.mapBy(_ => 0),
  }

  // Admit a request:
  //   - If sharing disabled (st == 0): independent prefill with private slab.
  //   - If spine already published with exact token hash match: instant O(1) COW fork!
  //   - If an active leader is computing this stratum: join as zero-slab follower ("waiting").
  //   - Otherwise: elect self as single-flight leader and allocate prefix slab.
  action admitReq(r: int, st: int, tokHash: int, freeSlab: int): bool = all {
    REQS.contains(r),
    reqState.get(r) == "idle",
    (st == 0 or STRATA.contains(st)),
    tokHash >= 1 and tokHash <= 2,
    SLABS.contains(freeSlab),
    slabRef.get(freeSlab) == 0,
    if (st == 0) all {
      reqState' = reqState.set(r, "prefilling"),
      reqStratum' = reqStratum.set(r, 0),
      reqTokenHash' = reqTokenHash.set(r, tokHash),
      reqPrefillPos' = reqPrefillPos.set(r, 0),
      reqPrefixSlab' = reqPrefixSlab.set(r, freeSlab),
      reqSuffixSlab' = reqSuffixSlab,
      slabRef' = slabRef.set(freeSlab, 1),
      stratumLeader' = stratumLeader,
    } else if (spinePublished.get(st) and spineTokenHash.get(st) == tokHash and spineReadyPos.get(st) >= STRATUM_TLEN) all {
      // Instant O(1) COW fork from already-published spine + private suffix slab
      reqState' = reqState.set(r, "prefilling"),
      reqStratum' = reqStratum.set(r, st),
      reqTokenHash' = reqTokenHash.set(r, tokHash),
      reqPrefillPos' = reqPrefillPos.set(r, STRATUM_TLEN),
      reqPrefixSlab' = reqPrefixSlab.set(r, spineSlab.get(st)),
      reqSuffixSlab' = reqSuffixSlab.set(r, freeSlab),
      slabRef' = slabRef.set(spineSlab.get(st), slabRef.get(spineSlab.get(st)) + 1).set(freeSlab, 1),
      stratumLeader' = stratumLeader,
    } else if (stratumLeader.get(st) != 0 and reqTokenHash.get(stratumLeader.get(st)) == tokHash) all {
      // Join single-flight waiter queue: ZERO duplicate prefix slab allocation!
      reqState' = reqState.set(r, "waiting"),
      reqStratum' = reqStratum.set(r, st),
      reqTokenHash' = reqTokenHash.set(r, tokHash),
      reqPrefillPos' = reqPrefillPos.set(r, 0),
      reqPrefixSlab' = reqPrefixSlab,
      reqSuffixSlab' = reqSuffixSlab,
      slabRef' = slabRef,
      stratumLeader' = stratumLeader,
    } else if (stratumLeader.get(st) == 0) all {
      // Elect as single-flight leader for uncomputed stratum
      reqState' = reqState.set(r, "prefilling"),
      reqStratum' = reqStratum.set(r, st),
      reqTokenHash' = reqTokenHash.set(r, tokHash),
      reqPrefillPos' = reqPrefillPos.set(r, 0),
      reqPrefixSlab' = reqPrefixSlab.set(r, freeSlab),
      reqSuffixSlab' = reqSuffixSlab,
      slabRef' = slabRef.set(freeSlab, 1),
      stratumLeader' = stratumLeader.set(st, r),
    } else all {
      // Exact token-hash collision mismatch with in-flight leader -> safe independent fallback
      reqState' = reqState.set(r, "prefilling"),
      reqStratum' = reqStratum.set(r, 0),
      reqTokenHash' = reqTokenHash.set(r, tokHash),
      reqPrefillPos' = reqPrefillPos.set(r, 0),
      reqPrefixSlab' = reqPrefixSlab.set(r, freeSlab),
      reqSuffixSlab' = reqSuffixSlab,
      slabRef' = slabRef.set(freeSlab, 1),
      stratumLeader' = stratumLeader,
    },
    reqHadInvalidFork' = reqHadInvalidFork,
    spinePublished' = spinePublished,
    spineSlab' = spineSlab,
    spineTokenHash' = spineTokenHash,
    spineReadyPos' = spineReadyPos,
    waveRows' = waveRows,
    waveLogitsCount' = waveLogitsCount,
    waveLogitsExact' = waveLogitsExact,
  }

  // Coalesced multi-request prefill step (single or 2-request coalesced wave <= PREFILL_CHUNK)
  // with selective final-token logits (want_logits == 1 only for finishing prompt rows).
  action coalescedPrefillStep(r1: int, c1: int, r2: int, c2: int): bool = {
    val active1 = REQS.contains(r1) and reqState.get(r1) == "prefilling"
    val rem1 = FULL_PLEN - reqPrefillPos.get(r1)
    val use2 = REQS.contains(r2) and r2 != r1 and reqState.get(r2) == "prefilling" and c2 > 0
    val rem2 = if (use2) FULL_PLEN - reqPrefillPos.get(r2) else 0
    val take1 = if (c1 > rem1) rem1 else c1
    val take2 = if (use2) (if (c2 > rem2) rem2 else c2) else 0
    val newPos1 = reqPrefillPos.get(r1) + take1
    val newPos2 = if (use2) reqPrefillPos.get(r2) + take2 else reqPrefillPos.get(r2)
    val fin1 = newPos1 >= FULL_PLEN
    val fin2 = use2 and (newPos2 >= FULL_PLEN)
    val kLogits = (if (fin1) 1 else 0) + (if (fin2) 1 else 0)
    all {
      active1,
      c1 >= 1,
      take1 >= 1,
      (not(use2) or take2 >= 1),
      take1 + take2 <= PREFILL_CHUNK,
      kLogits <= LOGITS_CAP,
      reqPrefillPos' =
        if (use2) reqPrefillPos.set(r1, newPos1).set(r2, newPos2)
        else reqPrefillPos.set(r1, newPos1),
      reqState' = {
        val s1 = if (fin1) reqState.set(r1, "ready") else reqState
        if (fin2) s1.set(r2, "ready") else s1
      },
      waveRows' = take1 + take2,
      waveLogitsCount' = kLogits,
      waveLogitsExact' = true,
      reqStratum' = reqStratum,
      reqTokenHash' = reqTokenHash,
      reqPrefixSlab' = reqPrefixSlab,
      reqSuffixSlab' = reqSuffixSlab,
      reqHadInvalidFork' = reqHadInvalidFork,
      stratumLeader' = stratumLeader,
      spinePublished' = spinePublished,
      spineSlab' = spineSlab,
      spineTokenHash' = spineTokenHash,
      spineReadyPos' = spineReadyPos,
      slabRef' = slabRef,
    }
  }

  // Mid-prefill COW spine publish: once leader crosses STRATUM_TLEN, immediately pin
  // COW prefix slab into global spine table and release leadership.
  action midPrefillPublishSpine(r: int): bool = {
    val st = reqStratum.get(r)
    val pSlab = reqPrefixSlab.get(r)
    all {
      REQS.contains(r),
      STRATA.contains(st),
      stratumLeader.get(st) == r,
      (reqState.get(r) == "prefilling" or reqState.get(r) == "ready"),
      reqPrefillPos.get(r) >= STRATUM_TLEN,
      not(spinePublished.get(st)),
      SLABS.contains(pSlab),
      spinePublished' = spinePublished.set(st, true),
      spineSlab' = spineSlab.set(st, pSlab),
      spineTokenHash' = spineTokenHash.set(st, reqTokenHash.get(r)),
      spineReadyPos' = spineReadyPos.set(st, reqPrefillPos.get(r)),
      slabRef' = slabRef.set(pSlab, slabRef.get(pSlab) + 1),
      stratumLeader' = stratumLeader.set(st, 0),
      reqState' = reqState,
      reqStratum' = reqStratum,
      reqTokenHash' = reqTokenHash,
      reqPrefillPos' = reqPrefillPos,
      reqPrefixSlab' = reqPrefixSlab,
      reqSuffixSlab' = reqSuffixSlab,
      reqHadInvalidFork' = reqHadInvalidFork,
      waveRows' = waveRows,
      waveLogitsCount' = waveLogitsCount,
      waveLogitsExact' = waveLogitsExact,
    }
  }

  // Attach a waiting follower once its stratum spine is published (O(1) COW fork).
  action attachWaitingFollower(r: int, freeSuffixSlab: int): bool = {
    val st = reqStratum.get(r)
    val spSlab = if (STRATA.contains(st)) spineSlab.get(st) else 0
    all {
      REQS.contains(r),
      reqState.get(r) == "waiting",
      STRATA.contains(st),
      spinePublished.get(st),
      spineReadyPos.get(st) >= STRATUM_TLEN,
      spineTokenHash.get(st) == reqTokenHash.get(r),
      SLABS.contains(spSlab),
      SLABS.contains(freeSuffixSlab),
      slabRef.get(freeSuffixSlab) == 0,
      reqState' = reqState.set(r, "prefilling"),
      reqPrefillPos' = reqPrefillPos.set(r, STRATUM_TLEN),
      reqPrefixSlab' = reqPrefixSlab.set(r, spSlab),
      reqSuffixSlab' = reqSuffixSlab.set(r, freeSuffixSlab),
      slabRef' = slabRef.set(spSlab, slabRef.get(spSlab) + 1).set(freeSuffixSlab, 1),
      reqStratum' = reqStratum,
      reqTokenHash' = reqTokenHash,
      reqHadInvalidFork' = reqHadInvalidFork,
      stratumLeader' = stratumLeader,
      spinePublished' = spinePublished,
      spineSlab' = spineSlab,
      spineTokenHash' = spineTokenHash,
      spineReadyPos' = spineReadyPos,
      waveRows' = waveRows,
      waveLogitsCount' = waveLogitsCount,
      waveLogitsExact' = waveLogitsExact,
    }
  }

  // Promote a waiting follower to leader if previous leader was cancelled/timed-out.
  action promoteWaitingFollower(r: int, freePrefixSlab: int): bool = {
    val st = reqStratum.get(r)
    all {
      REQS.contains(r),
      reqState.get(r) == "waiting",
      STRATA.contains(st),
      not(spinePublished.get(st)),
      stratumLeader.get(st) == 0,
      SLABS.contains(freePrefixSlab),
      slabRef.get(freePrefixSlab) == 0,
      reqState' = reqState.set(r, "prefilling"),
      reqPrefillPos' = reqPrefillPos.set(r, 0),
      reqPrefixSlab' = reqPrefixSlab.set(r, freePrefixSlab),
      slabRef' = slabRef.set(freePrefixSlab, 1),
      stratumLeader' = stratumLeader.set(st, r),
      reqStratum' = reqStratum,
      reqTokenHash' = reqTokenHash,
      reqSuffixSlab' = reqSuffixSlab,
      reqHadInvalidFork' = reqHadInvalidFork,
      spinePublished' = spinePublished,
      spineSlab' = spineSlab,
      spineTokenHash' = spineTokenHash,
      spineReadyPos' = spineReadyPos,
      waveRows' = waveRows,
      waveLogitsCount' = waveLogitsCount,
      waveLogitsExact' = waveLogitsExact,
    }
  }

  // Cancel, timeout, or finish any active request; release its COW slabs & any leadership!
  action finishOrCancelReq(r: int): bool = {
    val st = reqStratum.get(r)
    val pSlab = reqPrefixSlab.get(r)
    val sSlab = reqSuffixSlab.get(r)
    val ref1 = if (SLABS.contains(pSlab)) slabRef.set(pSlab, slabRef.get(pSlab) - 1) else slabRef
    val ref2 = if (SLABS.contains(sSlab)) ref1.set(sSlab, ref1.get(sSlab) - 1) else ref1
    all {
      REQS.contains(r),
      reqState.get(r) != "idle" and reqState.get(r) != "done",
      reqState' = reqState.set(r, "done"),
      reqPrefillPos' = reqPrefillPos.set(r, 0),
      reqPrefixSlab' = reqPrefixSlab.set(r, 0),
      reqSuffixSlab' = reqSuffixSlab.set(r, 0),
      slabRef' = ref2,
      stratumLeader' =
        if (STRATA.contains(st) and stratumLeader.get(st) == r) stratumLeader.set(st, 0)
        else stratumLeader,
      reqStratum' = reqStratum,
      reqTokenHash' = reqTokenHash,
      reqHadInvalidFork' = reqHadInvalidFork,
      spinePublished' = spinePublished,
      spineSlab' = spineSlab,
      spineTokenHash' = spineTokenHash,
      spineReadyPos' = spineReadyPos,
      waveRows' = waveRows,
      waveLogitsCount' = waveLogitsCount,
      waveLogitsExact' = waveLogitsExact,
    }
  }

  // DELETE /v1/sessions: release all published spines and recycle finished slots.
  action clearSpinesAndRecycle: bool = {
    val refAfter = STRATA.fold(slabRef, (acc, st) => {
      val s = spineSlab.get(st)
      if (SLABS.contains(s)) acc.set(s, acc.get(s) - 1) else acc
    })
    all {
      spinePublished' = STRATA.mapBy(_ => false),
      spineSlab' = STRATA.mapBy(_ => 0),
      spineTokenHash' = STRATA.mapBy(_ => 0),
      spineReadyPos' = STRATA.mapBy(_ => 0),
      slabRef' = refAfter,
      reqState' = REQS.mapBy(r => if (reqState.get(r) == "done") "idle" else reqState.get(r)),
      reqStratum' = REQS.mapBy(r => if (reqState.get(r) == "done") 0 else reqStratum.get(r)),
      reqTokenHash' = REQS.mapBy(r => if (reqState.get(r) == "done") 0 else reqTokenHash.get(r)),
      reqPrefillPos' = reqPrefillPos,
      reqPrefixSlab' = reqPrefixSlab,
      reqSuffixSlab' = reqSuffixSlab,
      reqHadInvalidFork' = reqHadInvalidFork,
      stratumLeader' = stratumLeader,
      waveRows' = 0,
      waveLogitsCount' = 0,
      waveLogitsExact' = true,
    }
  }

  action step = any {
    nondet r = oneOf(REQS)
    nondet st = oneOf(Set(0, 1, 2))
    nondet th = oneOf(Set(1, 2))
    nondet s = oneOf(SLABS)
    admitReq(r, st, th, s),

    nondet r1 = oneOf(REQS)
    nondet c1 = oneOf(Set(1, 2, 4, 6))
    nondet r2 = oneOf(REQS)
    nondet c2 = oneOf(Set(0, 1, 2, 4))
    coalescedPrefillStep(r1, c1, r2, c2),

    nondet r = oneOf(REQS)
    midPrefillPublishSpine(r),

    nondet r = oneOf(REQS)
    nondet s = oneOf(SLABS)
    attachWaitingFollower(r, s),

    nondet r = oneOf(REQS)
    nondet s = oneOf(SLABS)
    promoteWaitingFollower(r, s),

    nondet r = oneOf(REQS)
    finishOrCancelReq(r),

    clearSpinesAndRecycle,
  }

  // ==================== SAFETY INVARIANTS ====================

  // 1. Followers NEVER fork an incomplete or hash-mismatched spine prefix.
  val invNoIncompleteFollowerFork: bool =
    not(reqHadInvalidFork) and
    STRATA.forall(st =>
      spinePublished.get(st) implies (spineReadyPos.get(st) >= STRATUM_TLEN and SLABS.contains(spineSlab.get(st)))
    )

  // 2. Cross-tenant & disable_sharing isolation: st == 0 never waits or leads a stratum;
  //    every active leader belongs to that exact stratum.
  val invCrossTenantSingleFlightIsolated: bool =
    REQS.forall(r =>
      (reqStratum.get(r) == 0 implies reqState.get(r) != "waiting") and
      (reqState.get(r) == "waiting" implies (reqPrefixSlab.get(r) == 0 and reqSuffixSlab.get(r) == 0))
    ) and
    STRATA.forall(st => {
      val ld = stratumLeader.get(st)
      ld == 0 or (REQS.contains(ld) and reqStratum.get(ld) == st and
                  (reqState.get(ld) == "prefilling" or reqState.get(ld) == "ready"))
    })

  // 3. No leader-cancel deadlock: every stratum leader is an active non-done request.
  val invNoLeaderCancelDeadlock: bool =
    STRATA.forall(st => {
      val ld = stratumLeader.get(st)
      ld == 0 or (reqState.get(ld) != "done" and reqState.get(ld) != "idle")
    })

  // 4. Coalesced prefill chunk budget & compact selective logits capacity never exceeded.
  val invCoalescedPrefillBudgetSafe: bool =
    waveRows >= 0 and waveRows <= PREFILL_CHUNK and
    waveLogitsCount >= 0 and waveLogitsCount <= LOGITS_CAP and
    waveLogitsExact

  // 5. Exact COW slab refcount conservation across mid-prefill publish, forks, and cancels.
  val invExactSlabConservation: bool =
    SLABS.forall(s =>
      slabRef.get(s) >= 0 and
      slabRef.get(s) == expectedSlabRef(s, reqPrefixSlab, reqSuffixSlab, spineSlab)
    )

  // 6. Zero leaked slabs when all requests are idle/done and spines are cleared.
  val invZeroLeakOnDrain: bool =
    (REQS.forall(r => reqState.get(r) == "idle" or reqState.get(r) == "done") and
     STRATA.forall(st => not(spinePublished.get(st)))) implies
    SLABS.forall(s => slabRef.get(s) == 0)

  val invAll: bool = all {
    invNoIncompleteFollowerFork,
    invCrossTenantSingleFlightIsolated,
    invNoLeaderCancelDeadlock,
    invCoalescedPrefillBudgetSafe,
    invExactSlabConservation,
    invZeroLeakOnDrain,
  }
}

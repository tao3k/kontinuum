// SPDX-License-Identifier: Apache-2.0 OR MIT
// Copyright (c) 2026 Kontinuum Contributors
//
// Bounded concurrency model & surgical negative mutants for:
//   1. Exact CAS return-value comparison (`fx=` / `eq?`) vs raw Scheme truthiness
//      (covering fixnum credit over-commit, `#f`-init eviction hook drop, and
//      struct/list lost updates);
//   2. Unified single-CAS generational handle pool vs split `slot-gens` TOCTOU
//      double-release;
//   3. Bounded lock-free CAS federated inbox + single-shot `atomic-box-swap!` drain;
//   4. Monotonic CAS-max update for `best-bps` across concurrent publish/admit.
//
// Unbounded algebraic & C4-MOP proofs live disjointly in Lean 4
// (`CasReturnValueAndRuntimeSpinlockFreeSafety.lean`).

module cas_return_value_runtime_positive {
  pure val WORKERS   : int = 3
  pure val MAX_CRED  : int = 2
  pure val POOL_CAP  : int = 2
  pure val INBOX_CAP : int = 2

  // 1. RDMA credit CAS state
  var credRem     : int
  var credAcq     : int
  var credObs     : int -> int // per-worker staged read before CAS (-1 = idle)

  // 2. `#f`-sentinel eviction-hook registration (`0` = #f, `1` = breakerA, `2` = breakerB)
  var hookSlot    : int
  var hookRegCnt  : int
  var hookObs     : int -> int // per-worker staged read (-1 = idle)

  // 3. Unified single-CAS generational handle pool (slot 0..POOL_CAP-1)
  var poolNext    : int
  var poolFreeCnt : int
  var poolLive    : int
  var poolGen     : int
  var poolSlotGen : int -> int
  var poolDupFree : int
  var heldTokSid  : int -> int // -1 = none
  var heldTokGen  : int -> int

  // 4. Bounded lock-free CAS inbox + single-shot atomic-swap drain
  var inboxLen    : int
  var inboxEnq    : int
  var inboxDrop   : int
  var inboxDrain  : int
  var inboxObs    : int -> int // staged len for enqueue (-1 = idle)

  // 5. Monotonic `best-bps` CAS-max state
  var bestBps     : int
  var bestBpsPeak : int

  action init = all {
    credRem'     = MAX_CRED,
    credAcq'     = 0,
    credObs'     = Map(0 -> -1, 1 -> -1, 2 -> -1),
    hookSlot'    = 0,
    hookRegCnt'  = 0,
    hookObs'     = Map(0 -> -1, 1 -> -1, 2 -> -1),
    poolNext'    = 0,
    poolFreeCnt' = 0,
    poolLive'    = 0,
    poolGen'     = 1,
    poolSlotGen' = Map(0 -> 0, 1 -> 0),
    poolDupFree' = 0,
    heldTokSid'  = Map(0 -> -1, 1 -> -1, 2 -> -1),
    heldTokGen'  = Map(0 -> 0, 1 -> 0, 2 -> 0),
    inboxLen'    = 0,
    inboxEnq'    = 0,
    inboxDrop'   = 0,
    inboxDrain'  = 0,
    inboxObs'    = Map(0 -> -1, 1 -> -1, 2 -> -1),
    bestBps'     = 10000,
    bestBpsPeak' = 10000,
  }

  // --- Credit CAS (read then `fx=`-checked CAS) ---
  action credRead(w: int): bool = all {
    credObs.get(w) == -1,
    credRem > 0,
    credObs' = credObs.set(w, credRem),
    credRem' = credRem, credAcq' = credAcq,
    hookSlot' = hookSlot, hookRegCnt' = hookRegCnt, hookObs' = hookObs,
    poolNext' = poolNext, poolFreeCnt' = poolFreeCnt, poolLive' = poolLive,
    poolGen' = poolGen, poolSlotGen' = poolSlotGen, poolDupFree' = poolDupFree,
    heldTokSid' = heldTokSid, heldTokGen' = heldTokGen,
    inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrop' = inboxDrop,
    inboxDrain' = inboxDrain, inboxObs' = inboxObs,
    bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
  }

  action credCasCommit(w: int): bool = {
    val obs = credObs.get(w)
    val ok = (credRem == obs)
    all {
      obs > 0,
      credObs' = credObs.set(w, -1),
      credRem' = if (ok) obs - 1 else credRem,
      credAcq' = if (ok) credAcq + 1 else credAcq,
      hookSlot' = hookSlot, hookRegCnt' = hookRegCnt, hookObs' = hookObs,
      poolNext' = poolNext, poolFreeCnt' = poolFreeCnt, poolLive' = poolLive,
      poolGen' = poolGen, poolSlotGen' = poolSlotGen, poolDupFree' = poolDupFree,
      heldTokSid' = heldTokSid, heldTokGen' = heldTokGen,
      inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrop' = inboxDrop,
      inboxDrain' = inboxDrain, inboxObs' = inboxObs,
      bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
    }
  }

  // --- `#f`-sentinel eviction-hook registration (`eq?`-checked CAS) ---
  action hookRead(w: int): bool = all {
    hookObs.get(w) == -1,
    hookSlot == 0,
    hookObs' = hookObs.set(w, hookSlot),
    hookSlot' = hookSlot, hookRegCnt' = hookRegCnt,
    credRem' = credRem, credAcq' = credAcq, credObs' = credObs,
    poolNext' = poolNext, poolFreeCnt' = poolFreeCnt, poolLive' = poolLive,
    poolGen' = poolGen, poolSlotGen' = poolSlotGen, poolDupFree' = poolDupFree,
    heldTokSid' = heldTokSid, heldTokGen' = heldTokGen,
    inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrop' = inboxDrop,
    inboxDrain' = inboxDrain, inboxObs' = inboxObs,
    bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
  }

  action hookCasRegister(w: int): bool = {
    val obs = hookObs.get(w)
    val ok = (hookSlot == obs) // exact `(eq? prev old-cb)`, succeeds when both are `0` (`#f`)
    all {
      obs != -1,
      hookObs' = hookObs.set(w, -1),
      hookSlot' = if (ok) 1 else hookSlot,
      hookRegCnt' = if (ok) hookRegCnt + 1 else hookRegCnt,
      credRem' = credRem, credAcq' = credAcq, credObs' = credObs,
      poolNext' = poolNext, poolFreeCnt' = poolFreeCnt, poolLive' = poolLive,
      poolGen' = poolGen, poolSlotGen' = poolSlotGen, poolDupFree' = poolDupFree,
      heldTokSid' = heldTokSid, heldTokGen' = heldTokGen,
      inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrop' = inboxDrop,
      inboxDrain' = inboxDrain, inboxObs' = inboxObs,
      bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
    }
  }

  // --- Unified single-CAS generational pool acquire / concurrent release ---
  action poolAcquire(w: int): bool = {
    val sid = poolNext
    val ng  = poolGen + 1
    all {
      heldTokSid.get(w) == -1,
      poolNext < POOL_CAP,
      poolNext' = poolNext + 1,
      poolLive' = poolLive + 1,
      poolGen'  = ng,
      poolSlotGen' = poolSlotGen.set(sid, ng),
      // Duplicate token handle to worker 2 too so concurrent double-release is exercised!
      heldTokSid' = heldTokSid.set(w, sid).set(2, sid),
      heldTokGen' = heldTokGen.set(w, ng).set(2, ng),
      poolFreeCnt' = poolFreeCnt, poolDupFree' = poolDupFree,
      credRem' = credRem, credAcq' = credAcq, credObs' = credObs,
      hookSlot' = hookSlot, hookRegCnt' = hookRegCnt, hookObs' = hookObs,
      inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrop' = inboxDrop,
      inboxDrain' = inboxDrain, inboxObs' = inboxObs,
      bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
    }
  }

  action poolRelease(w: int): bool = {
    val sid  = heldTokSid.get(w)
    val tgen = heldTokGen.get(w)
    val ok   = (sid >= 0 and poolSlotGen.get(sid) == tgen and poolLive > 0)
    val ng   = poolGen + 1
    all {
      sid >= 0,
      poolFreeCnt' = if (ok) poolFreeCnt + 1 else poolFreeCnt,
      poolLive'    = if (ok) poolLive - 1 else poolLive,
      poolGen'     = if (ok) ng else poolGen,
      poolSlotGen' = if (ok) poolSlotGen.set(sid, ng) else poolSlotGen,
      poolDupFree' = poolDupFree,
      heldTokSid'  = heldTokSid.set(w, -1),
      heldTokGen'  = heldTokGen.set(w, 0),
      poolNext' = poolNext,
      credRem' = credRem, credAcq' = credAcq, credObs' = credObs,
      hookSlot' = hookSlot, hookRegCnt' = hookRegCnt, hookObs' = hookObs,
      inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrop' = inboxDrop,
      inboxDrain' = inboxDrain, inboxObs' = inboxObs,
      bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
    }
  }

  // --- Bounded lock-free CAS inbox enqueue + single-shot swap drain ---
  action inboxReadLen(w: int): bool = all {
    inboxObs.get(w) == -1,
    inboxObs' = inboxObs.set(w, inboxLen),
    inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrop' = inboxDrop, inboxDrain' = inboxDrain,
    credRem' = credRem, credAcq' = credAcq, credObs' = credObs,
    hookSlot' = hookSlot, hookRegCnt' = hookRegCnt, hookObs' = hookObs,
    poolNext' = poolNext, poolFreeCnt' = poolFreeCnt, poolLive' = poolLive,
    poolGen' = poolGen, poolSlotGen' = poolSlotGen, poolDupFree' = poolDupFree,
    heldTokSid' = heldTokSid, heldTokGen' = heldTokGen,
    bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
  }

  action inboxCasEnq(w: int): bool = {
    val obs = inboxObs.get(w)
    val full = (obs >= INBOX_CAP)
    val ok = (not(full) and inboxLen == obs)
    all {
      obs >= 0,
      inboxObs'  = inboxObs.set(w, -1),
      inboxLen'  = if (ok) obs + 1 else inboxLen,
      inboxEnq'  = if (ok) inboxEnq + 1 else inboxEnq,
      inboxDrop' = if (full) inboxDrop + 1 else inboxDrop,
      inboxDrain' = inboxDrain,
      credRem' = credRem, credAcq' = credAcq, credObs' = credObs,
      hookSlot' = hookSlot, hookRegCnt' = hookRegCnt, hookObs' = hookObs,
      poolNext' = poolNext, poolFreeCnt' = poolFreeCnt, poolLive' = poolLive,
      poolGen' = poolGen, poolSlotGen' = poolSlotGen, poolDupFree' = poolDupFree,
      heldTokSid' = heldTokSid, heldTokGen' = heldTokGen,
      bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
    }
  }

  action inboxSwapDrain: bool = all {
    inboxLen > 0,
    inboxDrain' = inboxDrain + inboxLen,
    inboxLen'   = 0,
    inboxEnq' = inboxEnq, inboxDrop' = inboxDrop, inboxObs' = inboxObs,
    credRem' = credRem, credAcq' = credAcq, credObs' = credObs,
    hookSlot' = hookSlot, hookRegCnt' = hookRegCnt, hookObs' = hookObs,
    poolNext' = poolNext, poolFreeCnt' = poolFreeCnt, poolLive' = poolLive,
    poolGen' = poolGen, poolSlotGen' = poolSlotGen, poolDupFree' = poolDupFree,
    heldTokSid' = heldTokSid, heldTokGen' = heldTokGen,
    bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
  }

  // --- Monotonic `best-bps` CAS-max ---
  action bestBpsCasMax(cand: int): bool = {
    val nxt = if (cand > bestBps) cand else bestBps
    all {
      bestBps' = nxt,
      bestBpsPeak' = if (nxt > bestBpsPeak) nxt else bestBpsPeak,
      credRem' = credRem, credAcq' = credAcq, credObs' = credObs,
      hookSlot' = hookSlot, hookRegCnt' = hookRegCnt, hookObs' = hookObs,
      poolNext' = poolNext, poolFreeCnt' = poolFreeCnt, poolLive' = poolLive,
      poolGen' = poolGen, poolSlotGen' = poolSlotGen, poolDupFree' = poolDupFree,
      heldTokSid' = heldTokSid, heldTokGen' = heldTokGen,
      inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrop' = inboxDrop,
      inboxDrain' = inboxDrain, inboxObs' = inboxObs,
    }
  }

  action step = any {
    nondet w = oneOf(Set(0, 1))
    credRead(w),
    nondet w = oneOf(Set(0, 1))
    credCasCommit(w),
    nondet w = oneOf(Set(0, 1))
    hookRead(w),
    nondet w = oneOf(Set(0, 1))
    hookCasRegister(w),
    nondet w = oneOf(Set(0, 1))
    poolAcquire(w),
    nondet w = oneOf(Set(0, 1, 2))
    poolRelease(w),
    nondet w = oneOf(Set(0, 1))
    inboxReadLen(w),
    nondet w = oneOf(Set(0, 1))
    inboxCasEnq(w),
    inboxSwapDrain,
    nondet cand = oneOf(Set(10500, 11800, 12500))
    bestBpsCasMax(cand),
  }

  // --- Safety Invariants ---
  val invCreditConservation: bool = credRem >= 0 and credRem + credAcq == MAX_CRED
  val invNoOverCommit: bool       = credAcq <= MAX_CRED
  val invEvictHookCoherence: bool = (hookSlot == 0 and hookRegCnt == 0) or (hookSlot == 1 and hookRegCnt == 1)
  val invPoolLiveConservation: bool = poolLive + poolFreeCnt == poolNext and poolLive >= 0
  val invNoDoubleRelease: bool    = poolDupFree == 0
  val invInboxBounded: bool       = inboxLen >= 0 and inboxLen <= INBOX_CAP
  val invInboxConservation: bool  = inboxDrain + inboxLen == inboxEnq
  val invBestBpsMonotonic: bool   = bestBps >= bestBpsPeak

  val invAll: bool =
    invCreditConservation and invNoOverCommit and invEvictHookCoherence and
    invPoolLiveConservation and invNoDoubleRelease and
    invInboxBounded and invInboxConservation and invBestBpsMonotonic

  run positiveEndToEndTest =
    init
      .then(credRead(0))
      .then(credRead(1))
      .then(credCasCommit(0))
      .then(credCasCommit(1))
      .then(hookRead(0))
      .then(hookRead(1))
      .then(hookCasRegister(0))
      .then(hookCasRegister(1))
      .then(poolAcquire(0))
      .then(poolRelease(0))
      .then(poolRelease(2))
      .then(inboxReadLen(0))
      .then(inboxCasEnq(0))
      .then(inboxSwapDrain)
      .then(bestBpsCasMax(12500))
      .then(bestBpsCasMax(10500))
      .then(all {
        assert(invAll),
        credRem' = credRem, credAcq' = credAcq, credObs' = credObs,
        hookSlot' = hookSlot, hookRegCnt' = hookRegCnt, hookObs' = hookObs,
        poolNext' = poolNext, poolFreeCnt' = poolFreeCnt, poolLive' = poolLive,
        poolGen' = poolGen, poolSlotGen' = poolSlotGen, poolDupFree' = poolDupFree,
        heldTokSid' = heldTokSid, heldTokGen' = heldTokGen,
        inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrop' = inboxDrop,
        inboxDrain' = inboxDrain, inboxObs' = inboxObs,
        bestBps' = bestBps, bestBpsPeak' = bestBpsPeak,
      })
}

// ============================================================================
// Surgical Negative Mutants (6/6 must be caught with [violation])
// ============================================================================

// Mutant 1: `thought-graph-cxl-rdma-ring.ss:301` bug — fixnum CAS return treated
// as Scheme truthy (`#t`), allowing concurrent threads to over-commit credits!
module neg1_raw_bool_fixnum_cas_credit_overspend {
  pure val MAX_CRED : int = 1
  var credRem : int
  var credAcq : int
  var obs0    : int
  var obs1    : int

  action init = all { credRem' = MAX_CRED, credAcq' = 0, obs0' = -1, obs1' = -1 }

  action read0 = all { obs0 == -1, credRem > 0, obs0' = credRem, credRem' = credRem, credAcq' = credAcq, obs1' = obs1 }
  action read1 = all { obs1 == -1, credRem > 0, obs1' = credRem, credRem' = credRem, credAcq' = credAcq, obs0' = obs0 }

  // BUG: treats fixnum return from CAS as truthy even when `credRem != obs`!
  action casBug0 = all {
    obs0 > 0,
    credRem' = if (credRem == obs0) obs0 - 1 else credRem,
    credAcq' = credAcq + 1, // ALWAYS increments because fixnum is truthy!
    obs0' = -1, obs1' = obs1,
  }
  action casBug1 = all {
    obs1 > 0,
    credRem' = if (credRem == obs1) obs1 - 1 else credRem,
    credAcq' = credAcq + 1,
    obs1' = -1, obs0' = obs0,
  }

  action step = any { read0, read1, casBug0, casBug1 }
  val invNoOverCommit: bool = credAcq <= MAX_CRED
}

// Mutant 2: `device-graph-span-bridge.ss:136` bug — `#f`-init CAS succeeds and
// returns `#f`, so `(when (atomic-box-compare-and-swap! ... #f cb) ...)` skips hook!
module neg2_raw_bool_false_init_hook_drop {
  var hookSlot   : int // 0 = #f, 1 = breaker
  var hookRegCnt : int

  action init = all { hookSlot' = 0, hookRegCnt' = 0 }

  // BUG: CAS(#f -> breaker) updates slot to 1, returns #f (falsy), skips registration!
  action registerBug = all {
    hookSlot == 0,
    hookSlot' = 1,
    hookRegCnt' = hookRegCnt, // skipped because `prev = #f` is falsy!
  }

  action step = registerBug
  val invEvictHookCoherence: bool = (hookSlot == 0 and hookRegCnt == 0) or (hookSlot == 1 and hookRegCnt == 1)
}

// Mutant 3: `tier-block-pool` / `lockfree-arena-directory` / `wire-guard` bug —
// struct/list CAS failure returns truthy `actual`, skipping retry and clobbering counters!
module neg3_raw_bool_struct_cas_lost_update {
  var actualLen  : int
  var liveCount  : int
  var obs0       : int
  var obs1       : int

  action init = all { actualLen' = 0, liveCount' = 0, obs0' = -1, obs1' = -1 }

  action read0 = all { obs0 == -1, obs0' = actualLen, actualLen' = actualLen, liveCount' = liveCount, obs1' = obs1 }
  action read1 = all { obs1 == -1, obs1' = actualLen, actualLen' = actualLen, liveCount' = liveCount, obs0' = obs0 }

  // BUG: CAS only mutates `actualLen` on match, but `liveCount` ALWAYS increments!
  action regBug0 = all {
    obs0 >= 0,
    actualLen' = if (actualLen == obs0) obs0 + 1 else actualLen,
    liveCount' = liveCount + 1,
    obs0' = -1, obs1' = obs1,
  }
  action regBug1 = all {
    obs1 >= 0,
    actualLen' = if (actualLen == obs1) obs1 + 1 else actualLen,
    liveCount' = liveCount + 1,
    obs1' = -1, obs0' = obs0,
  }

  action step = any { read0, read1, regBug0, regBug1 }
  val invCountMatchesLen: bool = actualLen == liveCount
}

// Mutant 4: `execution-residency-governor.ss:383-404` bug — checking `slot-gens`
// outside `state-b` CAS allows concurrent double-release of the same token!
module neg4_toctou_split_slot_gen_double_release {
  var slotGen    : int
  var poolLive   : int
  var poolFree   : int
  var passedChk0 : bool
  var passedChk1 : bool

  action init = all {
    slotGen' = 2, poolLive' = 1, poolFree' = 0,
    passedChk0' = false, passedChk1' = false,
  }

  // Both workers pass the outside `slotGen == 2` check before either updates it!
  action checkOutside0 = all { not(passedChk0), slotGen == 2, passedChk0' = true, slotGen' = slotGen, poolLive' = poolLive, poolFree' = poolFree, passedChk1' = passedChk1 }
  action checkOutside1 = all { not(passedChk1), slotGen == 2, passedChk1' = true, slotGen' = slotGen, poolLive' = poolLive, poolFree' = poolFree, passedChk0' = passedChk0 }

  action commitFree0 = all { passedChk0, passedChk0' = false, poolFree' = poolFree + 1, poolLive' = if (poolLive > 0) poolLive - 1 else 0, slotGen' = slotGen + 1, passedChk1' = passedChk1 }
  action commitFree1 = all { passedChk1, passedChk1' = false, poolFree' = poolFree + 1, poolLive' = if (poolLive > 0) poolLive - 1 else 0, slotGen' = slotGen + 1, passedChk0' = passedChk0 }

  action step = any { checkOutside0, checkOutside1, commitFree0, commitFree1 }
  val invPoolConservation: bool = poolLive + poolFree == 1
}

// Mutant 5: non-atomic read-then-clear drain drops an interleaved enqueue!
module neg5_inbox_non_atomic_read_then_clear_loss {
  var inboxLen   : int
  var inboxEnq   : int
  var inboxDrain : int
  var drainerSnap : int

  action init = all { inboxLen' = 1, inboxEnq' = 1, inboxDrain' = 0, drainerSnap' = -1 }

  action drainerRead = all { drainerSnap == -1, inboxLen > 0, drainerSnap' = inboxLen, inboxLen' = inboxLen, inboxEnq' = inboxEnq, inboxDrain' = inboxDrain }
  action concurrentEnq = all { inboxLen < 2, inboxLen' = inboxLen + 1, inboxEnq' = inboxEnq + 1, inboxDrain' = inboxDrain, drainerSnap' = drainerSnap }
  // BUG: blindly clears `inboxLen = 0`, wiping the concurrently enqueued item!
  action drainerClear = all { drainerSnap >= 0, inboxDrain' = inboxDrain + drainerSnap, inboxLen' = 0, drainerSnap' = -1, inboxEnq' = inboxEnq }

  action step = any { drainerRead, concurrentEnq, drainerClear }
  val invInboxConservation: bool = inboxDrain + inboxLen == inboxEnq
}

// Mutant 6: `gossip.ss:679-680` bug — non-atomic check-then-set on `best-bps-b`
// allows a stale lower speedup to overwrite a higher published speedup!
module neg6_best_bps_non_atomic_set_regression {
  var bestBps     : int
  var bestBpsPeak : int
  var w0Checked   : bool // checked 11200 > 10000 before w1 wrote 12500

  action init = all { bestBps' = 10000, bestBpsPeak' = 10000, w0Checked' = false }

  action w0Check = all { not(w0Checked), 11200 > bestBps, w0Checked' = true, bestBps' = bestBps, bestBpsPeak' = bestBpsPeak }
  action w1PublishHigh = all { bestBps' = 12500, bestBpsPeak' = 12500, w0Checked' = w0Checked }
  // BUG: blind `atomic-fxbox-set!` clobbers 12500 down to 11200!
  action w0BlindSet = all { w0Checked, w0Checked' = false, bestBps' = 11200, bestBpsPeak' = bestBpsPeak }

  action step = any { w0Check, w1PublishHigh, w0BlindSet }
  val invBestBpsMonotonic: bool = bestBps >= bestBpsPeak
}

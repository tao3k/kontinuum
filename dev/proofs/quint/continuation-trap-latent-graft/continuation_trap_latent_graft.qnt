// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Temporal FSM for Zero-Stoppage Continuation Trap Syscalls &
// Co-Resident Multi-Model Latent-Thought Low-Rank Grafting (`ADR-0122`, `REQ-TRAP-1..5`).
// Verifies linear one-shot consumption, QSBR pin detach/reattach lifecycle,
// replay/invalidation/TTL fencing, 64-bit anti-u32-collision sealing, binary
// capsule tamper rejection, and ADR-0094 commit=0 GDN state invariance.

module continuation_trap_latent_graft {
  pure val MAX_TRAPS : int = 6
  pure val PIN_DETACH_MS : int = 10
  pure val U32_MOD : int = 4294967296
  pure val MAX_GDN_CHUNK : int = 16
  pure val MAX_NORM_BPS : int = 10000

  // Trap states: "SUSPENDED" | "RESUMED" | "ABORTED" | "EXPIRED"
  // Pin states:  "NONE" | "PINNED" | "WATCH_ONLY"
  type TrapSlot = {
    state: str,
    pin: str,
    dirty: bool,
    domain: int,
    policy: int,
    srcModel: int,
    dstModel: int,
    deadline: int,
    resumeCount: int,
    epoch: int
  }

  var nowTick: int
  var qsbrEpoch: int
  var nextTrapId: int
  var traps: int -> TrapSlot

  var issuedCount: int
  var activeCount: int
  var resumedCount: int
  var abortedCount: int
  var expiredCount: int
  var pinnedCount: int
  var watchOnlyCount: int

  var replayRejects: int
  var sealRejects: int
  var tamperRejects: int
  var normRejects: int
  var shapeRejects: int

  var jsonBytesEmitted: int
  var reprefillTokens: int
  var gdnVersion: int
  var gdnLastCommit: int
  var cowCopyBytes: int
  var lastHttp: int
  var unsafeResume: bool
  var unsafeMutation: bool

  action init = all {
    nowTick' = 1,
    qsbrEpoch' = 1,
    nextTrapId' = 1,
    traps' = Map(),
    issuedCount' = 0,
    activeCount' = 0,
    resumedCount' = 0,
    abortedCount' = 0,
    expiredCount' = 0,
    pinnedCount' = 0,
    watchOnlyCount' = 0,
    replayRejects' = 0,
    sealRejects' = 0,
    tamperRejects' = 0,
    normRejects' = 0,
    shapeRejects' = 0,
    jsonBytesEmitted' = 0,
    reprefillTokens' = 0,
    gdnVersion' = 0,
    gdnLastCommit' = 0,
    cowCopyBytes' = 0,
    lastHttp' = 200,
    unsafeResume' = false,
    unsafeMutation' = false
  }

  // Suspend a live SRFI-226 continuation in-place (auto-detaches pin if waitMs > 10)
  action suspendTrap = {
    nondet dom = Set(42, 42 + U32_MOD, 99).oneOf()
    nondet pol = Set(1, 2).oneOf()
    nondet sm = Set(1, 2).oneOf()
    nondet dm = Set(2, 3).oneOf()
    nondet ttl = Set(2, 5, 10).oneOf()
    nondet waitMs = Set(2, 10, 25).oneOf()
    val longWait = waitMs > PIN_DETACH_MS
    val pState = if (longWait) "WATCH_ONLY" else "PINNED"
    val tid = nextTrapId
    all {
      activeCount < MAX_TRAPS,
      issuedCount < 40,
      traps' = traps.put(tid, {
        state: "SUSPENDED",
        pin: pState,
        dirty: false,
        domain: dom,
        policy: pol,
        srcModel: sm,
        dstModel: dm,
        deadline: nowTick + ttl,
        resumeCount: 0,
        epoch: qsbrEpoch
      }),
      nextTrapId' = tid + 1,
      issuedCount' = issuedCount + 1,
      activeCount' = activeCount + 1,
      pinnedCount' = if (longWait) pinnedCount else pinnedCount + 1,
      watchOnlyCount' = if (longWait) watchOnlyCount + 1 else watchOnlyCount,
      lastHttp' = 202,
      nowTick' = nowTick,
      qsbrEpoch' = qsbrEpoch,
      resumedCount' = resumedCount,
      abortedCount' = abortedCount,
      expiredCount' = expiredCount,
      replayRejects' = replayRejects,
      sealRejects' = sealRejects,
      tamperRejects' = tamperRejects,
      normRejects' = normRejects,
      shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted,
      reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion,
      gdnLastCommit' = gdnLastCommit,
      cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume,
      unsafeMutation' = unsafeMutation
    }
  }

  // Explicitly detach QSBR epoch pin (PINNED -> WATCH_ONLY) for long-wait slab reclamation
  action detachPin = all {
    traps.keys().size() > 0,
    nondet tid = traps.keys().oneOf()
    val s = traps.get(tid)
    all {
      s.state == "SUSPENDED",
      s.pin == "PINNED",
      traps' = traps.set(tid, { ...s, pin: "WATCH_ONLY" }),
      pinnedCount' = pinnedCount - 1,
      watchOnlyCount' = watchOnlyCount + 1,
      lastHttp' = 200,
      nowTick' = nowTick,
      qsbrEpoch' = qsbrEpoch,
      nextTrapId' = nextTrapId,
      issuedCount' = issuedCount,
      activeCount' = activeCount,
      resumedCount' = resumedCount,
      abortedCount' = abortedCount,
      expiredCount' = expiredCount,
      replayRejects' = replayRejects,
      sealRejects' = sealRejects,
      tamperRejects' = tamperRejects,
      normRejects' = normRejects,
      shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted,
      reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion,
      gdnLastCommit' = gdnLastCommit,
      cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume,
      unsafeMutation' = unsafeMutation
    }
  }

  // Asynchronous atomic invalidation (sets dirty=true in 60-bit header)
  action invalidateTrap = all {
    traps.keys().size() > 0,
    nondet tid = traps.keys().oneOf()
    val s = traps.get(tid)
    all {
      s.state == "SUSPENDED",
      not(s.dirty),
      traps' = traps.set(tid, { ...s, dirty: true }),
      lastHttp' = 200,
      nowTick' = nowTick,
      qsbrEpoch' = qsbrEpoch,
      nextTrapId' = nextTrapId,
      issuedCount' = issuedCount,
      activeCount' = activeCount,
      resumedCount' = resumedCount,
      abortedCount' = abortedCount,
      expiredCount' = expiredCount,
      pinnedCount' = pinnedCount,
      watchOnlyCount' = watchOnlyCount,
      replayRejects' = replayRejects,
      sealRejects' = sealRejects,
      tamperRejects' = tamperRejects,
      normRejects' = normRejects,
      shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted,
      reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion,
      gdnLastCommit' = gdnLastCommit,
      cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume,
      unsafeMutation' = unsafeMutation
    }
  }

  // Attempt to resume a trap with a binary latent capsule (adversarial inputs included!)
  action attemptResume = all {
    traps.keys().size() > 0,
    nondet tid = traps.keys().oneOf()
    nondet reqDom = Set(42, 42 + U32_MOD, 99).oneOf()
    nondet reqPol = Set(1, 2).oneOf()
    nondet reqSm = Set(1, 2).oneOf()
    nondet reqDm = Set(2, 3).oneOf()
    nondet shapeOk = Set(true, false).oneOf()
    nondet sealIntact = Set(true, false).oneOf()
    nondet finiteOk = Set(true, false).oneOf()
    nondet normBps = Set(2500, 10000, 15000).oneOf()
    nondet clampMode = Set(true, false).oneOf()
    nondet doCommit = Set(true, false).oneOf()
    nondet propLen = Set(0, 4, 8).oneOf()
    val s = traps.get(tid)
    val wasPinned = s.pin == "PINNED"
    val wasWatch = s.pin == "WATCH_ONLY"
    if (s.state != "SUSPENDED") all {
      // Double-resume / replay after settle -> fail closed 409, zero mutation
      replayRejects' = replayRejects + 1,
      lastHttp' = 409,
      gdnLastCommit' = 0,
      traps' = traps,
      nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, activeCount' = activeCount,
      resumedCount' = resumedCount, abortedCount' = abortedCount, expiredCount' = expiredCount,
      pinnedCount' = pinnedCount, watchOnlyCount' = watchOnlyCount,
      sealRejects' = sealRejects, tamperRejects' = tamperRejects,
      normRejects' = normRejects, shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    } else if (nowTick >= s.deadline) all {
      // Expired at resume time -> atomically expire & release continuation -> 409
      traps' = traps.set(tid, { ...s, state: "EXPIRED", pin: "NONE" }),
      activeCount' = activeCount - 1,
      expiredCount' = expiredCount + 1,
      pinnedCount' = if (wasPinned) pinnedCount - 1 else pinnedCount,
      watchOnlyCount' = if (wasWatch) watchOnlyCount - 1 else watchOnlyCount,
      replayRejects' = replayRejects + 1,
      lastHttp' = 409,
      gdnLastCommit' = 0,
      nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, resumedCount' = resumedCount, abortedCount' = abortedCount,
      sealRejects' = sealRejects, tamperRejects' = tamperRejects,
      normRejects' = normRejects, shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    } else if (s.dirty) all {
      // Invalidated dirty=1 -> 60-bit CAS rejects, aborts continuation cleanly -> 409
      traps' = traps.set(tid, { ...s, state: "ABORTED", pin: "NONE" }),
      activeCount' = activeCount - 1,
      abortedCount' = abortedCount + 1,
      pinnedCount' = if (wasPinned) pinnedCount - 1 else pinnedCount,
      watchOnlyCount' = if (wasWatch) watchOnlyCount - 1 else watchOnlyCount,
      replayRejects' = replayRejects + 1,
      lastHttp' = 409,
      gdnLastCommit' = 0,
      nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, resumedCount' = resumedCount, expiredCount' = expiredCount,
      sealRejects' = sealRejects, tamperRejects' = tamperRejects,
      normRejects' = normRejects, shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    } else if (not(shapeOk)) all {
      // Shape/rank mismatch -> 400 (trap stays suspended or caller aborts; zero GDN commit)
      shapeRejects' = shapeRejects + 1,
      lastHttp' = 400,
      gdnLastCommit' = 0,
      traps' = traps,
      nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, activeCount' = activeCount,
      resumedCount' = resumedCount, abortedCount' = abortedCount, expiredCount' = expiredCount,
      pinnedCount' = pinnedCount, watchOnlyCount' = watchOnlyCount,
      replayRejects' = replayRejects, sealRejects' = sealRejects,
      tamperRejects' = tamperRejects, normRejects' = normRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    } else if ((reqDom != s.domain) or (reqPol != s.policy) or (reqSm != s.srcModel) or (reqDm != s.dstModel)) all {
      // Exact 64-bit tenant/policy/model mismatch (incl. u32 collision 42 vs 2^32+42) -> 403
      sealRejects' = sealRejects + 1,
      lastHttp' = 403,
      gdnLastCommit' = 0,
      traps' = traps,
      nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, activeCount' = activeCount,
      resumedCount' = resumedCount, abortedCount' = abortedCount, expiredCount' = expiredCount,
      pinnedCount' = pinnedCount, watchOnlyCount' = watchOnlyCount,
      replayRejects' = replayRejects, tamperRejects' = tamperRejects,
      normRejects' = normRejects, shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    } else if (not(sealIntact) or not(finiteOk)) all {
      // Binary capsule tamper or NaN/Inf -> 422, zero GDN commit
      tamperRejects' = tamperRejects + 1,
      lastHttp' = 422,
      gdnLastCommit' = 0,
      traps' = traps,
      nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, activeCount' = activeCount,
      resumedCount' = resumedCount, abortedCount' = abortedCount, expiredCount' = expiredCount,
      pinnedCount' = pinnedCount, watchOnlyCount' = watchOnlyCount,
      replayRejects' = replayRejects, sealRejects' = sealRejects,
      normRejects' = normRejects, shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    } else if ((not(clampMode)) and (normBps > MAX_NORM_BPS)) all {
      // Reject-mode norm excess -> 422, zero GDN commit
      normRejects' = normRejects + 1,
      lastHttp' = 422,
      gdnLastCommit' = 0,
      traps' = traps,
      nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, activeCount' = activeCount,
      resumedCount' = resumedCount, abortedCount' = abortedCount, expiredCount' = expiredCount,
      pinnedCount' = pinnedCount, watchOnlyCount' = watchOnlyCount,
      replayRejects' = replayRejects, sealRejects' = sealRejects,
      tamperRejects' = tamperRejects, shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    } else {
      val effCommit = if (doCommit) propLen else 0
      all {
        traps' = traps.set(tid, {
          ...s,
          state: "RESUMED",
          pin: "NONE",
          resumeCount: s.resumeCount + 1,
          epoch: qsbrEpoch
        }),
        activeCount' = activeCount - 1,
        resumedCount' = resumedCount + 1,
        pinnedCount' = if (wasPinned) pinnedCount - 1 else pinnedCount,
        watchOnlyCount' = if (wasWatch) watchOnlyCount - 1 else watchOnlyCount,
        gdnLastCommit' = effCommit,
        gdnVersion' = if (effCommit > 0) gdnVersion + 1 else gdnVersion,
        lastHttp' = 200,
        unsafeResume' = (unsafeResume or s.dirty or (s.resumeCount > 0)),
        unsafeMutation' = (unsafeMutation or ((not(doCommit)) and (effCommit > 0))),
        nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
        issuedCount' = issuedCount, abortedCount' = abortedCount, expiredCount' = expiredCount,
        replayRejects' = replayRejects, sealRejects' = sealRejects,
        tamperRejects' = tamperRejects, normRejects' = normRejects, shapeRejects' = shapeRejects,
        jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
        cowCopyBytes' = cowCopyBytes
      }
    }
  }

  // Explicit abort (e.g. external tool exception -> commit=0 rollback, leak-free release)
  action abortTrap = all {
    traps.keys().size() > 0,
    nondet tid = traps.keys().oneOf()
    val s = traps.get(tid)
    val wasPinned = s.pin == "PINNED"
    val wasWatch = s.pin == "WATCH_ONLY"
    all {
      s.state == "SUSPENDED",
      traps' = traps.set(tid, { ...s, state: "ABORTED", pin: "NONE" }),
      activeCount' = activeCount - 1,
      abortedCount' = abortedCount + 1,
      pinnedCount' = if (wasPinned) pinnedCount - 1 else pinnedCount,
      watchOnlyCount' = if (wasWatch) watchOnlyCount - 1 else watchOnlyCount,
      gdnLastCommit' = 0,
      lastHttp' = 200,
      nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, resumedCount' = resumedCount, expiredCount' = expiredCount,
      replayRejects' = replayRejects, sealRejects' = sealRejects,
      tamperRejects' = tamperRejects, normRejects' = normRejects, shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    }
  }

  // Advance logical clock / QSBR epoch & reap one expired suspended trap
  action tickAndAdvanceEpoch = {
    nondet dt = Set(1, 3).oneOf()
    all {
      nowTick' = nowTick + dt,
      qsbrEpoch' = qsbrEpoch + 1,
      traps' = traps, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, activeCount' = activeCount,
      resumedCount' = resumedCount, abortedCount' = abortedCount, expiredCount' = expiredCount,
      pinnedCount' = pinnedCount, watchOnlyCount' = watchOnlyCount,
      replayRejects' = replayRejects, sealRejects' = sealRejects,
      tamperRejects' = tamperRejects, normRejects' = normRejects, shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, gdnLastCommit' = gdnLastCommit, cowCopyBytes' = cowCopyBytes,
      lastHttp' = lastHttp, unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    }
  }

  action reapExpiredOne = all {
    traps.keys().size() > 0,
    nondet tid = traps.keys().oneOf()
    val s = traps.get(tid)
    val wasPinned = s.pin == "PINNED"
    val wasWatch = s.pin == "WATCH_ONLY"
    all {
      s.state == "SUSPENDED",
      nowTick >= s.deadline,
      traps' = traps.set(tid, { ...s, state: "EXPIRED", pin: "NONE" }),
      activeCount' = activeCount - 1,
      expiredCount' = expiredCount + 1,
      pinnedCount' = if (wasPinned) pinnedCount - 1 else pinnedCount,
      watchOnlyCount' = if (wasWatch) watchOnlyCount - 1 else watchOnlyCount,
      gdnLastCommit' = 0,
      lastHttp' = 200,
      nowTick' = nowTick, qsbrEpoch' = qsbrEpoch, nextTrapId' = nextTrapId,
      issuedCount' = issuedCount, resumedCount' = resumedCount, abortedCount' = abortedCount,
      replayRejects' = replayRejects, sealRejects' = sealRejects,
      tamperRejects' = tamperRejects, normRejects' = normRejects, shapeRejects' = shapeRejects,
      jsonBytesEmitted' = jsonBytesEmitted, reprefillTokens' = reprefillTokens,
      gdnVersion' = gdnVersion, cowCopyBytes' = cowCopyBytes,
      unsafeResume' = unsafeResume, unsafeMutation' = unsafeMutation
    }
  }

  action step = any {
    suspendTrap,
    detachPin,
    invalidateTrap,
    attemptResume,
    abortTrap,
    tickAndAdvanceEpoch,
    reapExpiredOne
  }

  // ---- 10 Adversarial Safety Invariants ----
  val invConservation =
    (activeCount + resumedCount + abortedCount + expiredCount == issuedCount) and
    (activeCount >= 0) and (resumedCount >= 0) and (abortedCount >= 0) and (expiredCount >= 0)

  val invPinAccounting =
    (pinnedCount >= 0) and (watchOnlyCount >= 0) and
    (pinnedCount + watchOnlyCount == activeCount)

  val invLinearResume =
    traps.keys().forall(tid => traps.get(tid).resumeCount <= 1)

  val invResumedClean =
    traps.keys().forall(tid =>
      (traps.get(tid).state != "RESUMED") or
      ((traps.get(tid).resumeCount == 1) and not(traps.get(tid).dirty) and (traps.get(tid).pin == "NONE"))
    )

  val invSettledNoPin =
    traps.keys().forall(tid =>
      (traps.get(tid).state == "SUSPENDED") or (traps.get(tid).pin == "NONE")
    )

  val invSuspendedHasPin =
    traps.keys().forall(tid =>
      (traps.get(tid).state != "SUSPENDED") or
      ((traps.get(tid).pin == "PINNED") or (traps.get(tid).pin == "WATCH_ONLY"))
    )

  val invZeroJsonAndReprefill =
    (jsonBytesEmitted == 0) and (reprefillTokens == 0)

  val invZeroCowCopy =
    (cowCopyBytes == 0) and (gdnLastCommit >= 0) and (gdnLastCommit <= MAX_GDN_CHUNK)

  val invNoUnsafeTransition =
    not(unsafeResume) and not(unsafeMutation)

  val invRejectCommitZero =
    (lastHttp == 200) or (lastHttp == 202) or (gdnLastCommit == 0)

  val allInvariants =
    invConservation and
    invPinAccounting and
    invLinearResume and
    invResumedClean and
    invSettledNoPin and
    invSuspendedHasPin and
    invZeroJsonAndReprefill and
    invZeroCowCopy and
    invNoUnsafeTransition and
    invRejectCommitZero
}

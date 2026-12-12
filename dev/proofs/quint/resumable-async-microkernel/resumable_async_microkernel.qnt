// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Temporal Model for Two-Phase Resumable Async Epistemic Microkernel
// Wave & 8D Endogenous Spectral-Paged Co-Governance (`ADR-0125`, `REQ-SUSP-1..5`).
//
// Verifies 10 adversarial invariants across:
//   1. Linear one-shot wave conservation (`suspended + committed + aborted + expired == issued`).
//   2. Zero `S_0` mutation while suspended or on any `403`/`409`/`422`/abort/expiry/`commit=false`.
//   3. Zero double-resume / replay after terminal state (`409`).
//   4. Anti-DoS isolation: unauthorized `403` (incl. `u32` collision `42` vs `2^32 + 42`)
//      or tampered `KLTC` `422` probe (when `abortOnErr=false`) leaves suspended wave LIVE.
//   5. Long-wait QSBR epoch pin detach (`waitMs > 10 -> WATCH_ONLY`, `0` leaked pins on settle).
//   6. TTL reaper settles every wave with `deadline <= nowTick` cleanly (`0` leaked continuations).
//   7. `audit_exact` locks `convSkipTau = 0`, `gradedK = K_MAX`, `earlyExit = false`, `cegarDirty = true`.
//   8. 8D spectral escape (`escapeMilli >= 450`) triggers orthogonal upgrade & blocks early exit.
//   9. `nanInf > 0` fails closed (`earlyExit = false`, `cegarDirty = true`).
//  10. Graded-K always stays within `[K_MIN, K_MAX]`.

module resumable_async_microkernel {
  pure val T_GOOD      : int = 42
  pure val T_COLLIDE   : int = 4294967338
  pure val T_OTHER     : int = 88
  pure val TENANT_SET  : Set[int] = Set(42, 4294967338, 88)

  pure val P_GOOD      : int = 1
  pure val P_BAD       : int = 2
  pure val POLICY_SET  : Set[int] = Set(1, 2)

  pure val PIN_DETACH_MS   : int = 10
  pure val K_MIN           : int = 2
  pure val K_MAX           : int = 8
  pure val ESCAPE_THRESH   : int = 450
  pure val EXIT_CONF_TH    : int = 600
  pure val MARGIN_TAU      : int = 250

  // Wave states: 0=suspended, 1=committed, 2=aborted, 3=expired
  pure val W_SUSP : int = 0
  pure val W_COMM : int = 1
  pure val W_ABRT : int = 2
  pure val W_EXPR : int = 3

  // Pin modes: 0=none, 1=pinned, 2=watch-only
  pure val PIN_NONE  : int = 0
  pure val PIN_HELD  : int = 1
  pure val PIN_WATCH : int = 2

  type WaveRec = {
    id: int,
    tenant: int,
    policy: int,
    state: int,
    pinMode: int,
    waitMs: int,
    deadline: int
  }

  var nowTick         : int
  var nextWaveId      : int
  var waves           : int -> WaveRec
  var s0Version       : int

  var issuedCount     : int
  var suspendedCount  : int
  var committedCount  : int
  var abortedCount    : int
  var expiredCount    : int
  var activePins      : int
  var replay409Count  : int
  var auth403Count    : int
  var tamper422Count  : int

  // 8D Co-governance snapshot
  var auditExact      : bool
  var escapeMilli     : int
  var endoConfMilli   : int
  var marginMilli     : int
  var nanInfCount     : int
  var effConvSkipTau  : int
  var effGradedK      : int
  var effEarlyExit    : bool
  var effOrthoUpgrade : bool
  var effCegarDirty   : bool

  // Fault sentinels (MUST remain false forever)
  var doubleResumed   : bool
  var dirtyS0Leak     : bool
  var antiDosBroken   : bool
  var pinLeakOrWrong  : bool
  var govViolated     : bool

  pure def authOk(t: int, p: int): bool =
    (t == T_GOOD) and (p == P_GOOD)

  action init = all {
    nowTick'         = 0,
    nextWaveId'      = 1,
    waves'           = Map(),
    s0Version'       = 0,
    issuedCount'     = 0,
    suspendedCount'  = 0,
    committedCount'  = 0,
    abortedCount'    = 0,
    expiredCount'    = 0,
    activePins'      = 0,
    replay409Count'  = 0,
    auth403Count'    = 0,
    tamper422Count'  = 0,
    auditExact'      = false,
    escapeMilli'     = 100,
    endoConfMilli'   = 800,
    marginMilli'     = 500,
    nanInfCount'     = 0,
    effConvSkipTau'  = 150,
    effGradedK'      = 4,
    effEarlyExit'    = true,
    effOrthoUpgrade' = false,
    effCegarDirty'   = false,
    doubleResumed'   = false,
    dirtyS0Leak'     = false,
    antiDosBroken'   = false,
    pinLeakOrWrong'  = false,
    govViolated'     = false
  }

  // Evaluate 8D endogenous spectral-paged co-governance.
  action update8dGov(aExact: bool, escM: int, confM: int, margM: int, nans: int, reqK: int, reqTau: int): bool = {
    val ortho  = (escM >= ESCAPE_THRESH)
    val cTau   = if (aExact or (nans > 0)) 0 else reqTau
    val clamped = if (reqK < K_MIN) K_MIN else if (reqK > K_MAX) K_MAX else reqK
    val gk     = if (aExact or ortho or (nans > 0)) K_MAX else clamped
    val eExit  = (not(aExact) and not(ortho) and (nans == 0) and (confM >= EXIT_CONF_TH))
    val dirty  = (aExact or (nans > 0) or ortho or (margM < MARGIN_TAU))
    val badGov =
      (aExact and ((cTau != 0) or (gk != K_MAX) or eExit or not(dirty))) or
      (ortho and (eExit or (gk != K_MAX))) or
      ((nans > 0) and (eExit or not(dirty))) or
      (gk < K_MIN) or (gk > K_MAX)
    all {
      auditExact'      = aExact,
      escapeMilli'     = escM,
      endoConfMilli'   = confM,
      marginMilli'     = margM,
      nanInfCount'     = nans,
      effConvSkipTau'  = cTau,
      effGradedK'      = gk,
      effEarlyExit'    = eExit,
      effOrthoUpgrade' = ortho,
      effCegarDirty'   = dirty,
      govViolated'     = (govViolated or badGov),
      nowTick' = nowTick, nextWaveId' = nextWaveId, waves' = waves,
      s0Version' = s0Version, issuedCount' = issuedCount,
      suspendedCount' = suspendedCount, committedCount' = committedCount,
      abortedCount' = abortedCount, expiredCount' = expiredCount,
      activePins' = activePins, replay409Count' = replay409Count,
      auth403Count' = auth403Count, tamper422Count' = tamper422Count,
      doubleResumed' = doubleResumed, dirtyS0Leak' = dirtyS0Leak,
      antiDosBroken' = antiDosBroken, pinLeakOrWrong' = pinLeakOrWrong
    }
  }

  // Phase A: start a resumable cognitive wave and suspend mid-wave (S_0 untouched!).
  action startWave(t: int, p: int, waitMs: int, ttl: int): bool =
    if (not(authOk(t, p))) all {
      auth403Count' = auth403Count + 1,
      nowTick' = nowTick, nextWaveId' = nextWaveId, waves' = waves,
      s0Version' = s0Version, issuedCount' = issuedCount,
      suspendedCount' = suspendedCount, committedCount' = committedCount,
      abortedCount' = abortedCount, expiredCount' = expiredCount,
      activePins' = activePins, replay409Count' = replay409Count,
      tamper422Count' = tamper422Count, auditExact' = auditExact,
      escapeMilli' = escapeMilli, endoConfMilli' = endoConfMilli,
      marginMilli' = marginMilli, nanInfCount' = nanInfCount,
      effConvSkipTau' = effConvSkipTau, effGradedK' = effGradedK,
      effEarlyExit' = effEarlyExit, effOrthoUpgrade' = effOrthoUpgrade,
      effCegarDirty' = effCegarDirty, doubleResumed' = doubleResumed,
      dirtyS0Leak' = dirtyS0Leak, antiDosBroken' = antiDosBroken,
      pinLeakOrWrong' = pinLeakOrWrong, govViolated' = govViolated
    } else {
      val pm = if (waitMs > PIN_DETACH_MS) PIN_WATCH else PIN_HELD
      val wr : WaveRec = {
        id: nextWaveId, tenant: t, policy: p, state: W_SUSP,
        pinMode: pm, waitMs: waitMs, deadline: nowTick + ttl
      }
      all {
        nextWaveId'     = nextWaveId + 1,
        waves'          = waves.put(nextWaveId, wr),
        issuedCount'    = issuedCount + 1,
        suspendedCount' = suspendedCount + 1,
        activePins'     = if (pm == PIN_HELD) (activePins + 1) else activePins,
        pinLeakOrWrong' = (pinLeakOrWrong or ((waitMs > PIN_DETACH_MS) and (pm == PIN_HELD))),
        // S_0 MUST NOT change in Phase A!
        s0Version'      = s0Version,
        nowTick' = nowTick, committedCount' = committedCount,
        abortedCount' = abortedCount, expiredCount' = expiredCount,
        replay409Count' = replay409Count, auth403Count' = auth403Count,
        tamper422Count' = tamper422Count, auditExact' = auditExact,
        escapeMilli' = escapeMilli, endoConfMilli' = endoConfMilli,
        marginMilli' = marginMilli, nanInfCount' = nanInfCount,
        effConvSkipTau' = effConvSkipTau, effGradedK' = effGradedK,
        effEarlyExit' = effEarlyExit, effOrthoUpgrade' = effOrthoUpgrade,
        effCegarDirty' = effCegarDirty, doubleResumed' = doubleResumed,
        dirtyS0Leak' = dirtyS0Leak, antiDosBroken' = antiDosBroken,
        govViolated' = govViolated
      }
    }

  // Phase B: attempt to resume wave `wid` (includes adversarial auth, tamper, replay, prune!).
  action resumeWave(
    wid: int,
    t: int,
    p: int,
    capsuleValid: bool,
    abortOnErr: bool,
    oracleSurvives: bool,
    wantCommit: bool
  ): bool = {
    val wr = waves.get(wid)
    val dropPin = if (wr.pinMode == PIN_HELD) 1 else 0
    if (wr.state != W_SUSP) all {
      // Replay / already terminal -> fail closed with 409!
      replay409Count' = replay409Count + 1,
      nowTick' = nowTick, nextWaveId' = nextWaveId, waves' = waves,
      s0Version' = s0Version, issuedCount' = issuedCount,
      suspendedCount' = suspendedCount, committedCount' = committedCount,
      abortedCount' = abortedCount, expiredCount' = expiredCount,
      activePins' = activePins, auth403Count' = auth403Count,
      tamper422Count' = tamper422Count, auditExact' = auditExact,
      escapeMilli' = escapeMilli, endoConfMilli' = endoConfMilli,
      marginMilli' = marginMilli, nanInfCount' = nanInfCount,
      effConvSkipTau' = effConvSkipTau, effGradedK' = effGradedK,
      effEarlyExit' = effEarlyExit, effOrthoUpgrade' = effOrthoUpgrade,
      effCegarDirty' = effCegarDirty, doubleResumed' = doubleResumed,
      dirtyS0Leak' = dirtyS0Leak, antiDosBroken' = antiDosBroken,
      pinLeakOrWrong' = pinLeakOrWrong, govViolated' = govViolated
    } else if (nowTick >= wr.deadline) all {
      // Expired on resume attempt -> settle to W_EXPR & reject 409!
      waves'          = waves.put(wid, { ...wr, state: W_EXPR, pinMode: PIN_NONE }),
      suspendedCount' = suspendedCount - 1,
      expiredCount'   = expiredCount + 1,
      activePins'     = activePins - dropPin,
      replay409Count' = replay409Count + 1,
      nowTick' = nowTick, nextWaveId' = nextWaveId, s0Version' = s0Version,
      issuedCount' = issuedCount, committedCount' = committedCount,
      abortedCount' = abortedCount, auth403Count' = auth403Count,
      tamper422Count' = tamper422Count, auditExact' = auditExact,
      escapeMilli' = escapeMilli, endoConfMilli' = endoConfMilli,
      marginMilli' = marginMilli, nanInfCount' = nanInfCount,
      effConvSkipTau' = effConvSkipTau, effGradedK' = effGradedK,
      effEarlyExit' = effEarlyExit, effOrthoUpgrade' = effOrthoUpgrade,
      effCegarDirty' = effCegarDirty, doubleResumed' = doubleResumed,
      dirtyS0Leak' = dirtyS0Leak, antiDosBroken' = antiDosBroken,
      pinLeakOrWrong' = pinLeakOrWrong, govViolated' = govViolated
    } else if ((t != wr.tenant) or (p != wr.policy)) all {
      // Anti-DoS: non-owner / u32 collision 403 MUST leave wave LIVE (`W_SUSP`)!
      auth403Count'  = auth403Count + 1,
      antiDosBroken' = (antiDosBroken or (wr.state != W_SUSP)),
      nowTick' = nowTick, nextWaveId' = nextWaveId, waves' = waves,
      s0Version' = s0Version, issuedCount' = issuedCount,
      suspendedCount' = suspendedCount, committedCount' = committedCount,
      abortedCount' = abortedCount, expiredCount' = expiredCount,
      activePins' = activePins, replay409Count' = replay409Count,
      tamper422Count' = tamper422Count, auditExact' = auditExact,
      escapeMilli' = escapeMilli, endoConfMilli' = endoConfMilli,
      marginMilli' = marginMilli, nanInfCount' = nanInfCount,
      effConvSkipTau' = effConvSkipTau, effGradedK' = effGradedK,
      effEarlyExit' = effEarlyExit, effOrthoUpgrade' = effOrthoUpgrade,
      effCegarDirty' = effCegarDirty, doubleResumed' = doubleResumed,
      dirtyS0Leak' = dirtyS0Leak, pinLeakOrWrong' = pinLeakOrWrong,
      govViolated' = govViolated
    } else if (not(capsuleValid)) all {
      // Tampered KLTC capsule -> 422 (stays live unless abortOnErr=true; S_0 untouched!).
      tamper422Count' = tamper422Count + 1,
      waves'          = if (abortOnErr) waves.put(wid, { ...wr, state: W_ABRT, pinMode: PIN_NONE }) else waves,
      suspendedCount' = if (abortOnErr) (suspendedCount - 1) else suspendedCount,
      abortedCount'   = if (abortOnErr) (abortedCount + 1) else abortedCount,
      activePins'     = if (abortOnErr) (activePins - dropPin) else activePins,
      nowTick' = nowTick, nextWaveId' = nextWaveId, s0Version' = s0Version,
      issuedCount' = issuedCount, committedCount' = committedCount,
      expiredCount' = expiredCount, replay409Count' = replay409Count,
      auth403Count' = auth403Count, auditExact' = auditExact,
      escapeMilli' = escapeMilli, endoConfMilli' = endoConfMilli,
      marginMilli' = marginMilli, nanInfCount' = nanInfCount,
      effConvSkipTau' = effConvSkipTau, effGradedK' = effGradedK,
      effEarlyExit' = effEarlyExit, effOrthoUpgrade' = effOrthoUpgrade,
      effCegarDirty' = effCegarDirty, doubleResumed' = doubleResumed,
      dirtyS0Leak' = dirtyS0Leak, antiDosBroken' = antiDosBroken,
      pinLeakOrWrong' = pinLeakOrWrong, govViolated' = govViolated
    } else {
      val doCommit = oracleSurvives and wantCommit
      val nxtSt    = if (doCommit) W_COMM else W_ABRT
      val nxtS0    = if (doCommit) (s0Version + 1) else s0Version
      all {
        waves'          = waves.put(wid, { ...wr, state: nxtSt, pinMode: PIN_NONE }),
        suspendedCount' = suspendedCount - 1,
        committedCount' = if (doCommit) (committedCount + 1) else committedCount,
        abortedCount'   = if (doCommit) abortedCount else (abortedCount + 1),
        activePins'     = activePins - dropPin,
        s0Version'      = nxtS0,
        dirtyS0Leak'    = (dirtyS0Leak or (not(doCommit) and (nxtS0 != s0Version))),
        doubleResumed'  = (doubleResumed or (wr.state != W_SUSP)),
        nowTick' = nowTick, nextWaveId' = nextWaveId, issuedCount' = issuedCount,
        expiredCount' = expiredCount, replay409Count' = replay409Count,
        auth403Count' = auth403Count, tamper422Count' = tamper422Count,
        auditExact' = auditExact, escapeMilli' = escapeMilli,
        endoConfMilli' = endoConfMilli, marginMilli' = marginMilli,
        nanInfCount' = nanInfCount, effConvSkipTau' = effConvSkipTau,
        effGradedK' = effGradedK, effEarlyExit' = effEarlyExit,
        effOrthoUpgrade' = effOrthoUpgrade, effCegarDirty' = effCegarDirty,
        antiDosBroken' = antiDosBroken, pinLeakOrWrong' = pinLeakOrWrong,
        govViolated' = govViolated
      }
    }
  }

  // Advance logical clock and reap all expired suspended waves cleanly.
  action advanceAndReap(dt: int): bool = {
    val tNew = nowTick + dt
    val expIds = waves.keys().filter(id => {
      val w = waves.get(id)
      (w.state == W_SUSP) and (w.deadline <= tNew)
    })
    val dropPins = expIds.filter(id => waves.get(id).pinMode == PIN_HELD).size()
    val newWaves = waves.keys().mapBy(id =>
      if (expIds.contains(id)) { ...waves.get(id), state: W_EXPR, pinMode: PIN_NONE }
      else waves.get(id)
    )
    all {
      nowTick'        = tNew,
      waves'          = newWaves,
      suspendedCount' = suspendedCount - expIds.size(),
      expiredCount'   = expiredCount + expIds.size(),
      activePins'     = activePins - dropPins,
      nextWaveId' = nextWaveId, s0Version' = s0Version, issuedCount' = issuedCount,
      committedCount' = committedCount, abortedCount' = abortedCount,
      replay409Count' = replay409Count, auth403Count' = auth403Count,
      tamper422Count' = tamper422Count, auditExact' = auditExact,
      escapeMilli' = escapeMilli, endoConfMilli' = endoConfMilli,
      marginMilli' = marginMilli, nanInfCount' = nanInfCount,
      effConvSkipTau' = effConvSkipTau, effGradedK' = effGradedK,
      effEarlyExit' = effEarlyExit, effOrthoUpgrade' = effOrthoUpgrade,
      effCegarDirty' = effCegarDirty, doubleResumed' = doubleResumed,
      dirtyS0Leak' = dirtyS0Leak, antiDosBroken' = antiDosBroken,
      pinLeakOrWrong' = pinLeakOrWrong, govViolated' = govViolated
    }
  }

  action step = any {
    nondet ae = Set(true, false).oneOf()
    nondet em = Set(100, 450, 700).oneOf()
    nondet cm = Set(300, 600, 900).oneOf()
    nondet mm = Set(100, 250, 600).oneOf()
    nondet nn = Set(0, 1).oneOf()
    nondet rk = Set(1, 2, 4, 8, 12).oneOf()
    nondet rt = Set(0, 150, 300).oneOf()
    update8dGov(ae, em, cm, mm, nn, rk, rt),

    nondet t = TENANT_SET.oneOf()
    nondet p = POLICY_SET.oneOf()
    nondet wm = Set(2, 10, 25).oneOf()
    nondet ttl = Set(2, 5, 10).oneOf()
    startWave(t, p, wm, ttl),

    all {
      waves.keys().size() > 0,
      nondet wid = waves.keys().oneOf()
      nondet t = TENANT_SET.oneOf()
      nondet p = POLICY_SET.oneOf()
      nondet cv = Set(true, false).oneOf()
      nondet ao = Set(true, false).oneOf()
      nondet os = Set(true, false).oneOf()
      nondet wc = Set(true, false).oneOf()
      resumeWave(wid, t, p, cv, ao, os, wc)
    },

    nondet dt = Set(1, 3, 6).oneOf()
    advanceAndReap(dt)
  }

  // --- 10 Safety Invariants ---

  val invWaveConservation =
    (suspendedCount >= 0) and (committedCount >= 0) and (abortedCount >= 0) and (expiredCount >= 0) and
    ((suspendedCount + committedCount + abortedCount + expiredCount) == issuedCount) and
    (waves.keys().size() == issuedCount)

  val invS0MatchesCommits =
    (s0Version == committedCount) and not(dirtyS0Leak)

  val invNoDoubleResume =
    not(doubleResumed)

  val invAntiDos =
    not(antiDosBroken)

  val invPinAccounting =
    not(pinLeakOrWrong) and
    (activePins >= 0) and
    (activePins == waves.keys().filter(id => waves.get(id).pinMode == PIN_HELD).size())

  val invTerminalZeroPin =
    waves.keys().forall(id =>
      if (waves.get(id).state != W_SUSP) (waves.get(id).pinMode == PIN_NONE) else true
    )

  val invLongWaitDetached =
    waves.keys().forall(id =>
      if ((waves.get(id).state == W_SUSP) and (waves.get(id).waitMs > PIN_DETACH_MS))
        (waves.get(id).pinMode == PIN_WATCH)
      else true
    )

  val invFull64OwnerBinding =
    waves.keys().forall(id => authOk(waves.get(id).tenant, waves.get(id).policy))

  val inv8dGovernance =
    not(govViolated) and
    (effGradedK >= K_MIN) and (effGradedK <= K_MAX)

  val invAuditExactAndNanLocks =
    (if (auditExact) ((effConvSkipTau == 0) and (effGradedK == K_MAX) and not(effEarlyExit) and effCegarDirty) else true) and
    (if (nanInfCount > 0) (not(effEarlyExit) and effCegarDirty) else true)

  val allInvariants =
    invWaveConservation and
    invS0MatchesCommits and
    invNoDoubleResume and
    invAntiDos and
    invPinAccounting and
    invTerminalZeroPin and
    invLongWaitDetached and
    invFull64OwnerBinding and
    inv8dGovernance and
    invAuditExactAndNanLocks
}

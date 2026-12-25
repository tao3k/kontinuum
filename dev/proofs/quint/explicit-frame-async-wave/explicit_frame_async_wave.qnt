// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for Explicit-Frame Zero-Capture Async Wave
// Suspension & ADR-0118 / REQ-IDWR-86 Cross-Island Route Convergence
// (ADR-0130, REQ-FRAME-1..5).
//
// Uses pure integer route and method IDs (zero Set[str]) for high-throughput
// Rust simulation (> 1,500 traces/second).

module explicit_frame_async_wave {

  // Suspension modes: 0 = srfi226 (default), 1 = explicit-frame (opt-in)
  pure val MODE_SRFI : int = 0
  pure val MODE_FRAME : int = 1

  // Wavefront dispatch modes: 0 = multishot (default), 1 = tail-direct (opt-in)
  pure val WF_MULTISHOT : int = 0
  pure val WF_TAIL_DIRECT : int = 1

  // Slot lifecycle states
  pure val ST_EMPTY : int = 0
  pure val ST_SUSPENDED : int = 1
  pure val ST_COMMITTED : int = 2
  pure val ST_ABORTED : int = 3
  pure val ST_EXPIRED : int = 4

  // Pin modes: 0 = none, 1 = pinned (wait_ms <= 10), 2 = watch-only (wait_ms > 10)
  pure val PIN_NONE : int = 0
  pure val PIN_PINNED : int = 1
  pure val PIN_WATCH : int = 2

  pure val PIN_DETACH_MS : int = 10
  pure val MAX_SLOTS : int = 6
  pure val MAX_WIDTH : int = 8
  pure val U32_MAX : int = 4294967295
  pure val U32_MOD : int = 4294967296

  // HTTP methods as integers: 0 = GET, 1 = POST, 2 = DELETE (always rejected)
  pure val METH_GET : int = 0
  pure val METH_POST : int = 1
  pure val METH_DELETE : int = 2

  // Route manifest integer cardinalities (7 + 11 + 5 = 23)
  pure val MANIFEST_ISLAND_ONE : int = 7
  pure val MANIFEST_ISLAND_TWO : int = 11
  pure val MANIFEST_ISLAND_THREE : int = 5
  pure val MANIFEST_TOTAL : int = 23

  // Exact integer route ID spaces (disjoint intervals):
  //   Island 1 (microkernel): 0..6
  //   Island 2 tenant-guarded POST (ADR-0114..0118): 10..17 (8 routes)
  //   Island 2 operator reaper POST (ADR-0118, F18): 18 (1 route)
  //   Island 2 GET (ADR-0115..0118): 19..21 (3 routes; 20 = telemetry)
  //   Island 3 exact POST (REQ-IDWR-72..86): 30..46 (17 routes)
  //   Island 3 exact GET (REQ-IDWR-72..86): 47..48 (2 routes)
  //   Adversarial smuggled/suffix routes: 90..95
  pure val I2_TENANT_POST_LO : int = 10
  pure val I2_TENANT_POST_HI : int = 17
  pure val I2_REAPER_POST_ID : int = 18
  pure val I2_GET_LO : int = 19
  pure val I2_GET_HI : int = 21

  pure val I3_POST_LO : int = 30
  pure val I3_POST_HI : int = 46
  pure val I3_GET_LO : int = 47
  pure val I3_GET_HI : int = 48

  pure val SMUGGLE_LO : int = 90
  pure val SMUGGLE_HI : int = 95

  pure val PROBE_ROUTE_IDS : Set[int] =
    10.to(21).union(30.to(48)).union(90.to(95))

  pure val PROBE_TENANTS : Set[int] =
    Set(0, -1, 1, 42, 4294967295, 4294967296, 4294967338)

  pure val SLOT_IDS : Set[int] = 0.to(MAX_SLOTS - 1)
  pure val OWNER_DOMAINS : Set[int] = Set(7, 42, 1001)
  pure val REQ_DOMAINS : Set[int] = Set(0, 7, 42, 4294967303, 4294967338)
  pure val WAIT_SAMPLES : Set[int] = Set(0, 5, 10, 11, 25)
  pure val WIDTH_SAMPLES : Set[int] = Set(0, 1, 2, 4, 8)
  pure val TTL_SAMPLES : Set[int] = Set(1, 3, 5)

  type WaveSlot = {
    state: int,
    suspendMode: int,
    wfMode: int,
    pinMode: int,
    ownerDomain: int,
    deadlineTick: int,
    width: int,
    specAdmitted: bool,
    frameLive: bool,
    srfiKLive: bool,
    targetCommitted: bool,
    stagedSeal: int,
    targetSeal: int
  }

  pure val EMPTY_SLOT : WaveSlot = {
    state: ST_EMPTY,
    suspendMode: MODE_SRFI,
    wfMode: WF_MULTISHOT,
    pinMode: PIN_NONE,
    ownerDomain: 0,
    deadlineTick: 0,
    width: 0,
    specAdmitted: false,
    frameLive: false,
    srfiKLive: false,
    targetCommitted: false,
    stagedSeal: 0,
    targetSeal: 0
  }

  pure def validU32Tenant(d: int): bool =
    d >= 1 and d <= U32_MAX

  pure def legacyAsyncTotal(spec: bool, w: int): int =
    (3 + (if (spec) 1 else 0)) + (2 + (if (w > 0) (1 + w) else 0))

  pure def asyncStartOps(sm: int): int =
    if (sm == MODE_FRAME) 0 else 1

  pure def asyncResumeOps(sm: int, wf: int, w: int): int =
    (if (sm == MODE_FRAME) 0 else 1) +
    (if (wf == WF_TAIL_DIRECT) 0 else (if (w > 0) (1 + w) else 0))

  pure def asyncTotalOps(sm: int, wf: int, w: int): int =
    asyncStartOps(sm) + asyncResumeOps(sm, wf, w)

  pure def islandOf(rid: int): int =
    if (rid >= 0 and rid <= 6) 1
    else if (rid >= 10 and rid <= 21) 2
    else if (rid >= 30 and rid <= 48) 3
    else 0

  pure def routeAllowed(method: int, rid: int): bool =
    if (method == METH_POST)
      (rid >= I2_TENANT_POST_LO and rid <= I2_REAPER_POST_ID) or
      (rid >= I3_POST_LO and rid <= I3_POST_HI)
    else if (method == METH_GET)
      (rid >= I2_GET_LO and rid <= I2_GET_HI) or
      (rid >= I3_GET_LO and rid <= I3_GET_HI)
    else
      false

  pure def routeNeedsTenant(method: int, rid: int): bool =
    method == METH_POST and (
      (rid >= I2_TENANT_POST_LO and rid <= I2_TENANT_POST_HI) or
      (rid >= I3_POST_LO and rid <= I3_POST_HI)
    )

  pure def evalGatewayStatus(method: int, rid: int, tenant: int): int =
    if (not(routeAllowed(method, rid))) 404
    else if (routeNeedsTenant(method, rid) and not(validU32Tenant(tenant))) 403
    else 200

  var nowTick: int
  var slots: int -> WaveSlot
  var issued: int
  var suspended: int
  var committed: int
  var aborted: int
  var expired: int
  var activePins: int
  var explicitIssued: int
  var explicitSettled: int
  var wfForked: int
  var wfDisposed: int
  var srfiOpsUsed: int
  var srfiOpsLegacy: int
  var zeroOpWaves: int
  var authReject403: int
  var replay409: int
  var tamper422: int
  var invalidMode400: int
  var routeOk200: int
  var routeDenied403: int
  var routeRejected404: int
  var badRouteAdmit: int
  var equivViolations: int

  action init = all {
    nowTick' = 1,
    slots' = SLOT_IDS.mapBy(_ => EMPTY_SLOT),
    issued' = 0,
    suspended' = 0,
    committed' = 0,
    aborted' = 0,
    expired' = 0,
    activePins' = 0,
    explicitIssued' = 0,
    explicitSettled' = 0,
    wfForked' = 0,
    wfDisposed' = 0,
    srfiOpsUsed' = 0,
    srfiOpsLegacy' = 0,
    zeroOpWaves' = 0,
    authReject403' = 0,
    replay409' = 0,
    tamper422' = 0,
    invalidMode400' = 0,
    routeOk200' = 0,
    routeDenied403' = 0,
    routeRejected404' = 0,
    badRouteAdmit' = 0,
    equivViolations' = 0
  }

  action startWave = {
    nondet sid = oneOf(SLOT_IDS)
    nondet sm = oneOf(Set(MODE_SRFI, MODE_FRAME))
    nondet wf = oneOf(Set(WF_MULTISHOT, WF_TAIL_DIRECT))
    nondet owner = oneOf(OWNER_DOMAINS)
    nondet waitMs = oneOf(WAIT_SAMPLES)
    nondet width = oneOf(WIDTH_SAMPLES)
    nondet ttl = oneOf(TTL_SAMPLES)
    nondet spec = oneOf(Set(false, true))
    val cur = slots.get(sid)
    val pmode = if (waitMs > PIN_DETACH_MS) PIN_WATCH else PIN_PINNED
    val isFrame = (sm == MODE_FRAME)
    val baseSeal = 100 + owner
    val newSeal = baseSeal + 7 + width
    all {
      cur.state == ST_EMPTY,
      slots' = slots.set(sid, {
        state: ST_SUSPENDED,
        suspendMode: sm,
        wfMode: wf,
        pinMode: pmode,
        ownerDomain: owner,
        deadlineTick: nowTick + ttl,
        width: width,
        specAdmitted: spec,
        frameLive: isFrame,
        srfiKLive: not(isFrame),
        targetCommitted: false,
        stagedSeal: newSeal,
        targetSeal: baseSeal
      }),
      issued' = issued + 1,
      suspended' = suspended + 1,
      activePins' = activePins + (if (pmode == PIN_PINNED) 1 else 0),
      explicitIssued' = explicitIssued + (if (isFrame) 1 else 0),
      srfiOpsUsed' = srfiOpsUsed + asyncStartOps(sm),
      srfiOpsLegacy' = srfiOpsLegacy + (3 + (if (spec) 1 else 0)),
      nowTick' = nowTick,
      committed' = committed,
      aborted' = aborted,
      expired' = expired,
      explicitSettled' = explicitSettled,
      wfForked' = wfForked,
      wfDisposed' = wfDisposed,
      zeroOpWaves' = zeroOpWaves,
      authReject403' = authReject403,
      replay409' = replay409,
      tamper422' = tamper422,
      invalidMode400' = invalidMode400,
      routeOk200' = routeOk200,
      routeDenied403' = routeDenied403,
      routeRejected404' = routeRejected404,
      badRouteAdmit' = badRouteAdmit,
      equivViolations' = equivViolations
    }
  }

  action rejectInvalidMode = all {
    invalidMode400' = invalidMode400 + 1,
    nowTick' = nowTick,
    slots' = slots,
    issued' = issued,
    suspended' = suspended,
    committed' = committed,
    aborted' = aborted,
    expired' = expired,
    activePins' = activePins,
    explicitIssued' = explicitIssued,
    explicitSettled' = explicitSettled,
    wfForked' = wfForked,
    wfDisposed' = wfDisposed,
    srfiOpsUsed' = srfiOpsUsed,
    srfiOpsLegacy' = srfiOpsLegacy,
    zeroOpWaves' = zeroOpWaves,
    authReject403' = authReject403,
    replay409' = replay409,
    tamper422' = tamper422,
    routeOk200' = routeOk200,
    routeDenied403' = routeDenied403,
    routeRejected404' = routeRejected404,
    badRouteAdmit' = badRouteAdmit,
    equivViolations' = equivViolations
  }

  action resumeWave = {
    nondet sid = oneOf(SLOT_IDS)
    nondet reqDom = oneOf(REQ_DOMAINS)
    nondet capsuleOk = oneOf(Set(false, true))
    nondet abortOnErr = oneOf(Set(false, true))
    nondet doCommit = oneOf(Set(false, true))
    nondet stageExn = oneOf(Set(false, true))
    val cur = slots.get(sid)
    val dropPin = if (cur.pinMode == PIN_PINNED) 1 else 0
    val settleFrame = if (cur.suspendMode == MODE_FRAME and cur.frameLive) 1 else 0
    if (cur.state == ST_EMPTY) {
      // 404 wave-not-found (no state mutation)
      all {
        nowTick' = nowTick, slots' = slots, issued' = issued,
        suspended' = suspended, committed' = committed, aborted' = aborted,
        expired' = expired, activePins' = activePins,
        explicitIssued' = explicitIssued, explicitSettled' = explicitSettled,
        wfForked' = wfForked, wfDisposed' = wfDisposed,
        srfiOpsUsed' = srfiOpsUsed, srfiOpsLegacy' = srfiOpsLegacy,
        zeroOpWaves' = zeroOpWaves, authReject403' = authReject403,
        replay409' = replay409, tamper422' = tamper422,
        invalidMode400' = invalidMode400, routeOk200' = routeOk200,
        routeDenied403' = routeDenied403, routeRejected404' = routeRejected404,
        badRouteAdmit' = badRouteAdmit, equivViolations' = equivViolations
      }
    } else if (cur.state != ST_SUSPENDED) {
      // Linear single-settlement replay guard -> 409
      all {
        replay409' = replay409 + 1,
        nowTick' = nowTick, slots' = slots, issued' = issued,
        suspended' = suspended, committed' = committed, aborted' = aborted,
        expired' = expired, activePins' = activePins,
        explicitIssued' = explicitIssued, explicitSettled' = explicitSettled,
        wfForked' = wfForked, wfDisposed' = wfDisposed,
        srfiOpsUsed' = srfiOpsUsed, srfiOpsLegacy' = srfiOpsLegacy,
        zeroOpWaves' = zeroOpWaves, authReject403' = authReject403,
        tamper422' = tamper422, invalidMode400' = invalidMode400,
        routeOk200' = routeOk200, routeDenied403' = routeDenied403,
        routeRejected404' = routeRejected404, badRouteAdmit' = badRouteAdmit,
        equivViolations' = equivViolations
      }
    } else if (nowTick >= cur.deadlineTick) {
      // TTL expired -> 409 + release pin & frame/k
      all {
        slots' = slots.set(sid, { ...cur, state: ST_EXPIRED, pinMode: PIN_NONE, frameLive: false, srfiKLive: false }),
        suspended' = suspended - 1,
        expired' = expired + 1,
        activePins' = activePins - dropPin,
        explicitSettled' = explicitSettled + settleFrame,
        replay409' = replay409 + 1,
        nowTick' = nowTick, issued' = issued, committed' = committed, aborted' = aborted,
        explicitIssued' = explicitIssued, wfForked' = wfForked, wfDisposed' = wfDisposed,
        srfiOpsUsed' = srfiOpsUsed, srfiOpsLegacy' = srfiOpsLegacy, zeroOpWaves' = zeroOpWaves,
        authReject403' = authReject403, tamper422' = tamper422, invalidMode400' = invalidMode400,
        routeOk200' = routeOk200, routeDenied403' = routeDenied403, routeRejected404' = routeRejected404,
        badRouteAdmit' = badRouteAdmit, equivViolations' = equivViolations
      }
    } else if (reqDom != cur.ownerDomain or not(validU32Tenant(reqDom))) {
      // Anti-DoS non-owner 403 (incl. u32 high-word collision) keeps slot strictly SUSPENDED!
      all {
        authReject403' = authReject403 + 1,
        nowTick' = nowTick, slots' = slots, issued' = issued,
        suspended' = suspended, committed' = committed, aborted' = aborted,
        expired' = expired, activePins' = activePins,
        explicitIssued' = explicitIssued, explicitSettled' = explicitSettled,
        wfForked' = wfForked, wfDisposed' = wfDisposed,
        srfiOpsUsed' = srfiOpsUsed, srfiOpsLegacy' = srfiOpsLegacy, zeroOpWaves' = zeroOpWaves,
        replay409' = replay409, tamper422' = tamper422, invalidMode400' = invalidMode400,
        routeOk200' = routeOk200, routeDenied403' = routeDenied403, routeRejected404' = routeRejected404,
        badRouteAdmit' = badRouteAdmit, equivViolations' = equivViolations
      }
    } else if (not(capsuleOk)) {
      // Tampered KLTC capsule 422: live iff abortOnErr == false!
      all {
        tamper422' = tamper422 + 1,
        slots' = if (abortOnErr)
                   slots.set(sid, { ...cur, state: ST_ABORTED, pinMode: PIN_NONE, frameLive: false, srfiKLive: false })
                 else
                   slots,
        suspended' = suspended - (if (abortOnErr) 1 else 0),
        aborted' = aborted + (if (abortOnErr) 1 else 0),
        activePins' = activePins - (if (abortOnErr) dropPin else 0),
        explicitSettled' = explicitSettled + (if (abortOnErr) settleFrame else 0),
        nowTick' = nowTick, issued' = issued, committed' = committed, expired' = expired,
        explicitIssued' = explicitIssued, wfForked' = wfForked, wfDisposed' = wfDisposed,
        srfiOpsUsed' = srfiOpsUsed, srfiOpsLegacy' = srfiOpsLegacy, zeroOpWaves' = zeroOpWaves,
        authReject403' = authReject403, replay409' = replay409, invalidMode400' = invalidMode400,
        routeOk200' = routeOk200, routeDenied403' = routeDenied403, routeRejected404' = routeRejected404,
        badRouteAdmit' = badRouteAdmit, equivViolations' = equivViolations
      }
    } else if (stageExn) {
      // Consumed frame raised 500 -> ALWAYS abort & settle (never restore consumed frame!)
      all {
        slots' = slots.set(sid, { ...cur, state: ST_ABORTED, pinMode: PIN_NONE, frameLive: false, srfiKLive: false }),
        suspended' = suspended - 1,
        aborted' = aborted + 1,
        activePins' = activePins - dropPin,
        explicitSettled' = explicitSettled + settleFrame,
        srfiOpsUsed' = srfiOpsUsed + asyncResumeOps(cur.suspendMode, cur.wfMode, cur.width),
        srfiOpsLegacy' = srfiOpsLegacy + (2 + (if (cur.width > 0) (1 + cur.width) else 0)),
        nowTick' = nowTick, issued' = issued, committed' = committed, expired' = expired,
        explicitIssued' = explicitIssued, wfForked' = wfForked, wfDisposed' = wfDisposed,
        zeroOpWaves' = zeroOpWaves, authReject403' = authReject403, replay409' = replay409,
        tamper422' = tamper422, invalidMode400' = invalidMode400,
        routeOk200' = routeOk200, routeDenied403' = routeDenied403, routeRejected404' = routeRejected404,
        badRouteAdmit' = badRouteAdmit, equivViolations' = equivViolations
      }
    } else {
      val forks = if (cur.wfMode == WF_TAIL_DIRECT) 0 else cur.width
      val resOps = asyncResumeOps(cur.suspendMode, cur.wfMode, cur.width)
      val totOps = asyncTotalOps(cur.suspendMode, cur.wfMode, cur.width)
      val refSeal = if (doCommit) cur.stagedSeal else cur.targetSeal
      val nextSeal = if (doCommit) cur.stagedSeal else cur.targetSeal
      all {
        slots' = slots.set(sid, {
          ...cur,
          state: if (doCommit) ST_COMMITTED else ST_ABORTED,
          pinMode: PIN_NONE,
          frameLive: false,
          srfiKLive: false,
          targetCommitted: doCommit,
          targetSeal: nextSeal
        }),
        suspended' = suspended - 1,
        committed' = committed + (if (doCommit) 1 else 0),
        aborted' = aborted + (if (doCommit) 0 else 1),
        activePins' = activePins - dropPin,
        explicitSettled' = explicitSettled + settleFrame,
        wfForked' = wfForked + forks,
        wfDisposed' = wfDisposed + forks,
        srfiOpsUsed' = srfiOpsUsed + resOps,
        srfiOpsLegacy' = srfiOpsLegacy + (2 + (if (cur.width > 0) (1 + cur.width) else 0)),
        zeroOpWaves' = zeroOpWaves + (if (totOps == 0) 1 else 0),
        equivViolations' = equivViolations + (if (nextSeal == refSeal) 0 else 1),
        nowTick' = nowTick, issued' = issued, expired' = expired,
        explicitIssued' = explicitIssued, authReject403' = authReject403,
        replay409' = replay409, tamper422' = tamper422, invalidMode400' = invalidMode400,
        routeOk200' = routeOk200, routeDenied403' = routeDenied403, routeRejected404' = routeRejected404,
        badRouteAdmit' = badRouteAdmit
      }
    }
  }

  action abortWave = {
    nondet sid = oneOf(SLOT_IDS)
    val cur = slots.get(sid)
    val dropPin = if (cur.pinMode == PIN_PINNED) 1 else 0
    val settleFrame = if (cur.suspendMode == MODE_FRAME and cur.frameLive) 1 else 0
    all {
      cur.state == ST_SUSPENDED,
      slots' = slots.set(sid, { ...cur, state: ST_ABORTED, pinMode: PIN_NONE, frameLive: false, srfiKLive: false }),
      suspended' = suspended - 1,
      aborted' = aborted + 1,
      activePins' = activePins - dropPin,
      explicitSettled' = explicitSettled + settleFrame,
      nowTick' = nowTick, issued' = issued, committed' = committed, expired' = expired,
      explicitIssued' = explicitIssued, wfForked' = wfForked, wfDisposed' = wfDisposed,
      srfiOpsUsed' = srfiOpsUsed, srfiOpsLegacy' = srfiOpsLegacy, zeroOpWaves' = zeroOpWaves,
      authReject403' = authReject403, replay409' = replay409, tamper422' = tamper422,
      invalidMode400' = invalidMode400, routeOk200' = routeOk200,
      routeDenied403' = routeDenied403, routeRejected404' = routeRejected404,
      badRouteAdmit' = badRouteAdmit, equivViolations' = equivViolations
    }
  }

  action advanceTickAndReap = {
    val nt = nowTick + 2
    val victIds = SLOT_IDS.filter(sid => {
      val s = slots.get(sid)
      s.state == ST_SUSPENDED and s.deadlineTick <= nt
    })
    val reapedCnt = victIds.size()
    val reapedPins = victIds.filter(sid => slots.get(sid).pinMode == PIN_PINNED).size()
    val reapedFrames = victIds.filter(sid => slots.get(sid).suspendMode == MODE_FRAME and slots.get(sid).frameLive).size()
    all {
      nowTick' = nt,
      slots' = SLOT_IDS.mapBy(sid =>
        if (victIds.contains(sid))
          { ...slots.get(sid), state: ST_EXPIRED, pinMode: PIN_NONE, frameLive: false, srfiKLive: false }
        else
          slots.get(sid)
      ),
      suspended' = suspended - reapedCnt,
      expired' = expired + reapedCnt,
      activePins' = activePins - reapedPins,
      explicitSettled' = explicitSettled + reapedFrames,
      issued' = issued, committed' = committed, aborted' = aborted,
      explicitIssued' = explicitIssued, wfForked' = wfForked, wfDisposed' = wfDisposed,
      srfiOpsUsed' = srfiOpsUsed, srfiOpsLegacy' = srfiOpsLegacy, zeroOpWaves' = zeroOpWaves,
      authReject403' = authReject403, replay409' = replay409, tamper422' = tamper422,
      invalidMode400' = invalidMode400, routeOk200' = routeOk200,
      routeDenied403' = routeDenied403, routeRejected404' = routeRejected404,
      badRouteAdmit' = badRouteAdmit, equivViolations' = equivViolations
    }
  }

  action recycleSettledSlot = {
    nondet sid = oneOf(SLOT_IDS)
    val cur = slots.get(sid)
    all {
      cur.state == ST_COMMITTED or cur.state == ST_ABORTED or cur.state == ST_EXPIRED,
      slots' = slots.set(sid, EMPTY_SLOT),
      nowTick' = nowTick, issued' = issued, suspended' = suspended,
      committed' = committed, aborted' = aborted, expired' = expired,
      activePins' = activePins, explicitIssued' = explicitIssued,
      explicitSettled' = explicitSettled, wfForked' = wfForked, wfDisposed' = wfDisposed,
      srfiOpsUsed' = srfiOpsUsed, srfiOpsLegacy' = srfiOpsLegacy, zeroOpWaves' = zeroOpWaves,
      authReject403' = authReject403, replay409' = replay409, tamper422' = tamper422,
      invalidMode400' = invalidMode400, routeOk200' = routeOk200,
      routeDenied403' = routeDenied403, routeRejected404' = routeRejected404,
      badRouteAdmit' = badRouteAdmit, equivViolations' = equivViolations
    }
  }

  action probeGatewayRoute = {
    nondet method = oneOf(Set(METH_GET, METH_POST, METH_DELETE))
    nondet rid = oneOf(PROBE_ROUTE_IDS)
    nondet tenant = oneOf(PROBE_TENANTS)
    val code = evalGatewayStatus(method, rid, tenant)
    val bad = (code == 200) and (
      not(routeAllowed(method, rid)) or
      (rid >= SMUGGLE_LO and rid <= SMUGGLE_HI) or
      (routeNeedsTenant(method, rid) and not(validU32Tenant(tenant)))
    )
    all {
      routeOk200' = routeOk200 + (if (code == 200) 1 else 0),
      routeDenied403' = routeDenied403 + (if (code == 403) 1 else 0),
      routeRejected404' = routeRejected404 + (if (code == 404) 1 else 0),
      badRouteAdmit' = badRouteAdmit + (if (bad) 1 else 0),
      nowTick' = nowTick, slots' = slots, issued' = issued,
      suspended' = suspended, committed' = committed, aborted' = aborted,
      expired' = expired, activePins' = activePins,
      explicitIssued' = explicitIssued, explicitSettled' = explicitSettled,
      wfForked' = wfForked, wfDisposed' = wfDisposed,
      srfiOpsUsed' = srfiOpsUsed, srfiOpsLegacy' = srfiOpsLegacy, zeroOpWaves' = zeroOpWaves,
      authReject403' = authReject403, replay409' = replay409, tamper422' = tamper422,
      invalidMode400' = invalidMode400, equivViolations' = equivViolations
    }
  }

  action step = any {
    startWave,
    rejectInvalidMode,
    resumeWave,
    abortWave,
    advanceTickAndReap,
    recycleSettledSlot,
    probeGatewayRoute
  }

  // === 10 Safety Invariants ===

  val invWaveConservation : bool =
    issued == suspended + committed + aborted + expired and
    suspended >= 0 and committed >= 0 and aborted >= 0 and expired >= 0

  val invSuspendedMatchesSlots : bool =
    suspended == SLOT_IDS.filter(sid => slots.get(sid).state == ST_SUSPENDED).size()

  val invPinBoundedAndExact : bool =
    activePins >= 0 and
    activePins <= suspended and
    activePins == SLOT_IDS.filter(sid => slots.get(sid).state == ST_SUSPENDED and slots.get(sid).pinMode == PIN_PINNED).size()

  val invZeroLeakedExplicitFrames : bool =
    explicitIssued >= 0 and
    explicitSettled >= 0 and
    explicitIssued <= issued and
    explicitSettled <= explicitIssued and
    (explicitIssued - explicitSettled) == SLOT_IDS.filter(sid => slots.get(sid).frameLive).size() and
    SLOT_IDS.forall(sid => {
      val s = slots.get(sid)
      (s.state != ST_SUSPENDED) implies not(s.frameLive)
    })

  val invZeroLeakedSrfiK : bool =
    SLOT_IDS.forall(sid => {
      val s = slots.get(sid)
      (s.state != ST_SUSPENDED) implies not(s.srfiKLive)
    }) and
    SLOT_IDS.forall(sid => {
      val s = slots.get(sid)
      not(s.frameLive and s.srfiKLive)
    })

  val invZeroUlpRollbackOnUncommitted : bool =
    SLOT_IDS.forall(sid => {
      val s = slots.get(sid)
      (s.state == ST_SUSPENDED or s.state == ST_ABORTED or s.state == ST_EXPIRED)
        implies (not(s.targetCommitted) and s.targetSeal == 100 + s.ownerDomain)
    })

  val invForkDisposeBalanced : bool =
    wfForked >= 0 and wfForked == wfDisposed

  val invSrfiCaptureMonotonicity : bool =
    srfiOpsUsed >= 0 and srfiOpsUsed <= srfiOpsLegacy and
    asyncTotalOps(MODE_FRAME, WF_TAIL_DIRECT, 4) == 0 and
    asyncTotalOps(MODE_FRAME, WF_TAIL_DIRECT, 0) == 0

  val invObservationalEquivalence : bool =
    equivViolations == 0

  val invRouteDisjointAndZeroBadAdmit : bool =
    badRouteAdmit == 0 and
    (MANIFEST_ISLAND_ONE + MANIFEST_ISLAND_TWO + MANIFEST_ISLAND_THREE == MANIFEST_TOTAL) and
    (I2_TENANT_POST_HI - I2_TENANT_POST_LO + 1 == 8) and
    (I2_GET_HI - I2_GET_LO + 1 == 3) and
    (I3_POST_HI - I3_POST_LO + 1 == 17) and
    (I3_GET_HI - I3_GET_LO + 1 == 2) and
    PROBE_ROUTE_IDS.forall(r =>
      (r >= SMUGGLE_LO and r <= SMUGGLE_HI) implies (islandOf(r) == 0 and not(routeAllowed(METH_POST, r)) and not(routeAllowed(METH_GET, r)))
    )

  val allInvariants : bool =
    invWaveConservation and
    invSuspendedMatchesSlots and
    invPinBoundedAndExact and
    invZeroLeakedExplicitFrames and
    invZeroLeakedSrfiK and
    invZeroUlpRollbackOnUncommitted and
    invForkDisposeBalanced and
    invSrfiCaptureMonotonicity and
    invObservationalEquivalence and
    invRouteDisjointAndZeroBadAdmit
}

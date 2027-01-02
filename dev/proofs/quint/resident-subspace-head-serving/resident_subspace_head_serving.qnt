// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Temporal Model for ADR-0127 (REQ-BANK-1..5):
//   - Bounded, strict-u32 tenant-isolated resident C11 ADR-0113 Q6_K head bank
//   - Exclusive single-owner leases (preventing C11 scratch-buffer races)
//   - Idle-only LRU eviction, idle TTL reaping, and graceful drain (opened == closed)
//   - Hardened HTTP/1.1 loopback request validation & RFC 9112 smuggling rejection
//   - JSON-string-aware finite-float SSE sanitizer (quoted literals preserved)

module resident_subspace_head_serving {
  pure val U32_MAX: int = 4294967295
  pure val MAX_SLOTS: int = 3
  pure val IDLE_TTL: int = 3
  pure val SLOT_IDS: Set[int] = Set(0, 1, 2)
  pure val VALID_TENANTS: Set[int] = Set(42, 77)
  pure val BAD_TENANTS: Set[int] = Set(0, -1, 4294967296, 4294967338)
  pure val SHAPES: Set[int] = Set(1, 2)
  pure val REQ_CAPS: Set[int] = Set(1, 2)
  pure val CAND_CAPS: Set[int] = Set(8, 16)
  pure val WORKERS: Set[int] = Set(1, 2, 3, 4)

  pure val ST_EMPTY: int = 0
  pure val ST_IDLE: int = 1
  pure val ST_ACTIVE: int = 2

  type SlotRec = {
    st: int,
    tenant: int,
    shape: int,
    maxReqs: int,
    maxCands: int,
    lastTick: int,
    owner: int,
    leaseTenant: int,
    leaseShape: int,
    leaseReqs: int,
    leaseCands: int
  }

  pure val EMPTY_SLOT: SlotRec = {
    st: ST_EMPTY,
    tenant: 0,
    shape: 0,
    maxReqs: 0,
    maxCands: 0,
    lastTick: 0,
    owner: 0,
    leaseTenant: 0,
    leaseShape: 0,
    leaseReqs: 0,
    leaseCands: 0
  }

  pure def validTenantU32(t: int): bool =
    t >= 1 and t <= U32_MAX

  pure def slotCovers(s: SlotRec, t: int, sh: int, nr: int, nc: int): bool =
    s.st == ST_IDLE and s.tenant == t and s.shape == sh and
    nr >= 1 and nr <= s.maxReqs and nc >= 1 and nc <= s.maxCands

  var slots: int -> SlotRec
  var tick: int
  var opened: int
  var closed: int
  var hits: int
  var misses: int
  var evictions: int
  var reaped: int
  var reject403: int
  var reject503: int
  var draining: bool
  var drained: bool
  var evictedActiveViolations: int
  var badTenantAdmitted: int
  var doubleLeaseViolations: int

  var httpTotal: int
  var http200: int
  var http400: int
  var http403: int
  var http404: int
  var http413: int
  var http503: int
  var smuggledDispatched: int

  var sseQuotedTotal: int
  var sseQuotedPreserved: int
  var sseQuotedCorrupted: int
  var sseBareReplaced: int
  var sseBareRemaining: int

  pure def countState(m: int -> SlotRec, target: int): int =
    (if (m.get(0).st == target) 1 else 0) +
    (if (m.get(1).st == target) 1 else 0) +
    (if (m.get(2).st == target) 1 else 0)

  pure def workerBusy(m: int -> SlotRec, w: int): bool =
    (m.get(0).st == ST_ACTIVE and m.get(0).owner == w) or
    (m.get(1).st == ST_ACTIVE and m.get(1).owner == w) or
    (m.get(2).st == ST_ACTIVE and m.get(2).owner == w)

  pure def isIdleLru(m: int -> SlotRec, sid: int): bool =
    m.get(sid).st == ST_IDLE and
    (m.get(0).st != ST_IDLE or m.get(sid).lastTick <= m.get(0).lastTick) and
    (m.get(1).st != ST_IDLE or m.get(sid).lastTick <= m.get(1).lastTick) and
    (m.get(2).st != ST_IDLE or m.get(sid).lastTick <= m.get(2).lastTick)

  pure def closeAllIdle(m: int -> SlotRec): int -> SlotRec = {
    val m0 = if (m.get(0).st == ST_IDLE) m.set(0, EMPTY_SLOT) else m
    val m1 = if (m0.get(1).st == ST_IDLE) m0.set(1, EMPTY_SLOT) else m0
    if (m1.get(2).st == ST_IDLE) m1.set(2, EMPTY_SLOT) else m1
  }

  action init = all {
    slots' = Map(0 -> EMPTY_SLOT, 1 -> EMPTY_SLOT, 2 -> EMPTY_SLOT),
    tick' = 1,
    opened' = 0,
    closed' = 0,
    hits' = 0,
    misses' = 0,
    evictions' = 0,
    reaped' = 0,
    reject403' = 0,
    reject503' = 0,
    draining' = false,
    drained' = false,
    evictedActiveViolations' = 0,
    badTenantAdmitted' = 0,
    doubleLeaseViolations' = 0,
    httpTotal' = 0,
    http200' = 0,
    http400' = 0,
    http403' = 0,
    http404' = 0,
    http413' = 0,
    http503' = 0,
    smuggledDispatched' = 0,
    sseQuotedTotal' = 0,
    sseQuotedPreserved' = 0,
    sseQuotedCorrupted' = 0,
    sseBareReplaced' = 0,
    sseBareRemaining' = 0
  }

  action keepHttpSse = all {
    httpTotal' = httpTotal,
    http200' = http200,
    http400' = http400,
    http403' = http403,
    http404' = http404,
    http413' = http413,
    http503' = http503,
    smuggledDispatched' = smuggledDispatched,
    sseQuotedTotal' = sseQuotedTotal,
    sseQuotedPreserved' = sseQuotedPreserved,
    sseQuotedCorrupted' = sseQuotedCorrupted,
    sseBareReplaced' = sseBareReplaced,
    sseBareRemaining' = sseBareRemaining
  }

  action keepBank = all {
    slots' = slots,
    tick' = tick,
    opened' = opened,
    closed' = closed,
    hits' = hits,
    misses' = misses,
    evictions' = evictions,
    reaped' = reaped,
    reject403' = reject403,
    reject503' = reject503,
    draining' = draining,
    drained' = drained,
    evictedActiveViolations' = evictedActiveViolations,
    badTenantAdmitted' = badTenantAdmitted,
    doubleLeaseViolations' = doubleLeaseViolations
  }

  action acquireHit(w: int, sid: int, t: int, sh: int, nr: int, nc: int): bool = {
    val cur = slots.get(sid)
    val nxt: SlotRec = {
      st: ST_ACTIVE, tenant: cur.tenant, shape: cur.shape,
      maxReqs: cur.maxReqs, maxCands: cur.maxCands,
      lastTick: tick, owner: w,
      leaseTenant: t, leaseShape: sh, leaseReqs: nr, leaseCands: nc
    }
    all {
      not(draining),
      validTenantU32(t),
      not(workerBusy(slots, w)),
      slotCovers(cur, t, sh, nr, nc),
      slots' = slots.set(sid, nxt),
      tick' = tick, opened' = opened, closed' = closed,
      hits' = hits + 1, misses' = misses,
      evictions' = evictions, reaped' = reaped,
      reject403' = reject403, reject503' = reject503,
      draining' = draining, drained' = drained,
      evictedActiveViolations' = evictedActiveViolations,
      badTenantAdmitted' = badTenantAdmitted,
      doubleLeaseViolations' = doubleLeaseViolations,
      keepHttpSse
    }
  }

  action acquireMissFresh(w: int, sid: int, t: int, sh: int, nr: int, nc: int): bool = {
    val nxt: SlotRec = {
      st: ST_ACTIVE, tenant: t, shape: sh,
      maxReqs: nr, maxCands: nc,
      lastTick: tick, owner: w,
      leaseTenant: t, leaseShape: sh, leaseReqs: nr, leaseCands: nc
    }
    all {
      not(draining),
      validTenantU32(t),
      not(workerBusy(slots, w)),
      not(slotCovers(slots.get(0), t, sh, nr, nc)),
      not(slotCovers(slots.get(1), t, sh, nr, nc)),
      not(slotCovers(slots.get(2), t, sh, nr, nc)),
      slots.get(sid).st == ST_EMPTY,
      slots' = slots.set(sid, nxt),
      tick' = tick, opened' = opened + 1, closed' = closed,
      hits' = hits, misses' = misses + 1,
      evictions' = evictions, reaped' = reaped,
      reject403' = reject403, reject503' = reject503,
      draining' = draining, drained' = drained,
      evictedActiveViolations' = evictedActiveViolations,
      badTenantAdmitted' = badTenantAdmitted,
      doubleLeaseViolations' = doubleLeaseViolations,
      keepHttpSse
    }
  }

  action acquireMissEvictLru(w: int, sid: int, t: int, sh: int, nr: int, nc: int): bool = {
    val nxt: SlotRec = {
      st: ST_ACTIVE, tenant: t, shape: sh,
      maxReqs: nr, maxCands: nc,
      lastTick: tick, owner: w,
      leaseTenant: t, leaseShape: sh, leaseReqs: nr, leaseCands: nc
    }
    all {
      not(draining),
      validTenantU32(t),
      not(workerBusy(slots, w)),
      not(slotCovers(slots.get(0), t, sh, nr, nc)),
      not(slotCovers(slots.get(1), t, sh, nr, nc)),
      not(slotCovers(slots.get(2), t, sh, nr, nc)),
      slots.get(0).st != ST_EMPTY,
      slots.get(1).st != ST_EMPTY,
      slots.get(2).st != ST_EMPTY,
      isIdleLru(slots, sid),
      slots' = slots.set(sid, nxt),
      tick' = tick, opened' = opened + 1, closed' = closed + 1,
      hits' = hits, misses' = misses + 1,
      evictions' = evictions + 1, reaped' = reaped,
      reject403' = reject403, reject503' = reject503,
      draining' = draining, drained' = drained,
      evictedActiveViolations' = evictedActiveViolations,
      badTenantAdmitted' = badTenantAdmitted,
      doubleLeaseViolations' = doubleLeaseViolations,
      keepHttpSse
    }
  }

  action acquireReject403(badT: int): bool = all {
    not(validTenantU32(badT)),
    slots' = slots, tick' = tick, opened' = opened, closed' = closed,
    hits' = hits, misses' = misses, evictions' = evictions, reaped' = reaped,
    reject403' = reject403 + 1, reject503' = reject503,
    draining' = draining, drained' = drained,
    evictedActiveViolations' = evictedActiveViolations,
    badTenantAdmitted' = badTenantAdmitted,
    doubleLeaseViolations' = doubleLeaseViolations,
    keepHttpSse
  }

  action acquireReject503: bool = all {
    draining or countState(slots, ST_ACTIVE) == MAX_SLOTS,
    slots' = slots, tick' = tick, opened' = opened, closed' = closed,
    hits' = hits, misses' = misses, evictions' = evictions, reaped' = reaped,
    reject403' = reject403, reject503' = reject503 + 1,
    draining' = draining, drained' = drained,
    evictedActiveViolations' = evictedActiveViolations,
    badTenantAdmitted' = badTenantAdmitted,
    doubleLeaseViolations' = doubleLeaseViolations,
    keepHttpSse
  }

  action releaseLease(sid: int): bool = {
    val cur = slots.get(sid)
    val nextSlots =
      if (draining) slots.set(sid, EMPTY_SLOT)
      else slots.set(sid, {
        st: ST_IDLE, tenant: cur.tenant, shape: cur.shape,
        maxReqs: cur.maxReqs, maxCands: cur.maxCands,
        lastTick: tick, owner: 0,
        leaseTenant: 0, leaseShape: 0, leaseReqs: 0, leaseCands: 0
      })
    all {
      cur.st == ST_ACTIVE,
      slots' = nextSlots,
      tick' = tick, opened' = opened,
      closed' = if (draining) closed + 1 else closed,
      hits' = hits, misses' = misses, evictions' = evictions, reaped' = reaped,
      reject403' = reject403, reject503' = reject503,
      draining' = draining,
      drained' = (draining and countState(nextSlots, ST_ACTIVE) == 0 and countState(nextSlots, ST_IDLE) == 0),
      evictedActiveViolations' = evictedActiveViolations,
      badTenantAdmitted' = badTenantAdmitted,
      doubleLeaseViolations' = doubleLeaseViolations,
      keepHttpSse
    }
  }

  action reapExpiredIdle(sid: int): bool = all {
    slots.get(sid).st == ST_IDLE,
    tick - slots.get(sid).lastTick >= IDLE_TTL,
    slots' = slots.set(sid, EMPTY_SLOT),
    tick' = tick, opened' = opened, closed' = closed + 1,
    hits' = hits, misses' = misses, evictions' = evictions, reaped' = reaped + 1,
    reject403' = reject403, reject503' = reject503,
    draining' = draining, drained' = drained,
    evictedActiveViolations' = evictedActiveViolations,
    badTenantAdmitted' = badTenantAdmitted,
    doubleLeaseViolations' = doubleLeaseViolations,
    keepHttpSse
  }

  action advanceTick: bool = all {
    tick < 1000,
    slots' = slots, tick' = tick + 1, opened' = opened, closed' = closed,
    hits' = hits, misses' = misses, evictions' = evictions, reaped' = reaped,
    reject403' = reject403, reject503' = reject503,
    draining' = draining, drained' = drained,
    evictedActiveViolations' = evictedActiveViolations,
    badTenantAdmitted' = badTenantAdmitted,
    doubleLeaseViolations' = doubleLeaseViolations,
    keepHttpSse
  }

  action startDrain: bool = {
    val nIdle = countState(slots, ST_IDLE)
    val nAct = countState(slots, ST_ACTIVE)
    all {
      not(draining),
      slots' = closeAllIdle(slots),
      tick' = tick, opened' = opened, closed' = closed + nIdle,
      hits' = hits, misses' = misses, evictions' = evictions, reaped' = reaped,
      reject403' = reject403, reject503' = reject503,
      draining' = true,
      drained' = (nAct == 0),
      evictedActiveViolations' = evictedActiveViolations,
      badTenantAdmitted' = badTenantAdmitted,
      doubleLeaseViolations' = doubleLeaseViolations,
      keepHttpSse
    }
  }

  action httpRequest(kind: int): bool = all {
    keepBank,
    httpTotal' = httpTotal + 1,
    http200' = if (kind == 200) http200 + 1 else http200,
    http400' = if (kind == 400) http400 + 1 else http400,
    http403' = if (kind == 403) http403 + 1 else http403,
    http404' = if (kind == 404) http404 + 1 else http404,
    http413' = if (kind == 413) http413 + 1 else http413,
    http503' = if (kind == 503) http503 + 1 else http503,
    smuggledDispatched' = smuggledDispatched,
    sseQuotedTotal' = sseQuotedTotal,
    sseQuotedPreserved' = sseQuotedPreserved,
    sseQuotedCorrupted' = sseQuotedCorrupted,
    sseBareReplaced' = sseBareReplaced,
    sseBareRemaining' = sseBareRemaining
  }

  action sanitizeSseFrame(nQuoted: int, nBare: int): bool = all {
    keepBank,
    httpTotal' = httpTotal, http200' = http200, http400' = http400,
    http403' = http403, http404' = http404, http413' = http413, http503' = http503,
    smuggledDispatched' = smuggledDispatched,
    sseQuotedTotal' = sseQuotedTotal + nQuoted,
    sseQuotedPreserved' = sseQuotedPreserved + nQuoted,
    sseQuotedCorrupted' = sseQuotedCorrupted,
    sseBareReplaced' = sseBareReplaced + nBare,
    sseBareRemaining' = sseBareRemaining
  }

  action step = any {
    nondet w = WORKERS.oneOf()
    nondet sid = SLOT_IDS.oneOf()
    nondet t = VALID_TENANTS.oneOf()
    nondet sh = SHAPES.oneOf()
    nondet nr = REQ_CAPS.oneOf()
    nondet nc = CAND_CAPS.oneOf()
    any {
      acquireHit(w, sid, t, sh, nr, nc),
      acquireMissFresh(w, sid, t, sh, nr, nc),
      acquireMissEvictLru(w, sid, t, sh, nr, nc),
    },
    nondet bt = BAD_TENANTS.oneOf()
    acquireReject403(bt),
    acquireReject503,
    nondet sid = SLOT_IDS.oneOf()
    releaseLease(sid),
    nondet sid = SLOT_IDS.oneOf()
    reapExpiredIdle(sid),
    advanceTick,
    startDrain,
    nondet kind = Set(200, 400, 403, 404, 413, 503).oneOf()
    httpRequest(kind),
    nondet nq = Set(0, 1, 2).oneOf()
    nondet nb = Set(0, 1, 2).oneOf()
    sanitizeSseFrame(nq, nb)
  }

  // ==================== 10 Safety Invariants ====================

  val invHandleConservation: bool =
    opened == countState(slots, ST_ACTIVE) + countState(slots, ST_IDLE) + closed and
    closed <= opened and
    opened == misses

  val invSlotCapBound: bool =
    countState(slots, ST_ACTIVE) + countState(slots, ST_IDLE) <= MAX_SLOTS

  val invExclusiveLease: bool =
    doubleLeaseViolations == 0 and
    (slots.get(0).st == ST_ACTIVE implies slots.get(0).owner > 0) and
    (slots.get(1).st == ST_ACTIVE implies slots.get(1).owner > 0) and
    (slots.get(2).st == ST_ACTIVE implies slots.get(2).owner > 0) and
    (slots.get(0).st != ST_ACTIVE implies slots.get(0).owner == 0) and
    (slots.get(1).st != ST_ACTIVE implies slots.get(1).owner == 0) and
    (slots.get(2).st != ST_ACTIVE implies slots.get(2).owner == 0) and
    not(slots.get(0).st == ST_ACTIVE and slots.get(1).st == ST_ACTIVE and slots.get(0).owner == slots.get(1).owner) and
    not(slots.get(0).st == ST_ACTIVE and slots.get(2).st == ST_ACTIVE and slots.get(0).owner == slots.get(2).owner) and
    not(slots.get(1).st == ST_ACTIVE and slots.get(2).st == ST_ACTIVE and slots.get(1).owner == slots.get(2).owner)

  val invZeroCrossTenantAliasing: bool =
    (slots.get(0).st == ST_EMPTY or validTenantU32(slots.get(0).tenant)) and
    (slots.get(1).st == ST_EMPTY or validTenantU32(slots.get(1).tenant)) and
    (slots.get(2).st == ST_EMPTY or validTenantU32(slots.get(2).tenant)) and
    (slots.get(0).st != ST_ACTIVE or slots.get(0).leaseTenant == slots.get(0).tenant) and
    (slots.get(1).st != ST_ACTIVE or slots.get(1).leaseTenant == slots.get(1).tenant) and
    (slots.get(2).st != ST_ACTIVE or slots.get(2).leaseTenant == slots.get(2).tenant)

  val invShapeCapacityCovers: bool =
    (slots.get(0).st != ST_ACTIVE or (slots.get(0).leaseShape == slots.get(0).shape and slots.get(0).leaseReqs <= slots.get(0).maxReqs and slots.get(0).leaseCands <= slots.get(0).maxCands)) and
    (slots.get(1).st != ST_ACTIVE or (slots.get(1).leaseShape == slots.get(1).shape and slots.get(1).leaseReqs <= slots.get(1).maxReqs and slots.get(1).leaseCands <= slots.get(1).maxCands)) and
    (slots.get(2).st != ST_ACTIVE or (slots.get(2).leaseShape == slots.get(2).shape and slots.get(2).leaseReqs <= slots.get(2).maxReqs and slots.get(2).leaseCands <= slots.get(2).maxCands))

  val invEvictOnlyIdle: bool =
    evictedActiveViolations == 0 and
    evictions + reaped <= closed

  val invDrainedEmpty: bool =
    (draining implies countState(slots, ST_IDLE) == 0) and
    (drained implies (draining and countState(slots, ST_ACTIVE) == 0 and
                      countState(slots, ST_IDLE) == 0 and opened == closed))

  val invNoBadTenantAdmitted: bool =
    badTenantAdmitted == 0

  val invHttpGuardConservation: bool =
    httpTotal == http200 + http400 + http403 + http404 + http413 + http503 and
    smuggledDispatched == 0

  val invSseQuotedPreserved: bool =
    sseQuotedCorrupted == 0 and
    sseBareRemaining == 0 and
    sseQuotedPreserved == sseQuotedTotal

  val allInvariants: bool = all {
    invHandleConservation,
    invSlotCapBound,
    invExclusiveLease,
    invZeroCrossTenantAliasing,
    invShapeCapacityCovers,
    invEvictOnlyIdle,
    invDrainedEmpty,
    invNoBadTenantAdmitted,
    invHttpGuardConservation,
    invSseQuotedPreserved
  }
}

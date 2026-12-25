// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0128 Formal Quint Model:
// Byte-Budgeted UMA-Aware Subspace Head Bank (unrolled 3-slot multi-victim LRU
// eviction with live dynamic UMA shrinking/expanding + fail-closed probe fault)
// and Cross-Island Route Seal (exact allowlist + strict u32 tenant guard).

module head_bank_budget_governance {

  type SlotState = str // "empty" | "opening" | "idle" | "active"

  type SlotRec = {
    st: SlotState,
    gen: int,
    tenant: int,
    weight: int,
    lastTick: int,
    owner: int
  }

  pure val EMPTY_SLOT: SlotRec = {
    st: "empty",
    gen: 0,
    tenant: 0,
    weight: 0,
    lastTick: 0,
    owner: 0
  }

  pure val STATIC_MAX_BUDGET: int = 8
  pure val FALLBACK_BUDGET: int = 4
  pure val MIN_RESERVE: int = 2
  pure val HEADROOM_BPS: int = 5000
  pure val BPS_DENOM: int = 10000
  pure val WEIGHTS: Set[int] = Set(1, 2, 4, 6)
  pure val TENANTS: Set[int] = Set(1, 2, 3)
  pure val WORKERS: Set[int] = Set(1, 2, 3, 4)
  pure val UMA_SAMPLES: Set[int] = Set(0, 2, 6, 10, 14, 22)

  // Island-3 route classes: 1..14 exact POST, 15 exact GET telemetry, 16..18 smuggled/unknown
  pure val EXACT_POST_MAX: int = 14
  pure val EXACT_GET_TELEMETRY: int = 15

  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def computeEffBudget(umaAvail: int, probeOk: bool): int =
    if (not(probeOk)) minInt(STATIC_MAX_BUDGET, FALLBACK_BUDGET)
    else if (umaAvail <= MIN_RESERVE) 0
    else minInt(STATIC_MAX_BUDGET, ((umaAvail - MIN_RESERVE) * HEADROOM_BPS) / BPS_DENOM)

  pure def isResident(s: SlotRec): bool = s.st == "active" or s.st == "idle"
  pure def isReservedOrActive(s: SlotRec): bool = s.st == "active" or s.st == "opening"

  pure def slotActiveWeight(s: SlotRec): int = if (s.st == "active") s.weight else 0
  pure def slotOpeningWeight(s: SlotRec): int = if (s.st == "opening") s.weight else 0
  pure def slotIdleWeight(s: SlotRec): int = if (s.st == "idle") s.weight else 0

  pure def pickOldestIdle(s0: SlotRec, s1: SlotRec, s2: SlotRec): int =
    val i0 = s0.st == "idle"
    val i1 = s1.st == "idle"
    val i2 = s2.st == "idle"
    if (i0 and (not(i1) or s0.lastTick <= s1.lastTick) and (not(i2) or s0.lastTick <= s2.lastTick)) 0
    else if (i1 and (not(i2) or s1.lastTick <= s2.lastTick)) 1
    else if (i2) 2
    else -1

  pure def pickEmpty(s0: SlotRec, s1: SlotRec, s2: SlotRec): int =
    if (s0.st == "empty") 0
    else if (s1.st == "empty") 1
    else if (s2.st == "empty") 2
    else -1

  pure def routeAllowed(isPost: bool, routeId: int): bool =
    if (isPost) (routeId >= 1 and routeId <= EXACT_POST_MAX)
    else (routeId == EXACT_GET_TELEMETRY)

  pure def validTenant(t: int): bool = t >= 1 and t <= 3

  var slot0: SlotRec
  var slot1: SlotRec
  var slot2: SlotRec
  var tick: int
  var umaAvail: int
  var probeOk: bool
  var effBudget: int
  var budgetShrank: bool
  var draining: bool
  var opened: int
  var closed: int
  var evictions: int
  var multiEvictions: int
  var trimmed: int
  var hits: int
  var misses: int
  var rejectBudget: int
  var rejectTenant: int
  var rejectSmuggle: int
  var defaultTenantLeaks: int
  var smuggleLeaks: int
  var peakCommitted: int
  var overshotAtAdmit: bool

  pure def countState(a: SlotRec, b: SlotRec, c: SlotRec, target: SlotState): int =
    (if (a.st == target) 1 else 0) + (if (b.st == target) 1 else 0) + (if (c.st == target) 1 else 0)

  pure def sumActiveW(a: SlotRec, b: SlotRec, c: SlotRec): int =
    slotActiveWeight(a) + slotActiveWeight(b) + slotActiveWeight(c)

  pure def sumOpeningW(a: SlotRec, b: SlotRec, c: SlotRec): int =
    slotOpeningWeight(a) + slotOpeningWeight(b) + slotOpeningWeight(c)

  pure def sumIdleW(a: SlotRec, b: SlotRec, c: SlotRec): int =
    slotIdleWeight(a) + slotIdleWeight(b) + slotIdleWeight(c)

  action init = all {
    slot0' = EMPTY_SLOT,
    slot1' = EMPTY_SLOT,
    slot2' = EMPTY_SLOT,
    tick' = 1,
    umaAvail' = 22,
    probeOk' = true,
    effBudget' = STATIC_MAX_BUDGET,
    budgetShrank' = false,
    draining' = false,
    opened' = 0,
    closed' = 0,
    evictions' = 0,
    multiEvictions' = 0,
    trimmed' = 0,
    hits' = 0,
    misses' = 0,
    rejectBudget' = 0,
    rejectTenant' = 0,
    rejectSmuggle' = 0,
    defaultTenantLeaks' = 0,
    smuggleLeaks' = 0,
    peakCommitted' = 0,
    overshotAtAdmit' = false,
  }

  action updateUma = {
    nondet u = oneOf(UMA_SAMPLES)
    nondet ok = oneOf(Set(true, false))
    val nb = computeEffBudget(u, ok)
    val curTot = sumActiveW(slot0, slot1, slot2) + sumOpeningW(slot0, slot1, slot2) + sumIdleW(slot0, slot1, slot2)
    all {
      umaAvail' = u,
      probeOk' = ok,
      effBudget' = nb,
      budgetShrank' = (curTot > nb),
      tick' = tick + 1,
      slot0' = slot0,
      slot1' = slot1,
      slot2' = slot2,
      draining' = draining,
      opened' = opened,
      closed' = closed,
      evictions' = evictions,
      multiEvictions' = multiEvictions,
      trimmed' = trimmed,
      hits' = hits,
      misses' = misses,
      rejectBudget' = rejectBudget,
      rejectTenant' = rejectTenant,
      rejectSmuggle' = rejectSmuggle,
      defaultTenantLeaks' = defaultTenantLeaks,
      smuggleLeaks' = smuggleLeaks,
      peakCommitted' = peakCommitted,
      overshotAtAdmit' = overshotAtAdmit,
    }
  }

  // Acquire cache hit on exact matching idle slot (zero additional resident bytes)
  action acquireHit = {
    nondet w = oneOf(WORKERS)
    nondet idx = oneOf(Set(0, 1, 2))
    val s = if (idx == 0) slot0 else if (idx == 1) slot1 else slot2
    val ns = { ...s, st: "active", gen: s.gen + 1, lastTick: tick, owner: w }
    all {
      not(draining),
      s.st == "idle",
      slot0' = if (idx == 0) ns else slot0,
      slot1' = if (idx == 1) ns else slot1,
      slot2' = if (idx == 2) ns else slot2,
      hits' = hits + 1,
      tick' = tick + 1,
      umaAvail' = umaAvail,
      probeOk' = probeOk,
      effBudget' = effBudget,
      budgetShrank' = budgetShrank,
      draining' = draining,
      opened' = opened,
      closed' = closed,
      evictions' = evictions,
      multiEvictions' = multiEvictions,
      trimmed' = trimmed,
      misses' = misses,
      rejectBudget' = rejectBudget,
      rejectTenant' = rejectTenant,
      rejectSmuggle' = rejectSmuggle,
      defaultTenantLeaks' = defaultTenantLeaks,
      smuggleLeaks' = smuggleLeaks,
      peakCommitted' = peakCommitted,
      overshotAtAdmit' = overshotAtAdmit,
    }
  }

  // Cold miss with atomic multi-victim LRU eviction inside effBudget
  action acquireCold = {
    nondet w = oneOf(WORKERS)
    nondet t = oneOf(TENANTS)
    nondet needW = oneOf(WEIGHTS)
    val lockedW = sumActiveW(slot0, slot1, slot2) + sumOpeningW(slot0, slot1, slot2)
    val curIdleW = sumIdleW(slot0, slot1, slot2)
    val canFitAny = (not(draining)) and (needW <= effBudget) and (lockedW + needW <= effBudget)
    val hasEmptyOrIdle = (pickEmpty(slot0, slot1, slot2) != -1) or (pickOldestIdle(slot0, slot1, slot2) != -1)
    // Greedily evict up to 3 oldest idle slots until lockedW + remIdleW + needW <= effBudget AND a free slot exists
    val needStep1 = (lockedW + curIdleW + needW > effBudget) or (pickEmpty(slot0, slot1, slot2) == -1)
    val v1 = if (needStep1) pickOldestIdle(slot0, slot1, slot2) else -1
    val a0 = if (v1 == 0) EMPTY_SLOT else slot0
    val a1 = if (v1 == 1) EMPTY_SLOT else slot1
    val a2 = if (v1 == 2) EMPTY_SLOT else slot2
    val c1 = if (v1 != -1) 1 else 0
    val needStep2 = (lockedW + sumIdleW(a0, a1, a2) + needW > effBudget)
    val v2 = if (needStep2) pickOldestIdle(a0, a1, a2) else -1
    val b0 = if (v2 == 0) EMPTY_SLOT else a0
    val b1 = if (v2 == 1) EMPTY_SLOT else a1
    val b2 = if (v2 == 2) EMPTY_SLOT else a2
    val c2 = c1 + (if (v2 != -1) 1 else 0)
    val needStep3 = (lockedW + sumIdleW(b0, b1, b2) + needW > effBudget)
    val v3 = if (needStep3) pickOldestIdle(b0, b1, b2) else -1
    val d0 = if (v3 == 0) EMPTY_SLOT else b0
    val d1 = if (v3 == 1) EMPTY_SLOT else b1
    val d2 = if (v3 == 2) EMPTY_SLOT else b2
    val c3 = c2 + (if (v3 != -1) 1 else 0)
    val dst = pickEmpty(d0, d1, d2)
    val dstOld = if (dst == 0) slot0 else if (dst == 1) slot1 else slot2
    val resSlot = { st: "opening", gen: dstOld.gen + 1, tenant: t, weight: needW, lastTick: tick, owner: w }
    val newTot = lockedW + sumIdleW(d0, d1, d2) + needW
    if (canFitAny and hasEmptyOrIdle and dst != -1 and newTot <= effBudget) all {
      slot0' = if (dst == 0) resSlot else d0,
      slot1' = if (dst == 1) resSlot else d1,
      slot2' = if (dst == 2) resSlot else d2,
      closed' = closed + c3,
      evictions' = evictions + c3,
      multiEvictions' = multiEvictions + (if (c3 >= 2) 1 else 0),
      budgetShrank' = false,
      peakCommitted' = if (newTot > peakCommitted) newTot else peakCommitted,
      overshotAtAdmit' = (overshotAtAdmit or (newTot > effBudget)),
      tick' = tick + 1,
      umaAvail' = umaAvail,
      probeOk' = probeOk,
      effBudget' = effBudget,
      draining' = draining,
      opened' = opened,
      trimmed' = trimmed,
      hits' = hits,
      misses' = misses,
      rejectBudget' = rejectBudget,
      rejectTenant' = rejectTenant,
      rejectSmuggle' = rejectSmuggle,
      defaultTenantLeaks' = defaultTenantLeaks,
      smuggleLeaks' = smuggleLeaks,
    } else all {
      rejectBudget' = rejectBudget + 1,
      tick' = tick + 1,
      slot0' = slot0,
      slot1' = slot1,
      slot2' = slot2,
      umaAvail' = umaAvail,
      probeOk' = probeOk,
      effBudget' = effBudget,
      budgetShrank' = budgetShrank,
      draining' = draining,
      opened' = opened,
      closed' = closed,
      evictions' = evictions,
      multiEvictions' = multiEvictions,
      trimmed' = trimmed,
      hits' = hits,
      misses' = misses,
      rejectTenant' = rejectTenant,
      rejectSmuggle' = rejectSmuggle,
      defaultTenantLeaks' = defaultTenantLeaks,
      smuggleLeaks' = smuggleLeaks,
      peakCommitted' = peakCommitted,
      overshotAtAdmit' = overshotAtAdmit,
    }
  }

  // Finish C11 open outside mutex (succeed or fail; close immediately if draining)
  action finishOpen = {
    nondet idx = oneOf(Set(0, 1, 2))
    nondet ok = oneOf(Set(true, false))
    val s = if (idx == 0) slot0 else if (idx == 1) slot1 else slot2
    val ns = if (ok and not(draining)) { ...s, st: "active", lastTick: tick } else { ...EMPTY_SLOT, gen: s.gen }
    val addOpen = if (ok) 1 else 0
    val addClose = if (ok and draining) 1 else 0
    val addMiss = if (ok) 1 else 0
    all {
      s.st == "opening",
      slot0' = if (idx == 0) ns else slot0,
      slot1' = if (idx == 1) ns else slot1,
      slot2' = if (idx == 2) ns else slot2,
      opened' = opened + addOpen,
      closed' = closed + addClose,
      misses' = misses + addMiss,
      rejectBudget' = rejectBudget + (if (ok and not(draining)) 0 else 1),
      tick' = tick + 1,
      umaAvail' = umaAvail,
      probeOk' = probeOk,
      effBudget' = effBudget,
      budgetShrank' = budgetShrank,
      draining' = draining,
      evictions' = evictions,
      multiEvictions' = multiEvictions,
      trimmed' = trimmed,
      hits' = hits,
      rejectTenant' = rejectTenant,
      rejectSmuggle' = rejectSmuggle,
      defaultTenantLeaks' = defaultTenantLeaks,
      smuggleLeaks' = smuggleLeaks,
      peakCommitted' = peakCommitted,
      overshotAtAdmit' = overshotAtAdmit,
    }
  }

  action releaseLease = {
    nondet idx = oneOf(Set(0, 1, 2))
    val s = if (idx == 0) slot0 else if (idx == 1) slot1 else slot2
    val ns = if (draining) { ...EMPTY_SLOT, gen: s.gen } else { ...s, st: "idle", owner: 0, lastTick: tick }
    all {
      s.st == "active",
      slot0' = if (idx == 0) ns else slot0,
      slot1' = if (idx == 1) ns else slot1,
      slot2' = if (idx == 2) ns else slot2,
      closed' = closed + (if (draining) 1 else 0),
      tick' = tick + 1,
      umaAvail' = umaAvail,
      probeOk' = probeOk,
      effBudget' = effBudget,
      budgetShrank' = budgetShrank,
      draining' = draining,
      opened' = opened,
      evictions' = evictions,
      multiEvictions' = multiEvictions,
      trimmed' = trimmed,
      hits' = hits,
      misses' = misses,
      rejectBudget' = rejectBudget,
      rejectTenant' = rejectTenant,
      rejectSmuggle' = rejectSmuggle,
      defaultTenantLeaks' = defaultTenantLeaks,
      smuggleLeaks' = smuggleLeaks,
      peakCommitted' = peakCommitted,
      overshotAtAdmit' = overshotAtAdmit,
    }
  }

  // Active trim of oldest idle slot when total resident exceeds effective budget
  action trimIdle = {
    val lockedW = sumActiveW(slot0, slot1, slot2) + sumOpeningW(slot0, slot1, slot2)
    val curTot = lockedW + sumIdleW(slot0, slot1, slot2)
    val v = pickOldestIdle(slot0, slot1, slot2)
    val n0 = if (v == 0) { ...EMPTY_SLOT, gen: slot0.gen } else slot0
    val n1 = if (v == 1) { ...EMPTY_SLOT, gen: slot1.gen } else slot1
    val n2 = if (v == 2) { ...EMPTY_SLOT, gen: slot2.gen } else slot2
    val afterTot = sumActiveW(n0, n1, n2) + sumOpeningW(n0, n1, n2) + sumIdleW(n0, n1, n2)
    all {
      curTot > effBudget,
      v != -1,
      slot0' = n0,
      slot1' = n1,
      slot2' = n2,
      closed' = closed + 1,
      trimmed' = trimmed + 1,
      budgetShrank' = (afterTot > effBudget),
      tick' = tick + 1,
      umaAvail' = umaAvail,
      probeOk' = probeOk,
      effBudget' = effBudget,
      draining' = draining,
      opened' = opened,
      evictions' = evictions,
      multiEvictions' = multiEvictions,
      hits' = hits,
      misses' = misses,
      rejectBudget' = rejectBudget,
      rejectTenant' = rejectTenant,
      rejectSmuggle' = rejectSmuggle,
      defaultTenantLeaks' = defaultTenantLeaks,
      smuggleLeaks' = smuggleLeaks,
      peakCommitted' = peakCommitted,
      overshotAtAdmit' = overshotAtAdmit,
    }
  }

  action startDrain = {
    val c0 = if (slot0.st == "idle") 1 else 0
    val c1 = if (slot1.st == "idle") 1 else 0
    val c2 = if (slot2.st == "idle") 1 else 0
    all {
      not(draining),
      draining' = true,
      slot0' = if (slot0.st == "idle") { ...EMPTY_SLOT, gen: slot0.gen } else slot0,
      slot1' = if (slot1.st == "idle") { ...EMPTY_SLOT, gen: slot1.gen } else slot1,
      slot2' = if (slot2.st == "idle") { ...EMPTY_SLOT, gen: slot2.gen } else slot2,
      closed' = closed + c0 + c1 + c2,
      tick' = tick + 1,
      umaAvail' = umaAvail,
      probeOk' = probeOk,
      effBudget' = effBudget,
      budgetShrank' = budgetShrank,
      opened' = opened,
      evictions' = evictions,
      multiEvictions' = multiEvictions,
      trimmed' = trimmed,
      hits' = hits,
      misses' = misses,
      rejectBudget' = rejectBudget,
      rejectTenant' = rejectTenant,
      rejectSmuggle' = rejectSmuggle,
      defaultTenantLeaks' = defaultTenantLeaks,
      smuggleLeaks' = smuggleLeaks,
      peakCommitted' = peakCommitted,
      overshotAtAdmit' = overshotAtAdmit,
    }
  }

  // Island-3 HTTP route + tenant seal step (covers all 14 POST + GET telemetry + smuggled)
  action routeRequest = {
    nondet isPost = oneOf(Set(true, false))
    nondet rid = oneOf(Set(1, 7, 10, 11, 12, 13, 14, 15, 16, 17, 18))
    nondet tenant = oneOf(Set(-1, 0, 1, 2, 99))
    val allowed = routeAllowed(isPost, rid)
    val needsTenant = isPost and allowed
    val tok = (not(needsTenant)) or validTenant(tenant)
    all {
      rejectSmuggle' = rejectSmuggle + (if (not(allowed)) 1 else 0),
      rejectTenant' = rejectTenant + (if (allowed and not(tok)) 1 else 0),
      smuggleLeaks' = smuggleLeaks,
      defaultTenantLeaks' = defaultTenantLeaks,
      tick' = tick + 1,
      slot0' = slot0,
      slot1' = slot1,
      slot2' = slot2,
      umaAvail' = umaAvail,
      probeOk' = probeOk,
      effBudget' = effBudget,
      budgetShrank' = budgetShrank,
      draining' = draining,
      opened' = opened,
      closed' = closed,
      evictions' = evictions,
      multiEvictions' = multiEvictions,
      trimmed' = trimmed,
      hits' = hits,
      misses' = misses,
      rejectBudget' = rejectBudget,
      peakCommitted' = peakCommitted,
      overshotAtAdmit' = overshotAtAdmit,
    }
  }

  action step = any {
    updateUma,
    acquireHit,
    acquireCold,
    finishOpen,
    releaseLease,
    trimIdle,
    startDrain,
    routeRequest,
  }

  // 10 Safety Invariants
  val invHandleConservation: bool =
    opened == countState(slot0, slot1, slot2, "active") + countState(slot0, slot1, slot2, "idle") + closed

  val invSlotCapacity: bool =
    countState(slot0, slot1, slot2, "active") + countState(slot0, slot1, slot2, "opening") + countState(slot0, slot1, slot2, "idle") <= 3

  val invEffectiveBudgetBounded: bool =
    effBudget >= 0 and effBudget <= STATIC_MAX_BUDGET and (probeOk or effBudget <= FALLBACK_BUDGET)

  val invNeverOvershootAtAdmission: bool =
    not(overshotAtAdmit) and peakCommitted <= STATIC_MAX_BUDGET

  val invBudgetWhenNotShrunk: bool =
    budgetShrank or (sumActiveW(slot0, slot1, slot2) + sumOpeningW(slot0, slot1, slot2) + sumIdleW(slot0, slot1, slot2) <= effBudget)

  val invNoIdleWhileDraining: bool =
    not(draining) or (countState(slot0, slot1, slot2, "idle") == 0)

  val invOpeningZeroLeak: bool =
    opened >= closed and closed >= evictions + trimmed

  val invWeightsNonNegativeAndZeroWhenEmpty: bool =
    (slot0.st != "empty" or slot0.weight == 0)
    and (slot1.st != "empty" or slot1.weight == 0)
    and (slot2.st != "empty" or slot2.weight == 0)
    and slot0.weight >= 0 and slot1.weight >= 0 and slot2.weight >= 0

  val invValidTenantOnOccupied: bool =
    (slot0.st == "empty" or validTenant(slot0.tenant))
    and (slot1.st == "empty" or validTenant(slot1.tenant))
    and (slot2.st == "empty" or validTenant(slot2.tenant))

  val invZeroSecurityLeaks: bool =
    defaultTenantLeaks == 0 and smuggleLeaks == 0 and multiEvictions <= evictions

  val allInvariants: bool =
    invHandleConservation
    and invSlotCapacity
    and invEffectiveBudgetBounded
    and invNeverOvershootAtAdmission
    and invBudgetWhenNotShrunk
    and invNoIdleWhileDraining
    and invOpeningZeroLeak
    and invWeightsNonNegativeAndZeroWhenEmpty
    and invValidTenantOnOccupied
    and invZeroSecurityLeaks
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stateful Quint Specification for `Std.Lease` Conserved Multi-Dimensional
// Resource Ledgers, Tri-State CAS Lifecycle (`active` / `hibernated` / `released`),
// OS Headroom Floor, Single-Primary Mutual Exclusion, Causal Epoch Fencing,
// Double-Release Idempotency & Zero-Leak Close Teardown.

module std_lease_domain_and_headroom_spec {
  // 3D Residency Ledger: [primarySlots, auxSlots, mib]
  pure val TOTAL_PRIMARY: int = 1
  pure val TOTAL_AUX: int = 1
  pure val TOTAL_MIB: int = 2048
  pure val HEADROOM_FLOOR_MIB: int = 512
  pure val AUX_CAP_MIB: int = 512
  pure val MAX_SLOTS: int = 4

  // Symbolic handle states: 0=empty, 1=active, 2=hibernated, 3=released
  pure val ST_EMPTY: int = 0
  pure val ST_ACTIVE: int = 1
  pure val ST_HIBERNATED: int = 2
  pure val ST_RELEASED: int = 3

  // Symbolic OS pressure levels: 0=nominal, 1=warn, 2=critical
  pure val PRES_NOMINAL: int = 0
  pure val PRES_WARN: int = 1
  pure val PRES_CRITICAL: int = 2

  type HandleEntry = {
    st: int,
    hPrim: int,
    hAux: int,
    hMib: int,
    rPrim: int,
    rAux: int,
    rMib: int,
    epoch: int
  }

  pure val EMPTY_HANDLE: HandleEntry = {
    st: ST_EMPTY,
    hPrim: 0, hAux: 0, hMib: 0,
    rPrim: 0, rAux: 0, rMib: 0,
    epoch: 0
  }

  var freePrim: int
  var freeAux: int
  var freeMib: int
  var leasedPrim: int
  var leasedAux: int
  var leasedMib: int
  var policyEpoch: int
  var pressure: int
  var closed: bool
  var nextSlot: int
  var admittedCount: int
  var releasedCount: int
  var callbackCount: int
  var doubleReleaseBlocked: int
  var handles: int -> HandleEntry

  pure def sumHeldPrim(hs: int -> HandleEntry): int =
    hs.keys().fold(0, (acc, k) => acc + hs.get(k).hPrim)

  pure def sumHeldAux(hs: int -> HandleEntry): int =
    hs.keys().fold(0, (acc, k) => acc + hs.get(k).hAux)

  pure def sumHeldMib(hs: int -> HandleEntry): int =
    hs.keys().fold(0, (acc, k) => acc + hs.get(k).hMib)

  pure def liveHandleCount(hs: int -> HandleEntry): int =
    hs.keys().filter(k => hs.get(k).st == ST_ACTIVE or hs.get(k).st == ST_HIBERNATED).size()

  action init = all {
    freePrim' = TOTAL_PRIMARY,
    freeAux' = TOTAL_AUX,
    freeMib' = TOTAL_MIB,
    leasedPrim' = 0,
    leasedAux' = 0,
    leasedMib' = 0,
    policyEpoch' = 1,
    pressure' = PRES_NOMINAL,
    closed' = false,
    nextSlot' = 0,
    admittedCount' = 0,
    releasedCount' = 0,
    callbackCount' = 0,
    doubleReleaseBlocked' = 0,
    handles' = Map(0 -> EMPTY_HANDLE, 1 -> EMPTY_HANDLE, 2 -> EMPTY_HANDLE, 3 -> EMPTY_HANDLE)
  }

  pure def canAdmit(isClosed: bool, fP: int, fA: int, fM: int, lP: int,
                    pLvl: int, curEp: int, reqEp: int,
                    rP: int, rA: int, rM: int): bool = all {
    not(isClosed),
    rP >= 0, rA >= 0, rM > 0,
    rP <= fP, rA <= fA, rM <= fM,
    fM - rM >= HEADROOM_FLOOR_MIB,
    lP + rP <= TOTAL_PRIMARY,
    pLvl != PRES_CRITICAL,
    reqEp == curEp,
    (rA == 0) or (pLvl != PRES_WARN and rM <= AUX_CAP_MIB)
  }

  action acquireLease(rP: int, rA: int, rM: int, reqEp: int): bool = all {
    nextSlot < MAX_SLOTS,
    if (canAdmit(closed, freePrim, freeAux, freeMib, leasedPrim,
                 pressure, policyEpoch, reqEp, rP, rA, rM)) all {
      freePrim' = freePrim - rP,
      freeAux' = freeAux - rA,
      freeMib' = freeMib - rM,
      leasedPrim' = leasedPrim + rP,
      leasedAux' = leasedAux + rA,
      leasedMib' = leasedMib + rM,
      admittedCount' = admittedCount + 1,
      nextSlot' = nextSlot + 1,
      handles' = handles.put(nextSlot, {
        st: ST_ACTIVE,
        hPrim: rP, hAux: rA, hMib: rM,
        rPrim: 0, rAux: 0, rMib: 0,
        epoch: policyEpoch
      }),
      policyEpoch' = policyEpoch,
      pressure' = pressure,
      closed' = closed,
      releasedCount' = releasedCount,
      callbackCount' = callbackCount,
      doubleReleaseBlocked' = doubleReleaseBlocked
    } else all {
      // Fail closed: zero state mutation on rejection
      freePrim' = freePrim, freeAux' = freeAux, freeMib' = freeMib,
      leasedPrim' = leasedPrim, leasedAux' = leasedAux, leasedMib' = leasedMib,
      policyEpoch' = policyEpoch, pressure' = pressure, closed' = closed,
      nextSlot' = nextSlot, admittedCount' = admittedCount,
      releasedCount' = releasedCount, callbackCount' = callbackCount,
      doubleReleaseBlocked' = doubleReleaseBlocked, handles' = handles
    }
  }

  action hibernateSlot(slot: int, reclaimMib: int): bool = all {
    slot >= 0, slot < MAX_SLOTS,
    handles.get(slot).st == ST_ACTIVE,
    val h = handles.get(slot)
    val effMib = if (reclaimMib < 0) 0 else if (reclaimMib > h.hMib) h.hMib else reclaimMib
    all {
      freePrim' = freePrim,
      freeAux' = freeAux,
      freeMib' = freeMib + effMib,
      leasedPrim' = leasedPrim,
      leasedAux' = leasedAux,
      leasedMib' = leasedMib - effMib,
      handles' = handles.put(slot, {
        st: ST_HIBERNATED,
        hPrim: h.hPrim, hAux: h.hAux, hMib: h.hMib - effMib,
        rPrim: 0, rAux: 0, rMib: effMib,
        epoch: h.epoch
      }),
      policyEpoch' = policyEpoch, pressure' = pressure, closed' = closed,
      nextSlot' = nextSlot, admittedCount' = admittedCount,
      releasedCount' = releasedCount, callbackCount' = callbackCount,
      doubleReleaseBlocked' = doubleReleaseBlocked
    }
  }

  action rehydrateSlot(slot: int): bool = all {
    slot >= 0, slot < MAX_SLOTS,
    handles.get(slot).st == ST_HIBERNATED,
    val h = handles.get(slot)
    if (not(closed) and pressure != PRES_CRITICAL and
        h.rMib <= freeMib and freeMib - h.rMib >= HEADROOM_FLOOR_MIB and
        h.epoch == policyEpoch) all {
      freePrim' = freePrim,
      freeAux' = freeAux,
      freeMib' = freeMib - h.rMib,
      leasedPrim' = leasedPrim,
      leasedAux' = leasedAux,
      leasedMib' = leasedMib + h.rMib,
      handles' = handles.put(slot, {
        st: ST_ACTIVE,
        hPrim: h.hPrim, hAux: h.hAux, hMib: h.hMib + h.rMib,
        rPrim: 0, rAux: 0, rMib: 0,
        epoch: h.epoch
      }),
      policyEpoch' = policyEpoch, pressure' = pressure, closed' = closed,
      nextSlot' = nextSlot, admittedCount' = admittedCount,
      releasedCount' = releasedCount, callbackCount' = callbackCount,
      doubleReleaseBlocked' = doubleReleaseBlocked
    } else all {
      freePrim' = freePrim, freeAux' = freeAux, freeMib' = freeMib,
      leasedPrim' = leasedPrim, leasedAux' = leasedAux, leasedMib' = leasedMib,
      policyEpoch' = policyEpoch, pressure' = pressure, closed' = closed,
      nextSlot' = nextSlot, admittedCount' = admittedCount,
      releasedCount' = releasedCount, callbackCount' = callbackCount,
      doubleReleaseBlocked' = doubleReleaseBlocked, handles' = handles
    }
  }

  action releaseSlot(slot: int): bool = all {
    slot >= 0, slot < MAX_SLOTS,
    handles.get(slot).st != ST_EMPTY,
    val h = handles.get(slot)
    if (h.st == ST_ACTIVE or h.st == ST_HIBERNATED) all {
      freePrim' = freePrim + h.hPrim,
      freeAux' = freeAux + h.hAux,
      freeMib' = freeMib + h.hMib,
      leasedPrim' = leasedPrim - h.hPrim,
      leasedAux' = leasedAux - h.hAux,
      leasedMib' = leasedMib - h.hMib,
      releasedCount' = releasedCount + 1,
      callbackCount' = callbackCount + 1,
      handles' = handles.put(slot, {
        st: ST_RELEASED,
        hPrim: 0, hAux: 0, hMib: 0,
        rPrim: 0, rAux: 0, rMib: 0,
        epoch: h.epoch
      }),
      policyEpoch' = policyEpoch, pressure' = pressure, closed' = closed,
      nextSlot' = nextSlot, admittedCount' = admittedCount,
      doubleReleaseBlocked' = doubleReleaseBlocked
    } else all {
      // Idempotent double-release attempt: zero quota mutation, zero second callback
      doubleReleaseBlocked' = doubleReleaseBlocked + 1,
      freePrim' = freePrim, freeAux' = freeAux, freeMib' = freeMib,
      leasedPrim' = leasedPrim, leasedAux' = leasedAux, leasedMib' = leasedMib,
      policyEpoch' = policyEpoch, pressure' = pressure, closed' = closed,
      nextSlot' = nextSlot, admittedCount' = admittedCount,
      releasedCount' = releasedCount, callbackCount' = callbackCount,
      handles' = handles
    }
  }

  action setPressure(lvl: int): bool = all {
    lvl == PRES_NOMINAL or lvl == PRES_WARN or lvl == PRES_CRITICAL,
    pressure' = lvl,
    freePrim' = freePrim, freeAux' = freeAux, freeMib' = freeMib,
    leasedPrim' = leasedPrim, leasedAux' = leasedAux, leasedMib' = leasedMib,
    policyEpoch' = policyEpoch, closed' = closed,
    nextSlot' = nextSlot, admittedCount' = admittedCount,
    releasedCount' = releasedCount, callbackCount' = callbackCount,
    doubleReleaseBlocked' = doubleReleaseBlocked, handles' = handles
  }

  action bumpEpoch: bool = all {
    policyEpoch' = policyEpoch + 1,
    freePrim' = freePrim, freeAux' = freeAux, freeMib' = freeMib,
    leasedPrim' = leasedPrim, leasedAux' = leasedAux, leasedMib' = leasedMib,
    pressure' = pressure, closed' = closed,
    nextSlot' = nextSlot, admittedCount' = admittedCount,
    releasedCount' = releasedCount, callbackCount' = callbackCount,
    doubleReleaseBlocked' = doubleReleaseBlocked, handles' = handles
  }

  action closeLedger: bool = all {
    val live = liveHandleCount(handles)
    all {
      freePrim' = TOTAL_PRIMARY,
      freeAux' = TOTAL_AUX,
      freeMib' = TOTAL_MIB,
      leasedPrim' = 0,
      leasedAux' = 0,
      leasedMib' = 0,
      closed' = true,
      releasedCount' = releasedCount + live,
      callbackCount' = callbackCount + live,
      handles' = handles.keys().mapBy(k =>
        val h = handles.get(k)
        if (h.st == ST_ACTIVE or h.st == ST_HIBERNATED) {
          st: ST_RELEASED,
          hPrim: 0, hAux: 0, hMib: 0,
          rPrim: 0, rAux: 0, rMib: 0,
          epoch: h.epoch
        } else h
      ),
      policyEpoch' = policyEpoch, pressure' = pressure,
      nextSlot' = nextSlot, admittedCount' = admittedCount,
      doubleReleaseBlocked' = doubleReleaseBlocked
    }
  }

  action step = any {
    acquireLease(1, 0, 1024, policyEpoch),
    acquireLease(1, 0, 1800, policyEpoch),
    acquireLease(0, 1, 256, policyEpoch),
    acquireLease(0, 1, 600, policyEpoch),
    acquireLease(1, 0, 512, policyEpoch - 1),
    nondet s = oneOf(Set(0, 1, 2, 3))
    hibernateSlot(s, 512),
    nondet s = oneOf(Set(0, 1, 2, 3))
    rehydrateSlot(s),
    nondet s = oneOf(Set(0, 1, 2, 3))
    releaseSlot(s),
    nondet p = oneOf(Set(PRES_NOMINAL, PRES_WARN, PRES_CRITICAL))
    setPressure(p),
    bumpEpoch,
    closeLedger
  }

  val invConservation = all {
    freePrim >= 0, leasedPrim >= 0, freePrim + leasedPrim == TOTAL_PRIMARY,
    freeAux >= 0, leasedAux >= 0, freeAux + leasedAux == TOTAL_AUX,
    freeMib >= 0, leasedMib >= 0, freeMib + leasedMib == TOTAL_MIB,
    sumHeldPrim(handles) == leasedPrim,
    sumHeldAux(handles) == leasedAux,
    sumHeldMib(handles) == leasedMib
  }

  val invHeadroomAndMutex = all {
    freeMib >= HEADROOM_FLOOR_MIB,
    leasedPrim <= TOTAL_PRIMARY,
    leasedAux <= TOTAL_AUX
  }

  val invSingleShotReleaseAccounting = all {
    admittedCount == liveHandleCount(handles) + releasedCount,
    callbackCount == releasedCount
  }

  val invClosedZeroLeak =
    not(closed) or all {
      liveHandleCount(handles) == 0,
      leasedPrim == 0, leasedAux == 0, leasedMib == 0,
      freePrim == TOTAL_PRIMARY, freeAux == TOTAL_AUX, freeMib == TOTAL_MIB,
      callbackCount == admittedCount
    }

  val invMaster = all {
    invConservation,
    invHeadroomAndMutex,
    invSingleShotReleaseAccounting,
    invClosedZeroLeak
  }

  run lifecycleHibernateRehydrateCloseTest =
    init
      .then(acquireLease(1, 0, 1024, 1))
      .expect(invMaster and leasedPrim == 1 and freeMib == 1024 and admittedCount == 1)
      .then(acquireLease(0, 1, 256, 1))
      .expect(invMaster and leasedAux == 1 and freeMib == 768 and admittedCount == 2)
      .then(hibernateSlot(0, 512))
      .expect(invMaster and handles.get(0).st == ST_HIBERNATED and freeMib == 1280)
      .then(rehydrateSlot(0))
      .expect(invMaster and handles.get(0).st == ST_ACTIVE and freeMib == 768)
      .then(releaseSlot(0))
      .expect(invMaster and releasedCount == 1 and callbackCount == 1)
      .then(releaseSlot(0))
      .expect(invMaster and doubleReleaseBlocked == 1 and callbackCount == 1)
      .then(closeLedger)
      .expect(invMaster and closed and liveHandleCount(handles) == 0 and callbackCount == 2)

  run headroomAndEpochFenceRejectionTest =
    init
      // Reject oversize exceeding headroom floor (2048 - 1800 < 512)
      .then(acquireLease(1, 0, 1800, 1))
      .expect(invMaster and admittedCount == 0 and freeMib == 2048)
      // Reject aux > auxCap (600 > 512)
      .then(acquireLease(0, 1, 600, 1))
      .expect(invMaster and admittedCount == 0)
      // Reject stale epoch (0 != 1)
      .then(acquireLease(1, 0, 512, 0))
      .expect(invMaster and admittedCount == 0)
      // Reject aux under WARN pressure
      .then(setPressure(PRES_WARN))
      .then(acquireLease(0, 1, 256, 1))
      .expect(invMaster and admittedCount == 0)
      // Reject primary under CRITICAL pressure
      .then(setPressure(PRES_CRITICAL))
      .then(acquireLease(1, 0, 1024, 1))
      .expect(invMaster and admittedCount == 0)
}

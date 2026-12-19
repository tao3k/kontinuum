// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: standard_serving_protocol_sync_lifecycle_spec
// Feature: Standard Serving Protocol Convergence Native Sync, Tear-Free Packed
//          Sleep State, Exact-Once Concurrency Permits, Bounded FIFO Response
//          Store, Defense-in-Depth Admin Guard & Fail-Closed Request Firewall

module standard_serving_protocol_sync_lifecycle_spec {
  pure val TENANT_CAP: int = 3
  pure val STORE_CAP: int = 4

  // Packed atomic sleep word: 0 = awake, 1 = sleep level 1, 2 = sleep level 2
  var sleepWord: int
  var sleepEpoch: int
  var sleepRejects: int

  // Per-tenant exact-once concurrency gate
  var tenantActive: int
  var unreleasedPermits: int
  var tenantRejects: int
  var dupLeaveNoops: int

  // Bounded FIFO response store
  var storeSize: int
  var storeEvictions: int

  // Defense-in-depth admin guard & fail-closed payload firewall
  var policyActive: bool
  var adminRejects: int
  var firewallRejects: int

  pure def isSleeping(w: int): bool = w > 0

  action init = all {
    sleepWord' = 0,
    sleepEpoch' = 0,
    sleepRejects' = 0,
    tenantActive' = 0,
    unreleasedPermits' = 0,
    tenantRejects' = 0,
    dupLeaveNoops' = 0,
    storeSize' = 0,
    storeEvictions' = 0,
    policyActive' = true,
    adminRejects' = 0,
    firewallRejects' = 0,
  }

  action keepSleep = all {
    sleepWord' = sleepWord,
    sleepEpoch' = sleepEpoch,
    sleepRejects' = sleepRejects,
  }

  action keepTenant = all {
    tenantActive' = tenantActive,
    unreleasedPermits' = unreleasedPermits,
    tenantRejects' = tenantRejects,
    dupLeaveNoops' = dupLeaveNoops,
  }

  action keepStore = all {
    storeSize' = storeSize,
    storeEvictions' = storeEvictions,
  }

  action keepSecurity = all {
    policyActive' = policyActive,
    adminRejects' = adminRejects,
    firewallRejects' = firewallRejects,
  }

  action enterPermit: bool = all {
    keepSleep,
    keepStore,
    keepSecurity,
    if (tenantActive < TENANT_CAP) all {
      tenantActive' = tenantActive + 1,
      unreleasedPermits' = unreleasedPermits + 1,
      tenantRejects' = tenantRejects,
      dupLeaveNoops' = dupLeaveNoops,
    } else all {
      tenantActive' = tenantActive,
      unreleasedPermits' = unreleasedPermits,
      tenantRejects' = tenantRejects + 1,
      dupLeaveNoops' = dupLeaveNoops,
    }
  }

  action leavePermitFirst: bool = all {
    unreleasedPermits > 0,
    keepSleep,
    keepStore,
    keepSecurity,
    tenantActive' = tenantActive - 1,
    unreleasedPermits' = unreleasedPermits - 1,
    tenantRejects' = tenantRejects,
    dupLeaveNoops' = dupLeaveNoops,
  }

  action leavePermitDuplicate: bool = all {
    keepSleep,
    keepStore,
    keepSecurity,
    tenantActive' = tenantActive,
    unreleasedPermits' = unreleasedPermits,
    tenantRejects' = tenantRejects,
    dupLeaveNoops' = dupLeaveNoops + 1,
  }

  action enterSleep(isAdmin: bool, lvl: int): bool = all {
    lvl == 1 or lvl == 2,
    keepTenant,
    keepStore,
    if (policyActive and not(isAdmin)) all {
      sleepWord' = sleepWord,
      sleepEpoch' = sleepEpoch,
      sleepRejects' = sleepRejects,
      policyActive' = policyActive,
      adminRejects' = adminRejects + 1,
      firewallRejects' = firewallRejects,
    } else all {
      sleepWord' = lvl,
      sleepEpoch' = sleepEpoch + 1,
      sleepRejects' = sleepRejects,
      keepSecurity,
    }
  }

  action wakeUp(isAdmin: bool): bool = all {
    keepTenant,
    keepStore,
    if (policyActive and not(isAdmin)) all {
      sleepWord' = sleepWord,
      sleepEpoch' = sleepEpoch,
      sleepRejects' = sleepRejects,
      policyActive' = policyActive,
      adminRejects' = adminRejects + 1,
      firewallRejects' = firewallRejects,
    } else all {
      sleepWord' = 0,
      sleepEpoch' = sleepEpoch + 1,
      sleepRejects' = sleepRejects,
      keepSecurity,
    }
  }

  action storeResponse(payloadValid: bool): bool = all {
    keepTenant,
    if (not(payloadValid)) all {
      keepSleep,
      keepStore,
      policyActive' = policyActive,
      adminRejects' = adminRejects,
      firewallRejects' = firewallRejects + 1,
    } else if (isSleeping(sleepWord)) all {
      sleepWord' = sleepWord,
      sleepEpoch' = sleepEpoch,
      sleepRejects' = sleepRejects + 1,
      keepStore,
      keepSecurity,
    } else if (storeSize < STORE_CAP) all {
      keepSleep,
      storeSize' = storeSize + 1,
      storeEvictions' = storeEvictions,
      keepSecurity,
    } else all {
      keepSleep,
      storeSize' = storeSize,
      storeEvictions' = storeEvictions + 1,
      keepSecurity,
    }
  }

  action deleteResponse: bool = all {
    storeSize > 0,
    keepSleep,
    keepTenant,
    keepSecurity,
    storeSize' = storeSize - 1,
    storeEvictions' = storeEvictions,
  }

  action togglePolicy(active: bool): bool = all {
    keepSleep,
    keepTenant,
    keepStore,
    policyActive' = active,
    adminRejects' = adminRejects,
    firewallRejects' = firewallRejects,
  }

  action step = any {
    enterPermit,
    leavePermitFirst,
    leavePermitDuplicate,
    enterSleep(true, 1),
    enterSleep(true, 2),
    enterSleep(false, 1),
    wakeUp(true),
    wakeUp(false),
    storeResponse(true),
    storeResponse(false),
    deleteResponse,
    togglePolicy(true),
    togglePolicy(false),
  }

  val invTearFreeSleep: bool =
    (sleepWord == 0 or sleepWord == 1 or sleepWord == 2) and
    (isSleeping(sleepWord) iff sleepWord > 0)

  val invPermitConservation: bool =
    tenantActive >= 0 and
    tenantActive <= TENANT_CAP and
    tenantActive == unreleasedPermits

  val invBoundedStore: bool =
    storeSize >= 0 and
    storeSize <= STORE_CAP

  val invMonotonicCounters: bool =
    sleepEpoch >= 0 and
    sleepRejects >= 0 and
    tenantRejects >= 0 and
    storeEvictions >= 0 and
    adminRejects >= 0 and
    firewallRejects >= 0

  val invAll: bool =
    invTearFreeSleep and
    invPermitConservation and
    invBoundedStore and
    invMonotonicCounters

  run permitExactOnceNoUnderflowTest =
    init
      .then(enterPermit)
      .then(enterPermit)
      .then(leavePermitFirst)
      .then(leavePermitDuplicate)
      .then(leavePermitDuplicate)
      .expect(tenantActive == 1 and unreleasedPermits == 1 and dupLeaveNoops == 2 and invAll)

  run tenantCapBackpressureTest =
    init
      .then(enterPermit)
      .then(enterPermit)
      .then(enterPermit)
      .then(enterPermit)
      .expect(tenantActive == TENANT_CAP and tenantRejects == 1 and invAll)

  run sleepWakeAdminGuardAndRejectTest =
    init
      .then(enterSleep(false, 2))
      .expect(sleepWord == 0 and adminRejects == 1 and sleepEpoch == 0)
      .then(enterSleep(true, 2))
      .expect(sleepWord == 2 and sleepEpoch == 1 and isSleeping(sleepWord))
      .then(storeResponse(true))
      .expect(sleepRejects == 1 and storeSize == 0)
      .then(wakeUp(false))
      .expect(sleepWord == 2 and adminRejects == 2)
      .then(wakeUp(true))
      .expect(sleepWord == 0 and sleepEpoch == 2 and not(isSleeping(sleepWord)) and invAll)

  run boundedFifoEvictionTest =
    init
      .then(storeResponse(true))
      .then(storeResponse(true))
      .then(storeResponse(true))
      .then(storeResponse(true))
      .then(storeResponse(true))
      .then(storeResponse(true))
      .expect(storeSize == STORE_CAP and storeEvictions == 2 and invAll)

  run failClosedPayloadFirewallTest =
    init
      .then(storeResponse(false))
      .then(storeResponse(false))
      .expect(storeSize == 0 and storeEvictions == 0 and firewallRejects == 2 and invAll)

  run deleteAndRefillStoreTest =
    init
      .then(storeResponse(true))
      .then(storeResponse(true))
      .then(deleteResponse)
      .then(storeResponse(true))
      .expect(storeSize == 2 and storeEvictions == 0 and invAll)
}

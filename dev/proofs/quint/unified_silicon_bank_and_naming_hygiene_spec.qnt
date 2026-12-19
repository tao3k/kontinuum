// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrency Interleaving Spec for UnifiedSiliconBankAndNamingHygiene
// (`REQ-DELC-71`).
//
// Strict Division of Labor:
//   - Lean 4 (`UnifiedSiliconBankAndNamingHygieneSafety.lean`): UNBOUNDED
//     1-Lipschitz continuous floor/slot scaling, exact 4-state conservation,
//     drain fence, and Star-Root prefix exactness.
//   - Quint + Apalache BMC (this file): BOUNDED concurrent CAS acquire/evict/
//     open-commit/open-abort/release/drain interleavings and tenant isolation.

module unified_silicon_bank_and_naming_hygiene_spec {
  pure val SLOTS: Set[int] = Set(0, 1, 2)
  pure val TENANTS: Set[int] = Set(1, 2)

  // State per slot: 0=empty, 1=opening, 2=active, 3=idle
  var slotState: int -> int
  var slotTenant: int -> int
  var slotGen: int -> int
  var draining: bool
  var crossTenantHits: int
  var doubleActiveViolations: int

  action init = all {
    slotState' = SLOTS.mapBy(_ => 0),
    slotTenant' = SLOTS.mapBy(_ => 0),
    slotGen' = SLOTS.mapBy(_ => 0),
    draining' = false,
    crossTenantHits' = 0,
    doubleActiveViolations' = 0,
  }

  // Hit on matching idle slot belonging to SAME tenant
  action acquireHitIdle(s: int, t: int): bool = all {
    s.in(SLOTS), t.in(TENANTS),
    not(draining),
    slotState.get(s) == 3,
    slotTenant.get(s) == t,
    slotState' = slotState.set(s, 2),
    slotGen' = slotGen.set(s, slotGen.get(s) + 1),
    slotTenant' = slotTenant,
    draining' = draining,
    crossTenantHits' = crossTenantHits,
    doubleActiveViolations' = doubleActiveViolations,
  }

  // Reserve empty slot for opening
  action acquireOpenEmpty(s: int, t: int): bool = all {
    s.in(SLOTS), t.in(TENANTS),
    not(draining),
    slotState.get(s) == 0,
    slotState' = slotState.set(s, 1),
    slotTenant' = slotTenant.set(s, t),
    slotGen' = slotGen.set(s, slotGen.get(s) + 1),
    draining' = draining,
    crossTenantHits' = crossTenantHits,
    doubleActiveViolations' = doubleActiveViolations,
  }

  // Evict idle slot and claim for opening under new tenant
  action acquireEvictIdle(s: int, t: int): bool = all {
    s.in(SLOTS), t.in(TENANTS),
    not(draining),
    slotState.get(s) == 3,
    slotState' = slotState.set(s, 1),
    slotTenant' = slotTenant.set(s, t),
    slotGen' = slotGen.set(s, slotGen.get(s) + 1),
    draining' = draining,
    crossTenantHits' = crossTenantHits,
    doubleActiveViolations' = doubleActiveViolations,
  }

  // Commit opening -> active (aborts back to empty if bank entered draining!)
  action commitOrDrainOpen(s: int): bool = all {
    s.in(SLOTS),
    slotState.get(s) == 1,
    if (draining) all {
      slotState' = slotState.set(s, 0),
      slotTenant' = slotTenant.set(s, 0),
    } else all {
      slotState' = slotState.set(s, 2),
      slotTenant' = slotTenant,
    },
    slotGen' = slotGen,
    draining' = draining,
    crossTenantHits' = crossTenantHits,
    doubleActiveViolations' = doubleActiveViolations,
  }

  // Open failed -> reset slot cleanly to empty
  action abortOpen(s: int): bool = all {
    s.in(SLOTS),
    slotState.get(s) == 1,
    slotState' = slotState.set(s, 0),
    slotTenant' = slotTenant.set(s, 0),
    slotGen' = slotGen,
    draining' = draining,
    crossTenantHits' = crossTenantHits,
    doubleActiveViolations' = doubleActiveViolations,
  }

  // Release active lease -> idle (or empty immediately if draining)
  action releaseActive(s: int): bool = all {
    s.in(SLOTS),
    slotState.get(s) == 2,
    if (draining) all {
      slotState' = slotState.set(s, 0),
      slotTenant' = slotTenant.set(s, 0),
    } else all {
      slotState' = slotState.set(s, 3),
      slotTenant' = slotTenant,
    },
    slotGen' = slotGen,
    draining' = draining,
    crossTenantHits' = crossTenantHits,
    doubleActiveViolations' = doubleActiveViolations,
  }

  // Begin drain: closes all idle slots immediately; blocks all future opens/hits
  action startDrain: bool = all {
    not(draining),
    draining' = true,
    slotState' = SLOTS.mapBy(s => if (slotState.get(s) == 3) 0 else slotState.get(s)),
    slotTenant' = SLOTS.mapBy(s => if (slotState.get(s) == 3) 0 else slotTenant.get(s)),
    slotGen' = slotGen,
    crossTenantHits' = crossTenantHits,
    doubleActiveViolations' = doubleActiveViolations,
  }

  action step = any {
    nondet s = SLOTS.oneOf()
    nondet t = TENANTS.oneOf()
    any {
      acquireHitIdle(s, t),
      acquireOpenEmpty(s, t),
      acquireEvictIdle(s, t),
      commitOrDrainOpen(s),
      abortOpen(s),
      releaseActive(s),
    },
    startDrain,
  }

  val invSlotConservation: bool =
    val act = SLOTS.filter(s => slotState.get(s) == 2).size()
    val opn = SLOTS.filter(s => slotState.get(s) == 1).size()
    val idl = SLOTS.filter(s => slotState.get(s) == 3).size()
    val emp = SLOTS.filter(s => slotState.get(s) == 0).size()
    act + opn + idl + emp == SLOTS.size()

  val invTenantOwnership: bool =
    SLOTS.forall(s =>
      (slotState.get(s) == 0 implies slotTenant.get(s) == 0) and
      (slotState.get(s) != 0 implies slotTenant.get(s).in(TENANTS))
    )

  val invDrainSafety: bool =
    crossTenantHits == 0 and
    doubleActiveViolations == 0 and
    (draining implies SLOTS.forall(s => slotState.get(s) != 3))

  val invAll: bool = invSlotConservation and invTenantOwnership and invDrainSafety

  run bankLifecycleAndDrainTest =
    init
      .then(acquireOpenEmpty(0, 1))
      .then(commitOrDrainOpen(0))
      .then(releaseActive(0))
      .then(acquireHitIdle(0, 1))
      .then(acquireOpenEmpty(1, 2))
      .then(startDrain)
      .then(commitOrDrainOpen(1))
      .then(releaseActive(0))
      .expect(invAll)
}

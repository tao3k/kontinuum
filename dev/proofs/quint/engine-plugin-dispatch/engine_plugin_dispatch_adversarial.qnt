// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial Fault-Injection Suite for Kontinuum ADR-0006 Engine Plugin Dispatch.
// Proves all 5 safety invariants catch real multi-format / multi-backend engine bugs:
//   1. Mutant 1 (Dispatch uncertified non-0-ULP kernel under require0Ulp) -> caught by invNoUnverified0UlpDispatch
//   2. Mutant 2 (Free old plan during regime hot-swap while ticket pinned) -> caught by invNoPlanUseAfterDestroy
//   3. Mutant 3 (Bind MLA plan to PagedKV arena layout)                   -> caught by invFormatStateKindCompatibility
//   4. Mutant 4 (Retire ticket without decrementing plan refcount)         -> caught by invExactPlanRefcountConservation
//   5. Mutant 5 (Cross-backend ticket pinning another backend's plan)      -> caught by invBackendIsolation
module engine_plugin_dispatch_adversarial {
  import engine_plugin_dispatch.* from "./engine_plugin_dispatch"

  // Mutant 1: Installs uncertified Q4_K_M plan on CUDA while require0Ulp["cuda"] == true!
  action buggyInstallUncertifiedPlan(b: BackendId, pid: PlanId, dt: DtypeId): bool = {
    val nextCur = currentPlan.set(b, pid)
    val nextRefs = PLANS.mapBy(p => expectedPlanRefs(nextCur, slotPlan, p))
    val nextAlive = PLANS.mapBy(p => nextRefs.get(p) > 0)
    all {
      require0Ulp.get(b),
      not(certified0Ulp.get(b).contains(dt)),
      not(planAlive.get(pid)),
      planAlive' = nextAlive,
      planBackend' = planBackend.set(pid, b),
      planDtype' = planDtype.set(pid, dt),
      planStateKind' = planStateKind.set(pid, arenaStateKind.get(b)),
      planDetCertified' = planDetCertified.set(pid, false),
      currentPlan' = nextCur,
      planRefcount' = nextRefs,
      detGateClean' = false,
      certified0Ulp' = certified0Ulp,
      arenaStateKind' = arenaStateKind,
      require0Ulp' = require0Ulp,
      slotPlan' = slotPlan,
      noPlanUaf' = noPlanUaf,
      stateKindClean' = stateKindClean,
      backendIsolated' = backendIsolated,
    }
  }

  // Mutant 2: Hot-swap immediately destroys old plan even though an async slot still pins it!
  action buggyFreePlanWhilePinned(b: BackendId, newPid: PlanId, dt: DtypeId): bool = {
    val oldPid = currentPlan.get(b)
    val nextCur = currentPlan.set(b, newPid)
    all {
      oldPid != 0,
      anySlotPinsPlan(slotPlan, oldPid),
      not(planAlive.get(newPid)),
      // BUG: forcibly frees oldPid (`planAlive=false`, `refcount=0`) while in-flight!
      planAlive' = planAlive.set(oldPid, false).set(newPid, true),
      planRefcount' = planRefcount.set(oldPid, 0).set(newPid, 1),
      planBackend' = planBackend.set(newPid, b),
      planDtype' = planDtype.set(newPid, dt),
      planStateKind' = planStateKind.set(newPid, arenaStateKind.get(b)),
      planDetCertified' = planDetCertified.set(newPid, certified0Ulp.get(b).contains(dt)),
      currentPlan' = nextCur,
      noPlanUaf' = false,
      certified0Ulp' = certified0Ulp,
      arenaStateKind' = arenaStateKind,
      require0Ulp' = require0Ulp,
      slotPlan' = slotPlan,
      detGateClean' = detGateClean,
      stateKindClean' = stateKindClean,
      backendIsolated' = backendIsolated,
    }
  }

  // Mutant 3: Compiles an MLA plan onto an arena configured for PagedKV!
  action buggyStateKindMismatch(b: BackendId, pid: PlanId, wrongSk: StateKind): bool = {
    val nextCur = currentPlan.set(b, pid)
    val nextRefs = PLANS.mapBy(p => expectedPlanRefs(nextCur, slotPlan, p))
    val nextAlive = PLANS.mapBy(p => nextRefs.get(p) > 0)
    all {
      wrongSk != arenaStateKind.get(b),
      not(planAlive.get(pid)),
      planAlive' = nextAlive,
      planBackend' = planBackend.set(pid, b),
      planDtype' = planDtype.set(pid, "fp16"),
      planStateKind' = planStateKind.set(pid, wrongSk),
      planDetCertified' = planDetCertified.set(pid, true),
      currentPlan' = nextCur,
      planRefcount' = nextRefs,
      stateKindClean' = false,
      certified0Ulp' = certified0Ulp,
      arenaStateKind' = arenaStateKind,
      require0Ulp' = require0Ulp,
      slotPlan' = slotPlan,
      detGateClean' = detGateClean,
      noPlanUaf' = noPlanUaf,
      backendIsolated' = backendIsolated,
    }
  }

  // Mutant 4: Ticket retirement clears slot but leaks the plan's refcount!
  action buggyRetireLeaksPlanRef(b: BackendId, slot: SlotId): bool = {
    val pid = slotPlan.get(b).get(slot)
    val nextSlots = slotPlan.set(b, slotPlan.get(b).set(slot, 0))
    all {
      pid != 0,
      slotPlan' = nextSlots,
      // BUG: forgets to decrement planRefcount[pid] and destroy superseded plan!
      planRefcount' = planRefcount,
      planAlive' = planAlive,
      certified0Ulp' = certified0Ulp,
      arenaStateKind' = arenaStateKind,
      require0Ulp' = require0Ulp,
      planBackend' = planBackend,
      planDtype' = planDtype,
      planStateKind' = planStateKind,
      planDetCertified' = planDetCertified,
      currentPlan' = currentPlan,
      detGateClean' = detGateClean,
      noPlanUaf' = noPlanUaf,
      stateKindClean' = stateKindClean,
      backendIsolated' = backendIsolated,
    }
  }

  // Mutant 5: Backend `b2` submits a ticket referencing a plan compiled for `b1`!
  action buggyCrossBackendPin(b1: BackendId, b2: BackendId, slot: SlotId): bool = {
    val foreignPid = currentPlan.get(b1)
    val nextSlots = slotPlan.set(b2, slotPlan.get(b2).set(slot, foreignPid))
    val nextRefs = PLANS.mapBy(p => expectedPlanRefs(currentPlan, nextSlots, p))
    all {
      b1 != b2,
      foreignPid != 0,
      slotPlan.get(b2).get(slot) == 0,
      slotPlan' = nextSlots,
      planRefcount' = nextRefs,
      backendIsolated' = false,
      certified0Ulp' = certified0Ulp,
      arenaStateKind' = arenaStateKind,
      require0Ulp' = require0Ulp,
      planAlive' = planAlive,
      planBackend' = planBackend,
      planDtype' = planDtype,
      planStateKind' = planStateKind,
      planDetCertified' = planDetCertified,
      currentPlan' = currentPlan,
      detGateClean' = detGateClean,
      noPlanUaf' = noPlanUaf,
      stateKindClean' = stateKindClean,
    }
  }

  run mutant1CaughtBy0UlpGateTest = {
    init
      .then(buggyInstallUncertifiedPlan("cuda", 1, "q4_k_m"))
      .expect(not(invNoUnverified0UlpDispatch) and not(invAll))
  }

  run mutant2CaughtByNoPlanUafTest = {
    init
      .then(compileAndInstallPlan("metal", 1, "fp16", "paged_kv"))
      .then(submitTicket("metal", 0))
      .then(buggyFreePlanWhilePinned("metal", 2, "bf16"))
      .expect(not(invNoPlanUseAfterDestroy) and not(invExactPlanRefcountConservation) and not(invAll))
  }

  run mutant3CaughtByStateKindMismatchTest = {
    init
      .then(buggyStateKindMismatch("metal", 1, "mla"))
      .expect(not(invFormatStateKindCompatibility) and not(invAll))
  }

  run mutant4CaughtByPlanRefLeakTest = {
    init
      .then(compileAndInstallPlan("metal", 1, "fp16", "paged_kv"))
      .then(submitTicket("metal", 0))
      .then(unloadBackend("metal"))
      .then(buggyRetireLeaksPlanRef("metal", 0))
      .expect(not(invExactPlanRefcountConservation) and not(invAll))
  }

  run mutant5CaughtByBackendIsolationTest = {
    init
      .then(compileAndInstallPlan("metal", 1, "fp16", "paged_kv"))
      .then(buggyCrossBackendPin("metal", "cuda", 0))
      .expect(not(invBackendIsolation) and not(invAll))
  }
}

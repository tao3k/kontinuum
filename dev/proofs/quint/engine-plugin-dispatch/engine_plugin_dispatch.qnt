// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Bounded Quint formal model of Kontinuum ADR-0006 Step 0:
//   Pluggable Full-Engine 4-Axis Dispatch (Format x Dtype x ModelSpec x Backend),
//   Compiled Execution Plan Hot-Swap with In-Flight Ticket Pinning,
//   StateKind Compatibility, Backend Isolation, and 0-ULP Certification Gate.
module engine_plugin_dispatch {
  type BackendId = str   // "cpu" | "metal" | "cuda"
  type DtypeId = str     // "fp16" | "bf16" | "fp8" | "q4_0" | "q4_k_m"
  type StateKind = str   // "paged_kv" | "mla" | "ssm"
  type PlanId = int      // 1..4
  type SlotId = int      // 0..1 per backend

  pure val BACKENDS: Set[BackendId] = Set("cpu", "metal", "cuda")
  pure val DTYPES: Set[DtypeId] = Set("fp16", "bf16", "fp8", "q4_0", "q4_k_m")
  pure val STATE_KINDS: Set[StateKind] = Set("paged_kv", "mla", "ssm")
  pure val PLANS: Set[PlanId] = Set(1, 2, 3, 4)
  pure val SLOTS: Set[SlotId] = Set(0, 1)

  // Certified 0-ULP (backend, dtype) kernel registry entries
  var certified0Ulp: BackendId -> Set[DtypeId]

  // Active arena layout & model requirement per backend
  var arenaStateKind: BackendId -> StateKind
  var require0Ulp: BackendId -> bool

  // Compiled execution plans (refcounted, hot-swappable on regime shift)
  var planAlive: PlanId -> bool
  var planBackend: PlanId -> BackendId
  var planDtype: PlanId -> DtypeId
  var planStateKind: PlanId -> StateKind
  var planDetCertified: PlanId -> bool
  var planRefcount: PlanId -> int
  var currentPlan: BackendId -> PlanId // 0 = none

  // Per-backend double-buffered async execution slots pinning a compiled plan
  var slotPlan: BackendId -> (SlotId -> PlanId) // 0 = idle

  // Safety ghost trackers for explicit fault detection
  var detGateClean: bool
  var noPlanUaf: bool
  var stateKindClean: bool
  var backendIsolated: bool

  pure def expectedPlanRefs(
    cur: BackendId -> PlanId,
    slots: BackendId -> (SlotId -> PlanId),
    pid: PlanId
  ): int =
    BACKENDS.filter(b => cur.get(b) == pid).size()
    + BACKENDS.fold(0, (acc, b) =>
        acc + SLOTS.filter(s => slots.get(b).get(s) == pid).size())

  pure def anySlotPinsPlan(slots: BackendId -> (SlotId -> PlanId), pid: PlanId): bool =
    BACKENDS.exists(b => SLOTS.exists(s => slots.get(b).get(s) == pid))

  action init = all {
    certified0Ulp' = Map(
      "cpu"   -> Set("fp16", "bf16", "fp8", "q4_0", "q4_k_m"),
      "metal" -> Set("fp16", "bf16", "fp8", "q4_0", "q4_k_m"),
      "cuda"  -> Set("fp16", "bf16", "fp8")
    ),
    arenaStateKind' = BACKENDS.mapBy(_ => "paged_kv"),
    require0Ulp' = BACKENDS.mapBy(_ => true),
    planAlive' = PLANS.mapBy(_ => false),
    planBackend' = PLANS.mapBy(_ => "cpu"),
    planDtype' = PLANS.mapBy(_ => "fp16"),
    planStateKind' = PLANS.mapBy(_ => "paged_kv"),
    planDetCertified' = PLANS.mapBy(_ => false),
    planRefcount' = PLANS.mapBy(_ => 0),
    currentPlan' = BACKENDS.mapBy(_ => 0),
    slotPlan' = BACKENDS.mapBy(_ => SLOTS.mapBy(_ => 0)),
    detGateClean' = true,
    noPlanUaf' = true,
    stateKindClean' = true,
    backendIsolated' = true,
  }

  // 1. Reconfigure an idle backend's arena StateKind & assurance 0-ULP policy.
  action configureBackend(b: BackendId, sk: StateKind, reqDet: bool): bool = all {
    currentPlan.get(b) == 0,
    SLOTS.forall(s => slotPlan.get(b).get(s) == 0),
    arenaStateKind' = arenaStateKind.set(b, sk),
    require0Ulp' = require0Ulp.set(b, reqDet),
    certified0Ulp' = certified0Ulp,
    planAlive' = planAlive,
    planBackend' = planBackend,
    planDtype' = planDtype,
    planStateKind' = planStateKind,
    planDetCertified' = planDetCertified,
    planRefcount' = planRefcount,
    currentPlan' = currentPlan,
    slotPlan' = slotPlan,
    detGateClean' = detGateClean,
    noPlanUaf' = noPlanUaf,
    stateKindClean' = stateKindClean,
    backendIsolated' = backendIsolated,
  }

  // 2. Compile & install (or hot-swap) a `kont_exec_plan_t` for backend `b`.
  //    - Enforces StateKind compatibility with arena layout.
  //    - Enforces 0-ULP certification when `require0Ulp[b] == true`.
  //    - Old `currentPlan[b]` loses its `current` ref (-1) and is destroyed ONLY
  //      if its refcount drops to 0 (no in-flight async ticket pins remain!).
  action compileAndInstallPlan(
    b: BackendId,
    pid: PlanId,
    dt: DtypeId,
    sk: StateKind
  ): bool = {
    val isCert = certified0Ulp.get(b).contains(dt)
    val oldPid = currentPlan.get(b)
    val nextCur = currentPlan.set(b, pid)
    val nextRefs = PLANS.mapBy(p => expectedPlanRefs(nextCur, slotPlan, p))
    val nextAlive = PLANS.mapBy(p => nextRefs.get(p) > 0)
    all {
      not(planAlive.get(pid)),
      planRefcount.get(pid) == 0,
      not(anySlotPinsPlan(slotPlan, pid)),
      sk == arenaStateKind.get(b),
      (not(require0Ulp.get(b))) or isCert,
      pid != oldPid,
      planAlive' = nextAlive,
      planBackend' = planBackend.set(pid, b),
      planDtype' = planDtype.set(pid, dt),
      planStateKind' = planStateKind.set(pid, sk),
      planDetCertified' = planDetCertified.set(pid, isCert),
      currentPlan' = nextCur,
      planRefcount' = nextRefs,
      certified0Ulp' = certified0Ulp,
      arenaStateKind' = arenaStateKind,
      require0Ulp' = require0Ulp,
      slotPlan' = slotPlan,
      detGateClean' = detGateClean,
      noPlanUaf' = noPlanUaf,
      stateKindClean' = stateKindClean,
      backendIsolated' = backendIsolated,
    }
  }

  // 3. Submit an async backend ticket on `(b, slot)` pinning `currentPlan[b]` (+1 ref).
  action submitTicket(b: BackendId, slot: SlotId): bool = {
    val pid = currentPlan.get(b)
    val nextSlots = slotPlan.set(b, slotPlan.get(b).set(slot, pid))
    val nextRefs = PLANS.mapBy(p => expectedPlanRefs(currentPlan, nextSlots, p))
    all {
      pid != 0,
      planAlive.get(pid),
      slotPlan.get(b).get(slot) == 0,
      (not(require0Ulp.get(b))) or planDetCertified.get(pid),
      slotPlan' = nextSlots,
      planRefcount' = nextRefs,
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
      backendIsolated' = backendIsolated,
    }
  }

  // 4. Retire an in-flight ticket on `(b, slot)`: decrements pinned plan refcount (-1)
  //    and destroys the plan if it was superseded and refcount reaches 0!
  action retireTicket(b: BackendId, slot: SlotId): bool = {
    val pid = slotPlan.get(b).get(slot)
    val nextSlots = slotPlan.set(b, slotPlan.get(b).set(slot, 0))
    val nextRefs = PLANS.mapBy(p => expectedPlanRefs(currentPlan, nextSlots, p))
    val nextAlive = PLANS.mapBy(p => nextRefs.get(p) > 0)
    all {
      pid != 0,
      planBackend.get(pid) == b,
      slotPlan' = nextSlots,
      planRefcount' = nextRefs,
      planAlive' = nextAlive,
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

  // 5. Unload active model plan on backend `b` (defers destruction if tickets remain in-flight).
  action unloadBackend(b: BackendId): bool = {
    val oldPid = currentPlan.get(b)
    val nextCur = currentPlan.set(b, 0)
    val nextRefs = PLANS.mapBy(p => expectedPlanRefs(nextCur, slotPlan, p))
    val nextAlive = PLANS.mapBy(p => nextRefs.get(p) > 0)
    all {
      oldPid != 0,
      currentPlan' = nextCur,
      planRefcount' = nextRefs,
      planAlive' = nextAlive,
      certified0Ulp' = certified0Ulp,
      arenaStateKind' = arenaStateKind,
      require0Ulp' = require0Ulp,
      planBackend' = planBackend,
      planDtype' = planDtype,
      planStateKind' = planStateKind,
      planDetCertified' = planDetCertified,
      slotPlan' = slotPlan,
      detGateClean' = detGateClean,
      noPlanUaf' = noPlanUaf,
      stateKindClean' = stateKindClean,
      backendIsolated' = backendIsolated,
    }
  }

  action step = any {
    nondet b = BACKENDS.oneOf()
    nondet sk = STATE_KINDS.oneOf()
    nondet reqDet = Set(true, false).oneOf()
    configureBackend(b, sk, reqDet),

    nondet b = BACKENDS.oneOf()
    nondet pid = PLANS.oneOf()
    nondet dt = DTYPES.oneOf()
    nondet sk = STATE_KINDS.oneOf()
    compileAndInstallPlan(b, pid, dt, sk),

    nondet b = BACKENDS.oneOf()
    nondet slot = SLOTS.oneOf()
    submitTicket(b, slot),

    nondet b = BACKENDS.oneOf()
    nondet slot = SLOTS.oneOf()
    retireTicket(b, slot),

    nondet b = BACKENDS.oneOf()
    unloadBackend(b),
  }

  // ==================== SAFETY INVARIANTS ====================

  // Inv 1: Under `require0Ulp`, every active or in-flight plan MUST be 0-ULP certified.
  val invNoUnverified0UlpDispatch: bool = and {
    detGateClean,
    BACKENDS.forall(b =>
      require0Ulp.get(b) implies and {
        (currentPlan.get(b) != 0) implies planDetCertified.get(currentPlan.get(b)),
        SLOTS.forall(s =>
          (slotPlan.get(b).get(s) != 0) implies planDetCertified.get(slotPlan.get(b).get(s))),
      }),
  }

  // Inv 2: Zero Compiled-Plan Use-After-Destroy — every in-flight slot's pinned plan
  //        MUST remain alive with refcount > 0 across regime hot-swaps and unloads.
  val invNoPlanUseAfterDestroy: bool = and {
    noPlanUaf,
    BACKENDS.forall(b =>
      SLOTS.forall(s =>
        (slotPlan.get(b).get(s) != 0) implies
          (planAlive.get(slotPlan.get(b).get(s)) and planRefcount.get(slotPlan.get(b).get(s)) > 0))),
  }

  // Inv 3: StateKind Compatibility — every active or in-flight plan matches its backend's arena layout.
  val invFormatStateKindCompatibility: bool = and {
    stateKindClean,
    BACKENDS.forall(b => and {
      (currentPlan.get(b) != 0) implies (planStateKind.get(currentPlan.get(b)) == arenaStateKind.get(b)),
      SLOTS.forall(s =>
        (slotPlan.get(b).get(s) != 0) implies (planStateKind.get(slotPlan.get(b).get(s)) == arenaStateKind.get(b))),
    }),
  }

  // Inv 4: Exact Plan Refcount Conservation + Zero Leak on Drain.
  val invExactPlanRefcountConservation: bool = and {
    PLANS.forall(p => planRefcount.get(p) == expectedPlanRefs(currentPlan, slotPlan, p)),
    PLANS.forall(p => planAlive.get(p) == (planRefcount.get(p) > 0)),
    (BACKENDS.forall(b => currentPlan.get(b) == 0 and SLOTS.forall(s => slotPlan.get(b).get(s) == 0)))
      implies PLANS.forall(p => planRefcount.get(p) == 0 and not(planAlive.get(p))),
  }

  // Inv 5: Strict Backend Isolation — no backend may install or pin a plan belonging to another backend.
  val invBackendIsolation: bool = and {
    backendIsolated,
    BACKENDS.forall(b => and {
      (currentPlan.get(b) != 0) implies (planBackend.get(currentPlan.get(b)) == b),
      SLOTS.forall(s =>
        (slotPlan.get(b).get(s) != 0) implies (planBackend.get(slotPlan.get(b).get(s)) == b)),
    }),
  }

  val invAll: bool = and {
    invNoUnverified0UlpDispatch,
    invNoPlanUseAfterDestroy,
    invFormatStateKindCompatibility,
    invExactPlanRefcountConservation,
    invBackendIsolation,
  }

  // ==================== CLEAN MULTI-BACKEND HOT-SWAP TRACE ====================
  run hotSwapAcrossMultiBackendsTest = {
    init
      .then(compileAndInstallPlan("metal", 1, "fp16", "paged_kv"))
      .then(configureBackend("cuda", "mla", true))
      .then(compileAndInstallPlan("cuda", 2, "fp8", "mla"))
      .then(submitTicket("metal", 0))         // pins plan 1 (ref=2)
      .then(submitTicket("cuda", 0))          // pins plan 2 (ref=2)
      // Regime shift on Metal: hot-swap from FP16 plan 1 to Q4_K_M plan 3 while slot 0 still runs plan 1!
      .then(compileAndInstallPlan("metal", 3, "q4_k_m", "paged_kv"))
      .expect(
        planAlive.get(1) and planRefcount.get(1) == 1
        and planAlive.get(3) and planRefcount.get(3) == 1
        and planAlive.get(2) and planRefcount.get(2) == 2
        and invAll
      )
      .then(submitTicket("metal", 1))         // slot 1 runs new Q4_K_M plan 3 while slot 0 drains plan 1!
      .then(retireTicket("metal", 0))         // plan 1 refcount drops to 0 and is cleanly destroyed!
      .expect(
        not(planAlive.get(1)) and planRefcount.get(1) == 0
        and planAlive.get(3) and planRefcount.get(3) == 2
        and invAll
      )
      .then(retireTicket("metal", 1))
      .then(retireTicket("cuda", 0))
      .then(unloadBackend("metal"))
      .then(unloadBackend("cuda"))
      .expect(invAll and PLANS.forall(p => planRefcount.get(p) == 0 and not(planAlive.get(p))))
  }
}

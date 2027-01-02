// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for Wave-Twelve Zero C Core, Sub-Fifty FFI,
// and Blind Metal Actuator Convergence (ADR-0198):
//   1. Pure-Scheme Blind Metal 0-ULP Evaluator & Weight-Mutation Fault Latch.
//   2. Refcounted Execution-Plan Hot-Swap & Fail-Closed Schedule Custody.
//   3. Multi-Segment Layer-Slice Hidden-State Handoff & Single Finalization.
//   4. Positive-Allowlist Boundary v5 Surface Conservation (0 C core, 4 Metal, 48 FFI).

module wave_twelve_zero_c_core {
  pure val PRIOR_TOTAL_FFI = 183
  pure val NET_CUT_FFI = 135
  pure val REMAINING_TOTAL_FFI = 48
  pure val SUB_FIFTY_CEILING = 50
  pure val ALLOWLIST_CORE_FILES = 0
  pure val ALLOWLIST_METAL_FILES = 4
  pure val ALLOWLIST_INCLUDE_FILES = 6
  pure val ALLOWLIST_CSRC_SS_FILES = 7
  pure val TOTAL_LAYERS = 4
  pure val MAX_PLANS = 4
  pure val MAX_TICKETS = 4

  // Metal 0-ULP evaluator & PSO promotion state
  var evalHealthy: bool
  var psoGeneration: int
  var promotedCount: int
  var weightFaultTrips: int

  // Refcounted plan hot-swap & schedule custody state
  var activePlanId: int
  var nextPlanId: int
  var planRefcount: int -> int
  var inflightTicketPlan: int -> int
  var scheduleMismatchRejects: int

  // Multi-segment layer-slice hidden-state handoff
  var sliceCursor: int
  var hiddenValid: bool
  var logitsFinalized: bool
  var sliceWaveCount: int

  // Active WBT required-role admission
  var wbtAlienRejects: int

  action init = all {
    evalHealthy' = true,
    psoGeneration' = 0,
    promotedCount' = 0,
    weightFaultTrips' = 0,
    activePlanId' = 0,
    nextPlanId' = 1,
    planRefcount' = Map(0 -> 1, 1 -> 0, 2 -> 0, 3 -> 0),
    inflightTicketPlan' = Map(0 -> -1, 1 -> -1, 2 -> -1, 3 -> -1),
    scheduleMismatchRejects' = 0,
    sliceCursor' = 0,
    hiddenValid' = false,
    logitsFinalized' = false,
    sliceWaveCount' = 0,
    wbtAlienRejects' = 0,
  }

  // 1. Live GPU 0-ULP qualification & promotion (only while worker is healthy)
  action evalPromoteQualified = all {
    evalHealthy,
    psoGeneration < 64,
    psoGeneration' = psoGeneration + 1,
    promotedCount' = promotedCount + 1,
    evalHealthy' = evalHealthy,
    weightFaultTrips' = weightFaultTrips,
    activePlanId' = activePlanId,
    nextPlanId' = nextPlanId,
    planRefcount' = planRefcount,
    inflightTicketPlan' = inflightTicketPlan,
    scheduleMismatchRejects' = scheduleMismatchRejects,
    sliceCursor' = sliceCursor,
    hiddenValid' = hiddenValid,
    logitsFinalized' = logitsFinalized,
    sliceWaveCount' = sliceWaveCount,
    wbtAlienRejects' = wbtAlienRejects,
  }

  // 2. Weight-mutating candidate trips fail-closed latch (never promotes!)
  action evalWeightMutationFault = all {
    evalHealthy,
    evalHealthy' = false,
    weightFaultTrips' = weightFaultTrips + 1,
    psoGeneration' = psoGeneration,
    promotedCount' = promotedCount,
    activePlanId' = activePlanId,
    nextPlanId' = nextPlanId,
    planRefcount' = planRefcount,
    inflightTicketPlan' = inflightTicketPlan,
    scheduleMismatchRejects' = scheduleMismatchRejects,
    sliceCursor' = sliceCursor,
    hiddenValid' = hiddenValid,
    logitsFinalized' = logitsFinalized,
    sliceWaveCount' = sliceWaveCount,
    wbtAlienRejects' = wbtAlienRejects,
  }

  // 3. Explicit operator reset restores evaluator health
  action evalResetWorker = all {
    not(evalHealthy),
    evalHealthy' = true,
    psoGeneration' = psoGeneration,
    promotedCount' = promotedCount,
    weightFaultTrips' = weightFaultTrips,
    activePlanId' = activePlanId,
    nextPlanId' = nextPlanId,
    planRefcount' = planRefcount,
    inflightTicketPlan' = inflightTicketPlan,
    scheduleMismatchRejects' = scheduleMismatchRejects,
    sliceCursor' = sliceCursor,
    hiddenValid' = hiddenValid,
    logitsFinalized' = logitsFinalized,
    sliceWaveCount' = sliceWaveCount,
    wbtAlienRejects' = wbtAlienRejects,
  }

  // 4. Atomic rollback clears promoted PSOs & resets generation to 0
  action evalRollbackPsos = all {
    psoGeneration > 0,
    psoGeneration' = 0,
    promotedCount' = 0,
    evalHealthy' = evalHealthy,
    weightFaultTrips' = weightFaultTrips,
    activePlanId' = activePlanId,
    nextPlanId' = nextPlanId,
    planRefcount' = planRefcount,
    inflightTicketPlan' = inflightTicketPlan,
    scheduleMismatchRejects' = scheduleMismatchRejects,
    sliceCursor' = sliceCursor,
    hiddenValid' = hiddenValid,
    logitsFinalized' = logitsFinalized,
    sliceWaveCount' = sliceWaveCount,
    wbtAlienRejects' = wbtAlienRejects,
  }

  // 5. Submit async ticket pinning current activePlanId (+1 refcount)
  action submitTicket(slot: int): bool = all {
    inflightTicketPlan.get(slot) == -1,
    inflightTicketPlan' = inflightTicketPlan.set(slot, activePlanId),
    planRefcount' = planRefcount.set(activePlanId, planRefcount.get(activePlanId) + 1),
    activePlanId' = activePlanId,
    nextPlanId' = nextPlanId,
    evalHealthy' = evalHealthy,
    psoGeneration' = psoGeneration,
    promotedCount' = promotedCount,
    weightFaultTrips' = weightFaultTrips,
    scheduleMismatchRejects' = scheduleMismatchRejects,
    sliceCursor' = sliceCursor,
    hiddenValid' = hiddenValid,
    logitsFinalized' = logitsFinalized,
    sliceWaveCount' = sliceWaveCount,
    wbtAlienRejects' = wbtAlienRejects,
  }

  // 6. Await ticket releases its pinned plan refcount (-1)
  action awaitTicket(slot: int): bool = {
    val pid = inflightTicketPlan.get(slot)
    all {
      pid >= 0,
      inflightTicketPlan' = inflightTicketPlan.set(slot, -1),
      planRefcount' = planRefcount.set(pid, planRefcount.get(pid) - 1),
      activePlanId' = activePlanId,
      nextPlanId' = nextPlanId,
      evalHealthy' = evalHealthy,
      psoGeneration' = psoGeneration,
      promotedCount' = promotedCount,
      weightFaultTrips' = weightFaultTrips,
      scheduleMismatchRejects' = scheduleMismatchRejects,
      sliceCursor' = sliceCursor,
      hiddenValid' = hiddenValid,
      logitsFinalized' = logitsFinalized,
      sliceWaveCount' = sliceWaveCount,
      wbtAlienRejects' = wbtAlienRejects,
    }
  }

  // 7. Hot-swap active execution plan without dropping in-flight ticket pins
  action hotSwapPlan = {
    val np = nextPlanId % MAX_PLANS
    all {
      np != activePlanId,
      planRefcount.get(np) == 0,
      activePlanId' = np,
      nextPlanId' = nextPlanId + 1,
      planRefcount' = planRefcount.set(activePlanId, planRefcount.get(activePlanId) - 1).set(np, 1),
      inflightTicketPlan' = inflightTicketPlan,
      evalHealthy' = evalHealthy,
      psoGeneration' = psoGeneration,
      promotedCount' = promotedCount,
      weightFaultTrips' = weightFaultTrips,
      scheduleMismatchRejects' = scheduleMismatchRejects,
      sliceCursor' = sliceCursor,
      hiddenValid' = hiddenValid,
      logitsFinalized' = logitsFinalized,
      sliceWaveCount' = sliceWaveCount,
      wbtAlienRejects' = wbtAlienRejects,
    }
  }

  // 8. Fail-closed schedule-mismatch rejection (0 rows executed)
  action rejectScheduleMismatch = all {
    scheduleMismatchRejects' = scheduleMismatchRejects + 1,
    activePlanId' = activePlanId,
    nextPlanId' = nextPlanId,
    planRefcount' = planRefcount,
    inflightTicketPlan' = inflightTicketPlan,
    evalHealthy' = evalHealthy,
    psoGeneration' = psoGeneration,
    promotedCount' = promotedCount,
    weightFaultTrips' = weightFaultTrips,
    sliceCursor' = sliceCursor,
    hiddenValid' = hiddenValid,
    logitsFinalized' = logitsFinalized,
    sliceWaveCount' = sliceWaveCount,
    wbtAlienRejects' = wbtAlienRejects,
  }

  // 9. Advance multi-segment layer slice `[sliceCursor .. nextCut)`
  action advanceLayerSlice(nextCut: int): bool = all {
    nextCut > sliceCursor,
    nextCut <= TOTAL_LAYERS,
    (sliceCursor == 0) or hiddenValid,
    sliceCursor' = if (nextCut == TOTAL_LAYERS) 0 else nextCut,
    hiddenValid' = if (nextCut == TOTAL_LAYERS) false else true,
    logitsFinalized' = (nextCut == TOTAL_LAYERS),
    sliceWaveCount' = if (nextCut == TOTAL_LAYERS) sliceWaveCount + 1 else sliceWaveCount,
    activePlanId' = activePlanId,
    nextPlanId' = nextPlanId,
    planRefcount' = planRefcount,
    inflightTicketPlan' = inflightTicketPlan,
    evalHealthy' = evalHealthy,
    psoGeneration' = psoGeneration,
    promotedCount' = promotedCount,
    weightFaultTrips' = weightFaultTrips,
    scheduleMismatchRejects' = scheduleMismatchRejects,
    wbtAlienRejects' = wbtAlienRejects,
  }

  // 10. Active WBT rejects alien checkpoint missing required role
  action rejectAlienWbt = all {
    wbtAlienRejects' = wbtAlienRejects + 1,
    activePlanId' = activePlanId,
    nextPlanId' = nextPlanId,
    planRefcount' = planRefcount,
    inflightTicketPlan' = inflightTicketPlan,
    evalHealthy' = evalHealthy,
    psoGeneration' = psoGeneration,
    promotedCount' = promotedCount,
    weightFaultTrips' = weightFaultTrips,
    scheduleMismatchRejects' = scheduleMismatchRejects,
    sliceCursor' = sliceCursor,
    hiddenValid' = hiddenValid,
    logitsFinalized' = logitsFinalized,
    sliceWaveCount' = sliceWaveCount,
  }

  action step = any {
    evalPromoteQualified,
    evalWeightMutationFault,
    evalResetWorker,
    evalRollbackPsos,
    nondet slot = 0.to(MAX_TICKETS - 1).oneOf()
    submitTicket(slot),
    nondet slot = 0.to(MAX_TICKETS - 1).oneOf()
    awaitTicket(slot),
    hotSwapPlan,
    rejectScheduleMismatch,
    nondet cut = 1.to(TOTAL_LAYERS).oneOf()
    advanceLayerSlice(cut),
    rejectAlienWbt,
  }

  pure def ticketRefsFor(pid: int, tbl: int -> int): int =
    0.to(MAX_TICKETS - 1).fold(0, (acc, s) => if (tbl.get(s) == pid) acc + 1 else acc)

  val invBudgetAndAllowlist = all {
    REMAINING_TOTAL_FFI == PRIOR_TOTAL_FFI - NET_CUT_FFI,
    REMAINING_TOTAL_FFI < SUB_FIFTY_CEILING,
    ALLOWLIST_CORE_FILES == 0,
    ALLOWLIST_METAL_FILES == 4,
    ALLOWLIST_INCLUDE_FILES == 6,
    ALLOWLIST_CSRC_SS_FILES == 7,
  }

  val invPlanRefcountExact =
    0.to(MAX_PLANS - 1).forall(pid => {
      val expected = (if (pid == activePlanId) 1 else 0) + ticketRefsFor(pid, inflightTicketPlan)
      planRefcount.get(pid) == expected and planRefcount.get(pid) >= 0
    })

  val invActivePlanPinned =
    planRefcount.get(activePlanId) >= 1

  val invInflightPlansAlive =
    0.to(MAX_TICKETS - 1).forall(s =>
      inflightTicketPlan.get(s) == -1 or planRefcount.get(inflightTicketPlan.get(s)) >= 1)

  val invEvalConsistency = all {
    psoGeneration == promotedCount,
    psoGeneration >= 0,
    weightFaultTrips >= 0,
  }

  val invLayerSliceConsistency = all {
    sliceCursor >= 0,
    sliceCursor < TOTAL_LAYERS,
    (sliceCursor == 0) == not(hiddenValid),
    not(hiddenValid and logitsFinalized),
  }

  val invAll = all {
    invBudgetAndAllowlist,
    invPlanRefcountExact,
    invActivePlanPinned,
    invInflightPlansAlive,
    invEvalConsistency,
    invLayerSliceConsistency,
  }
}

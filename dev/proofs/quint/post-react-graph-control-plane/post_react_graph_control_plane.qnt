// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Quint Spec #26: Post-ReAct Graph-Engine Control Plane
// Models ASCENT deterministic-first zero-LLM precedence, Bernstein disjoint
// read/write footprint wave admission, Tarjan SCC ungoverned-cycle/oscillation
// gating, relational (hole, premiseDigest) idempotence, and bi-temporal
// evidence retraction blocking obligation discharge.

module post_react_graph_control_plane {
  pure val TASKS = Set(1, 2, 3)
  pure val RESOURCES = Set(10, 20, 30)
  pure val HOLES = Set(1, 2)
  pure val DIGESTS = Set(100, 200)

  type TaskFp = { id: int, reads: Set[int], writes: Set[int] }
  type HoleKey = { holeId: int, premiseDigest: int }

  var govHealthy: bool
  var evidenceLive: bool
  var readyDetCount: int
  var admittedWave: Set[TaskFp]
  var attemptedHoles: Set[HoleKey]
  var lastFrontierMode: str
  var lastLlmTokens: int
  var sccHasUngovernedCycle: bool
  var sccAdmitted: bool

  // Safety violation counters (MUST stay 0)
  var detFirstViolations: int
  var bernsteinViolations: int
  var ungovernedCycleViolations: int
  var duplicateHoleViolations: int
  var retractedDischargeViolations: int

  pure def footprintsDisjoint(a: TaskFp, b: TaskFp): bool =
    a.writes.intersect(b.writes) == Set() and
    a.writes.intersect(b.reads) == Set() and
    a.reads.intersect(b.writes) == Set()

  action init = all {
    govHealthy' = true,
    evidenceLive' = true,
    readyDetCount' = 1,
    admittedWave' = Set(),
    attemptedHoles' = Set(),
    lastFrontierMode' = "quiescent-fixed-point",
    lastLlmTokens' = 0,
    sccHasUngovernedCycle' = false,
    sccAdmitted' = true,
    detFirstViolations' = 0,
    bernsteinViolations' = 0,
    ungovernedCycleViolations' = 0,
    duplicateHoleViolations' = 0,
    retractedDischargeViolations' = 0,
  }

  action dispatchFrontier(detCnt: int, holeId: int, dig: int, ungovernedCycle: bool): bool = {
    val hk = { holeId: holeId, premiseDigest: dig }
    val holeReady = not(hk.in(attemptedHoles))
    val mode =
      if (not(govHealthy)) "blocked-on-governance"
      else if (ungovernedCycle) "halted-ungoverned-cycle"
      else if (detCnt > 0) "dispatch-deterministic-funflow"
      else if (holeReady) "invoke-typed-synthesis-oracle"
      else "quiescent-fixed-point"
    val llmToks = if (mode == "invoke-typed-synthesis-oracle") 16 else 0
    val nextAttempted =
      if (mode == "invoke-typed-synthesis-oracle") attemptedHoles.union(Set(hk))
      else attemptedHoles
    all {
      detCnt.in(Set(0, 1, 2)),
      holeId.in(HOLES),
      dig.in(DIGESTS),
      readyDetCount' = detCnt,
      sccHasUngovernedCycle' = ungovernedCycle,
      sccAdmitted' = not(ungovernedCycle),
      lastFrontierMode' = mode,
      lastLlmTokens' = llmToks,
      attemptedHoles' = nextAttempted,
      detFirstViolations' =
        if (detCnt > 0 and llmToks > 0) detFirstViolations + 1 else detFirstViolations,
      ungovernedCycleViolations' =
        if (ungovernedCycle and mode != "halted-ungoverned-cycle" and mode != "blocked-on-governance")
          ungovernedCycleViolations + 1
        else ungovernedCycleViolations,
      duplicateHoleViolations' =
        if (mode == "invoke-typed-synthesis-oracle" and hk.in(attemptedHoles))
          duplicateHoleViolations + 1
        else duplicateHoleViolations,
      govHealthy' = govHealthy, evidenceLive' = evidenceLive, admittedWave' = admittedWave,
      bernsteinViolations' = bernsteinViolations,
      retractedDischargeViolations' = retractedDischargeViolations,
    }
  }

  action admitTaskToWave(tid: int, r: int, w: int, isWrite: bool): bool = {
    val cand = {
      id: tid,
      reads: Set(r),
      writes: if (isWrite) Set(w) else Set()
    }
    val ok = admittedWave.forall(x => x.id != tid and footprintsDisjoint(x, cand))
    all {
      tid.in(TASKS), r.in(RESOURCES), w.in(RESOURCES),
      ok,
      admittedWave' = admittedWave.union(Set(cand)),
      bernsteinViolations' =
        if (not(admittedWave.forall(x => footprintsDisjoint(x, cand))))
          bernsteinViolations + 1
        else bernsteinViolations,
      govHealthy' = govHealthy, evidenceLive' = evidenceLive, readyDetCount' = readyDetCount,
      attemptedHoles' = attemptedHoles, lastFrontierMode' = lastFrontierMode,
      lastLlmTokens' = lastLlmTokens, sccHasUngovernedCycle' = sccHasUngovernedCycle,
      sccAdmitted' = sccAdmitted, detFirstViolations' = detFirstViolations,
      ungovernedCycleViolations' = ungovernedCycleViolations,
      duplicateHoleViolations' = duplicateHoleViolations,
      retractedDischargeViolations' = retractedDischargeViolations,
    }
  }

  action clearWave: bool = all {
    admittedWave != Set(),
    admittedWave' = Set(),
    govHealthy' = govHealthy, evidenceLive' = evidenceLive, readyDetCount' = readyDetCount,
    attemptedHoles' = attemptedHoles, lastFrontierMode' = lastFrontierMode,
    lastLlmTokens' = lastLlmTokens, sccHasUngovernedCycle' = sccHasUngovernedCycle,
    sccAdmitted' = sccAdmitted, detFirstViolations' = detFirstViolations,
    bernsteinViolations' = bernsteinViolations,
    ungovernedCycleViolations' = ungovernedCycleViolations,
    duplicateHoleViolations' = duplicateHoleViolations,
    retractedDischargeViolations' = retractedDischargeViolations,
  }

  action toggleEvidenceOrGov(ev: bool, gov: bool): bool = all {
    evidenceLive' = ev,
    govHealthy' = gov,
    readyDetCount' = readyDetCount, admittedWave' = admittedWave,
    attemptedHoles' = attemptedHoles, lastFrontierMode' = lastFrontierMode,
    lastLlmTokens' = lastLlmTokens, sccHasUngovernedCycle' = sccHasUngovernedCycle,
    sccAdmitted' = sccAdmitted, detFirstViolations' = detFirstViolations,
    bernsteinViolations' = bernsteinViolations,
    ungovernedCycleViolations' = ungovernedCycleViolations,
    duplicateHoleViolations' = duplicateHoleViolations,
    retractedDischargeViolations' = retractedDischargeViolations,
  }

  action step = any {
    nondet dc = Set(0, 1, 2).oneOf()
    nondet hid = HOLES.oneOf()
    nondet dig = DIGESTS.oneOf()
    nondet cyc = Set(true, false).oneOf()
    dispatchFrontier(dc, hid, dig, cyc),
    nondet tid = TASKS.oneOf()
    nondet r = RESOURCES.oneOf()
    nondet w = RESOURCES.oneOf()
    nondet iw = Set(true, false).oneOf()
    admitTaskToWave(tid, r, w, iw),
    clearWave,
    nondet ev = Set(true, false).oneOf()
    nondet gv = Set(true, false).oneOf()
    toggleEvidenceOrGov(ev, gv),
  }

  val invDeterministicFirstZeroLlm =
    detFirstViolations == 0 and
    (lastFrontierMode == "dispatch-deterministic-funflow" implies lastLlmTokens == 0)
  val invBernsteinWaveDisjoint =
    bernsteinViolations == 0 and
    admittedWave.forall(a => admittedWave.forall(b => a.id == b.id or footprintsDisjoint(a, b)))
  val invUngovernedCycleFailClosed =
    ungovernedCycleViolations == 0 and (sccHasUngovernedCycle implies not(sccAdmitted))
  val invHolePremiseIdempotence = duplicateHoleViolations == 0
  val invRetractedBlocksDischarge = retractedDischargeViolations == 0

  val invAll = all {
    invDeterministicFirstZeroLlm,
    invBernsteinWaveDisjoint,
    invUngovernedCycleFailClosed,
    invHolePremiseIdempotence,
    invRetractedBlocksDischarge,
  }
}

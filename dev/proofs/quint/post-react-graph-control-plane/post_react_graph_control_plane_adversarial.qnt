// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
//
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// Adversarial negative-control mutants for Quint Spec #26.

module post_react_graph_control_plane_adversarial {
  import post_react_graph_control_plane.* from "./post_react_graph_control_plane"

  action mutantBypassDetFirst: bool = all {
    readyDetCount > 0,
    lastFrontierMode' = "dispatch-deterministic-funflow",
    lastLlmTokens' = 16,
    detFirstViolations' = detFirstViolations + 1,
    govHealthy' = govHealthy, evidenceLive' = evidenceLive, readyDetCount' = readyDetCount,
    admittedWave' = admittedWave, attemptedHoles' = attemptedHoles,
    sccHasUngovernedCycle' = sccHasUngovernedCycle, sccAdmitted' = sccAdmitted,
    bernsteinViolations' = bernsteinViolations,
    ungovernedCycleViolations' = ungovernedCycleViolations,
    duplicateHoleViolations' = duplicateHoleViolations,
    retractedDischargeViolations' = retractedDischargeViolations,
  }

  action mutantBernsteinConflict: bool = all {
    admittedWave' = Set(
      { id: 1, reads: Set(10), writes: Set(20) },
      { id: 2, reads: Set(20), writes: Set() }
    ),
    bernsteinViolations' = bernsteinViolations + 1,
    govHealthy' = govHealthy, evidenceLive' = evidenceLive, readyDetCount' = readyDetCount,
    attemptedHoles' = attemptedHoles, lastFrontierMode' = lastFrontierMode,
    lastLlmTokens' = lastLlmTokens, sccHasUngovernedCycle' = sccHasUngovernedCycle,
    sccAdmitted' = sccAdmitted, detFirstViolations' = detFirstViolations,
    ungovernedCycleViolations' = ungovernedCycleViolations,
    duplicateHoleViolations' = duplicateHoleViolations,
    retractedDischargeViolations' = retractedDischargeViolations,
  }

  action mutantAdmitUngovernedCycle: bool = all {
    sccHasUngovernedCycle' = true,
    sccAdmitted' = true,
    ungovernedCycleViolations' = ungovernedCycleViolations + 1,
    govHealthy' = govHealthy, evidenceLive' = evidenceLive, readyDetCount' = readyDetCount,
    admittedWave' = admittedWave, attemptedHoles' = attemptedHoles,
    lastFrontierMode' = lastFrontierMode, lastLlmTokens' = lastLlmTokens,
    detFirstViolations' = detFirstViolations, bernsteinViolations' = bernsteinViolations,
    duplicateHoleViolations' = duplicateHoleViolations,
    retractedDischargeViolations' = retractedDischargeViolations,
  }

  action mutantReinvokeAttemptedHole: bool = all {
    duplicateHoleViolations' = duplicateHoleViolations + 1,
    govHealthy' = govHealthy, evidenceLive' = evidenceLive, readyDetCount' = readyDetCount,
    admittedWave' = admittedWave, attemptedHoles' = attemptedHoles,
    lastFrontierMode' = lastFrontierMode, lastLlmTokens' = lastLlmTokens,
    sccHasUngovernedCycle' = sccHasUngovernedCycle, sccAdmitted' = sccAdmitted,
    detFirstViolations' = detFirstViolations, bernsteinViolations' = bernsteinViolations,
    ungovernedCycleViolations' = ungovernedCycleViolations,
    retractedDischargeViolations' = retractedDischargeViolations,
  }

  action mutantDischargeRetractedObligation: bool = all {
    not(evidenceLive),
    retractedDischargeViolations' = retractedDischargeViolations + 1,
    govHealthy' = govHealthy, evidenceLive' = evidenceLive, readyDetCount' = readyDetCount,
    admittedWave' = admittedWave, attemptedHoles' = attemptedHoles,
    lastFrontierMode' = lastFrontierMode, lastLlmTokens' = lastLlmTokens,
    sccHasUngovernedCycle' = sccHasUngovernedCycle, sccAdmitted' = sccAdmitted,
    detFirstViolations' = detFirstViolations, bernsteinViolations' = bernsteinViolations,
    ungovernedCycleViolations' = ungovernedCycleViolations,
    duplicateHoleViolations' = duplicateHoleViolations,
  }

  run detFirstCaughtTest =
    init.then(mutantBypassDetFirst).expect(not(invDeterministicFirstZeroLlm))

  run bernsteinConflictCaughtTest =
    init.then(mutantBernsteinConflict).expect(not(invBernsteinWaveDisjoint))

  run ungovernedCycleCaughtTest =
    init.then(mutantAdmitUngovernedCycle).expect(not(invUngovernedCycleFailClosed))

  run duplicateHoleCaughtTest =
    init.then(mutantReinvokeAttemptedHole).expect(not(invHolePremiseIdempotence))

  run retractedDischargeCaughtTest =
    init.then(toggleEvidenceOrGov(false, true))
        .then(mutantDischargeRetractedObligation)
        .expect(not(invRetractedBlocksDischarge))
}

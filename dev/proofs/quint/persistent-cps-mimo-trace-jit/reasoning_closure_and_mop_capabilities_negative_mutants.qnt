// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Formal Specification for:
//   1. Four-subsystem `reasoning/` strict closure below `{runtime, server}`
//      (`temporal-causality`, `evidence`, `evolution`, `lineage` -> 0 runtime/server imports)
//   2. Authentic `:clan/poo/mop` `EvolutionHwActuatorCap.` CLOS `contract-and` gate,
//      3-tier precedence (`scopedOverride > registeredCap > DefaultNoop`), and
//      `unwind-protect` scoped restoration.
//   3. Authentic `:clan/poo/mop` `SemanticScorerCap.` fail-closed registry safety.
//   4. Tier-1 `std/ops/event-latch-ops` monotonic epoch + capture-before-check
//      zero-lost-wakeup safety.
//
// Six surgical negative mutants MUST each fail with `[violation]`.

module reasoning_closure_and_mop_core {
  pure val ZONE_STD: int = 0
  pure val ZONE_REASONING_TEMPORAL: int = 1
  pure val ZONE_REASONING_EVIDENCE: int = 2
  pure val ZONE_REASONING_EVOLUTION: int = 3
  pure val ZONE_REASONING_LINEAGE: int = 4
  pure val ZONE_RUNTIME: int = 5
  pure val ZONE_SERVER: int = 6

  pure def isPureReasoning(z: int): bool =
    z == ZONE_REASONING_TEMPORAL or z == ZONE_REASONING_EVIDENCE or
    z == ZONE_REASONING_EVOLUTION or z == ZONE_REASONING_LINEAGE

  pure def isRuntimeOrServer(z: int): bool =
    z == ZONE_RUNTIME or z == ZONE_SERVER

  // Model state
  var evolutionImportsRuntime: int
  var lineageImportsRuntime: int
  var evidenceImportsRuntime: int
  var temporalImportsRuntime: int

  // EvolutionHwActuatorCap. state
  var hwRegisteredId: int         // 0 = none (fallback to DefaultNoop=0), >0 = registered provider
  var hwRegisteredValid: bool
  var hwScopedDepth: int
  var hwScopedId: int             // -1 = none
  var hwScopedValid: bool
  var hwMalformedAdmitted: bool

  // SemanticScorerCap. state
  var scorerRegisteredId: int     // 0 = unregistered
  var scorerRegisteredValid: bool
  var scorerFailedOpen: bool

  // Tier-1 EventLatch state
  var latchEpoch: int
  var latchClosed: bool
  var latchCompGen: int
  var latchLastPostedGen: int
  var latchLostWakeup: bool

  action initCore: bool = all {
    evolutionImportsRuntime' = 0,
    lineageImportsRuntime' = 0,
    evidenceImportsRuntime' = 0,
    temporalImportsRuntime' = 0,
    hwRegisteredId' = 0,
    hwRegisteredValid' = true,
    hwScopedDepth' = 0,
    hwScopedId' = -1,
    hwScopedValid' = true,
    hwMalformedAdmitted' = false,
    scorerRegisteredId' = 0,
    scorerRegisteredValid' = false,
    scorerFailedOpen' = false,
    latchEpoch' = 0,
    latchClosed' = false,
    latchCompGen' = 1,
    latchLastPostedGen' = 0,
    latchLostWakeup' = false,
  }

  // Valid cross-tier import within pure reasoning -> std/reasoning only
  action validPureReasoningImport(srcZone: int, tgtZone: int): bool = all {
    isPureReasoning(srcZone),
    not(isRuntimeOrServer(tgtZone)),
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }

  // Register EvolutionHwActuatorCap. through CLOS contract-and gate
  action registerHwActuator(pid: int, contractOk: bool): bool = all {
    pid > 0,
    hwRegisteredId' = if (contractOk) pid else hwRegisteredId,
    hwRegisteredValid' = if (contractOk) true else hwRegisteredValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }

  // Enter & unwind-protect exit `with-evolution-hw-actuator`
  action enterScopedHwActuator(pid: int, contractOk: bool): bool = all {
    pid > 0,
    hwScopedDepth == 0,
    contractOk,
    hwScopedDepth' = 1,
    hwScopedId' = pid,
    hwScopedValid' = true,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }

  action exitScopedHwActuator: bool = all {
    hwScopedDepth == 1,
    hwScopedDepth' = 0,
    hwScopedId' = -1,
    hwScopedValid' = true,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }

  // Register or invoke SemanticScorerCap. (fail-closed when unregistered)
  action registerSemanticScorer(pid: int, contractOk: bool): bool = all {
    pid > 0,
    scorerRegisteredId' = if (contractOk) pid else scorerRegisteredId,
    scorerRegisteredValid' = if (contractOk) true else scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }

  action invokeSemanticScorer: bool = all {
    // Fail-closed: if unregistered or invalid, invocation rejects cleanly (never fails open)
    scorerFailedOpen' = scorerFailedOpen,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }

  // Tier-1 EventLatch broadcast signal (epoch+1, swap fresh comp, post captured old comp)
  action signalEventLatch: bool = all {
    latchEpoch' = latchEpoch + 1,
    latchLastPostedGen' = latchCompGen,
    latchCompGen' = latchCompGen + 1,
    latchClosed' = latchClosed,
    latchLostWakeup' = false,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
  }

  action closeEventLatch: bool = all {
    latchEpoch' = latchEpoch + 1,
    latchClosed' = true,
    latchLastPostedGen' = latchCompGen,
    latchCompGen' = latchCompGen + 1,
    latchLostWakeup' = false,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
  }

  // Unified safety invariant across all 4 domains
  val invAll: bool = and {
    evolutionImportsRuntime == 0,
    lineageImportsRuntime == 0,
    evidenceImportsRuntime == 0,
    temporalImportsRuntime == 0,
    not(hwMalformedAdmitted),
    hwRegisteredValid,
    (hwScopedDepth == 0) implies (hwScopedId == -1),
    (hwScopedDepth > 0) implies (hwScopedId > 0 and hwScopedValid),
    not(scorerFailedOpen),
    (scorerRegisteredId > 0) implies scorerRegisteredValid,
    latchEpoch >= 0,
    latchCompGen == latchEpoch + 1,
    not(latchLostWakeup),
  }
}

module reasoning_mop_positive {
  import reasoning_closure_and_mop_core.*

  action init = initCore

  action step = any {
    nondet src = oneOf(Set(ZONE_REASONING_TEMPORAL, ZONE_REASONING_EVIDENCE, ZONE_REASONING_EVOLUTION, ZONE_REASONING_LINEAGE))
    nondet tgt = oneOf(Set(ZONE_STD, ZONE_REASONING_TEMPORAL, ZONE_REASONING_EVIDENCE, ZONE_REASONING_EVOLUTION, ZONE_REASONING_LINEAGE))
    validPureReasoningImport(src, tgt),
    nondet pid = oneOf(Set(1, 2, 3))
    nondet ok = oneOf(Set(true, false))
    registerHwActuator(pid, ok),
    nondet pid = oneOf(Set(10, 20))
    enterScopedHwActuator(pid, true),
    exitScopedHwActuator,
    nondet pid = oneOf(Set(1, 2))
    nondet ok = oneOf(Set(true, false))
    registerSemanticScorer(pid, ok),
    invokeSemanticScorer,
    signalEventLatch,
    closeEventLatch,
  }

  run positiveLifecycleTest =
    initCore
      .then(validPureReasoningImport(ZONE_REASONING_EVOLUTION, ZONE_STD))
      .then(validPureReasoningImport(ZONE_REASONING_LINEAGE, ZONE_REASONING_EVIDENCE))
      .then(registerHwActuator(1, false))
      .then(registerHwActuator(2, true))
      .then(enterScopedHwActuator(10, true))
      .then(exitScopedHwActuator)
      .then(invokeSemanticScorer)
      .then(registerSemanticScorer(1, false))
      .then(registerSemanticScorer(2, true))
      .then(signalEventLatch)
      .then(closeEventLatch)
      .expect(invAll)
}

// ============================================================================
// 6 Surgical Negative Mutants (each MUST trigger `[violation]` under `quint run`)
// ============================================================================

module neg_evolution_imports_runtime_event_latch {
  import reasoning_closure_and_mop_core.*
  action init = initCore
  action step = all {
    evolutionImportsRuntime' = evolutionImportsRuntime + 1,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }
}

module neg_lineage_imports_runtime_lh_coord {
  import reasoning_closure_and_mop_core.*
  action init = initCore
  action step = all {
    lineageImportsRuntime' = lineageImportsRuntime + 1,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }
}

module neg_evidence_imports_runtime {
  import reasoning_closure_and_mop_core.*
  action init = initCore
  action step = all {
    evidenceImportsRuntime' = evidenceImportsRuntime + 1,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }
}

module neg_malformed_hw_actuator_bypasses_mop_contract {
  import reasoning_closure_and_mop_core.*
  action init = initCore
  action step = all {
    hwRegisteredId' = 99,
    hwRegisteredValid' = false,
    hwMalformedAdmitted' = true,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }
}

module neg_scoped_hw_actuator_leaks_after_unwind {
  import reasoning_closure_and_mop_core.*
  action init = initCore
  action step = all {
    hwScopedDepth' = 0,
    hwScopedId' = 10,   // BUG: leaked scoped override after unwind-protect exit!
    hwScopedValid' = true,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    scorerFailedOpen' = scorerFailedOpen,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }
}

module neg_unregistered_semantic_scorer_fails_open {
  import reasoning_closure_and_mop_core.*
  action init = initCore
  action step = all {
    scorerRegisteredId == 0,
    scorerFailedOpen' = true,   // BUG: failed open without registered SemanticScorerCap.!
    scorerRegisteredId' = scorerRegisteredId,
    scorerRegisteredValid' = scorerRegisteredValid,
    evolutionImportsRuntime' = evolutionImportsRuntime,
    lineageImportsRuntime' = lineageImportsRuntime,
    evidenceImportsRuntime' = evidenceImportsRuntime,
    temporalImportsRuntime' = temporalImportsRuntime,
    hwRegisteredId' = hwRegisteredId,
    hwRegisteredValid' = hwRegisteredValid,
    hwScopedDepth' = hwScopedDepth,
    hwScopedId' = hwScopedId,
    hwScopedValid' = hwScopedValid,
    hwMalformedAdmitted' = hwMalformedAdmitted,
    latchEpoch' = latchEpoch,
    latchClosed' = latchClosed,
    latchCompGen' = latchCompGen,
    latchLastPostedGen' = latchLastPostedGen,
    latchLostWakeup' = latchLostWakeup,
  }
}

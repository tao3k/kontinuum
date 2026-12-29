// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/DelimitedThinkToGrammarHandoffSpec.lean`.
// POO-unified Universe-A Bounded Thinking -> </think> -> R1 Grammar FSM Handoff (`TG-1..TG-4`) + 6 mutants.

module delimited_think_to_grammar_handoff_positive {
  var handoffStage: int
  var earlyGrammarArmEvents: int
  var contentBleedBeforeClose: int
  var unarmedContentHandoffs: int
  var kvPrefixDriftOnFinish: int
  var budgetStage: int
  var answerHeadroomViolations: int
  var effortWireCollisions: int

  action init = all {
    handoffStage' = 0,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = 0,
    kvPrefixDriftOnFinish' = 0,
    budgetStage' = 0,
    answerHeadroomViolations' = 0,
    effortWireCollisions' = 0,
  }

  action stepReasoningPhaseGrammarDisarmed: bool = all {
    (handoffStage == 0),
    handoffStage' = 1,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepAtomicThinkCloseArmsR1Grammar: bool = all {
    (handoffStage == 1),
    handoffStage' = 2,
    unarmedContentHandoffs' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepFinishTwoPhaseSyncLiveKv: bool = all {
    (handoffStage == 2),
    handoffStage' = 3,
    kvPrefixDriftOnFinish' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepClampThinkBudgetReserveHeadroom: bool = all {
    (budgetStage == 0),
    budgetStage' = 1,
    answerHeadroomViolations' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, effortWireCollisions' = effortWireCollisions,
  }

  action stepEncodeDisjointEffortWire: bool = all {
    (budgetStage == 1),
    budgetStage' = 2,
    effortWireCollisions' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, answerHeadroomViolations' = answerHeadroomViolations,
  }

  action step = any {
    stepReasoningPhaseGrammarDisarmed,
    stepAtomicThinkCloseArmsR1Grammar,
    stepFinishTwoPhaseSyncLiveKv,
    stepClampThinkBudgetReserveHeadroom,
    stepEncodeDisjointEffortWire,
  }

  val invZeroEarlyGrammarArmEvents = (earlyGrammarArmEvents == 0)
  val invZeroContentBleedBeforeClose = (contentBleedBeforeClose == 0)
  val invZeroUnarmedContentHandoffs = (unarmedContentHandoffs == 0)
  val invZeroKvPrefixDriftOnFinish = (kvPrefixDriftOnFinish == 0)
  val invZeroAnswerHeadroomViolations = (answerHeadroomViolations == 0)
  val invZeroEffortWireCollisions = (effortWireCollisions == 0)

  val invAll = all {
    invZeroEarlyGrammarArmEvents,
    invZeroContentBleedBeforeClose,
    invZeroUnarmedContentHandoffs,
    invZeroKvPrefixDriftOnFinish,
    invZeroAnswerHeadroomViolations,
    invZeroEffortWireCollisions,
  }

  run runDelimitedThinkToGrammarHandoffLifecycle =
    init
      .then(init)
      .then(stepClampThinkBudgetReserveHeadroom)
      .then(stepEncodeDisjointEffortWire)
      .then(stepReasoningPhaseGrammarDisarmed)
      .then(stepAtomicThinkCloseArmsR1Grammar)
      .then(stepFinishTwoPhaseSyncLiveKv)
}

module neg_unclamped_cot_exhausts_headroom {
  var handoffStage: int
  var earlyGrammarArmEvents: int
  var contentBleedBeforeClose: int
  var unarmedContentHandoffs: int
  var kvPrefixDriftOnFinish: int
  var budgetStage: int
  var answerHeadroomViolations: int
  var effortWireCollisions: int

  action init = all {
    handoffStage' = 0,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = 0,
    kvPrefixDriftOnFinish' = 0,
    budgetStage' = 0,
    answerHeadroomViolations' = 0,
    effortWireCollisions' = 0,
  }

  action stepReasoningPhaseGrammarDisarmed: bool = all {
    (handoffStage == 0),
    handoffStage' = 1,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepAtomicThinkCloseArmsR1Grammar: bool = all {
    (handoffStage == 1),
    handoffStage' = 2,
    unarmedContentHandoffs' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepFinishTwoPhaseSyncLiveKv: bool = all {
    (handoffStage == 2),
    handoffStage' = 3,
    kvPrefixDriftOnFinish' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepClampThinkBudgetReserveHeadroom: bool = all {
    (budgetStage == 0),
    budgetStage' = 1,
    answerHeadroomViolations' = 1,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, effortWireCollisions' = effortWireCollisions,
  }

  action stepEncodeDisjointEffortWire: bool = all {
    (budgetStage == 1),
    budgetStage' = 2,
    effortWireCollisions' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, answerHeadroomViolations' = answerHeadroomViolations,
  }

  action step = any {
    stepReasoningPhaseGrammarDisarmed,
    stepAtomicThinkCloseArmsR1Grammar,
    stepFinishTwoPhaseSyncLiveKv,
    stepClampThinkBudgetReserveHeadroom,
    stepEncodeDisjointEffortWire,
  }

  val invZeroEarlyGrammarArmEvents = (earlyGrammarArmEvents == 0)
  val invZeroContentBleedBeforeClose = (contentBleedBeforeClose == 0)
  val invZeroUnarmedContentHandoffs = (unarmedContentHandoffs == 0)
  val invZeroKvPrefixDriftOnFinish = (kvPrefixDriftOnFinish == 0)
  val invZeroAnswerHeadroomViolations = (answerHeadroomViolations == 0)
  val invZeroEffortWireCollisions = (effortWireCollisions == 0)

  val invAll = all {
    invZeroEarlyGrammarArmEvents,
    invZeroContentBleedBeforeClose,
    invZeroUnarmedContentHandoffs,
    invZeroKvPrefixDriftOnFinish,
    invZeroAnswerHeadroomViolations,
    invZeroEffortWireCollisions,
  }

  run runDelimitedThinkToGrammarHandoffLifecycle =
    init
      .then(init)
      .then(stepClampThinkBudgetReserveHeadroom)
      .then(stepEncodeDisjointEffortWire)
      .then(stepReasoningPhaseGrammarDisarmed)
      .then(stepAtomicThinkCloseArmsR1Grammar)
      .then(stepFinishTwoPhaseSyncLiveKv)
}

module neg_effort_wire_collides_with_budget {
  var handoffStage: int
  var earlyGrammarArmEvents: int
  var contentBleedBeforeClose: int
  var unarmedContentHandoffs: int
  var kvPrefixDriftOnFinish: int
  var budgetStage: int
  var answerHeadroomViolations: int
  var effortWireCollisions: int

  action init = all {
    handoffStage' = 0,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = 0,
    kvPrefixDriftOnFinish' = 0,
    budgetStage' = 0,
    answerHeadroomViolations' = 0,
    effortWireCollisions' = 0,
  }

  action stepReasoningPhaseGrammarDisarmed: bool = all {
    (handoffStage == 0),
    handoffStage' = 1,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepAtomicThinkCloseArmsR1Grammar: bool = all {
    (handoffStage == 1),
    handoffStage' = 2,
    unarmedContentHandoffs' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepFinishTwoPhaseSyncLiveKv: bool = all {
    (handoffStage == 2),
    handoffStage' = 3,
    kvPrefixDriftOnFinish' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepClampThinkBudgetReserveHeadroom: bool = all {
    (budgetStage == 0),
    budgetStage' = 1,
    answerHeadroomViolations' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, effortWireCollisions' = effortWireCollisions,
  }

  action stepEncodeDisjointEffortWire: bool = all {
    (budgetStage == 1),
    budgetStage' = 2,
    effortWireCollisions' = 1,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, answerHeadroomViolations' = answerHeadroomViolations,
  }

  action step = any {
    stepReasoningPhaseGrammarDisarmed,
    stepAtomicThinkCloseArmsR1Grammar,
    stepFinishTwoPhaseSyncLiveKv,
    stepClampThinkBudgetReserveHeadroom,
    stepEncodeDisjointEffortWire,
  }

  val invZeroEarlyGrammarArmEvents = (earlyGrammarArmEvents == 0)
  val invZeroContentBleedBeforeClose = (contentBleedBeforeClose == 0)
  val invZeroUnarmedContentHandoffs = (unarmedContentHandoffs == 0)
  val invZeroKvPrefixDriftOnFinish = (kvPrefixDriftOnFinish == 0)
  val invZeroAnswerHeadroomViolations = (answerHeadroomViolations == 0)
  val invZeroEffortWireCollisions = (effortWireCollisions == 0)

  val invAll = all {
    invZeroEarlyGrammarArmEvents,
    invZeroContentBleedBeforeClose,
    invZeroUnarmedContentHandoffs,
    invZeroKvPrefixDriftOnFinish,
    invZeroAnswerHeadroomViolations,
    invZeroEffortWireCollisions,
  }

  run runDelimitedThinkToGrammarHandoffLifecycle =
    init
      .then(init)
      .then(stepClampThinkBudgetReserveHeadroom)
      .then(stepEncodeDisjointEffortWire)
      .then(stepReasoningPhaseGrammarDisarmed)
      .then(stepAtomicThinkCloseArmsR1Grammar)
      .then(stepFinishTwoPhaseSyncLiveKv)
}

module neg_grammar_armed_inside_reasoning {
  var handoffStage: int
  var earlyGrammarArmEvents: int
  var contentBleedBeforeClose: int
  var unarmedContentHandoffs: int
  var kvPrefixDriftOnFinish: int
  var budgetStage: int
  var answerHeadroomViolations: int
  var effortWireCollisions: int

  action init = all {
    handoffStage' = 0,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = 0,
    kvPrefixDriftOnFinish' = 0,
    budgetStage' = 0,
    answerHeadroomViolations' = 0,
    effortWireCollisions' = 0,
  }

  action stepReasoningPhaseGrammarDisarmed: bool = all {
    (handoffStage == 0),
    handoffStage' = 1,
    earlyGrammarArmEvents' = 1,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepAtomicThinkCloseArmsR1Grammar: bool = all {
    (handoffStage == 1),
    handoffStage' = 2,
    unarmedContentHandoffs' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepFinishTwoPhaseSyncLiveKv: bool = all {
    (handoffStage == 2),
    handoffStage' = 3,
    kvPrefixDriftOnFinish' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepClampThinkBudgetReserveHeadroom: bool = all {
    (budgetStage == 0),
    budgetStage' = 1,
    answerHeadroomViolations' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, effortWireCollisions' = effortWireCollisions,
  }

  action stepEncodeDisjointEffortWire: bool = all {
    (budgetStage == 1),
    budgetStage' = 2,
    effortWireCollisions' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, answerHeadroomViolations' = answerHeadroomViolations,
  }

  action step = any {
    stepReasoningPhaseGrammarDisarmed,
    stepAtomicThinkCloseArmsR1Grammar,
    stepFinishTwoPhaseSyncLiveKv,
    stepClampThinkBudgetReserveHeadroom,
    stepEncodeDisjointEffortWire,
  }

  val invZeroEarlyGrammarArmEvents = (earlyGrammarArmEvents == 0)
  val invZeroContentBleedBeforeClose = (contentBleedBeforeClose == 0)
  val invZeroUnarmedContentHandoffs = (unarmedContentHandoffs == 0)
  val invZeroKvPrefixDriftOnFinish = (kvPrefixDriftOnFinish == 0)
  val invZeroAnswerHeadroomViolations = (answerHeadroomViolations == 0)
  val invZeroEffortWireCollisions = (effortWireCollisions == 0)

  val invAll = all {
    invZeroEarlyGrammarArmEvents,
    invZeroContentBleedBeforeClose,
    invZeroUnarmedContentHandoffs,
    invZeroKvPrefixDriftOnFinish,
    invZeroAnswerHeadroomViolations,
    invZeroEffortWireCollisions,
  }

  run runDelimitedThinkToGrammarHandoffLifecycle =
    init
      .then(init)
      .then(stepClampThinkBudgetReserveHeadroom)
      .then(stepEncodeDisjointEffortWire)
      .then(stepReasoningPhaseGrammarDisarmed)
      .then(stepAtomicThinkCloseArmsR1Grammar)
      .then(stepFinishTwoPhaseSyncLiveKv)
}

module neg_content_bleed_before_think_close {
  var handoffStage: int
  var earlyGrammarArmEvents: int
  var contentBleedBeforeClose: int
  var unarmedContentHandoffs: int
  var kvPrefixDriftOnFinish: int
  var budgetStage: int
  var answerHeadroomViolations: int
  var effortWireCollisions: int

  action init = all {
    handoffStage' = 0,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = 0,
    kvPrefixDriftOnFinish' = 0,
    budgetStage' = 0,
    answerHeadroomViolations' = 0,
    effortWireCollisions' = 0,
  }

  action stepReasoningPhaseGrammarDisarmed: bool = all {
    (handoffStage == 0),
    handoffStage' = 1,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 1,
    unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepAtomicThinkCloseArmsR1Grammar: bool = all {
    (handoffStage == 1),
    handoffStage' = 2,
    unarmedContentHandoffs' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepFinishTwoPhaseSyncLiveKv: bool = all {
    (handoffStage == 2),
    handoffStage' = 3,
    kvPrefixDriftOnFinish' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepClampThinkBudgetReserveHeadroom: bool = all {
    (budgetStage == 0),
    budgetStage' = 1,
    answerHeadroomViolations' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, effortWireCollisions' = effortWireCollisions,
  }

  action stepEncodeDisjointEffortWire: bool = all {
    (budgetStage == 1),
    budgetStage' = 2,
    effortWireCollisions' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, answerHeadroomViolations' = answerHeadroomViolations,
  }

  action step = any {
    stepReasoningPhaseGrammarDisarmed,
    stepAtomicThinkCloseArmsR1Grammar,
    stepFinishTwoPhaseSyncLiveKv,
    stepClampThinkBudgetReserveHeadroom,
    stepEncodeDisjointEffortWire,
  }

  val invZeroEarlyGrammarArmEvents = (earlyGrammarArmEvents == 0)
  val invZeroContentBleedBeforeClose = (contentBleedBeforeClose == 0)
  val invZeroUnarmedContentHandoffs = (unarmedContentHandoffs == 0)
  val invZeroKvPrefixDriftOnFinish = (kvPrefixDriftOnFinish == 0)
  val invZeroAnswerHeadroomViolations = (answerHeadroomViolations == 0)
  val invZeroEffortWireCollisions = (effortWireCollisions == 0)

  val invAll = all {
    invZeroEarlyGrammarArmEvents,
    invZeroContentBleedBeforeClose,
    invZeroUnarmedContentHandoffs,
    invZeroKvPrefixDriftOnFinish,
    invZeroAnswerHeadroomViolations,
    invZeroEffortWireCollisions,
  }

  run runDelimitedThinkToGrammarHandoffLifecycle =
    init
      .then(init)
      .then(stepClampThinkBudgetReserveHeadroom)
      .then(stepEncodeDisjointEffortWire)
      .then(stepReasoningPhaseGrammarDisarmed)
      .then(stepAtomicThinkCloseArmsR1Grammar)
      .then(stepFinishTwoPhaseSyncLiveKv)
}

module neg_handoff_forgets_r1_grammar_arm {
  var handoffStage: int
  var earlyGrammarArmEvents: int
  var contentBleedBeforeClose: int
  var unarmedContentHandoffs: int
  var kvPrefixDriftOnFinish: int
  var budgetStage: int
  var answerHeadroomViolations: int
  var effortWireCollisions: int

  action init = all {
    handoffStage' = 0,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = 0,
    kvPrefixDriftOnFinish' = 0,
    budgetStage' = 0,
    answerHeadroomViolations' = 0,
    effortWireCollisions' = 0,
  }

  action stepReasoningPhaseGrammarDisarmed: bool = all {
    (handoffStage == 0),
    handoffStage' = 1,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepAtomicThinkCloseArmsR1Grammar: bool = all {
    (handoffStage == 1),
    handoffStage' = 2,
    unarmedContentHandoffs' = 1,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepFinishTwoPhaseSyncLiveKv: bool = all {
    (handoffStage == 2),
    handoffStage' = 3,
    kvPrefixDriftOnFinish' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepClampThinkBudgetReserveHeadroom: bool = all {
    (budgetStage == 0),
    budgetStage' = 1,
    answerHeadroomViolations' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, effortWireCollisions' = effortWireCollisions,
  }

  action stepEncodeDisjointEffortWire: bool = all {
    (budgetStage == 1),
    budgetStage' = 2,
    effortWireCollisions' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, answerHeadroomViolations' = answerHeadroomViolations,
  }

  action step = any {
    stepReasoningPhaseGrammarDisarmed,
    stepAtomicThinkCloseArmsR1Grammar,
    stepFinishTwoPhaseSyncLiveKv,
    stepClampThinkBudgetReserveHeadroom,
    stepEncodeDisjointEffortWire,
  }

  val invZeroEarlyGrammarArmEvents = (earlyGrammarArmEvents == 0)
  val invZeroContentBleedBeforeClose = (contentBleedBeforeClose == 0)
  val invZeroUnarmedContentHandoffs = (unarmedContentHandoffs == 0)
  val invZeroKvPrefixDriftOnFinish = (kvPrefixDriftOnFinish == 0)
  val invZeroAnswerHeadroomViolations = (answerHeadroomViolations == 0)
  val invZeroEffortWireCollisions = (effortWireCollisions == 0)

  val invAll = all {
    invZeroEarlyGrammarArmEvents,
    invZeroContentBleedBeforeClose,
    invZeroUnarmedContentHandoffs,
    invZeroKvPrefixDriftOnFinish,
    invZeroAnswerHeadroomViolations,
    invZeroEffortWireCollisions,
  }

  run runDelimitedThinkToGrammarHandoffLifecycle =
    init
      .then(init)
      .then(stepClampThinkBudgetReserveHeadroom)
      .then(stepEncodeDisjointEffortWire)
      .then(stepReasoningPhaseGrammarDisarmed)
      .then(stepAtomicThinkCloseArmsR1Grammar)
      .then(stepFinishTwoPhaseSyncLiveKv)
}

module neg_two_phase_finish_drifts_live_kv {
  var handoffStage: int
  var earlyGrammarArmEvents: int
  var contentBleedBeforeClose: int
  var unarmedContentHandoffs: int
  var kvPrefixDriftOnFinish: int
  var budgetStage: int
  var answerHeadroomViolations: int
  var effortWireCollisions: int

  action init = all {
    handoffStage' = 0,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = 0,
    kvPrefixDriftOnFinish' = 0,
    budgetStage' = 0,
    answerHeadroomViolations' = 0,
    effortWireCollisions' = 0,
  }

  action stepReasoningPhaseGrammarDisarmed: bool = all {
    (handoffStage == 0),
    handoffStage' = 1,
    earlyGrammarArmEvents' = 0,
    contentBleedBeforeClose' = 0,
    unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepAtomicThinkCloseArmsR1Grammar: bool = all {
    (handoffStage == 1),
    handoffStage' = 2,
    unarmedContentHandoffs' = 0,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepFinishTwoPhaseSyncLiveKv: bool = all {
    (handoffStage == 2),
    handoffStage' = 3,
    kvPrefixDriftOnFinish' = 1,
    earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, budgetStage' = budgetStage, answerHeadroomViolations' = answerHeadroomViolations, effortWireCollisions' = effortWireCollisions,
  }

  action stepClampThinkBudgetReserveHeadroom: bool = all {
    (budgetStage == 0),
    budgetStage' = 1,
    answerHeadroomViolations' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, effortWireCollisions' = effortWireCollisions,
  }

  action stepEncodeDisjointEffortWire: bool = all {
    (budgetStage == 1),
    budgetStage' = 2,
    effortWireCollisions' = 0,
    handoffStage' = handoffStage, earlyGrammarArmEvents' = earlyGrammarArmEvents, contentBleedBeforeClose' = contentBleedBeforeClose, unarmedContentHandoffs' = unarmedContentHandoffs, kvPrefixDriftOnFinish' = kvPrefixDriftOnFinish, answerHeadroomViolations' = answerHeadroomViolations,
  }

  action step = any {
    stepReasoningPhaseGrammarDisarmed,
    stepAtomicThinkCloseArmsR1Grammar,
    stepFinishTwoPhaseSyncLiveKv,
    stepClampThinkBudgetReserveHeadroom,
    stepEncodeDisjointEffortWire,
  }

  val invZeroEarlyGrammarArmEvents = (earlyGrammarArmEvents == 0)
  val invZeroContentBleedBeforeClose = (contentBleedBeforeClose == 0)
  val invZeroUnarmedContentHandoffs = (unarmedContentHandoffs == 0)
  val invZeroKvPrefixDriftOnFinish = (kvPrefixDriftOnFinish == 0)
  val invZeroAnswerHeadroomViolations = (answerHeadroomViolations == 0)
  val invZeroEffortWireCollisions = (effortWireCollisions == 0)

  val invAll = all {
    invZeroEarlyGrammarArmEvents,
    invZeroContentBleedBeforeClose,
    invZeroUnarmedContentHandoffs,
    invZeroKvPrefixDriftOnFinish,
    invZeroAnswerHeadroomViolations,
    invZeroEffortWireCollisions,
  }

  run runDelimitedThinkToGrammarHandoffLifecycle =
    init
      .then(init)
      .then(stepClampThinkBudgetReserveHeadroom)
      .then(stepEncodeDisjointEffortWire)
      .then(stepReasoningPhaseGrammarDisarmed)
      .then(stepAtomicThinkCloseArmsR1Grammar)
      .then(stepFinishTwoPhaseSyncLiveKv)
}

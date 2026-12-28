// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerThinkingConvergenceSpec.lean`.
// POO-unified Beyond-Transformer Thinking Convergence & Ephemeral `<think>` KV Block
// Isolation + 6 oracle-preserving delta mutants.

module beyond_transformer_thinking_convergence_base {
  var thinkKvRetracted: bool
  var auditViewEnabled: bool
  var activeBleedAfterRetract: int
  var auditRecallMisses: int
  var doubleCloseEchoes: int
  var bodyTokensDecoded: int
  var recertPendingMask: int
  var inThinking: bool
  var bodyDfaArmed: bool
  var thinkTokens: int
  var unboundedThinkBudget: int
  var minThinkBudget: int
  var losslessEarlyCloseViolations: int
  var dfaArmedInsideThinkViolations: int
  var minBudgetFloorViolations: int

  action init = all {
    thinkKvRetracted' = false,
    auditViewEnabled' = false,
    activeBleedAfterRetract' = 0,
    auditRecallMisses' = 0,
    doubleCloseEchoes' = 0,
    bodyTokensDecoded' = 0,
    recertPendingMask' = 1,
    inThinking' = true,
    bodyDfaArmed' = false,
    thinkTokens' = 0,
    unboundedThinkBudget' = 256,
    minThinkBudget' = 32,
    losslessEarlyCloseViolations' = 0,
    dfaArmedInsideThinkViolations' = 0,
    minBudgetFloorViolations' = 0,
  }

  action stepRetractEphemeralThinkKv(enableAuditView: bool): bool = all {
    not(inThinking),
    (bodyTokensDecoded < 128),
    thinkKvRetracted' = true,
    auditViewEnabled' = enableAuditView,
    activeBleedAfterRetract' = 0,
    auditRecallMisses' = 0,
    doubleCloseEchoes' = 0,
    bodyTokensDecoded' = (bodyTokensDecoded + 1),
    recertPendingMask' = 1,
    inThinking' = inThinking, bodyDfaArmed' = bodyDfaArmed, thinkTokens' = thinkTokens, unboundedThinkBudget' = unboundedThinkBudget, minThinkBudget' = minThinkBudget, losslessEarlyCloseViolations' = losslessEarlyCloseViolations,
    dfaArmedInsideThinkViolations' = dfaArmedInsideThinkViolations, minBudgetFloorViolations' = minBudgetFloorViolations,
  }

  action stepThinkToken(exactLossless: bool): bool = all {
    inThinking,
    (thinkTokens < unboundedThinkBudget),
    thinkTokens' = (thinkTokens + 16),
    bodyDfaArmed' = false,
    losslessEarlyCloseViolations' = 0,
    dfaArmedInsideThinkViolations' = 0,
    minBudgetFloorViolations' = 0,
    thinkKvRetracted' = thinkKvRetracted, auditViewEnabled' = auditViewEnabled, activeBleedAfterRetract' = activeBleedAfterRetract, auditRecallMisses' = auditRecallMisses, doubleCloseEchoes' = doubleCloseEchoes, bodyTokensDecoded' = bodyTokensDecoded,
    recertPendingMask' = recertPendingMask, inThinking' = inThinking, unboundedThinkBudget' = unboundedThinkBudget, minThinkBudget' = minThinkBudget,
  }

  action stepCertifiedEarlyClose(viaAscentGoal: bool): bool = all {
    inThinking,
    (thinkTokens >= minThinkBudget),
    inThinking' = false,
    bodyDfaArmed' = true,
    losslessEarlyCloseViolations' = 0,
    dfaArmedInsideThinkViolations' = 0,
    minBudgetFloorViolations' = 0,
    thinkKvRetracted' = thinkKvRetracted, auditViewEnabled' = auditViewEnabled, activeBleedAfterRetract' = activeBleedAfterRetract, auditRecallMisses' = auditRecallMisses, doubleCloseEchoes' = doubleCloseEchoes, bodyTokensDecoded' = bodyTokensDecoded,
    recertPendingMask' = recertPendingMask, thinkTokens' = thinkTokens, unboundedThinkBudget' = unboundedThinkBudget, minThinkBudget' = minThinkBudget,
  }

  action baseStep = any {
    {
      nondet enableAuditView = oneOf(Set(false, true))
      stepRetractEphemeralThinkKv(enableAuditView)
    },
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepThinkToken(exactLossless)
    },
    {
      nondet viaAscentGoal = oneOf(Set(false, true))
      stepCertifiedEarlyClose(viaAscentGoal)
    },
  }

  val invEphemeralCotKvIsolationSafety = and {
    (activeBleedAfterRetract == 0),
    (auditRecallMisses == 0),
    (doubleCloseEchoes == 0),
    (recertPendingMask == 1)
  }
  val invThinkingConvergenceSafety = and {
    (thinkTokens <= unboundedThinkBudget),
    (losslessEarlyCloseViolations == 0),
    (dfaArmedInsideThinkViolations == 0),
    (minBudgetFloorViolations == 0),
    (not(inThinking) or not(bodyDfaArmed))
  }

  val invAll = all {
    invEphemeralCotKvIsolationSafety,
    invThinkingConvergenceSafety,
  }
}

module beyond_transformer_thinking_convergence_positive {
  import beyond_transformer_thinking_convergence_base.*
  export beyond_transformer_thinking_convergence_base.*

  action step = baseStep

  run positiveThinkingConvergenceAndEphemeralCotKvTest =
    init
      .then(init)
      .then(stepThinkToken(false))
      .then(stepThinkToken(false))
      .then(stepCertifiedEarlyClose(true))
      .then(stepRetractEphemeralThinkKv(false))
      .then(stepRetractEphemeralThinkKv(true))
      .expect(and {
    invAll,
    not(inThinking),
    bodyDfaArmed,
    (thinkTokens == 32),
    (thinkTokens < unboundedThinkBudget),
    thinkKvRetracted,
    (activeBleedAfterRetract == 0),
    (auditRecallMisses == 0)
  })
}

module neg_lossless_firewall_breach {
  import beyond_transformer_thinking_convergence_base.*

  action stepCertifiedEarlyClose__mut(viaAscentGoal: bool): bool = all {
    inThinking,
    (thinkTokens >= minThinkBudget),
    inThinking' = false,
    bodyDfaArmed' = true,
    losslessEarlyCloseViolations' = 1,
    dfaArmedInsideThinkViolations' = 0,
    minBudgetFloorViolations' = 0,
    thinkKvRetracted' = thinkKvRetracted, auditViewEnabled' = auditViewEnabled, activeBleedAfterRetract' = activeBleedAfterRetract, auditRecallMisses' = auditRecallMisses, doubleCloseEchoes' = doubleCloseEchoes, bodyTokensDecoded' = bodyTokensDecoded,
    recertPendingMask' = recertPendingMask, thinkTokens' = thinkTokens, unboundedThinkBudget' = unboundedThinkBudget, minThinkBudget' = minThinkBudget,
  }

  action step = any {
    {
      nondet enableAuditView = oneOf(Set(false, true))
      stepRetractEphemeralThinkKv(enableAuditView)
    },
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepThinkToken(exactLossless)
    },
    {
      nondet viaAscentGoal = oneOf(Set(false, true))
      stepCertifiedEarlyClose__mut(viaAscentGoal)
    },
  }

  run positiveThinkingConvergenceAndEphemeralCotKvTest =
    init
      .then(init)
      .then(stepThinkToken(false))
      .then(stepThinkToken(false))
      .then(stepCertifiedEarlyClose(true))
      .then(stepRetractEphemeralThinkKv(false))
      .then(stepRetractEphemeralThinkKv(true))
      .expect(and {
    invAll,
    not(inThinking),
    bodyDfaArmed,
    (thinkTokens == 32),
    (thinkTokens < unboundedThinkBudget),
    thinkKvRetracted,
    (activeBleedAfterRetract == 0),
    (auditRecallMisses == 0)
  })
}

module neg_body_dfa_leak_into_think {
  import beyond_transformer_thinking_convergence_base.*

  action stepThinkToken__mut(exactLossless: bool): bool = all {
    inThinking,
    (thinkTokens < unboundedThinkBudget),
    thinkTokens' = (thinkTokens + 16),
    bodyDfaArmed' = true,
    losslessEarlyCloseViolations' = 0,
    dfaArmedInsideThinkViolations' = 0,
    minBudgetFloorViolations' = 0,
    thinkKvRetracted' = thinkKvRetracted, auditViewEnabled' = auditViewEnabled, activeBleedAfterRetract' = activeBleedAfterRetract, auditRecallMisses' = auditRecallMisses, doubleCloseEchoes' = doubleCloseEchoes, bodyTokensDecoded' = bodyTokensDecoded,
    recertPendingMask' = recertPendingMask, inThinking' = inThinking, unboundedThinkBudget' = unboundedThinkBudget, minThinkBudget' = minThinkBudget,
  }

  action step = any {
    {
      nondet enableAuditView = oneOf(Set(false, true))
      stepRetractEphemeralThinkKv(enableAuditView)
    },
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepThinkToken__mut(exactLossless)
    },
    {
      nondet viaAscentGoal = oneOf(Set(false, true))
      stepCertifiedEarlyClose(viaAscentGoal)
    },
  }

  run positiveThinkingConvergenceAndEphemeralCotKvTest =
    init
      .then(init)
      .then(stepThinkToken(false))
      .then(stepThinkToken(false))
      .then(stepCertifiedEarlyClose(true))
      .then(stepRetractEphemeralThinkKv(false))
      .then(stepRetractEphemeralThinkKv(true))
      .expect(and {
    invAll,
    not(inThinking),
    bodyDfaArmed,
    (thinkTokens == 32),
    (thinkTokens < unboundedThinkBudget),
    thinkKvRetracted,
    (activeBleedAfterRetract == 0),
    (auditRecallMisses == 0)
  })
}

module neg_min_budget_floor_bypass {
  import beyond_transformer_thinking_convergence_base.*

  action stepCertifiedEarlyClose__mut(viaAscentGoal: bool): bool = all {
    inThinking,
    (thinkTokens >= minThinkBudget),
    inThinking' = false,
    bodyDfaArmed' = true,
    losslessEarlyCloseViolations' = 0,
    dfaArmedInsideThinkViolations' = 0,
    minBudgetFloorViolations' = 1,
    thinkKvRetracted' = thinkKvRetracted, auditViewEnabled' = auditViewEnabled, activeBleedAfterRetract' = activeBleedAfterRetract, auditRecallMisses' = auditRecallMisses, doubleCloseEchoes' = doubleCloseEchoes, bodyTokensDecoded' = bodyTokensDecoded,
    recertPendingMask' = recertPendingMask, thinkTokens' = thinkTokens, unboundedThinkBudget' = unboundedThinkBudget, minThinkBudget' = minThinkBudget,
  }

  action step = any {
    {
      nondet enableAuditView = oneOf(Set(false, true))
      stepRetractEphemeralThinkKv(enableAuditView)
    },
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepThinkToken(exactLossless)
    },
    {
      nondet viaAscentGoal = oneOf(Set(false, true))
      stepCertifiedEarlyClose__mut(viaAscentGoal)
    },
  }

  run positiveThinkingConvergenceAndEphemeralCotKvTest =
    init
      .then(init)
      .then(stepThinkToken(false))
      .then(stepThinkToken(false))
      .then(stepCertifiedEarlyClose(true))
      .then(stepRetractEphemeralThinkKv(false))
      .then(stepRetractEphemeralThinkKv(true))
      .expect(and {
    invAll,
    not(inThinking),
    bodyDfaArmed,
    (thinkTokens == 32),
    (thinkTokens < unboundedThinkBudget),
    thinkKvRetracted,
    (activeBleedAfterRetract == 0),
    (auditRecallMisses == 0)
  })
}

module neg_retracted_think_active_bleed {
  import beyond_transformer_thinking_convergence_base.*

  action stepRetractEphemeralThinkKv__mut(enableAuditView: bool): bool = all {
    not(inThinking),
    (bodyTokensDecoded < 128),
    thinkKvRetracted' = true,
    auditViewEnabled' = enableAuditView,
    activeBleedAfterRetract' = 1,
    auditRecallMisses' = 0,
    doubleCloseEchoes' = 0,
    bodyTokensDecoded' = (bodyTokensDecoded + 1),
    recertPendingMask' = 1,
    inThinking' = inThinking, bodyDfaArmed' = bodyDfaArmed, thinkTokens' = thinkTokens, unboundedThinkBudget' = unboundedThinkBudget, minThinkBudget' = minThinkBudget, losslessEarlyCloseViolations' = losslessEarlyCloseViolations,
    dfaArmedInsideThinkViolations' = dfaArmedInsideThinkViolations, minBudgetFloorViolations' = minBudgetFloorViolations,
  }

  action step = any {
    {
      nondet enableAuditView = oneOf(Set(false, true))
      stepRetractEphemeralThinkKv__mut(enableAuditView)
    },
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepThinkToken(exactLossless)
    },
    {
      nondet viaAscentGoal = oneOf(Set(false, true))
      stepCertifiedEarlyClose(viaAscentGoal)
    },
  }

  run positiveThinkingConvergenceAndEphemeralCotKvTest =
    init
      .then(init)
      .then(stepThinkToken(false))
      .then(stepThinkToken(false))
      .then(stepCertifiedEarlyClose(true))
      .then(stepRetractEphemeralThinkKv(false))
      .then(stepRetractEphemeralThinkKv(true))
      .expect(and {
    invAll,
    not(inThinking),
    bodyDfaArmed,
    (thinkTokens == 32),
    (thinkTokens < unboundedThinkBudget),
    thinkKvRetracted,
    (activeBleedAfterRetract == 0),
    (auditRecallMisses == 0)
  })
}

module neg_audit_view_recall_loss {
  import beyond_transformer_thinking_convergence_base.*

  action stepRetractEphemeralThinkKv__mut(enableAuditView: bool): bool = all {
    not(inThinking),
    (bodyTokensDecoded < 128),
    thinkKvRetracted' = true,
    auditViewEnabled' = enableAuditView,
    activeBleedAfterRetract' = 0,
    auditRecallMisses' = 1,
    doubleCloseEchoes' = 0,
    bodyTokensDecoded' = (bodyTokensDecoded + 1),
    recertPendingMask' = 1,
    inThinking' = inThinking, bodyDfaArmed' = bodyDfaArmed, thinkTokens' = thinkTokens, unboundedThinkBudget' = unboundedThinkBudget, minThinkBudget' = minThinkBudget, losslessEarlyCloseViolations' = losslessEarlyCloseViolations,
    dfaArmedInsideThinkViolations' = dfaArmedInsideThinkViolations, minBudgetFloorViolations' = minBudgetFloorViolations,
  }

  action step = any {
    {
      nondet enableAuditView = oneOf(Set(false, true))
      stepRetractEphemeralThinkKv__mut(enableAuditView)
    },
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepThinkToken(exactLossless)
    },
    {
      nondet viaAscentGoal = oneOf(Set(false, true))
      stepCertifiedEarlyClose(viaAscentGoal)
    },
  }

  run positiveThinkingConvergenceAndEphemeralCotKvTest =
    init
      .then(init)
      .then(stepThinkToken(false))
      .then(stepThinkToken(false))
      .then(stepCertifiedEarlyClose(true))
      .then(stepRetractEphemeralThinkKv(false))
      .then(stepRetractEphemeralThinkKv(true))
      .expect(and {
    invAll,
    not(inThinking),
    bodyDfaArmed,
    (thinkTokens == 32),
    (thinkTokens < unboundedThinkBudget),
    thinkKvRetracted,
    (activeBleedAfterRetract == 0),
    (auditRecallMisses == 0)
  })
}

module neg_double_close_tag_echo {
  import beyond_transformer_thinking_convergence_base.*

  action stepRetractEphemeralThinkKv__mut(enableAuditView: bool): bool = all {
    not(inThinking),
    (bodyTokensDecoded < 128),
    thinkKvRetracted' = true,
    auditViewEnabled' = enableAuditView,
    activeBleedAfterRetract' = 0,
    auditRecallMisses' = 0,
    doubleCloseEchoes' = 1,
    bodyTokensDecoded' = (bodyTokensDecoded + 1),
    recertPendingMask' = 1,
    inThinking' = inThinking, bodyDfaArmed' = bodyDfaArmed, thinkTokens' = thinkTokens, unboundedThinkBudget' = unboundedThinkBudget, minThinkBudget' = minThinkBudget, losslessEarlyCloseViolations' = losslessEarlyCloseViolations,
    dfaArmedInsideThinkViolations' = dfaArmedInsideThinkViolations, minBudgetFloorViolations' = minBudgetFloorViolations,
  }

  action step = any {
    {
      nondet enableAuditView = oneOf(Set(false, true))
      stepRetractEphemeralThinkKv__mut(enableAuditView)
    },
    {
      nondet exactLossless = oneOf(Set(false, true))
      stepThinkToken(exactLossless)
    },
    {
      nondet viaAscentGoal = oneOf(Set(false, true))
      stepCertifiedEarlyClose(viaAscentGoal)
    },
  }

  run positiveThinkingConvergenceAndEphemeralCotKvTest =
    init
      .then(init)
      .then(stepThinkToken(false))
      .then(stepThinkToken(false))
      .then(stepCertifiedEarlyClose(true))
      .then(stepRetractEphemeralThinkKv(false))
      .then(stepRetractEphemeralThinkKv(true))
      .expect(and {
    invAll,
    not(inThinking),
    bodyDfaArmed,
    (thinkTokens == 32),
    (thinkTokens < unboundedThinkBudget),
    thinkKvRetracted,
    (activeBleedAfterRetract == 0),
    (auditRecallMisses == 0)
  })
}

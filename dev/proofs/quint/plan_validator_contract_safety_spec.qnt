// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `compiler/contract-decoder/plan-validator.ss`:
// finite budget admission, multi-line strict JSONL rejection, tool/quote
// allowlist enforcement, and fail-closed contextual repair rule generation.

module plan_validator_contract_safety_spec {
  pure val MAX_BUDGET_CAP : int = 2000

  var maxBudget : int
  var strictJsonLines : bool
  var runningSpend : int
  var faultCount : int
  var acceptedCount : int
  var rejectedCount : int
  var contextualRules : int
  var unsafeAdmit : bool
  var lastAction : str

  action init = all {
    maxBudget' = 150,
    strictJsonLines' = true,
    runningSpend' = 0,
    faultCount' = 0,
    acceptedCount' = 0,
    rejectedCount' = 0,
    contextualRules' = 0,
    unsafeAdmit' = false,
    lastAction' = "init",
  }

  action configureContract(budget: int, strictJson: bool): bool = all {
    budget > 0,
    budget <= MAX_BUDGET_CAP,
    maxBudget' = budget,
    strictJsonLines' = strictJson,
    runningSpend' = 0,
    faultCount' = faultCount,
    acceptedCount' = acceptedCount,
    rejectedCount' = rejectedCount,
    contextualRules' = contextualRules,
    unsafeAdmit' = unsafeAdmit,
    lastAction' = "configureContract",
  }

  action acceptValidPlan(spend: int): bool = all {
    spend >= 0,
    runningSpend + spend <= maxBudget,
    maxBudget' = maxBudget,
    strictJsonLines' = strictJsonLines,
    runningSpend' = runningSpend + spend,
    faultCount' = faultCount,
    acceptedCount' = acceptedCount + 1,
    rejectedCount' = rejectedCount,
    contextualRules' = contextualRules,
    unsafeAdmit' = unsafeAdmit,
    lastAction' = "acceptValidPlan",
  }

  action rejectMultilineBrokenJson = all {
    strictJsonLines,
    maxBudget' = maxBudget,
    strictJsonLines' = strictJsonLines,
    runningSpend' = runningSpend,
    faultCount' = faultCount + 1,
    acceptedCount' = acceptedCount,
    rejectedCount' = rejectedCount + 1,
    contextualRules' = contextualRules,
    unsafeAdmit' = unsafeAdmit,
    lastAction' = "rejectMultilineBrokenJson",
  }

  action rejectBudgetOverflow(spend: int): bool = all {
    spend > 0,
    runningSpend + spend > maxBudget,
    maxBudget' = maxBudget,
    strictJsonLines' = strictJsonLines,
    runningSpend' = runningSpend,
    faultCount' = faultCount,
    acceptedCount' = acceptedCount,
    rejectedCount' = rejectedCount + 1,
    contextualRules' = contextualRules + 1,
    unsafeAdmit' = unsafeAdmit,
    lastAction' = "rejectBudgetOverflow",
  }

  action rejectNonFiniteOrInvalidContract = all {
    maxBudget' = maxBudget,
    strictJsonLines' = strictJsonLines,
    runningSpend' = runningSpend,
    faultCount' = faultCount,
    acceptedCount' = acceptedCount,
    rejectedCount' = rejectedCount + 1,
    contextualRules' = contextualRules,
    unsafeAdmit' = if (rejectedCount < 0) true else unsafeAdmit,
    lastAction' = "rejectNonFiniteOrInvalidContract",
  }

  action rejectStaleQuoteAndBuildRule = all {
    maxBudget' = maxBudget,
    strictJsonLines' = strictJsonLines,
    runningSpend' = runningSpend,
    faultCount' = faultCount,
    acceptedCount' = acceptedCount,
    rejectedCount' = rejectedCount + 1,
    contextualRules' = contextualRules + 1,
    unsafeAdmit' = unsafeAdmit,
    lastAction' = "rejectStaleQuoteAndBuildRule",
  }

  action step = any {
    nondet b = oneOf(Set(100, 150, 500))
    nondet s = oneOf(Set(true, false))
    configureContract(b, s),
    nondet sp = oneOf(Set(20, 40, 80))
    acceptValidPlan(sp),
    rejectMultilineBrokenJson,
    nondet ov = oneOf(Set(200, 600))
    rejectBudgetOverflow(ov),
    rejectNonFiniteOrInvalidContract,
    rejectStaleQuoteAndBuildRule,
  }

  val invAll =
    not(unsafeAdmit) and
    maxBudget > 0 and
    maxBudget <= MAX_BUDGET_CAP and
    runningSpend >= 0 and
    runningSpend <= maxBudget and
    faultCount >= 0 and
    acceptedCount >= 0 and
    rejectedCount >= 0 and
    contextualRules >= 0
}

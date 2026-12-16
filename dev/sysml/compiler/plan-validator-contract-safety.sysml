// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package PlanValidatorContractSafety {
  private import ScalarValues::*;

  requirement def FiniteBudgetAdmissionReq {
    doc /* parse-plan-contract rejects non-finite or non-positive max_budget fail-closed. */
  }

  requirement def StrictJsonLinesNonFinalReq {
    doc /* validate-plan-text validates every non-empty non-final strict JSONL line even without closing brace. */
  }

  requirement def FailClosedContextualRuleReq {
    doc /* make-contextual-rule and compute-contextual-banned-digits reject malformed violations and non-finite budgets. */
  }

  part def PlanValidatorContractModule {
    attribute sourcePath : String = "compiler/contract-decoder/plan-validator.ss";
    attribute maxBudgetCap : Integer = 2000;
    attribute faultOrder : String = "acquire-release";
  }
}

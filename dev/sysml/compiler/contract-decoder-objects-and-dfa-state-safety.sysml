// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumContractDecoderObjectsSafety {
  private import ScalarValues::*;

  part def ContractDecoderObjectsBoundary {
    attribute sourceModule : String = "compiler/contract-decoder/objects.ss";
    attribute maxBudget : Integer = 1000;
    attribute minStepCount : Integer = 1;
    attribute rejectEmptyStepName : Boolean = true;
    attribute rejectDuplicateStepName : Boolean = true;
    attribute eagerForcePooPrototypes : Boolean = true;
  }

  requirement def ContractDecoderObjectsSafetyReq {
    doc /* Structural LR checkpoint masking, POO PlanBudgetContract validation,
           and delimited continuation rollback must reject empty step lists,
           empty/duplicate step names, budget overflows, and non-positive max-steps. */
  }
}

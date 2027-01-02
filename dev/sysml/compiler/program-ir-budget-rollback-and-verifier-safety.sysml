// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ProgramIrBudgetRollbackAndVerifierSafety {
  private import ScalarValues::*;

  part def ProgramIrBudgetContract {
    attribute maxTokens : Integer;
    attribute usedTokens : Integer;
    attribute maxBranches : Integer;
    attribute usedRewinds : Integer;
    attribute maxRewinds : Integer;
    attribute savedPrefixBlocks : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-PROG-IR-01'> ProgramIrBudgetRollbackAndVerifier {
    doc /* Bounded Kontinuum Program IR and RLVR rollout core enforces hard
           token/branch/rewind/wall-ms caps, blocks eval/shell injection across
           both inference-program and RLVR paths, validates sql_readonly and
           finite positive fork margins, and verifies atomic 6-tuple rollback. */
  }
}

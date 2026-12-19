// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumContractDecoderDependentRollbackSafety {
  private import ScalarValues::*;

  part def ContractDecoderDependentRollbackBoundary {
    attribute sourceModule : String = "compiler/contract-decoder/funcs.ss";
    attribute minSelectCols : Integer = 1;
    attribute minMaxLimit : Integer = 1;
    attribute rejectEmptyInvoiceItems : Boolean = true;
    attribute rejectNegativeSubtotal : Boolean = true;
    attribute rejectUnknownStmtKind : Boolean = true;
    attribute zeroKvLeakAfterRollback : Boolean = true;
  }

  requirement def ContractDecoderDependentRollbackSafetyReq {
    doc /* Dependent SQL, JSON+, and TypeScript contract validators and
           delimited-continuation rollback loops must reject empty SELECT
           columns, non-positive limits, malformed/negative invoice items,
           unknown statement kinds, and leave zero live KV blocks. */
  }
}

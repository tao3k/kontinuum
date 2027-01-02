// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package CompilerExecCapabilityContractAndDispatchSafety {
  private import ScalarValues::*;

  part def CompilerExecCapabilityContract {
    attribute registeredSlices : Integer;
    attribute scopedDepth : Integer;
    attribute dispatchedOps : Integer;
    attribute rejectedForgeries : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-COMP-CAP-01'> CompilerExecCapabilityContractAndDispatch {
    doc /* Tier-1 compiler execution capability slices enforce eager constructor
           procedure validation, slice-typed registration and scoped overrides,
           fail-closed unbound dispatch, positive/non-negative argument bounds,
           and eagerly materialized race-free POO contracts. */
  }
}

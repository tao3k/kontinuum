// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package PlanBytecodeLivenessAndCustodySafety {
  private import ScalarValues::*;

  part def PlanBytecodeCompilerContract {
    attribute nLayers : Integer;
    attribute opCount : Integer;
    attribute fusedSavedOps : Integer;
    attribute extProviderOps : Integer;
    attribute audit0Ulp : Boolean;
    attribute generation : Integer;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-PLAN-BC-01'> PlanBytecodeLivenessAndCustody {
    doc /* Scheme plan bytecode staging compiler enforces static scratch-slot
           non-aliasing, monotonic layer indices, strict Audit0ULP exclusion
           of external providers, 32-bit unsigned parameter bounds, and
           explicit regime validation. */
  }
}

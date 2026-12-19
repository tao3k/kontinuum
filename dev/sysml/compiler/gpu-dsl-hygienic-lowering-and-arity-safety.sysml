// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GpuDslHygienicLoweringAndAritySafety {
  private import ScalarValues::*;

  part def GpuDslContract {
    attribute unitKindCode : Integer;
    attribute barrierArgs : Integer;
    attribute binaryArity : Integer;
    attribute dimVal : Integer;
    attribute hdrNonEmpty : Boolean;
    attribute unsafeObserved : Boolean;
  }

  requirement def <'REQ-COMP-GPUDSL-01'> GpuDslHygienicLoweringAndArity {
    doc /* Hygienic compile-time GPU DSL enforces portable/msl/cuda unit kinds,
           zero-arg barrier and loop-control forms, non-empty include headers,
           positive array dims, >=2-arg binary operators, and direct lowering
           into the shared C AST core. */
  }
}

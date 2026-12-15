// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GlobalAtomicFxboxAndLexicalCasRmwSafety {
  private import ScalarValues::*;

  part def AtomicFxboxCasPrimitives {
    doc /* Tier-1 lock-free acquire-release CAS read-modify-write primitives in
         * `std/ops/atomic-cell-ops.ss`: `atomic-fxbox-update!`,
         * `atomic-fxbox-update/old!`, `atomic-fxbox-update/values!`, and
         * `atomic-fxbox-xor!`. */
    attribute directFxboxRmwViolations : Integer = 0;
  }

  part def LexicalDataflowCasConvergence {
    doc /* Elimination of all unlocked transitive lexical-dataflow `atomic-box`
         * read-modify-write races across all 8 production planes via CAS loops
         * and `atomic-box-update!`/`/old!`/`/values!`. */
    attribute unlockedLexicalBoxRmwViolations : Integer = 0;
  }

  requirement def ZeroFxboxAndLexicalNonAtomicRmw {
    doc /* Production Scheme modules must contain zero direct non-atomic
         * `atomic-fxbox` RMWs and zero unlocked lexical-dataflow `atomic-box`
         * RMWs, enforced by LeanPoo Target #68 and permanent AST hard gates. */
  }
}

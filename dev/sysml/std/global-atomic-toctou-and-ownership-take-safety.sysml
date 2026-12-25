// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GlobalAtomicToctouAndOwnershipTakeSafety {
  private import ScalarValues::*;

  part def AtomicOwnershipTakeAndLatchPrimitives {
    doc /* Tier-1 wait-free and lock-free acquire-release primitives in
         * `std/ops/atomic-cell-ops.ss`: `atomic-box-take!`,
         * `atomic-box-try-set-once!`, `atomic-box-max!`, `atomic-fxbox-max!`,
         * `atomic-fxbox-min!`, `atomic-fxbox-take-flag!`, and
         * `atomic-fxbox-try-transition!`. */
    attribute unlockedAtomicBoxToctouViolations : Integer = 0;
    attribute unlockedAtomicFxboxToctouAndRmwViolations : Integer = 0;
  }

  part def ProtocolSnapshotCasPublish {
    doc /* Lock-free CAS publish-once memoization in `std/protocols/objects.ss`
         * (`LoweredSnapshotMixin.` `.lowered`), guaranteeing singleton snapshot
         * identity stability across concurrent readers until explicit
         * `.invalidate-snapshot!`. */
    attribute maxDuplicateCloses : Integer = 0;
  }

  requirement def ZeroUnlockedAtomicToctouAcrossProductionPlanes {
    doc /* All 8 non-sibling production planes must contain zero unlocked
         * check-then-set TOCTOU races on `atomic-box` or `atomic-fxbox` and
         * zero unlocked lexical-dataflow `atomic-fxbox` RMWs, enforced by
         * LeanPoo code-bound conformance and permanent AST hard gates. */
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package GlobalAtomicBoxCasRmwSafety {
  doc /* SysML v2 architecture contract for global lock-free atomic-box CAS
         read-modify-write convergence across all eight production planes. */

  part def AtomicCellOpsCasCore {
    doc /* Tier-1 lock-free CAS RMW primitives in `std/ops/atomic-cell-ops.ss`:
           `atomic-box-update!`, `atomic-box-update/old!`, and
           `atomic-box-update/values!`. */
  }

  part def BoundedCasAllocatorPlane {
    doc /* Monotonic lock-free slot, port, and cluster-ID allocators upgraded
           to acquire-release CAS with zero duplicate grants or lost increments. */
  }

  part def GlobalNonAtomicRmwZeroGate {
    doc /* Mechanical AST checklist hard gate enforcing
           `GLOBAL_PROD_ATOMIC_BOX_NONATOMIC_RMW_VIOLATIONS=0` across all eight
           production planes. */
  }

  requirement def ZeroLostUpdateRmwRequirement {
    doc /* Every read-modify-write over an `atomic-box` executes through
           lock-free acquire-release compare-and-swap with zero lost updates
           and zero duplicate monotonic ID/slot grants. */
  }

  part atomicCellOpsCore : AtomicCellOpsCasCore;
  part boundedCasAllocators : BoundedCasAllocatorPlane;
  part rmwZeroGate : GlobalNonAtomicRmwZeroGate;
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Architecture Model: Global Elimination of Unlocked Same-Function
// Atomic Ref-Then-Set Races and Relaxed Atomic-Box / Atomic-Fxbox-Write Hazards.

package GlobalAtomicSingletonReplaceAndOrderingSafety {
  private import ScalarValues::*;

  part def AtomicCellOpsPrimitives {
    attribute getOrInitPrimitive : String = "atomic-box-get-or-init!";
    attribute replacePrimitive : String = "atomic-box-replace!";
    attribute boxTransitionPrimitive : String = "atomic-box-try-transition!";
    attribute orderingGuarantee : String = "acquire-release";
  }

  part def StillSlabYieldHookPublication {
    attribute storeOrder : String = "release";
    attribute loadOrder : String = "acquire";
    attribute zeroRelaxedPointerReads : Boolean = true;
  }

  requirement def ZeroUnlockedSameFnAtomicRefSet {
    doc /* No non-locked production function may pair atomic-box-ref with atomic-box-set! or atomic-fxbox-ref with atomic-fxbox-set! on the same cell outside a synchronization gate. */
  }

  requirement def ZeroRelaxedAtomicBoxOrFxboxWrite {
    doc /* No production atomic-box operation or atomic-fxbox write may use relaxed memory ordering. */
  }

  part atomicCellOps : AtomicCellOpsPrimitives;
  part stillSlabYieldHook : StillSlabYieldHookPublication;

  requirement zeroUnlockedSameFn : ZeroUnlockedSameFnAtomicRefSet;
  requirement zeroRelaxedAtomicBoxOrFxboxWrite : ZeroRelaxedAtomicBoxOrFxboxWrite;

  satisfy zeroUnlockedSameFn by atomicCellOps;
  satisfy zeroRelaxedAtomicBoxOrFxboxWrite by stillSlabYieldHook;
}

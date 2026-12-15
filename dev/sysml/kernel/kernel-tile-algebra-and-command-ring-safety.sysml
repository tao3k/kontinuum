// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelTileAlgebraAndCommandRingSafety {
  private import ScalarValues::*;

  requirement def AlgebraicTileSramAndRegisterBoundsReq {
    doc /* `kernel/tile-lang/contract.ss` MUST derive threadgroup SRAM footprints
         * and FP32/FP16 live MMA accumulator tile counts algebraically from tile
         * dimensions without hard-coded SRAM magic constants or register spills. */
  }

  requirement def AtomicSpscCommandRingBoundsReq {
    doc /* `kernel/ring-buffer/objects.ss` MUST enforce power-of-two capacity,
         * `0 <= head - tail <= capacity`, fail-closed uint64 word validation,
         * and acquire-release atomic `head`/`tail`/`epoch` publication. */
  }

  part def KernelTileAndRingAuthority {
    attribute tier : String = "tier-2-kernel-tile-and-ring";
    attribute sourceModule : String = "kernel/tile-lang/contract.ss";
    attribute zeroRingOverflowViolations : Boolean = true;
    attribute zeroTileBudgetViolations : Boolean = true;
  }

  part kernelTileAndRingAuthority : KernelTileAndRingAuthority;
  requirement algebraicTileSramAndRegisterBoundsReq : AlgebraicTileSramAndRegisterBoundsReq;
  requirement atomicSpscCommandRingBoundsReq : AtomicSpscCommandRingBoundsReq;

  satisfy algebraicTileSramAndRegisterBoundsReq by kernelTileAndRingAuthority;
  satisfy atomicSpscCommandRingBoundsReq by kernelTileAndRingAuthority;
}

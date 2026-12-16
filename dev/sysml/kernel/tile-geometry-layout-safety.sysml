// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileGeometryLayoutSafety {
  private import ScalarValues::*;

  part def AffineTileAndCoopCopyAlgebra {
    attribute bijectiveThreadPartition : Boolean = true;
    attribute pow2BitShiftParity : Boolean = true;
    attribute halfBankConflictFree : Boolean = true;
  }

  requirement def ExactCoopCopyPartitionBijection {
    doc /* Cooperative global-to-SRAM copy plans enforce positive power-of-two
           vector width and threads-per-row so bit-shift coordinate lowering
           matches exact Euclidean quotient/modulo bijection without OOB access. */
  }
}

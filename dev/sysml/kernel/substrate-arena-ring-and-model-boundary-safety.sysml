// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package SubstrateArenaRingAndModelBoundarySafety {
  private import ScalarValues::*;

  part def SubstrateBoundaryContract {
    attribute maxBlocks : Integer;
    attribute bytesPerBlock : Integer;
    attribute ringCapacity : Integer;
    attribute hiddenDim : Integer;
    attribute nHeads : Integer;
    attribute nKvHeads : Integer;
    attribute benchOps : Integer;
  }

  requirement def <R1> PositiveArenaRingAndSlabIds {
    doc /* Require positive arena/ring capacities and non-negative slab block, tier, state, and ring enqueue IDs. */
  }

  requirement def <R2> DivisibleGeometryAndPositiveBenchOps {
    doc /* Require divisible GQA model geometry, NUL-free safetensors paths, and positive benchmark op counts preventing division by zero. */
  }

  part substrateBoundary : SubstrateBoundaryContract {
    attribute :>> maxBlocks = 32;
    attribute :>> bytesPerBlock = 256;
    attribute :>> ringCapacity = 64;
    attribute :>> hiddenDim = 64;
    attribute :>> nHeads = 4;
    attribute :>> nKvHeads = 2;
    attribute :>> benchOps = 100;
  }
}

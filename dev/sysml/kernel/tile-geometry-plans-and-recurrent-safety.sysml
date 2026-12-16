// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileGeometryPlansAndRecurrentSafety {
  private import ScalarValues::*;

  requirement def OnlineAttentionGeometryAndRowBijectionReq {
    doc /* online-attention-plan validates 8-aligned geometry and <= 32 accumulator registers before MMA grid construction and enforces bounds on row-index and row-owner. */
  }

  requirement def ChunkRecurrentRegisterAndPartitionReq {
    doc /* chunk-recurrent-plan caps state registers at <= 32, warps at <= 32, regs <= head-dim, and rejects negative timesteps in chunk-recurrent-partition. */
  }

  requirement def FiniteAffineFoldReq {
    doc /* chunk-recurrent-affine-fold rejects malformed pairs, non-finite step coefficients, and non-finite recurrence overflow. */
  }

  part def TileGeometryPlansModule {
    attribute sourcePath : String = "kernel/tile-lang/geometry-plans.ss";
    attribute maxRegisters : Integer = 32;
    attribute maxWarps : Integer = 32;
  }
}

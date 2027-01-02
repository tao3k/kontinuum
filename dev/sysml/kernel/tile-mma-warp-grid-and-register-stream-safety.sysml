// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileMmaWarpGridAndRegisterStreamSafety {
  private import ScalarValues::*;

  requirement def Pow2WarpGridAdmissibilityReq {
    doc /* mma-warp-grid-admissible? enforces streams in {1,2}, power-of-two warps-n, even split-warp power-of-two eff-warps, and exact tile divisibility. */
  }

  requirement def BijectionAndSplitDualStoreReq {
    doc /* mma-warp-grid-cell and mma-warp-grid-owner fail closed outside grid bounds; split dual-stream storeback emits all tiles-n accumulators; register-stream-plan enforces warps <= 32. */
  }

  part def TileMmaModule {
    attribute sourcePath : String = "kernel/tile-lang/geometry-mma.ss";
    attribute maxThreadgroupWarps : Integer = 32;
    attribute warpThreads : Integer = 32;
  }
}

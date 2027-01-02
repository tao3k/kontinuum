// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package TileLangMultiBackendLoweringSafety {
  private import ScalarValues::*;

  requirement def BackendResolutionAndWarpGeometryReq {
    doc /* resolve-tile-lowering accepts only canonical backend strings (metal, cuda, rocm, ascend, vulkan) whose warp-size in {32, 64} satisfies warp-size == 2^warp-shift and warp-mask == warp-size - 1. */
  }

  requirement def LoweringSlotArrayAndStrideBoundsReq {
    doc /* All five GPU lowering backends enforce buffer/const slots in [0, 64], positive local array lengths, and positive numeric MMA strides. */
  }

  part def TileLangLoweringModule {
    attribute sourcePath : String = "kernel/tile-lang/lowering.ss";
    attribute maxSlotIndex : Integer = 64;
  }
}

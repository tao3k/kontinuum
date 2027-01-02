// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelTileScheduleObjectsSafety {
  requirement def KernelTileScheduleObjectsSafetyReq {
    doc /* Tile schedule IR and legality verifier enforce 4 megakernel tile
           prototypes, strict Exo 2 cut-policy, dispatch-width, and tile-dim
           bounds, Ascent acyclicity/hazard/linearity checks with positive
           budget gating, and joint continuation-aware lowering. */
  }
  part def TileScheduleObjects {
    attribute sourceModule = "kernel/tile-schedule/objects.ss";
    attribute quintSpec = "dev/proofs/quint/kernel_tile_schedule_objects_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/ChoicePrefix.lean";
    attribute tilePrototypeCount = 4;
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelTileCrucibleHwTimingSafety {
  requirement def KernelTileCrucibleHwTimingSafetyReq {
    doc /* Homoiconic Metal 3 MSL staging, quantized/FP32 tensor seeding, and
           blind 256B GPU tape timing adapter enforce finite positive amplitudes,
           validated 32-word descriptor packing, and sealed O(1) dtype/family sets. */
  }
  part def TileCrucibleHwTiming {
    attribute sourceModule = "kernel/tile-crucible/hardware-timing.ss";
    attribute quintSpec = "dev/proofs/quint/kernel_tile_crucible_hw_timing_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/SemanticResidualCompressionTransportSafety.lean";
    attribute supportedFamilyCount = 3;
  }
}

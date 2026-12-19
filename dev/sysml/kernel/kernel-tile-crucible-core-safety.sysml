// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelTileCrucibleCoreSafety {
  requirement def KernelTileCrucibleCoreSafetyReq {
    doc /* Compositional POO tile crucible engine enforces 2-regime cache
           validation, 6-class Pareto bottleneck attribution, positive matrix
           dimensions, finite positive timing measurements, CoW GDN 0-ULP
           invariance, and L1 invariant cache coherence. */
  }
  part def TileCrucibleCore {
    attribute sourceModule = "kernel/tile-crucible/crucible.ss";
    attribute quintSpec = "dev/proofs/quint/kernel_tile_crucible_core_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/KernelVsyncRooflineAndSlcMicroCoreSafety.lean";
    attribute cacheRegimeCount = 2;
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelTileCrucibleWaveTimingSafety {
  requirement def KernelTileCrucibleWaveTimingSafetyReq {
    doc /* Multi-operator wave blind-tape profiler and 6 canonical subgraph
           presets enforce positive wave dimensions and iteration budgets,
           O(1) preset and mode resolution, readback-failure rejection, and
           CoW parent integrity checks. */
  }
  part def TileCrucibleWaveTiming {
    attribute sourceModule = "kernel/tile-crucible/wave-timing.ss";
    attribute quintSpec = "dev/proofs/quint/kernel_tile_crucible_wave_timing_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/SingleHostNeonPtq1BitsetAndWaveZeroAllocSafety.lean";
    attribute presetCount = 6;
  }
}

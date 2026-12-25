// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelTileCrucibleMacrosSafety {
  requirement def TileCrucibleMacrosGrammarSafety {
    doc /* Tile-Crucible declarative macro grammar enforces O(1) section/subclause LUT
           dispatch, strict duplicate-clause rejection, exact scalar arity enforcement,
           and fail-closed runtime declarative clause validation. */
  }
  part def TileCrucibleMacros {
    attribute sourceModule = "kernel/tile-crucible/macros.ss";
    attribute quintSpec = "dev/proofs/quint/kernel_tile_crucible_macros_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/SparseExpertWaveRoutingSafety.lean";
    attribute topSections = 6;
  }
}

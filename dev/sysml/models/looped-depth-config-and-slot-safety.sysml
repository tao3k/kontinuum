// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package LoopedDepthConfigAndSlotSafety {
  private import ScalarValues::*;

  part def LoopedRecurrentDepthSlotAlgebra {
    attribute disjointPassIndexedSlots : Boolean = true;
    attribute finiteNonNegativeHyperparams : Boolean = true;
    attribute pow2HadamardBlock : Boolean = true;
  }

  requirement def PassIndexedCacheSlotConservation {
    doc /* Looped recurrent-depth configs reject negative Hadamard blocks,
           non-finite lora-alpha or loop-cd-omega, and out-of-range passes;
           prelude, pass-indexed core, and coda cache slots form a collision-free
           partition totaling nLayers + (maxPasses - 1) * (coreEnd - coreStart). */
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KernelEgraphCpsMimoCrucibleSafety {
  requirement def KernelEgraphCpsMimoCrucibleSafetyReq {
    doc /* Kernel TileCrucible ordered-spine facade enforces eager multicore prototype
           materialization, O(1) 8-operation direct dispatch LUT, and strict 0-ULP
           rewrite-rule safety partitioning. */
  }
  part def EgraphCpsMimoCrucible {
    attribute sourceModule = "kernel/tile-crucible/egraph-cps-mimo-crucible.ss";
    attribute quintSpec = "dev/proofs/quint/kernel_egraph_cps_mimo_crucible_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/RooflineZeroSpillParallelSafety.lean";
    attribute operationCount = 8;
  }
}

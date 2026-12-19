// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeWaveCompilerMixedQuantLayerGraphSafety {
  requirement def MixedQuantLayerGraphReq {
    doc /* Q6_K 256-aligned superblock GEMM + fused Q4_K_M GLU -> Q6_K Down+Res
         * wave compiler with bitwise 8-aligned tiles, fail-closed buffer guards,
         * and eager POO contract sealing. */
  }
  part def MixedQuantLayerGraphComponent {
    attribute sourcePath = "runtime/wave-compiler/mixed-quant-layer-graph.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_wave_compiler_mixed_quant_layer_graph_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/CpuSimdFrontierQuantMicrokernels.lean";
    attribute superblock = 256;
  }
}

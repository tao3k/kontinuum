// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package RuntimeWaveCompilerDynamicPipelineSafety {
  requirement def DynamicPipelineReq {
    doc /* Per-worker scratch slab pool, in-place stable dynamic stage composer,
         * range-hoisted TDP QoS wave fanout, and eager POO contract sealing. */
  }
  part def DynamicPipelineComponent {
    attribute sourcePath = "runtime/wave-compiler/dynamic-pipeline.ss";
    attribute quintSpec  = "dev/proofs/quint/runtime_wave_compiler_dynamic_pipeline_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/CpuSimdQ4Invariance.lean";
    attribute slabDraftCap = 64;
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package DfaCasAndLineageMlaOracleSafety {
  private import ScalarValues::*;

  requirement def ByteDfaStepAndCasZeroLeakReq {
    doc /* Byte-DFA step and mask oracles enforce numStates in [1, 65536], byte pieces in [0, 255], non-negative tokens, non-negative pinned vocabularies, and zero leaked allocations across concurrent CAS races. */
  }

  requirement def LineageMlaSmemAndSpanBoundsReq {
    doc /* CUDA Lineage-MLA SMEM computation bounds rows-per-CTA in [1, 128] under 49152B, rejects negative DAG flags or negative sparseTopk, and validates MLA/SSM Safetensors byte spans without overflow. */
  }

  part def DfaAndLineageMlaOraclesModule {
    attribute sourcePath : String = "models/oracles/dfa-and-lineage-mla-oracles.ss";
    attribute maxDfaStates : Integer = 65536;
    attribute cudaSmemLimitBytes : Integer = 49152;
  }
}

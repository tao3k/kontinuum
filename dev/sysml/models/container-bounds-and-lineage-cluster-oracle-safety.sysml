// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ContainerBoundsAndLineageClusterOracleSafety {
  private import ScalarValues::*;

  requirement def ContainerHeaderAndAlignmentReq {
    doc /* Safetensors headers are strictly bounded by 64 MiB and fileSize - 8; shard names reject traversal and control chars; GGUF alignments are powers of two in [1, 4096]. */
  }

  requirement def LineageBoundsAndFlagGateReq {
    doc /* Lineage LCP and cluster planning validate vector lengths and max-blks > 0 fail-closed; CUDA lineage-GQA rejects negative flags and out-of-range batches. */
  }

  part def ContainerLineageOracleModule {
    attribute sourcePath : String = "models/oracles/container-and-lineage-oracles.ss";
    attribute maxHeaderBytes : Integer = 67108864;
    attribute minSharedBlocks : Integer = 4;
  }
}

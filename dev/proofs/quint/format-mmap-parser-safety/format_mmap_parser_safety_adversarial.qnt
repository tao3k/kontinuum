// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial mutant suite for `format_mmap_parser_safety.qnt` (ADR-0048).
// Verifies all 5 injected parser/fan-out defects are caught fail-closed.

module format_mmap_parser_safety_adversarial {
  import format_mmap_parser_safety.* from "./format_mmap_parser_safety"

  // Mutant 1: Safetensors `8 + hdr_len` wraparound accepts oversized header
  action mutStHdrWrap: bool = all {
    stHdrWrapAccepted' = true,
    ggufCursorPos' = ggufCursorPos,
    ggufCursorWrapAccepted' = ggufCursorWrapAccepted,
    ggufDepthOverflow' = ggufDepthOverflow,
    ggufNonPow2Accepted' = ggufNonPow2Accepted,
    shardTraversalAccepted' = shardTraversalAccepted,
    fanoutSpanOverlap' = fanoutSpanOverlap,
    stepCount' = stepCount + 1,
  }

  // Mutant 2: GGUF `pos + n` wraparound advances cursor past FILE_SIZE
  action mutGgufCursorWrap: bool = all {
    stHdrWrapAccepted' = stHdrWrapAccepted,
    ggufCursorPos' = FILE_SIZE + 8,
    ggufCursorWrapAccepted' = true,
    ggufDepthOverflow' = ggufDepthOverflow,
    ggufNonPow2Accepted' = ggufNonPow2Accepted,
    shardTraversalAccepted' = shardTraversalAccepted,
    fanoutSpanOverlap' = fanoutSpanOverlap,
    stepCount' = stepCount + 1,
  }

  // Mutant 3: Accept non-power-of-two `general.alignment` (e.g. 3)
  action mutGgufNonPow2Align: bool = all {
    stHdrWrapAccepted' = stHdrWrapAccepted,
    ggufCursorPos' = ggufCursorPos,
    ggufCursorWrapAccepted' = ggufCursorWrapAccepted,
    ggufDepthOverflow' = ggufDepthOverflow,
    ggufNonPow2Accepted' = true,
    shardTraversalAccepted' = shardTraversalAccepted,
    fanoutSpanOverlap' = fanoutSpanOverlap,
    stepCount' = stepCount + 1,
  }

  // Mutant 4: Accept "../secret.safetensors" in shard index
  action mutShardPathTraversal: bool = all {
    stHdrWrapAccepted' = stHdrWrapAccepted,
    ggufCursorPos' = ggufCursorPos,
    ggufCursorWrapAccepted' = ggufCursorWrapAccepted,
    ggufDepthOverflow' = ggufDepthOverflow,
    ggufNonPow2Accepted' = ggufNonPow2Accepted,
    shardTraversalAccepted' = true,
    fanoutSpanOverlap' = fanoutSpanOverlap,
    stepCount' = stepCount + 1,
  }

  // Mutant 5: Two fan-out workers write into the same span hash slot
  action mutFanoutSpanCollision: bool = all {
    stHdrWrapAccepted' = stHdrWrapAccepted,
    ggufCursorPos' = ggufCursorPos,
    ggufCursorWrapAccepted' = ggufCursorWrapAccepted,
    ggufDepthOverflow' = ggufDepthOverflow,
    ggufNonPow2Accepted' = ggufNonPow2Accepted,
    shardTraversalAccepted' = shardTraversalAccepted,
    fanoutSpanOverlap' = true,
    stepCount' = stepCount + 1,
  }

  run catchStHdrWrapTest =
    init.then(mutStHdrWrap).expect(not(invStHdrSafe))

  run catchGgufCursorWrapTest =
    init.then(mutGgufCursorWrap).expect(not(invGgufCursorSafe))

  run catchGgufNonPow2AlignTest =
    init.then(mutGgufNonPow2Align).expect(not(invGgufAlignPow2))

  run catchShardPathTraversalTest =
    init.then(mutShardPathTraversal).expect(not(invShardPathSafe))

  run catchFanoutSpanCollisionTest =
    init.then(mutFanoutSpanCollision).expect(not(invFanoutSpansDisjoint))
}

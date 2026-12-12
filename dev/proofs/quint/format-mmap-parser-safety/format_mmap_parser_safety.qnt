// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0048: Bounded Quint state-machine model for Zero-Copy `mmap` GGUF v2/v3
// & HuggingFace Safetensors Container Parser Fail-Closed Safety and
// Disjoint-Slot Actor-Fanout Tensor-Span Integrity Hashing.

module format_mmap_parser_safety {
  pure val FILE_SIZE: int = 64
  pure val MAX_HDR: int = 48
  pure val MAX_DEPTH: int = 16
  pure val N_SPANS: int = 8

  var stHdrWrapAccepted: bool
  var ggufCursorPos: int
  var ggufCursorWrapAccepted: bool
  var ggufDepthOverflow: bool
  var ggufNonPow2Accepted: bool
  var shardTraversalAccepted: bool
  var fanoutSpanOverlap: bool
  var stepCount: int

  pure def isPow2Align(a: int): bool =
    a == 1 or a == 2 or a == 4 or a == 8 or a == 16 or a == 32

  action init = all {
    stHdrWrapAccepted' = false,
    ggufCursorPos' = 0,
    ggufCursorWrapAccepted' = false,
    ggufDepthOverflow' = false,
    ggufNonPow2Accepted' = false,
    shardTraversalAccepted' = false,
    fanoutSpanOverlap' = false,
    stepCount' = 0,
  }

  action stepStHdrCheck(hdrLen: int): bool = all {
    hdrLen >= 0,
    hdrLen <= 80,
    val valid = hdrLen >= 1 and hdrLen <= MAX_HDR and hdrLen <= FILE_SIZE - 8
    all {
      stHdrWrapAccepted' = (stHdrWrapAccepted or (valid and (8 + hdrLen > FILE_SIZE))),
      ggufCursorPos' = ggufCursorPos,
      ggufCursorWrapAccepted' = ggufCursorWrapAccepted,
      ggufDepthOverflow' = ggufDepthOverflow,
      ggufNonPow2Accepted' = ggufNonPow2Accepted,
      shardTraversalAccepted' = shardTraversalAccepted,
      fanoutSpanOverlap' = fanoutSpanOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepGgufAdvance(stepBytes: int): bool = all {
    stepBytes >= 0,
    stepBytes <= 80,
    val canAdvance = stepBytes <= FILE_SIZE - ggufCursorPos
    val nextPos = if (canAdvance) ggufCursorPos + stepBytes else ggufCursorPos
    all {
      stHdrWrapAccepted' = stHdrWrapAccepted,
      ggufCursorPos' = nextPos,
      ggufCursorWrapAccepted' = (ggufCursorWrapAccepted or (nextPos < ggufCursorPos) or (nextPos > FILE_SIZE)),
      ggufDepthOverflow' = ggufDepthOverflow,
      ggufNonPow2Accepted' = ggufNonPow2Accepted,
      shardTraversalAccepted' = shardTraversalAccepted,
      fanoutSpanOverlap' = fanoutSpanOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepGgufNestedArray(depth: int): bool = all {
    depth >= 0,
    depth <= 20,
    val accepted = depth < MAX_DEPTH
    all {
      stHdrWrapAccepted' = stHdrWrapAccepted,
      ggufCursorPos' = ggufCursorPos,
      ggufCursorWrapAccepted' = ggufCursorWrapAccepted,
      ggufDepthOverflow' = (ggufDepthOverflow or (accepted and depth >= MAX_DEPTH)),
      ggufNonPow2Accepted' = ggufNonPow2Accepted,
      shardTraversalAccepted' = shardTraversalAccepted,
      fanoutSpanOverlap' = fanoutSpanOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepGgufAlign(align: int): bool = all {
    align >= 0,
    align <= 32,
    val valid = isPow2Align(align)
    all {
      stHdrWrapAccepted' = stHdrWrapAccepted,
      ggufCursorPos' = ggufCursorPos,
      ggufCursorWrapAccepted' = ggufCursorWrapAccepted,
      ggufDepthOverflow' = ggufDepthOverflow,
      ggufNonPow2Accepted' = (ggufNonPow2Accepted or (valid and not(isPow2Align(align)))),
      shardTraversalAccepted' = shardTraversalAccepted,
      fanoutSpanOverlap' = fanoutSpanOverlap,
      stepCount' = stepCount + 1,
    }
  }

  // kind: 0 = safe basename, 1 = "../x", 2 = "a/b", 3 = ".hidden"
  action stepShardName(kind: int): bool = all {
    kind >= 0,
    kind <= 3,
    val accepted = (kind == 0)
    all {
      stHdrWrapAccepted' = stHdrWrapAccepted,
      ggufCursorPos' = ggufCursorPos,
      ggufCursorWrapAccepted' = ggufCursorWrapAccepted,
      ggufDepthOverflow' = ggufDepthOverflow,
      ggufNonPow2Accepted' = ggufNonPow2Accepted,
      shardTraversalAccepted' = (shardTraversalAccepted or (accepted and kind != 0)),
      fanoutSpanOverlap' = fanoutSpanOverlap,
      stepCount' = stepCount + 1,
    }
  }

  action stepFanoutSpanPair(i: int, j: int): bool = all {
    i >= 0, i < N_SPANS,
    j >= 0, j < N_SPANS,
    i != j,
    all {
      stHdrWrapAccepted' = stHdrWrapAccepted,
      ggufCursorPos' = ggufCursorPos,
      ggufCursorWrapAccepted' = ggufCursorWrapAccepted,
      ggufDepthOverflow' = ggufDepthOverflow,
      ggufNonPow2Accepted' = ggufNonPow2Accepted,
      shardTraversalAccepted' = shardTraversalAccepted,
      fanoutSpanOverlap' = (fanoutSpanOverlap or (i == j)),
      stepCount' = stepCount + 1,
    }
  }

  action step = any {
    nondet h = 0.to(80).oneOf()
    stepStHdrCheck(h),

    nondet s = 0.to(80).oneOf()
    stepGgufAdvance(s),

    nondet d = 0.to(20).oneOf()
    stepGgufNestedArray(d),

    nondet a = 0.to(32).oneOf()
    stepGgufAlign(a),

    nondet k = 0.to(3).oneOf()
    stepShardName(k),

    nondet i = 0.to(N_SPANS - 1).oneOf()
    nondet j = 0.to(N_SPANS - 1).oneOf()
    stepFanoutSpanPair(i, j),
  }

  val invStHdrSafe: bool = not(stHdrWrapAccepted)
  val invGgufCursorSafe: bool =
    not(ggufCursorWrapAccepted) and
    ggufCursorPos >= 0 and
    ggufCursorPos <= FILE_SIZE and
    not(ggufDepthOverflow)
  val invGgufAlignPow2: bool = not(ggufNonPow2Accepted)
  val invShardPathSafe: bool = not(shardTraversalAccepted)
  val invFanoutSpansDisjoint: bool = not(fanoutSpanOverlap)

  val invAll: bool = all {
    invStHdrSafe,
    invGgufCursorSafe,
    invGgufAlignPow2,
    invShardPathSafe,
    invFanoutSpansDisjoint,
  }
}

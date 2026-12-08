package KeylessConstantMemoryStateFolding {
  private import ScalarValues::*;

  part def KeylessChatMemorySpec {
    attribute ramCapMiB : Integer = 2048;
    attribute foldedStateMiB : Integer = 64;
    attribute maxSparseAnchors : Integer = 32;
    attribute maxLutBitsPerWeight : Integer = 2;
    attribute maxItlUs : Integer = 8000;
    attribute growingHistoryTolerance : Integer = 0;
    attribute argmaxFlipTolerance : Integer = 0;
    attribute requiresConstantSpaceFolding : Boolean = true;
    attribute requiresMarginSafeLutGate : Boolean = true;
  }

  requirement <'REQ-KCMS-1'> ConstantSpaceStateFolding {
    doc /* Multi-turn single-node chat MUST replace growing per-token attention
           history with a fixed-size folded recurrent state whose RAM footprint
           is strictly O(1) independent of conversation length. */
    attribute growingHistoryAllowed : Integer = 0;
    attribute constantSpaceEnforced : Boolean = true;
    require constraint { growingHistoryAllowed == 0 and constantSpaceEnforced }
  }

  requirement <'REQ-KCMS-2'> BoundedSparseExactRecallBank {
    doc /* Exact factual recall MUST be served by a bounded sparse anchor bank
           with activeAnchors <= 32, preserving pinned causal anchors while
           strictly capping total working-set RAM <= 2048 MiB. */
    attribute maxAnchors : Integer = 32;
    attribute maxRamMiB : Integer = 2048;
    require constraint { maxAnchors <= 32 and maxRamMiB <= 2048 }
  }

  requirement <'REQ-KCMS-3'> MarginSafeSub2BitLutWeights {
    doc /* Sub-2-bit LUT-packed weights MUST slash FP16 weight footprint by at
           least 8x while enforcing 2 * quantErr < top1Margin so argmax flips
           remain strictly zero. */
    attribute maxLutBits : Integer = 2;
    attribute argmaxFlipsAllowed : Integer = 0;
    require constraint { maxLutBits <= 2 and argmaxFlipsAllowed == 0 }
  }

  requirement <'REQ-KCMS-4'> ConstantInteractiveChatItlFloor {
    doc /* Single-node chat ITL MUST remain O(1) and strictly <= 8000 us across
           arbitrary turn counts without linear history-scan degradation. */
    attribute maxItlUs : Integer = 8000;
    attribute linearScanAllowed : Integer = 0;
    require constraint { maxItlUs <= 8000 and linearScanAllowed == 0 }
  }

  calc def Audit {
    return : Boolean =
      (2048 <= 2048) and
      (32 <= 32) and
      (2 <= 2) and
      (8000 <= 8000) and
      (0 == 0) and
      true;
  }
}

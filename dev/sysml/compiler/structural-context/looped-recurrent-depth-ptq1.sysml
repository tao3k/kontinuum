// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Architectural Specification: Native Zero-Python Looped Recurrent Latent Depth
// (`Looped-Qwen3.8-27B`) + Pass-Indexed Hybrid COW + 1.75 bpw `PTQ1_0` Ternary
// + Blockwise Signed FWHT Hadamard (`dev/sysml/compiler/structural-context/looped-recurrent-depth-ptq1.sysml`).

package KontinuumLoopedRecurrentDepthPtq1 {
  private import ScalarValues::*;

  part def Ptq1TernaryBlockSpec {
    attribute ggmlTypeId : Integer = 143;
    attribute blockElems : Integer = 128;
    attribute blockBytes : Integer = 28;
    attribute bitsPerWeightNum : Integer = 7;
    attribute bitsPerWeightDen : Integer = 4; // 7 / 4 = 1.75 bpw
    attribute stage1Elems : Integer = 80;     // 16 bytes x 5 trits
    attribute stage2Elems : Integer = 40;     //  8 bytes x 5 trits
    attribute tailElems : Integer = 8;        //  2 bytes x 4 trits
    attribute scaleBytes : Integer = 2;       // FP16 scale at byte offset 26
    attribute hadamardBlock : Integer = 128;
  }

  part def LoopedRecurrentDepthGeometry {
    attribute physicalLayers : Integer = 64;
    attribute coreStart : Integer = 24;
    attribute coreEnd : Integer = 40;
    attribute coreLen : Integer = 16;
    attribute maxPasses : Integer = 4;
    attribute activePasses : Integer = 3;
    attribute logicalCacheSlotsAtT3 : Integer = 96;
    attribute logicalCacheSlotsAtT4 : Integer = 112;
    attribute entryRank : Integer = 128;
    attribute mixerRank : Integer = 128;
    attribute loraRank : Integer = 16;
    attribute codaLoraLayers : Integer = 12;
    attribute zeroBaseWeightDuplication : Boolean = true;
    attribute zeroUpstreamServingPlugins : Boolean = true;
  }

  part def SchemeFirstLoopedArchitecture {
    part quant : Ptq1TernaryBlockSpec;
    part geometry : LoopedRecurrentDepthGeometry;
    attribute schemeOwnsReferenceOracles : Boolean = true;
    attribute schemeOwnsCowSlotAlgebra : Boolean = true;
    attribute schemeOwnsSmpSrfi226Escalation : Boolean = true;
    attribute nativeLeafCpuMetalCuda : Boolean = true;
  }

  requirement def ReqPtq1BlockPackingAndTritBounds {
    doc /* Every 128-weight PTQ1_0 superblock occupies exactly 28 bytes (1.75 bpw = 7/4)
         * via 16x5 + 8x5 + 2x4 = 128 ternary trits in {-1, 0, +1} plus a 2-byte FP16 scale. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqPassIndexedSlotBijectionAndStableCodaOffset {
    doc /* Prelude [0..coreStart-1], core pass p [coreStart + p*coreLen .. coreStart + (p+1)*coreLen - 1],
         * and coda [coreStart + maxPasses*coreLen .. totalSlots - 1] form a 64B-aligned disjoint
         * bijection; dynamic toggling of activePasses in [1..maxPasses] never shifts coda slab offsets. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqT1IdentityAndZeroGateExactness {
    doc /* Executing activePasses = 1 OR executing activePasses > 1 with step-0 zero gates
         * (gs = 0, gm = 0, dk = 0, gamma = 0, lora_b = 0, omega = 0) produces bit-exact
         * identity with the stock unlooped frozen trunk. */
    attribute admitted : Boolean = true;
  }

  requirement def ReqPassWatermarkSoundnessAndZeroLeakCow {
    doc /* Warm prefix reuse across SRFI-226 depth escalation or cross-node checkpoint
         * migration is admitted iff targetPasses <= cachedPassWatermark and
         * targetPasses <= maxPasses; failed/aborted branches release all COW slabs and
         * persistent prefix segments (`liveSlabs == 0`, `livePrefixSegs == 0`). */
    attribute admitted : Boolean = true;
  }

  part loopedEngine : SchemeFirstLoopedArchitecture;
  requirement reqPtq1 : ReqPtq1BlockPackingAndTritBounds;
  requirement reqSlotBijection : ReqPassIndexedSlotBijectionAndStableCodaOffset;
  requirement reqT1Identity : ReqT1IdentityAndZeroGateExactness;
  requirement reqWatermarkCow : ReqPassWatermarkSoundnessAndZeroLeakCow;
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-27 (ADR-0217, Ceilings XVI-XVIII + Defects M4 & M5): POO-Composed
// Immortal Still-Slab Single-Node Low-RAM & Energy-Optimal Engine.

package SingleNodeLowmemEnergyStillSlab {
  private import ScalarValues::*;

  part def KeylessFoldingPillar {
    attribute ramCapKib : Integer = 2097152;
    attribute maxAnchors : Integer = 32;
    attribute itlCapUs : Integer = 8000;
    attribute activeAnchors : Integer;
    attribute totalRamKib : Integer;
    attribute lutBits : Integer;
    attribute pinnedSurvives : Boolean;
  }

  part def AsymmetricSiliconPillar {
    attribute tdpCapMw : Integer = 35000;
    attribute ubCapKib : Integer = 256;
    attribute selectedIsland : Integer;
    attribute activePowerMw : Integer;
    attribute ubUsedKib : Integer;
    attribute cubeReadBank : Integer;
    attribute vectorWriteBank : Integer;
    attribute backendZeroDrift : Boolean;
  }

  part def PingPongStreamPillar {
    attribute ramFloorKib : Integer = 524288;
    attribute maxLayerKib : Integer = 98304;
    attribute readSlot : Integer;
    attribute writeSlot : Integer;
    attribute readGen : Integer;
    attribute writeGen : Integer;
    attribute wallUs : Integer;
    attribute computeUs : Integer;
    attribute dramSpillBytes : Integer = 0;
  }

  part def LowmemStillSlabAuditCell {
    attribute cachelineBytes : Integer = 128;
    attribute seqlockParityEven : Boolean;
    attribute totalEnergyUj : Integer;
    attribute vecBaselineUj : Integer;
    attribute zeroAllocHotProbe : Boolean;
  }

  part def SingleNodeLowmemEnergyEngine {
    part folding : KeylessFoldingPillar;
    part silicon : AsymmetricSiliconPillar;
    part stream : PingPongStreamPillar;
    part audit : LowmemStillSlabAuditCell;
  }

  requirement def <'REQ-LMSS-1'> KeylessConstantRamAndLutMargin {
    doc /* Pillar I MUST keep totalRamKib <= 2097152, activeAnchors <= 32, lutBits in [1,2], and preserve pinned anchors across arbitrary turns. */
  }

  requirement def <'REQ-LMSS-2'> AsymmetricEnergyDominanceAndM4Fence {
    doc /* Pillar II MUST route strictly within activePowerMw <= 35000 mW, enforce cubeReadBank != vectorWriteBank and ubUsedKib <= 256 KiB (Defect M4), and preserve 3-backend zero drift. */
  }

  requirement def <'REQ-LMSS-3'> ZeroSwapPingPongAndM5Fence {
    doc /* Pillar III MUST enforce readSlot != writeSlot, writeGen > readGen (Defect M5), workingSet <= 524288 KiB, wallUs == computeUs, and 0 FP16 DRAM spill bytes. */
  }

  requirement def <'REQ-LMSS-4'> LockFreeStillSlabAndSeqlockParity {
    doc /* Unified 128B Still-Slab audit store MUST execute wait-free probes with 0 B/op, maintain even quiescent seqlock parity, and preserve totalEnergyUj <= vecBaselineUj. */
  }

  requirement def <'REQ-LMSS-5'> CrossEngineBridgesAndPooComposition {
    doc /* Live bridges to MCDE (#41), ESJS (#40), and SRT (#39) and sealed POO .mix composition MUST fail closed on M4/M5/LUT/lossy-frame violations with zero new FFI. */
  }

  part lowmemStillSlabWitness : SingleNodeLowmemEnergyEngine {
    part redefines folding {
      attribute redefines activeAnchors = 16;
      attribute redefines totalRamKib = 1277952;
      attribute redefines lutBits = 2;
      attribute redefines pinnedSurvives = true;
    }
    part redefines silicon {
      attribute redefines selectedIsland = 1;
      attribute redefines activePowerMw = 12000;
      attribute redefines ubUsedKib = 128;
      attribute redefines cubeReadBank = 0;
      attribute redefines vectorWriteBank = 1;
      attribute redefines backendZeroDrift = true;
    }
    part redefines stream {
      attribute redefines readSlot = 0;
      attribute redefines writeSlot = 1;
      attribute redefines readGen = 4;
      attribute redefines writeGen = 5;
      attribute redefines wallUs = 880;
      attribute redefines computeUs = 880;
    }
    part redefines audit {
      attribute redefines seqlockParityEven = true;
      attribute redefines totalEnergyUj = 1840;
      attribute redefines vecBaselineUj = 2120;
      attribute redefines zeroAllocHotProbe = true;
    }
  }

  requirement reqLmss1 : KeylessConstantRamAndLutMargin;
  requirement reqLmss2 : AsymmetricEnergyDominanceAndM4Fence;
  requirement reqLmss3 : ZeroSwapPingPongAndM5Fence;
  requirement reqLmss4 : LockFreeStillSlabAndSeqlockParity;
  requirement reqLmss5 : CrossEngineBridgesAndPooComposition;

  satisfy reqLmss1 by lowmemStillSlabWitness.folding;
  satisfy reqLmss2 by lowmemStillSlabWitness.silicon;
  satisfy reqLmss3 by lowmemStillSlabWitness.stream;
  satisfy reqLmss4 by lowmemStillSlabWitness.audit;
  satisfy reqLmss5 by lowmemStillSlabWitness;
}

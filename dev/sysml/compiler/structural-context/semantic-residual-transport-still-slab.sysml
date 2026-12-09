// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-23 (ADR-0213, Ceiling XV): Still-Slab Information-Theoretic Bijective
// Semantic Residual Compression & Zero-Redundancy Transport Engine
// (`std/algorithms/semantic-residual-transport.ss`).

package SemanticResidualTransportStillSlab {
  private import ScalarValues::*;

  requirement def ExactBijectiveMultiLaneCodingRequirement {
    attribute defaultLanes : Integer = 32;
    attribute maxLanes : Integer = 52;
    attribute zeroCumulativeDrift : Boolean = true;
  }

  requirement def ZeroResidualEntailmentCollapseRequirement {
    attribute entailedResidualBits : Integer = 0;
    attribute sparseNonzeroMaskWidth : Integer = 52;
    attribute zeroAllocHotCodec : Boolean = true;
  }

  requirement def StrictMdlBitAndEnergyDominanceRequirement {
    attribute defaultProofBits : Integer = 128;
    attribute defaultRawBits : Integer = 4096;
    attribute requiresSemBitsLtRawBits : Boolean = true;
  }

  requirement def LockFreeDefectMThreeLossyFirewallRequirement {
    attribute silentCorruptionsBound : Integer = 0;
    attribute lockFreeAtomicRejectCounters : Boolean = true;
    attribute zeroSeqlockBumpOnReject : Boolean = true;
  }

  requirement def CrossEngineTransportBridgeRequirement {
    attribute bridgesByzantineMesh : Boolean = true;
    attribute bridgesSelfEvolvingVerifier : Boolean = true;
    attribute bridgesReversibleContinuation : Boolean = true;
  }

  part def SrtStillSlabEnginePart {
    attribute defaultLanes : Integer = 32;
    attribute defaultRingCap : Integer = 64;
    attribute auditCachelineBytes : Integer = 128;
    attribute explicitFfiBindings : Integer = 0;
    attribute rawJsonStrings : Integer = 0;
    attribute stdAnyCount : Integer = 0;

    requirement reqSrtSlab1 : ExactBijectiveMultiLaneCodingRequirement;
    requirement reqSrtSlab2 : ZeroResidualEntailmentCollapseRequirement;
    requirement reqSrtSlab3 : StrictMdlBitAndEnergyDominanceRequirement;
    requirement reqSrtSlab4 : LockFreeDefectMThreeLossyFirewallRequirement;
    requirement reqSrtSlab5 : CrossEngineTransportBridgeRequirement;
  }

  part srtStillSlabEngine : SrtStillSlabEnginePart;

  verification def VerifyExactBijectiveMultiLaneCoding {
    subject eng : SrtStillSlabEnginePart;
    objective {
      verify srtStillSlabEngine.reqSrtSlab1;
    }
  }

  verification def VerifyZeroResidualEntailmentCollapse {
    subject eng : SrtStillSlabEnginePart;
    objective {
      verify srtStillSlabEngine.reqSrtSlab2;
    }
  }

  verification def VerifyStrictMdlBitAndEnergyDominance {
    subject eng : SrtStillSlabEnginePart;
    objective {
      verify srtStillSlabEngine.reqSrtSlab3;
    }
  }

  verification def VerifyLockFreeDefectMThreeLossyFirewall {
    subject eng : SrtStillSlabEnginePart;
    objective {
      verify srtStillSlabEngine.reqSrtSlab4;
    }
  }

  verification def VerifyCrossEngineTransportBridge {
    subject eng : SrtStillSlabEnginePart;
    objective {
      verify srtStillSlabEngine.reqSrtSlab5;
    }
  }
}

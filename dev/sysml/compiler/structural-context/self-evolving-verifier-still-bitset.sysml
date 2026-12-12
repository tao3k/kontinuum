// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-22 (ADR-0212, Ceiling XII): Dual L1D-Resident Immortal Still-Bitset
// Self-Evolving Verifier & Sovereign Godelian Escape Boundary Engine
// (`std/algorithms/self-evolving-verifier.ss`).

package SelfEvolvingVerifierStillBitset {
  private import ScalarValues::*;

  requirement def InductiveRootTcbRefinementRequirement {
    attribute defaultStateCap : Integer = 4096;
    attribute bitsetBytesEachL1 : Integer = 512;
    attribute unsoundAdmissionsBound : Integer = 0;
  }

  requirement def RewardHackAndSelfEndorsementFirewallRequirement {
    attribute blocksTrivialOracle : Boolean = true;
    attribute requiresDistinctEndorser : Boolean = true;
    attribute zeroStateMutationOnReject : Boolean = true;
  }

  requirement def SovereignGodelianEscapeBoundaryRequirement {
    attribute haltsUnsignedAmendment : Boolean = true;
    attribute requiresPositiveSovereignSig : Boolean = true;
    attribute bumpsRootEpochByOne : Boolean = true;
  }

  requirement def ZeroRegressionMonotonicCoverageRequirement {
    attribute preservesPriorFastCoverage : Boolean = true;
    attribute conservesUncoveredPlusFastEqRoot : Boolean = true;
    attribute orderInvariantXorChainDigest : Boolean = true;
  }

  requirement def CrossEngineVerifierBridgeRequirement {
    attribute enforcesCccrOrthogonality : Boolean = true;
    attribute publishesVerifiedTacticToMesh : Boolean = true;
    attribute bridgesIndependentPccVerifier : Boolean = true;
  }

  part def SevStillBitsetEnginePart {
    attribute defaultStateCap : Integer = 4096;
    attribute defaultRootEpoch : Integer = 1;
    attribute auditCachelineBytes : Integer = 128;
    attribute explicitFfiBindings : Integer = 0;
    attribute rawJsonStrings : Integer = 0;
    attribute stdAnyCount : Integer = 0;

    requirement reqSevSlab1 : InductiveRootTcbRefinementRequirement;
    requirement reqSevSlab2 : RewardHackAndSelfEndorsementFirewallRequirement;
    requirement reqSevSlab3 : SovereignGodelianEscapeBoundaryRequirement;
    requirement reqSevSlab4 : ZeroRegressionMonotonicCoverageRequirement;
    requirement reqSevSlab5 : CrossEngineVerifierBridgeRequirement;
  }

  part sevStillBitsetEngine : SevStillBitsetEnginePart;

  verification def VerifyInductiveRootTcbRefinement {
    subject eng : SevStillBitsetEnginePart;
    objective {
      verify sevStillBitsetEngine.reqSevSlab1;
    }
  }

  verification def VerifyRewardHackAndSelfEndorsementFirewall {
    subject eng : SevStillBitsetEnginePart;
    objective {
      verify sevStillBitsetEngine.reqSevSlab2;
    }
  }

  verification def VerifySovereignGodelianEscapeBoundary {
    subject eng : SevStillBitsetEnginePart;
    objective {
      verify sevStillBitsetEngine.reqSevSlab3;
    }
  }

  verification def VerifyZeroRegressionMonotonicCoverage {
    subject eng : SevStillBitsetEnginePart;
    objective {
      verify sevStillBitsetEngine.reqSevSlab4;
    }
  }

  verification def VerifyCrossEngineVerifierBridge {
    subject eng : SevStillBitsetEnginePart;
    objective {
      verify sevStillBitsetEngine.reqSevSlab5;
    }
  }
}

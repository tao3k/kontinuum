// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-21 (ADR-0211, Ceiling X): L1-Resident Immortal Still-Bitset Counterfactual
// Causal-Graph Refutation & Witness-Verified Monotonic Unsat-Core Lyapunov
// Convergence Engine (`std/algorithms/counterfactual-causal-refutation.ss`).

package CounterfactualCausalRefutationStillBitset {
  private import ScalarValues::*;

  requirement def SoundPreExecRefutationRequirement {
    attribute defaultRefuteUs : Integer = 80;
    attribute defaultBuildUs : Integer = 12000;
    attribute wastedBuildsBound : Integer = 0;
  }

  requirement def ZeroFalseRejectionAndWitnessRequirement {
    attribute falseRejectionsBound : Integer = 0;
    attribute blocksPeerCensorship : Boolean = true;
  }

  requirement def MonotonicBitsetZeroAmnesiaRequirement {
    attribute defaultMotifCap : Integer = 4096;
    attribute bitsetBytesL1 : Integer = 512;
    attribute repeatAmnesiaLoopsBound : Integer = 0;
  }

  requirement def LyapunovConvergenceAndCostDominanceRequirement {
    attribute conservesRemainingPlusForbidden : Boolean = true;
    attribute refuteUsLeqAvoidedBuildUs : Boolean = true;
    attribute orderInvariantXorDigest : Boolean = true;
  }

  requirement def CrossEngineRefutationBridgeRequirement {
    attribute gatesGraphDiffMorphism : Boolean = true;
    attribute verifiesByzantineMeshClauses : Boolean = true;
    attribute ingestsCausalIrUnsatCore : Boolean = true;
  }

  part def CccrStillBitsetEnginePart {
    attribute defaultMotifCap : Integer = 4096;
    attribute defaultRefuteUs : Integer = 80;
    attribute defaultBuildUs : Integer = 12000;
    attribute auditCachelineBytes : Integer = 128;
    attribute explicitFfiBindings : Integer = 0;
    attribute rawJsonStrings : Integer = 0;
    attribute stdAnyCount : Integer = 0;

    requirement reqCccrSlab1 : SoundPreExecRefutationRequirement;
    requirement reqCccrSlab2 : ZeroFalseRejectionAndWitnessRequirement;
    requirement reqCccrSlab3 : MonotonicBitsetZeroAmnesiaRequirement;
    requirement reqCccrSlab4 : LyapunovConvergenceAndCostDominanceRequirement;
    requirement reqCccrSlab5 : CrossEngineRefutationBridgeRequirement;
  }

  part cccrStillBitsetEngine : CccrStillBitsetEnginePart;

  verification def VerifySoundPreExecRefutation {
    subject eng : CccrStillBitsetEnginePart;
    objective {
      verify cccrStillBitsetEngine.reqCccrSlab1;
    }
  }

  verification def VerifyZeroFalseRejectionAndWitness {
    subject eng : CccrStillBitsetEnginePart;
    objective {
      verify cccrStillBitsetEngine.reqCccrSlab2;
    }
  }

  verification def VerifyMonotonicBitsetZeroAmnesia {
    subject eng : CccrStillBitsetEnginePart;
    objective {
      verify cccrStillBitsetEngine.reqCccrSlab3;
    }
  }

  verification def VerifyLyapunovConvergenceAndCostDominance {
    subject eng : CccrStillBitsetEnginePart;
    objective {
      verify cccrStillBitsetEngine.reqCccrSlab4;
    }
  }

  verification def VerifyCrossEngineRefutationBridge {
    subject eng : CccrStillBitsetEnginePart;
    objective {
      verify cccrStillBitsetEngine.reqCccrSlab5;
    }
  }
}

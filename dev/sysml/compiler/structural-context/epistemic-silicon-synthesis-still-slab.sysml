// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-24 (ADR-0214, Ceiling XIII): Still-Slab Proof-Carrying
// Epistemic-to-Silicon Joint Synthesis Engine
// (`std/algorithms/epistemic-silicon-synthesis.ss`, Engine #40).

package EpistemicSiliconSynthesisStillSlab {
  private import ScalarValues::*;

  requirement def CompositionalAffineFusionEquivalenceRequirement {
    attribute minFusedStages : Integer = 2;
    attribute semanticDriftsBound : Integer = 0;
    attribute zeroAllocLoopFusion : Boolean = true;
  }

  requirement def ZeroOobAndDisjointAliasTileSafetyRequirement {
    attribute oobAccessesBound : Integer = 0;
    attribute aliasHazardsBound : Integer = 0;
    attribute geomStrideWords : Integer = 8;
  }

  requirement def HardSiliconVsyncAndSlcEnvelopeRequirement {
    attribute vsyncSliceMaxUs : Integer = 1500;
    attribute slcResidencyMaxMiB : Integer = 24;
    attribute requiresNoAllocateOnSlcExceed : Boolean = true;
  }

  requirement def LockFreeDefectMTwoEffectFenceFirewallRequirement {
    attribute leakedEffectsOnRewindBound : Integer = 0;
    attribute lockFreeAtomicRejectCounters : Boolean = true;
    attribute zeroSeqlockBumpOnReject : Boolean = true;
  }

  requirement def CrossEngineSynthesisBridgeRequirement {
    attribute bridgesReversibleContinuation : Boolean = true;
    attribute bridgesSelfEvolvingVerifier : Boolean = true;
    attribute bridgesSemanticResidualTransport : Boolean = true;
  }

  part def EsjsStillSlabEnginePart {
    attribute defaultCapacity : Integer = 64;
    attribute maxCapacity : Integer = 256;
    attribute auditCachelineBytes : Integer = 128;
    attribute explicitFfiBindings : Integer = 0;
    attribute rawJsonStrings : Integer = 0;
    attribute stdAnyCount : Integer = 0;

    requirement reqEsjsSlab1 : CompositionalAffineFusionEquivalenceRequirement;
    requirement reqEsjsSlab2 : ZeroOobAndDisjointAliasTileSafetyRequirement;
    requirement reqEsjsSlab3 : HardSiliconVsyncAndSlcEnvelopeRequirement;
    requirement reqEsjsSlab4 : LockFreeDefectMTwoEffectFenceFirewallRequirement;
    requirement reqEsjsSlab5 : CrossEngineSynthesisBridgeRequirement;
  }

  part esjsStillSlabEngine : EsjsStillSlabEnginePart;

  verification def VerifyCompositionalAffineFusionEquivalence {
    subject eng : EsjsStillSlabEnginePart;
    objective {
      verify esjsStillSlabEngine.reqEsjsSlab1;
    }
  }

  verification def VerifyZeroOobAndDisjointAliasTileSafety {
    subject eng : EsjsStillSlabEnginePart;
    objective {
      verify esjsStillSlabEngine.reqEsjsSlab2;
    }
  }

  verification def VerifyHardSiliconVsyncAndSlcEnvelope {
    subject eng : EsjsStillSlabEnginePart;
    objective {
      verify esjsStillSlabEngine.reqEsjsSlab3;
    }
  }

  verification def VerifyLockFreeDefectMTwoEffectFenceFirewall {
    subject eng : EsjsStillSlabEnginePart;
    objective {
      verify esjsStillSlabEngine.reqEsjsSlab4;
    }
  }

  verification def VerifyCrossEngineSynthesisBridge {
    subject eng : EsjsStillSlabEnginePart;
    objective {
      verify esjsStillSlabEngine.reqEsjsSlab5;
    }
  }
}

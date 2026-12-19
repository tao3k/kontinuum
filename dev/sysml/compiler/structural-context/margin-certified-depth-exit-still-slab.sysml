// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-26 (ADR-0216, Ceiling IX): Still-Slab Margin-Certified Lipschitz
// Depth-Adaptive Early-Exit Engine
// (`std/algorithms/margin-certified-depth-exit.ss`, Engine #41).

package MarginCertifiedDepthExitStillSlab {
  private import ScalarValues::*;

  requirement def ExactArgmaxPreservationSuffixMarginRequirement {
    attribute argmaxFlipsBound : Integer = 0;
    attribute monotoneSuffixLipschitzTable : Boolean = true;
    attribute zeroTerminalBoundAtFullDepth : Boolean = true;
  }

  requirement def RecurrentStateSyncBarrierRequirement {
    attribute recurrentDesyncsBound : Integer = 0;
    attribute enforcesMinRecurrentSyncLayer : Boolean = true;
    attribute allowsZeroTailRecurrentDelta : Boolean = true;
  }

  requirement def ColdNoveltyDramSavingsAndVsyncEnvelopeRequirement {
    attribute checkOverheadMaxUs : Integer = 40;
    attribute vsyncSliceMaxUs : Integer = 1500;
    attribute strictColdNoveltyDramReduction : Boolean = true;
  }

  requirement def LockFreeScannerAndSeqlockCalibrationRequirement {
    attribute lockFreeAtomicCounters : Boolean = true;
    attribute zeroSeqlockBumpOnReject : Boolean = true;
    attribute zeroAllocRegisterOnlyHotScan : Boolean = true;
  }

  requirement def CrossEngineDepthExitBridgeRequirement {
    attribute bridgesEpistemicSiliconSynthesis : Boolean = true;
    attribute bridgesSelfEvolvingVerifier : Boolean = true;
    attribute bridgesSemanticResidualTransport : Boolean = true;
  }

  part def McdeStillSlabEnginePart {
    attribute defaultLayers : Integer = 32;
    attribute maxLayers : Integer = 128;
    attribute auditCachelineBytes : Integer = 128;
    attribute explicitFfiBindings : Integer = 0;
    attribute rawJsonStrings : Integer = 0;
    attribute stdAnyCount : Integer = 0;

    requirement reqMcdeSlab1 : ExactArgmaxPreservationSuffixMarginRequirement;
    requirement reqMcdeSlab2 : RecurrentStateSyncBarrierRequirement;
    requirement reqMcdeSlab3 : ColdNoveltyDramSavingsAndVsyncEnvelopeRequirement;
    requirement reqMcdeSlab4 : LockFreeScannerAndSeqlockCalibrationRequirement;
    requirement reqMcdeSlab5 : CrossEngineDepthExitBridgeRequirement;
  }

  part mcdeStillSlabEngine : McdeStillSlabEnginePart;

  verification def VerifyExactArgmaxPreservationSuffixMargin {
    subject eng : McdeStillSlabEnginePart;
    objective {
      verify mcdeStillSlabEngine.reqMcdeSlab1;
    }
  }

  verification def VerifyRecurrentStateSyncBarrier {
    subject eng : McdeStillSlabEnginePart;
    objective {
      verify mcdeStillSlabEngine.reqMcdeSlab2;
    }
  }

  verification def VerifyColdNoveltyDramSavingsAndVsyncEnvelope {
    subject eng : McdeStillSlabEnginePart;
    objective {
      verify mcdeStillSlabEngine.reqMcdeSlab3;
    }
  }

  verification def VerifyLockFreeScannerAndSeqlockCalibration {
    subject eng : McdeStillSlabEnginePart;
    objective {
      verify mcdeStillSlabEngine.reqMcdeSlab4;
    }
  }

  verification def VerifyCrossEngineDepthExitBridge {
    subject eng : McdeStillSlabEnginePart;
    objective {
      verify mcdeStillSlabEngine.reqMcdeSlab5;
    }
  }
}

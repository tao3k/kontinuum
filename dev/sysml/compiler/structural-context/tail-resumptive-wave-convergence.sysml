// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Pure-Integer Structural Contract for Tail-Resumptive Effect
// Fast-Path, Subspace Head Scorer Split & Cross-Island Route Convergence
// (ADR-0129, REQ-TAIL-1..5).

package KontinuumTailResumptiveWaveConvergence {
  private import ScalarValues::*;

  part def ConvergenceContract {
    attribute tailEffectCount       : Integer = 5;
    attribute suspendEffectCount    : Integer = 1;
    attribute forkEffectCount       : Integer = 1;
    attribute totalMicrokernelTags  : Integer = 7;
    attribute islandOneRoutes       : Integer = 7;
    attribute islandTwoRoutes       : Integer = 7;
    attribute islandThreeRoutes     : Integer = 5;
    attribute totalManifestRoutes   : Integer = 19;
    attribute islandThreePostExact  : Integer = 17;
    attribute islandThreeGetExact   : Integer = 2;
    attribute headBankCoreLocLimit  : Integer = 600;
    attribute serverModuleLocLimit  : Integer = 800;
    attribute rootServerSsLimit     : Integer = 0;
    attribute topLevelBinLimit      : Integer = 0;
    attribute soleExeSlotCount      : Integer = 1;
    attribute serverSubpkgCount     : Integer = 11;
    attribute maxWaveWidth          : Integer = 16;
  }

  calc def LegacySyncCaptures {
    in specAdmitted : Integer;
    in width        : Integer;
    return : Integer =
      4 + (if specAdmitted > 0 ? 1 else 0) + (if width > 0 ? (1 + width) else 0);
  }

  calc def OptimizedSyncCaptures {
    in width      : Integer;
    in tailDirect : Integer;
    return : Integer =
      if tailDirect > 0 ? 0 else (if width > 0 ? (1 + width) else 0);
  }

  calc def LegacyAsyncStartCaptures {
    in specAdmitted : Integer;
    return : Integer = 3 + (if specAdmitted > 0 ? 1 else 0);
  }

  calc def OptimizedAsyncStartCaptures {
    return : Integer = 1;
  }

  calc def LegacyAsyncResumeCaptures {
    in width : Integer;
    return : Integer = 2 + (if width > 0 ? (1 + width) else 0);
  }

  calc def OptimizedAsyncResumeCaptures {
    in width      : Integer;
    in tailDirect : Integer;
    return : Integer =
      if tailDirect > 0 ? 1 else (1 + (if width > 0 ? (1 + width) else 0));
  }

  calc def CaptureReductionValid {
    in specAdmitted : Integer;
    in width        : Integer;
    in tailDirect   : Integer;
    return : Boolean =
      (OptimizedSyncCaptures(width, tailDirect) < LegacySyncCaptures(specAdmitted, width)) and
      (OptimizedAsyncStartCaptures() < LegacyAsyncStartCaptures(specAdmitted)) and
      (OptimizedAsyncResumeCaptures(width, tailDirect) < LegacyAsyncResumeCaptures(width));
  }

  calc def HonestForkAccounting {
    in width      : Integer;
    in tailDirect : Integer;
    in forkedK    : Integer;
    in disposedK  : Integer;
    in evalCount  : Integer;
    return : Boolean =
      (disposedK == forkedK) and
      (evalCount == width) and
      (if tailDirect > 0 ? (forkedK == 0) else (forkedK == width));
  }

  calc def RouteCardinalityValid {
    in iOne   : Integer;
    in iTwo   : Integer;
    in iThree : Integer;
    in total  : Integer;
    in pExact : Integer;
    in gExact : Integer;
    return : Boolean =
      (iOne == 7) and (iTwo == 7) and (iThree == 5) and
      (iOne + iTwo + iThree == total) and (total == 19) and
      (pExact == 17) and (gExact == 2);
  }

  calc def ModularityGatesValid {
    in bankLoc    : Integer;
    in maxLoc     : Integer;
    in rootSs     : Integer;
    in topBin     : Integer;
    in exeSlots   : Integer;
    in subpkgs    : Integer;
    in digitFiles : Integer;
    return : Boolean =
      (bankLoc < 600) and (maxLoc < 800) and
      (rootSs == 0) and (topBin == 0) and
      (exeSlots == 1) and (subpkgs >= 11) and (digitFiles == 0);
  }

  calc def Audit {
    return : Boolean =
      CaptureReductionValid(1, 4, 0) and
      CaptureReductionValid(1, 4, 1) and
      CaptureReductionValid(0, 1, 0) and
      CaptureReductionValid(0, 16, 1) and
      (OptimizedSyncCaptures(4, 1) == 0) and
      (OptimizedAsyncResumeCaptures(4, 1) == 1) and
      (LegacySyncCaptures(1, 4) == 10) and
      (OptimizedSyncCaptures(4, 0) == 5) and
      (LegacyAsyncStartCaptures(1) == 4) and
      (LegacyAsyncResumeCaptures(4) == 7) and
      (OptimizedAsyncResumeCaptures(4, 0) == 6) and
      HonestForkAccounting(4, 0, 4, 4, 4) and
      HonestForkAccounting(4, 1, 0, 0, 4) and
      RouteCardinalityValid(7, 7, 5, 19, 17, 2) and
      ModularityGatesValid(535, 797, 0, 0, 1, 11, 0);
  }
}

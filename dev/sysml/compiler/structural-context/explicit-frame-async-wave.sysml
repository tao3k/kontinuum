// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Pure-Integer Structural Contract for Explicit-Frame Zero-Capture
// Async Wave Suspension & ADR-0118 / REQ-IDWR-86 Route Convergence
// (ADR-0130, REQ-FRAME-1..5).

package KontinuumExplicitFrameAsyncWave {
  private import ScalarValues::*;

  part def ExplicitFrameContract {
    attribute pinDetachThresholdMs   : Integer = 10;
    attribute suspendModeCount       : Integer = 2;
    attribute wavefrontModeCount     : Integer = 2;
    attribute islandOneRoutes        : Integer = 7;
    attribute islandTwoRoutes        : Integer = 11;
    attribute islandThreeRoutes      : Integer = 5;
    attribute totalManifestRoutes    : Integer = 23;
    attribute islandTwoTenantPost    : Integer = 8;
    attribute islandTwoReaperPost    : Integer = 1;
    attribute islandTwoTotalPost     : Integer = 9;
    attribute islandTwoTotalGet      : Integer = 3;
    attribute islandThreeTotalPost   : Integer = 17;
    attribute islandThreeTotalGet    : Integer = 2;
    attribute serverModuleLocLimit   : Integer = 800;
    attribute rootServerSsLimit      : Integer = 0;
    attribute topLevelBinLimit       : Integer = 0;
    attribute soleExeSlotCount       : Integer = 1;
    attribute maxWaveWidth           : Integer = 16;
  }

  calc def LegacyAsyncTotalOps {
    in specAdmitted : Integer;
    in width        : Integer;
    return : Integer =
      (3 + (if specAdmitted > 0 ? 1 else 0)) +
      (2 + (if width > 0 ? (1 + width) else 0));
  }

  calc def AsyncStartOps {
    in explicitFrame : Integer;
    return : Integer = if explicitFrame > 0 ? 0 else 1;
  }

  calc def AsyncResumeOps {
    in explicitFrame : Integer;
    in tailDirect    : Integer;
    in width         : Integer;
    return : Integer =
      (if explicitFrame > 0 ? 0 else 1) +
      (if tailDirect > 0 ? 0 else (if width > 0 ? (1 + width) else 0));
  }

  calc def AsyncTotalOps {
    in explicitFrame : Integer;
    in tailDirect    : Integer;
    in width         : Integer;
    return : Integer =
      AsyncStartOps(explicitFrame) + AsyncResumeOps(explicitFrame, tailDirect, width);
  }

  calc def PinModeIsWatchOnly {
    in waitMs : Integer;
    return : Boolean = waitMs > 10;
  }

  calc def WaveConservationOk {
    in issued         : Integer;
    in suspended      : Integer;
    in committed      : Integer;
    in aborted        : Integer;
    in expired        : Integer;
    in activePins     : Integer;
    in leakedK        : Integer;
    in explicitIssued : Integer;
    in explicitSettled: Integer;
    in leakedFrames   : Integer;
    return : Boolean =
      (issued >= 0) and (suspended >= 0) and (committed >= 0) and
      (aborted >= 0) and (expired >= 0) and (activePins >= 0) and
      (leakedK == 0) and (leakedFrames == 0) and
      (issued == suspended + committed + aborted + expired) and
      (activePins <= suspended) and
      (explicitIssued >= 0) and (explicitSettled >= 0) and
      (explicitIssued <= issued) and
      (explicitSettled <= explicitIssued) and
      ((explicitIssued - explicitSettled) <= suspended);
  }

  calc def ReductionMonotone {
    in specAdmitted : Integer;
    in width        : Integer;
    return : Boolean =
      (AsyncTotalOps(1, 1, width) == 0) and
      (AsyncTotalOps(1, 1, width) < AsyncTotalOps(0, 1, width)) and
      (AsyncTotalOps(1, 0, width) < AsyncTotalOps(0, 0, width)) and
      (AsyncTotalOps(0, 1, width) <= AsyncTotalOps(0, 0, width)) and
      (AsyncTotalOps(0, 0, width) < LegacyAsyncTotalOps(specAdmitted, width));
  }

  calc def RouteCardinalityValid {
    return : Boolean =
      (7 + 11 + 5 == 23) and
      (8 + 1 == 9) and
      (9 + 3 == 12) and
      (17 + 2 == 19);
  }

  calc def ModularityInvariantOk {
    in rootSs   : Integer;
    in topBin   : Integer;
    in exeSlots : Integer;
    in maxLoc   : Integer;
    return : Boolean =
      (rootSs == 0) and (topBin == 0) and (exeSlots == 1) and (maxLoc < 800);
  }

  calc def Audit {
    return : Boolean =
      RouteCardinalityValid() and
      ReductionMonotone(0, 0) and
      ReductionMonotone(1, 0) and
      ReductionMonotone(0, 4) and
      ReductionMonotone(1, 4) and
      ReductionMonotone(1, 16) and
      (AsyncStartOps(1) == 0) and
      (AsyncStartOps(0) == 1) and
      (AsyncResumeOps(1, 1, 4) == 0) and
      (AsyncResumeOps(0, 1, 4) == 1) and
      (AsyncResumeOps(1, 0, 4) == 5) and
      (AsyncResumeOps(0, 0, 4) == 6) and
      (LegacyAsyncTotalOps(1, 4) == 11) and
      (not PinModeIsWatchOnly(0)) and
      (not PinModeIsWatchOnly(10)) and
      PinModeIsWatchOnly(11) and
      PinModeIsWatchOnly(25) and
      WaveConservationOk(0, 0, 0, 0, 0, 0, 0, 0, 0, 0) and
      WaveConservationOk(8, 2, 3, 2, 1, 1, 0, 5, 3, 0) and
      (not WaveConservationOk(8, 2, 3, 2, 1, 3, 0, 5, 3, 0)) and
      (not WaveConservationOk(8, 2, 3, 2, 1, 1, 0, 5, 3, 1)) and
      ModularityInvariantOk(0, 0, 1, 797);
  }
}

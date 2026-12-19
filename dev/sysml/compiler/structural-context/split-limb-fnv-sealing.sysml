// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Pure-Integer Structural Contract for Split-Limb Fixnum FNV-64
// Hardware-Bit Sealing, Zero-Digit Async-Wave Modular Split & ADR-0119 /
// REQ-IDWR-87 Streaming Silicon Route Convergence (ADR-0131, REQ-SEAL-1..5).

package KontinuumSplitLimbFnvSealing {
  private import ScalarValues::*;

  part def SplitLimbSealContract {
    attribute limbBase               : Integer = 4294967296;
    attribute limbMax                : Integer = 4294967295;
    attribute lowTwentyFourBase      : Integer = 16777216;
    attribute lowTwentyFourMax       : Integer = 16777215;
    attribute fnvPrimeHiShift        : Integer = 1099511627776;
    attribute fnvPrimeLo             : Integer = 435;
    attribute fnvPrimeFull           : Integer = 1099511628211;
    attribute shiftEightMul          : Integer = 256;
    attribute maxCarry               : Integer = 434;
    attribute maxTlo                 : Integer = 1868310773325;
    attribute maxThi                 : Integer = 1872605740799;
    attribute twoPowFortyOne         : Integer = 2199023255552;
    attribute twoPowFortyTwo         : Integer = 4398046511104;
    attribute gambitFixnumCeil       : Integer = 2305843009213693951;
    attribute offsetBasisHi          : Integer = 3421674724;
    attribute offsetBasisLo          : Integer = 2216829733;
    attribute canonicalNanBits       : Integer = 2143289344;
    attribute islandOneRoutes        : Integer = 7;
    attribute islandTwoRoutes        : Integer = 15;
    attribute islandThreeRoutes      : Integer = 5;
    attribute totalManifestRoutes    : Integer = 27;
    attribute islandTwoTenantPost    : Integer = 10;
    attribute islandTwoReaperPost    : Integer = 2;
    attribute islandTwoTotalPost     : Integer = 12;
    attribute islandTwoTotalGet      : Integer = 4;
    attribute islandTwoSseStreams    : Integer = 3;
    attribute asyncWaveCoreLocCap    : Integer = 600;
    attribute serverModuleHardCap    : Integer = 800;
    attribute rootServerSsLimit      : Integer = 0;
    attribute topLevelBinLimit       : Integer = 0;
    attribute soleExeSlotCount       : Integer = 1;
    attribute newCFilesLimit         : Integer = 0;
  }

  calc def LegacyLoopBignums {
    in floatCount : Integer;
    return : Integer = if floatCount > 0 ? (12 * floatCount) else 0;
  }

  calc def SplitLoopBignums {
    in floatCount : Integer;
    return : Integer = 0;
  }

  calc def LegacyTranscendentals {
    in floatCount : Integer;
    return : Integer = if floatCount > 0 ? (2 * floatCount) else 0;
  }

  calc def SplitTranscendentals {
    in floatCount : Integer;
    return : Integer = 0;
  }

  calc def ExitJoinBignums {
    in floatCount : Integer;
    return : Integer = if floatCount > 0 ? 1 else 0;
  }

  calc def ValidTenantSeal {
    in tenant : Integer;
    return : Boolean = (tenant >= 1) and (tenant <= 4294967295);
  }

  calc def DispatchIslandTwoCode {
    in methodId  : Integer; // 1=GET, 2=POST, 3=OTHER
    in routeKind : Integer; // 1=tenant-json, 2=tenant-sse, 3=reaper, 4=get, 5=smuggled
    in tenant    : Integer;
    return : Integer =
      if (methodId == 2) and ((routeKind == 1) or (routeKind == 2)) ?
        (if ValidTenantSeal(tenant) ? 200 else 403)
      else (
        if (methodId == 2) and (routeKind == 3) ? 200
        else (
          if (methodId == 1) and (routeKind == 4) ? 200
          else 404
        )
      );
  }

  calc def SseSanitizerActive {
    in methodId  : Integer;
    in routeKind : Integer;
    in code      : Integer;
    return : Boolean = (methodId == 2) and (routeKind == 2) and (code == 200);
  }

  calc def SplitBudgetOk {
    in coreLoc   : Integer;
    in helperLoc : Integer;
    return : Boolean =
      (coreLoc > 0) and (coreLoc < 600) and
      (helperLoc > 0) and (helperLoc < 600);
  }

  calc def Audit {
    return : Boolean =
      // 1. Prime decomposition: 0x100000001B3 = 2^40 + 435
      (1099511627776 + 435 == 1099511628211) and
      // 2. Worst-case split-limb intermediates fit strictly below 2^41 / 2^42 << 2^61 - 1
      (435 * 4294967295 == 1868310773325) and
      (1868310773325 < 2199023255552) and
      (435 * 4294967295 + 16777215 * 256 + 434 == 1872605740799) and
      (1872605740799 < 4398046511104) and
      (4398046511104 < 2305843009213693951) and
      // 3. Offset basis limbs and canonical quiet NaN stay strictly below 2^32
      (3421674724 < 4294967296) and
      (2216829733 < 4294967296) and
      (2143289344 < 4294967296) and
      // 4. Zero loop bignums and zero transcendentals
      (LegacyLoopBignums(256) == 3072) and
      (SplitLoopBignums(256) == 0) and
      (LegacyTranscendentals(256) == 512) and
      (SplitTranscendentals(256) == 0) and
      (ExitJoinBignums(256) == 1) and
      (ExitJoinBignums(0) == 0) and
      // 5. 27-entry 3-island route manifest & Island-2 method/tenant/reaper/SSE counts
      (7 + 15 + 5 == 27) and
      (10 + 2 == 12) and
      (12 + 4 == 16) and
      (3 < 10) and
      // 6. Fail-closed F12 403, F16 SSE sanitizer, F18 operator reaper & smuggling 404
      (DispatchIslandTwoCode(2, 2, 0) == 403) and
      (DispatchIslandTwoCode(2, 2, 4294967296) == 403) and
      (DispatchIslandTwoCode(2, 2, 42) == 200) and
      SseSanitizerActive(2, 2, 200) and
      (not SseSanitizerActive(2, 2, 403)) and
      (DispatchIslandTwoCode(2, 3, 0) == 200) and
      (DispatchIslandTwoCode(1, 3, 42) == 404) and
      (DispatchIslandTwoCode(1, 4, 0) == 200) and
      (DispatchIslandTwoCode(2, 4, 42) == 404) and
      (DispatchIslandTwoCode(2, 5, 42) == 404) and
      (DispatchIslandTwoCode(3, 1, 42) == 404) and
      // 7. Zero-digit async-wave modular split budget (< 600L core & helper)
      SplitBudgetOk(542, 246) and
      (not SplitBudgetOk(760, 246));
  }
}

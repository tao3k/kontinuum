// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Pure-Integer Structural Contract for Multi-Island Route Convergence,
// Audit F20 PackStore Tenant Seal, Zero-Bignum Fingerprint Propagation &
// Permanent Zero-Digit Modularity (ADR-0135, REQ-CONV-1..5).

package KontinuumMultiIslandRouteConvergence {
  private import ScalarValues::*;

  part def ConvergedServingContract {
    attribute islandOneManifest          : Integer = 7;
    attribute islandTwoBaseManifest      : Integer = 15;
    attribute islandTwoDurableAdded      : Integer = 4;
    attribute islandTwoDrainAdded        : Integer = 4;
    attribute islandTwoManifest          : Integer = 23;
    attribute islandThreeBaseManifest    : Integer = 5;
    attribute islandThreeProbesAdded     : Integer = 3;
    attribute islandThreeManifest        : Integer = 8;
    attribute totalManifestEntries       : Integer = 38;
    attribute crossIslandCollisions      : Integer = 0;

    attribute asyncMicroIndex            : Integer = 1;
    attribute coreMicroIndex             : Integer = 2;
    attribute healthzIndex               : Integer = 30;
    attribute healthIndex                : Integer = 33;

    attribute islandTwoTenantPost        : Integer = 16;
    attribute islandTwoReaperPost        : Integer = 2;
    attribute islandTwoTotalPost         : Integer = 18;
    attribute islandTwoTotalGet          : Integer = 6;
    attribute islandTwoExactPlusStream   : Integer = 24;
    attribute islandTwoSseStreams        : Integer = 5;

    attribute islandThreeEmmuPost        : Integer = 17;
    attribute islandThreePackTenantPost  : Integer = 1;
    attribute islandThreeOperatorPost    : Integer = 1;
    attribute islandThreeAdminPost       : Integer = 1;
    attribute islandThreeOpenaiPost      : Integer = 1;
    attribute islandThreePrefixPost      : Integer = 20;
    attribute islandThreeTotalPost       : Integer = 21;
    attribute islandThreePrefixGet       : Integer = 5;
    attribute islandThreeProbeGet        : Integer = 5;
    attribute islandThreeTotalGet        : Integer = 10;
    attribute islandThreeTotalLive       : Integer = 31;

    attribute tenantMinValid             : Integer = 1;
    attribute tenantMaxValid             : Integer = 4294967295;
    attribute f20ImplicitDefaultBlocked  : Integer = 1001;
    attribute f20GuardTotalTenantPost    : Integer = 18;

    attribute sharedFloatBitCallers      : Integer = 7;
    attribute fnvPrimeLo                 : Integer = 435;
    attribute limbMax                    : Integer = 4294967295;
    attribute maxTlo                     : Integer = 1868310773325;
    attribute maxThi                     : Integer = 1872605740799;
    attribute twoPowFortyOne             : Integer = 2199023255552;
    attribute twoPowFortyTwo             : Integer = 4398046511104;
    attribute gambitFixnumCeil           : Integer = 2305843009213693951;
    attribute canonicalNanBits           : Integer = 2143289344;
    attribute legacyBignumsPerFloat      : Integer = 12;
    attribute legacyTransPerFloat        : Integer = 2;
    attribute splitLoopBignumsPerFloat   : Integer = 0;
    attribute splitTransPerFloat         : Integer = 0;

    attribute meshRequiredCliFlags       : Integer = 11;
    attribute execSsDigitsLimit          : Integer = 0;
    attribute topServerSsLimit           : Integer = 0;
    attribute topLevelBinLimit           : Integer = 0;
    attribute soleExeSlotCount           : Integer = 1;
    attribute runtimeImportsServerLimit  : Integer = 0;
    attribute serverModuleHardCap        : Integer = 800;
    attribute newCFilesLimit             : Integer = 0;
  }

  calc def ValidTenantSeal {
    in hasTenant : Integer;
    in tenantVal : Integer;
    return : Boolean = (hasTenant == 1) and (tenantVal >= 1) and (tenantVal <= 4294967295);
  }

  calc def ClassifyProbeStatus {
    in isGet : Integer;
    in isExactProbe : Integer;
    return : Integer = if (isGet == 1) and (isExactProbe == 1) ? 200 else 404;
  }

  calc def ClassifyRetractLazyStatus {
    in isPost : Integer;
    in hasTenant : Integer;
    in tenantVal : Integer;
    return : Integer =
      if (isPost == 1) ? (if ValidTenantSeal(hasTenant, tenantVal) ? 200 else 403) else 404;
  }

  calc def ModularityHygieneOk {
    in digits : Integer;
    in rootSs : Integer;
    in topBin : Integer;
    in exeSlots : Integer;
    in rtSrv : Integer;
    in maxLoc : Integer;
    in cFiles : Integer;
    return : Boolean =
      (digits == 0) and (rootSs == 0) and (topBin == 0) and
      (exeSlots == 1) and (rtSrv == 0) and
      (maxLoc > 0) and (maxLoc < 800) and (cFiles == 0);
  }

  calc def LegacyLoopBignums {
    in n : Integer;
    return : Integer = if n > 0 ? (12 * n) else 0;
  }

  calc def LegacyTranscendentals {
    in n : Integer;
    return : Integer = if n > 0 ? (2 * n) else 0;
  }

  calc def Audit {
    return : Boolean =
      // 1. 3-island manifest expansion (27 -> 38: +4 ADR-0132, +4 ADR-0133, +3 REQ-IDWR-88..89)
      (15 + 4 + 4 == 23) and
      (5 + 3 == 8) and
      (7 + 23 + 8 == 38) and
      // 2. Intra-island strict ordering: async < micro < healthz < health < 38
      (1 < 2) and (2 < 30) and (30 < 33) and (33 < 38) and
      // 3. Island-2 exact surface: 16 tenant POST + 2 reaper POST = 18 POST, 6 GET, 5 SSE
      (16 + 2 == 18) and
      (18 + 6 == 24) and
      (24 == 23 + 1) and
      (3 + 2 == 5) and
      (5 <= 16) and
      // 4. Island-3 exact surface: 20 prefix POST + 1 OpenAI = 21 POST, 5 prefix GET + 5 probe GET = 10 GET
      (17 + 1 + 1 + 1 == 20) and
      (20 + 1 == 21) and
      (5 + 5 == 10) and
      (21 + 10 == 31) and
      (17 + 1 == 18) and
      // 5. Probe GET-only & suffix-smuggling rejection (neutralizing Audit F21)
      (ClassifyProbeStatus(1, 1) == 200) and
      (ClassifyProbeStatus(0, 1) == 404) and
      (ClassifyProbeStatus(1, 0) == 404) and
      // 6. Audit F20 strict u32 tenant guard on POST /v1/8d/packstore/retract-lazy
      (ClassifyRetractLazyStatus(1, 0, 1001) == 403) and
      (ClassifyRetractLazyStatus(1, 1, 0) == 403) and
      (ClassifyRetractLazyStatus(1, 1, -7) == 403) and
      (ClassifyRetractLazyStatus(1, 1, 4294967296) == 403) and
      (ClassifyRetractLazyStatus(1, 1, 77) == 200) and
      (ClassifyRetractLazyStatus(0, 1, 77) == 404) and
      // 7. Split-limb FNV-1a-64 worst-case intermediates strictly within 61-bit fixnum
      (435 * 4294967295 == 1868310773325) and
      (1868310773325 < 2199023255552) and
      (435 * 4294967295 + 16777215 * 256 + 434 == 1872605740799) and
      (1872605740799 < 4398046511104) and
      (4398046511104 < 2305843009213693951) and
      (LegacyLoopBignums(1024) == 12288) and
      (LegacyTranscendentals(1024) == 2048) and
      // 8. Permanent zero-digit single-binary modularity gate
      ModularityHygieneOk(0, 0, 0, 1, 0, 797, 0) and
      (not ModularityHygieneOk(1, 0, 0, 1, 0, 797, 0)) and
      (not ModularityHygieneOk(0, 0, 0, 2, 0, 797, 0));
  }
}

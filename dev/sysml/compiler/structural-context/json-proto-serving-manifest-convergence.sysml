// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural & Arithmetic Contract for Canonical Plane-2 json-proto
// Serving Plane & CLI Migration, ADR-0134/0136 & REQ-IDWR-93..94 Convergence,
// Audit F22 Optional-u32 Seal & Build Dirty-Closure Tracking (ADR-0137, REQ-JPROTO-1..5).

package KontinuumJsonProtoServingManifest {
  private import ScalarValues::*;

  calc def ManifestSumOk {
    in iOne : Integer;
    in iTwo : Integer;
    in iThree : Integer;
    in expectedTotal : Integer;
    return : Boolean = (iOne + iTwo + iThree) == expectedTotal;
  }

  calc def IslandTwoSurfaceOk {
    in tenantPost : Integer;
    in reaperPost : Integer;
    in totalGet : Integer;
    in sseCount : Integer;
    in manifestEntries : Integer;
    return : Boolean =
      (tenantPost == 20) and
      (reaperPost == 2) and
      (totalGet == 11) and
      (sseCount == 5) and
      (sseCount <= tenantPost) and
      ((tenantPost + reaperPost + totalGet) == (manifestEntries + 1));
  }

  calc def IslandThreeSurfaceOk {
    in prefixPost : Integer;
    in openaiPost : Integer;
    in stdPost : Integer;
    in prefixGet : Integer;
    in probeGet : Integer;
    in stdGet : Integer;
    in stdDel : Integer;
    in expectedLive : Integer;
    return : Boolean =
      ((prefixPost + openaiPost + stdPost) == 29) and
      ((prefixGet + probeGet + stdGet) == 19) and
      (stdDel == 1) and
      ((prefixPost + openaiPost + stdPost + prefixGet + probeGet + stdGet + stdDel) == expectedLive);
  }

  calc def IslandThreeSealPartitionOk {
    in reqU32 : Integer;
    in optU32 : Integer;
    in adminPost : Integer;
    in opPost : Integer;
    in openaiPost : Integer;
    in totalPost : Integer;
    return : Boolean =
      (reqU32 == 18) and
      (optU32 == 2) and
      (adminPost == 7) and
      (opPost == 1) and
      (openaiPost == 1) and
      ((reqU32 + optU32 + adminPost + opPost + openaiPost) == totalPost);
  }

  calc def OrderConstraintsOk {
    in asyncIdx : Integer;
    in microIdx : Integer;
    in healthzIdx : Integer;
    in healthIdx : Integer;
    in respItemIdx : Integer;
    in respRootIdx : Integer;
    in protoItemIdx : Integer;
    in protoRootIdx : Integer;
    return : Boolean =
      (asyncIdx < microIdx) and
      (healthzIdx < healthIdx) and
      (respItemIdx < respRootIdx) and
      (protoItemIdx < protoRootIdx);
  }

  calc def OptionalTenantSealDecisionOk {
    in hasDom : Boolean;
    in isExactInt : Boolean;
    in dom : Integer;
    in u32Max : Integer;
    return : Boolean =
      if (not hasDom) ? true
      else (isExactInt and (dom >= 1) and (dom <= u32Max));
  }

  calc def PrefixItemValidOk {
    in segLen : Integer;
    in embeddedSlashes : Integer;
    return : Boolean = (segLen > 0) and (embeddedSlashes == 0);
  }

  calc def CliFlagInventoryOk {
    in meshCanonical : Integer;
    in meshAsset : Integer;
    in serveCanonical : Integer;
    in serveAlias : Integer;
    return : Boolean =
      ((meshCanonical + meshAsset) == 17) and
      (meshCanonical == 13) and
      ((serveCanonical + serveAlias) == 9);
  }

  calc def ZeroDigitHygieneOk {
    in execSsDigits : Integer;
    in jsonProtoDigits : Integer;
    in topServerSs : Integer;
    in topBinExists : Integer;
    in exeSlots : Integer;
    in runtimeImportsServer : Integer;
    in maxServerLoc : Integer;
    in locCeiling : Integer;
    in cFilesTouched : Integer;
    in untrackedJsonProtos : Integer;
    return : Boolean =
      (execSsDigits == 0) and
      (jsonProtoDigits == 0) and
      (topServerSs == 0) and
      (topBinExists == 0) and
      (exeSlots == 1) and
      (runtimeImportsServer == 0) and
      (maxServerLoc < locCeiling) and
      (cFilesTouched == 0) and
      (untrackedJsonProtos == 0);
  }

  calc def Audit {
    return : Boolean =
      ManifestSumOk(7, 32, 25, 64) and
      ManifestSumOk(23, 5, 4, 32) and
      ManifestSumOk(8, 17, 0, 25) and
      IslandTwoSurfaceOk(20, 2, 11, 5, 32) and
      IslandThreeSurfaceOk(20, 1, 8, 5, 5, 9, 1, 49) and
      IslandThreeSealPartitionOk(18, 2, 7, 1, 1, 29) and
      OrderConstraintsOk(1, 2, 39, 42, 47, 48, 57, 58) and
      OptionalTenantSealDecisionOk(false, false, 0, 4294967295) and
      OptionalTenantSealDecisionOk(true, true, 42, 4294967295) and
      (not OptionalTenantSealDecisionOk(true, true, 0, 4294967295)) and
      (not OptionalTenantSealDecisionOk(true, true, 4294967296, 4294967295)) and
      (not OptionalTenantSealDecisionOk(true, false, 1001, 4294967295)) and
      PrefixItemValidOk(8, 0) and
      (not PrefixItemValidOk(0, 0)) and
      (not PrefixItemValidOk(5, 1)) and
      CliFlagInventoryOk(13, 4, 8, 1) and
      ZeroDigitHygieneOk(0, 0, 0, 0, 1, 0, 797, 800, 0, 0);
  }
}

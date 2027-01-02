// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural & Arithmetic Contract for Plane-1 json-proto Codec
// Promotion, Cross-Island Reserved-Namespace Isolation, REQ-IDWR-95 Cluster
// Router CLI Convergence & Platform/Inference Profile L1 JSON Migration
// (ADR-0138, REQ-JPROTO-6..10).

package KontinuumJsonProtoProfilesAndNamespaces {
  private import ScalarValues::*;

  calc def ReservedNamespacesOk {
    in iOneNs : Integer;
    in iTwoNs : Integer;
    in iThreeCoreNs : Integer;
    in iThreeStdNs : Integer;
    in expectedTotal : Integer;
    in expectedCrossPairs : Integer;
    return : Boolean =
      (iOneNs == 6) and
      (iTwoNs == 1) and
      ((iThreeCoreNs + iThreeStdNs) == 7) and
      ((iOneNs + iTwoNs + iThreeCoreNs + iThreeStdNs) == expectedTotal) and
      (((iOneNs * iTwoNs) + (iOneNs * (iThreeCoreNs + iThreeStdNs)) + (iTwoNs * (iThreeCoreNs + iThreeStdNs))) == expectedCrossPairs);
  }

  calc def ExtensionGateDecisionOk {
    in schemaOk : Boolean;
    in disjoint : Boolean;
    in nsIsolated : Boolean;
    in dupFree : Boolean;
    in orderOk : Boolean;
    return : Boolean =
      schemaOk and disjoint and nsIsolated and dupFree and orderOk;
  }

  calc def ClusterRouterSurfaceOk {
    in controlEntries : Integer;
    in proxyProbeEntries : Integer;
    in postCount : Integer;
    in getCount : Integer;
    in deleteCount : Integer;
    in orderConstraints : Integer;
    return : Boolean =
      ((controlEntries + proxyProbeEntries) == 11) and
      (postCount == 2) and
      (getCount == 9) and
      (deleteCount == 1) and
      ((postCount + getCount + deleteCount) == 12) and
      (orderConstraints == 2);
  }

  calc def UnifiedCliInventoryOk {
    in runtimeModes : Integer;
    in serveFlags : Integer;
    in meshFlags : Integer;
    in routerFlags : Integer;
    in expectedTotalFlags : Integer;
    return : Boolean =
      (runtimeModes == 5) and
      (serveFlags == 9) and
      (meshFlags == 17) and
      (routerFlags == 5) and
      ((serveFlags + meshFlags + routerFlags) == expectedTotalFlags);
  }

  calc def CudaProfileInheritanceOk {
    in adaJsonRules : Integer;
    in hopperJsonRules : Integer;
    in genesisRules : Integer;
    in sharedStagedSpecs : Integer;
    in hwInheritedSlots : Integer;
    in hwOverriddenSlots : Integer;
    return : Boolean =
      ((adaJsonRules + genesisRules) == 12) and
      ((hopperJsonRules + genesisRules) == 12) and
      (sharedStagedSpecs == 11) and
      ((hwInheritedSlots + hwOverriddenSlots) == 9);
  }

  calc def OpenJevProfileInheritanceOk {
    in routerBaseSlots : Integer;
    in routerEnsembleOverrides : Integer;
    in modelBaseSlots : Integer;
    in quantVariantOverrides : Integer;
    return : Boolean =
      (routerBaseSlots == 15) and
      (routerEnsembleOverrides == 2) and
      (modelBaseSlots == 24) and
      (quantVariantOverrides == 2) and
      ((modelBaseSlots - quantVariantOverrides) == 22);
  }

  calc def CanonicalJsonPrototypeCountOk {
    in manifestJsons : Integer;
    in cudaJsons : Integer;
    in openjevJsons : Integer;
    in expectedTotal : Integer;
    in trackedCount : Integer;
    return : Boolean =
      ((manifestJsons + cudaJsons + openjevJsons) == expectedTotal) and
      (trackedCount == expectedTotal);
  }

  calc def LayerAndHygieneOk {
    in profilesImportsRuntime : Integer;
    in runtimeImportsServer : Integer;
    in execSsDigits : Integer;
    in jsonProtoDigits : Integer;
    in topServerSs : Integer;
    in topBinExists : Integer;
    in exeSlots : Integer;
    in maxServerLoc : Integer;
    in locCeiling : Integer;
    in cFilesTouched : Integer;
    in idwrMeshTouched : Integer;
    return : Boolean =
      (profilesImportsRuntime == 0) and
      (runtimeImportsServer == 0) and
      (execSsDigits == 0) and
      (jsonProtoDigits == 0) and
      (topServerSs == 0) and
      (topBinExists == 0) and
      (exeSlots == 1) and
      (maxServerLoc < locCeiling) and
      (cFilesTouched == 0) and
      (idwrMeshTouched == 0);
  }

  calc def Audit {
    return : Boolean =
      ReservedNamespacesOk(6, 1, 3, 4, 14, 55) and
      ExtensionGateDecisionOk(true, true, true, true, true) and
      (not ExtensionGateDecisionOk(true, true, false, true, true)) and
      (not ExtensionGateDecisionOk(true, false, true, true, true)) and
      ClusterRouterSurfaceOk(3, 8, 2, 9, 1, 2) and
      UnifiedCliInventoryOk(5, 9, 17, 5, 31) and
      CudaProfileInheritanceOk(11, 11, 1, 11, 2, 7) and
      OpenJevProfileInheritanceOk(15, 2, 24, 2) and
      CanonicalJsonPrototypeCountOk(10, 2, 5, 17, 17) and
      LayerAndHygieneOk(0, 0, 0, 0, 0, 0, 1, 797, 800, 0, 0);
  }
}

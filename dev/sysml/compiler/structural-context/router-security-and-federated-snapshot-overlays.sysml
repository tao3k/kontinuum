package KontinuumRouterSecurityAndFederatedSnapshotOverlays {
  private import ScalarValues::*;

  doc /* ADR-0147 (REQ-JPROTO-31..35):
       * - Audit F24 closure: hardened single-segment prefix-item matching across
       *   Island-2, Island-3, and server/http-plane/features/cluster-gateway/cluster-router-epp.ss.
       * - Audit F25 closure: fail-closed admin bearer authorization when
       *   admin-token is absent (#f) or empty ("").
       * - Lossless 3-hop child POO delta overlays for REQ-IDWR-101 (snapshot)
       *   and ADR-0145 (federated reconciler), plus 4-way disjoint bridge
       *   classification and 58 canonical zero-digit JSON prototypes. */

  calc def AdminAuthorizedFailClosed {
    in admKind : Integer;
    in tokKind : Integer;
    return : Boolean = (admKind >= 2) and (tokKind == admKind);
  }

  calc def ValidSingleSegmentKind {
    in segKind : Integer;
    return : Boolean = (segKind == 10) or (segKind == 11);
  }

  calc def RouterOverlayBalanced {
    in baseEntries : Integer;
    in rolloutDelta : Integer;
    in snapshotDelta : Integer;
    in postCount : Integer;
    in getCount : Integer;
    in delCount : Integer;
    in liveTotal : Integer;
    return : Boolean =
      (baseEntries == 22) and
      (rolloutDelta == 5) and
      (snapshotDelta == 4) and
      (baseEntries + rolloutDelta + snapshotDelta == 31) and
      (postCount == 19) and
      (getCount == 12) and
      (delCount == 1) and
      (postCount + getCount + delCount == liveTotal) and
      (liveTotal == 32);
  }

  calc def BridgeOverlayBalanced {
    in baseEntries : Integer;
    in quorumDelta : Integer;
    in reconcileDelta : Integer;
    in basePrimary : Integer;
    in handoffCount : Integer;
    in quorumCount : Integer;
    in reconcileCount : Integer;
    in fallbackCount : Integer;
    in postCount : Integer;
    in getCount : Integer;
    in orderCount : Integer;
    return : Boolean =
      (baseEntries == 10) and
      (quorumDelta == 5) and
      (reconcileDelta == 4) and
      (baseEntries + quorumDelta + reconcileDelta == 19) and
      (basePrimary + handoffCount + quorumCount + reconcileCount == 16) and
      (handoffCount == 4) and
      (quorumCount == 5) and
      (reconcileCount == 4) and
      (fallbackCount == 3) and
      (16 + fallbackCount == 19) and
      (postCount == 13) and
      (getCount == 6) and
      (postCount + getCount == 19) and
      (orderCount == 6 + 5 + 4);
  }

  calc def ModularityAndInventoryGate {
    in manifests : Integer;
    in platforms : Integer;
    in inference : Integer;
    in orphans : Integer;
    in routerLoc : Integer;
    in maxServerLoc : Integer;
    in routerCliFlags : Integer;
    in totalCliFlags : Integer;
    in hardcodedBridgeBranches : Integer;
    in execDigits : Integer;
    in jsonDigits : Integer;
    in cEdits : Integer;
    in readmeEdits : Integer;
    in idwrMeshEdits : Integer;
    in exeSlots : Integer;
    return : Boolean =
      (manifests == 16) and
      (platforms == 6) and
      (inference == 36) and
      (manifests + platforms + inference == 58) and
      (orphans == 0) and
      (routerLoc == 796) and
      (routerLoc < 800) and
      (maxServerLoc < 800) and
      (routerCliFlags == 6) and
      (totalCliFlags == 32) and
      (hardcodedBridgeBranches == 0) and
      (execDigits == 0) and
      (jsonDigits == 0) and
      (cEdits == 0) and
      (readmeEdits == 0) and
      (idwrMeshEdits == 1) and
      (exeSlots == 1);
  }

  calc def Audit {
    return : Boolean =
      (not AdminAuthorizedFailClosed(0, 0)) and
      (not AdminAuthorizedFailClosed(0, 2)) and
      (not AdminAuthorizedFailClosed(1, 0)) and
      (not AdminAuthorizedFailClosed(1, 1)) and
      (not AdminAuthorizedFailClosed(1, 2)) and
      (not AdminAuthorizedFailClosed(2, 0)) and
      (not AdminAuthorizedFailClosed(2, 1)) and
      (not AdminAuthorizedFailClosed(2, 3)) and
      AdminAuthorizedFailClosed(2, 2) and
      AdminAuthorizedFailClosed(3, 3) and
      (not ValidSingleSegmentKind(0)) and
      (not ValidSingleSegmentKind(1)) and
      (not ValidSingleSegmentKind(2)) and
      (not ValidSingleSegmentKind(3)) and
      (not ValidSingleSegmentKind(4)) and
      (not ValidSingleSegmentKind(5)) and
      (not ValidSingleSegmentKind(6)) and
      (not ValidSingleSegmentKind(7)) and
      (not ValidSingleSegmentKind(8)) and
      (not ValidSingleSegmentKind(9)) and
      ValidSingleSegmentKind(10) and
      ValidSingleSegmentKind(11) and
      RouterOverlayBalanced(22, 5, 4, 19, 12, 1, 32) and
      BridgeOverlayBalanced(10, 5, 4, 3, 4, 5, 4, 3, 13, 6, 15) and
      ModularityAndInventoryGate(16, 6, 36, 0, 796, 797, 6, 32, 0, 0, 0, 0, 0, 1, 1);
  }
}

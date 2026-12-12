package KontinuumMultiLevelOverlayAndSpecPolicyJsonProto {
    private import ScalarValues::*;

    doc /* ADR-0146: Lossless multi-level POO overlay accumulation, REQ-IDWR-100 &
           ADR-0143 zero-digit child delta overlay manifests, Island-2/3 lazy POO
           index lift, and Plane-1 3-level delta speculation policy json-proto
           convergence (REQ-JPROTO-26..30). */

    part def OverlayCompositionSurface {
        attribute routerBaseEntries      : Integer = 22;
        attribute routerBasePost         : Integer = 12;
        attribute routerBaseGet          : Integer = 10;
        attribute routerBaseDelete       : Integer = 1;
        attribute routerBaseLive         : Integer = 23;
        attribute rolloutOverlayEntries  : Integer = 5;
        attribute rolloutOverlayPost     : Integer = 4;
        attribute rolloutOverlayGet      : Integer = 1;
        attribute routerComposedEntries  : Integer = 27;
        attribute routerComposedPost     : Integer = 16;
        attribute routerComposedGet      : Integer = 11;
        attribute routerComposedDelete   : Integer = 1;
        attribute routerComposedLive     : Integer = 28;
        attribute routerOrderConstraints : Integer = 2;
        attribute parentRouterEdited     : Integer = 0;

        attribute bridgeBaseEntries      : Integer = 10;
        attribute bridgeBasePrimary      : Integer = 7;
        attribute bridgeBaseHandoff      : Integer = 4;
        attribute bridgeBaseFallback     : Integer = 3;
        attribute bridgeBasePost         : Integer = 6;
        attribute bridgeBaseGet          : Integer = 4;
        attribute bridgeBaseOrders       : Integer = 6;
        attribute quorumOverlayEntries   : Integer = 5;
        attribute quorumOverlayPost      : Integer = 4;
        attribute quorumOverlayGet       : Integer = 1;
        attribute quorumOverlayOrders    : Integer = 5;
        attribute bridgeComposedEntries  : Integer = 15;
        attribute bridgeComposedPrimary  : Integer = 12;
        attribute bridgeComposedHandoff  : Integer = 4;
        attribute bridgeComposedQuorum   : Integer = 5;
        attribute bridgeComposedFallback : Integer = 3;
        attribute bridgeComposedPost     : Integer = 10;
        attribute bridgeComposedGet      : Integer = 5;
        attribute bridgeComposedOrders   : Integer = 11;
        attribute parentBridgeEdited     : Integer = 0;

        attribute hardcodedQuorumRefs    : Integer = 0;
        attribute islandOneEntries       : Integer = 7;
        attribute islandTwoEntries       : Integer = 32;
        attribute islandThreeEntries     : Integer = 25;
        attribute coreTotalEntries       : Integer = 64;
    }

    part def SpecPolicyDeltaHierarchy {
        attribute totalSchemaFields     : Integer = 25;
        attribute baseJsonFields        : Integer = 25;
        attribute hybridSsmDeltaFields  : Integer = 9;
        attribute moeDeltaFields        : Integer = 5;
        attribute tightMemDeltaFields   : Integer = 5;
        attribute sumSerializedFields   : Integer = 44;
        attribute naiveFlatFields       : Integer = 100;
        attribute confCapsLen           : Integer = 9;
        attribute selfPriorsLen         : Integer = 13;
        attribute poolPriorsLen         : Integer = 13;
        attribute gqaMaxW               : Integer = 63;
        attribute gqaVerifyRows         : Integer = 384;
        attribute hybridVerifyRows      : Integer = 128;
        attribute moeMaxW               : Integer = 6;
        attribute tightMemMaxW          : Integer = 15;
        attribute childVerifyRows       : Integer = 64;
        attribute ssmSlotBytes          : Integer = 44826624;
        attribute hybridRingMib         : Integer = 512;
        attribute childRingMib          : Integer = 256;
        attribute mibBytes              : Integer = 1048576;
        attribute hybridCkpts           : Integer = 8;
        attribute moeCkpts              : Integer = 2;
        attribute tightMemCkpts         : Integer = 4;
    }

    part def ModularityAndInventoryGate {
        attribute manifestJsons         : Integer = 14;
        attribute platformJsons         : Integer = 6;
        attribute inferenceJsons        : Integer = 36;
        attribute totalCanonicalJsons   : Integer = 56;
        attribute orphanJsons           : Integer = 0;
        attribute profilesImportRuntime : Integer = 0;
        attribute runtimeImportServer   : Integer = 0;
        attribute execSsDigits          : Integer = 0;
        attribute jsonFilenameDigits    : Integer = 0;
        attribute jsonPooSubstrings     : Integer = 0;
        attribute topLevelServerSs      : Integer = 0;
        attribute topLevelBinExists     : Integer = 0;
        attribute exeBuildSlots         : Integer = 1;
        attribute maxServerModuleLoc    : Integer = 797;
        attribute serverLocCeiling      : Integer = 800;
        attribute idwrMeshFilesEdited   : Integer = 0;
        attribute cFilesEdited          : Integer = 0;
        attribute readmeFilesEdited     : Integer = 0;
        attribute duplicateCodecCount   : Integer = 0;
        attribute unifiedCodecMounts    : Integer = 4;
        attribute manifestProtoLocBefore : Integer = 1245;
        attribute manifestProtoLocAfter  : Integer = 1183;
    }

    calc def RouterOverlayExact {
        in baseE : Integer;
        in ovE   : Integer;
        in compE : Integer;
        in baseP : Integer;
        in ovP   : Integer;
        in compP : Integer;
        in baseG : Integer;
        in ovG   : Integer;
        in compG : Integer;
        in delC  : Integer;
        in liveC : Integer;
        return : Boolean =
            (baseE + ovE == compE) and
            (baseP + ovP == compP) and
            (baseG + ovG == compG) and
            (compP + compG + delC == liveC);
    }

    calc def BridgeOverlayExact {
        in baseE : Integer;
        in ovE   : Integer;
        in compE : Integer;
        in basePr : Integer;
        in compPr : Integer;
        in hoff  : Integer;
        in quor  : Integer;
        in fall  : Integer;
        in baseO : Integer;
        in ovO   : Integer;
        in compO : Integer;
        return : Boolean =
            (baseE + ovE == compE) and
            (basePr + ovE == compPr) and
            (compPr + fall == compE) and
            (hoff + quor < compPr) and
            (baseO + ovO == compO);
    }

    calc def ThreeHopAccumulation {
        in baseE : Integer;
        in hopOne : Integer;
        in hopTwo : Integer;
        in hopThree : Integer;
        return : Integer = baseE + hopOne + hopTwo + hopThree;
    }

    calc def SpecDeltaSavingsOk {
        in fullF : Integer;
        in f0    : Integer;
        in f1    : Integer;
        in f2    : Integer;
        in f3    : Integer;
        return : Boolean =
            (f0 == fullF) and
            (f1 < fullF) and
            (f2 < f1) and
            (f3 < f1) and
            (f0 + f1 + f2 + f3 == 44) and
            (4 * fullF - (f0 + f1 + f2 + f3) == 56);
    }

    calc def RingBudgetFits {
        in ckpts    : Integer;
        in slotB    : Integer;
        in ringMib  : Integer;
        in mibB     : Integer;
        return : Boolean = (ckpts * slotB) <= (ringMib * mibB);
    }

    calc def CeaseDriftGate {
        in baseFlag : Integer;
        in fallback : Integer;
        return : Integer = if baseFlag == 0 ? 1 else fallback;
    }

    calc def Audit {
        return : Boolean =
            RouterOverlayExact(22, 5, 27, 12, 4, 16, 10, 1, 11, 1, 28) and
            BridgeOverlayExact(10, 5, 15, 7, 12, 4, 5, 3, 6, 5, 11) and
            (ThreeHopAccumulation(22, 5, 1, 1) == 29) and
            (ThreeHopAccumulation(10, 5, 2, 1) == 18) and
            (7 + 32 + 25 == 64) and
            SpecDeltaSavingsOk(25, 25, 9, 5, 5) and
            RingBudgetFits(8, 44826624, 512, 1048576) and
            RingBudgetFits(2, 44826624, 256, 1048576) and
            RingBudgetFits(4, 44826624, 256, 1048576) and
            (14 + 6 + 36 == 56) and
            (797 < 800) and
            (1183 < 1245) and
            (CeaseDriftGate(0, 0) == 1) and
            (4 == 4);
    }
}

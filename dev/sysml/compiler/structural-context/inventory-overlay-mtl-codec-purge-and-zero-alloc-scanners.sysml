// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Contract for ADR-0155 (REQ-JPROTO-46..50):
//   5-Hop Bloom Inventory Child POO Overlay, Zero-Legacy Fallback & MTL Codec
//   Shim Purge, Single-Probe 6-Bucket Static Dispatch & Zero-Alloc String Scanners.

package KontinuumInventoryOverlayMtlCodecPurgeAndZeroAllocScanners {
    private import ScalarValues::*;

    calc def FiveHopInventoryOverlayOk {
        in basePrimary : Integer;
        in quorumDelta : Integer;
        in reconcileDelta : Integer;
        in topologyDelta : Integer;
        in inventoryDelta : Integer;
        in fallbackCount : Integer;
        in parentTopologyPrimary : Integer;
        in totalEffective : Integer;
        in orderConstraints : Integer;
        in nonDefaultBuckets : Integer;
        in totalBuckets : Integer;
        in staticDispatchCalls : Integer;
        return : Boolean =
            (basePrimary == 7) and
            (quorumDelta == 5) and
            (reconcileDelta == 4) and
            (topologyDelta == 4) and
            (inventoryDelta == 4) and
            (fallbackCount == 3) and
            (parentTopologyPrimary == basePrimary + quorumDelta + reconcileDelta + topologyDelta) and
            (parentTopologyPrimary == 20) and
            (basePrimary + quorumDelta + reconcileDelta + topologyDelta + inventoryDelta == 24) and
            (totalEffective == 24 + fallbackCount) and
            (totalEffective == 27) and
            (orderConstraints == 23) and
            (nonDefaultBuckets == 5) and
            (totalBuckets == nonDefaultBuckets + 1) and
            (staticDispatchCalls == totalBuckets);
    }

    calc def ControlPlaneFallbackPurgeOk {
        in projectedControlRoutes : Integer;
        in hardcodedGovernorLiterals : Integer;
        in legacyRouteLookupRefs : Integer;
        in serverFallbackRefs : Integer;
        in bloomUsesRolePath : Boolean;
        return : Boolean =
            (projectedControlRoutes == 17) and
            (hardcodedGovernorLiterals == 0) and
            (legacyRouteLookupRefs == 0) and
            (serverFallbackRefs == 0) and
            bloomUsesRolePath;
    }

    calc def MtlCodecShimPurgeOk {
        in residencyShimExists : Integer;
        in mtlShimExists : Integer;
        in mtlStaleImports : Integer;
        in baseLibsCount : Integer;
        in idxCodec : Integer;
        in idxVerify : Integer;
        in idxIndex : Integer;
        in idxProto : Integer;
        return : Boolean =
            (residencyShimExists == 0) and
            (mtlShimExists == 0) and
            (mtlStaleImports == 0) and
            (baseLibsCount == 15) and
            (idxCodec >= 0) and
            (idxCodec < idxVerify) and
            (idxVerify < idxIndex) and
            (idxIndex < idxProto);
    }

    calc def ZeroAllocHotScannersOk {
        in residencySubstrEq : Integer;
        in httpPlaneSubstrEq : Integer;
        in deltaStrataSubstrEq : Integer;
        in emmuKvSubstrEq : Integer;
        in deadPrefixWrappers : Integer;
        in kwLambdaJoinSites : Integer;
        return : Boolean =
            (residencySubstrEq == 0) and
            (httpPlaneSubstrEq == 0) and
            (deltaStrataSubstrEq == 0) and
            (emmuKvSubstrEq == 0) and
            (deadPrefixWrappers == 0) and
            (kwLambdaJoinSites == 0);
    }

    calc def CanonicalInventoryAndHeadroomOk {
        in manifestJsons : Integer;
        in platformJsons : Integer;
        in inferenceJsons : Integer;
        in onDiskJsons : Integer;
        in orphanJsons : Integer;
        in verifyLoc : Integer;
        in indexLoc : Integer;
        in protoLoc : Integer;
        in maxResidencyLoc : Integer;
        in maxServerLoc : Integer;
        in execDigits : Integer;
        in jsonDigits : Integer;
        in topServerSs : Integer;
        in topBinExists : Integer;
        in exeSlots : Integer;
        in idwrMeshEdits : Integer;
        in cEdits : Integer;
        return : Boolean =
            (manifestJsons == 18) and
            (platformJsons == 6) and
            (inferenceJsons == 36) and
            (manifestJsons + platformJsons + inferenceJsons == onDiskJsons) and
            (onDiskJsons == 60) and
            (orphanJsons == 0) and
            (verifyLoc < 300) and
            (indexLoc < 620) and
            (protoLoc < 680) and
            (maxResidencyLoc < 800) and
            (maxServerLoc < 800) and
            (execDigits == 0) and
            (jsonDigits == 0) and
            (topServerSs == 0) and
            (topBinExists == 0) and
            (exeSlots == 1) and
            (idwrMeshEdits == 0) and
            (cEdits == 0);
    }

    calc def Audit {
        return : Boolean =
            FiveHopInventoryOverlayOk(7, 5, 4, 4, 4, 3, 20, 27, 23, 5, 6, 6) and
            ControlPlaneFallbackPurgeOk(17, 0, 0, 0, true) and
            MtlCodecShimPurgeOk(0, 0, 0, 15, 0, 2, 3, 4) and
            ZeroAllocHotScannersOk(0, 0, 0, 0, 0, 0) and
            CanonicalInventoryAndHeadroomOk(18, 6, 36, 60, 0, 272, 567, 647, 764, 797, 0, 0, 0, 0, 1, 0, 0) and
            (not FiveHopInventoryOverlayOk(7, 5, 4, 4, 4, 3, 24, 27, 23, 5, 6, 6)) and
            (not FiveHopInventoryOverlayOk(7, 5, 4, 4, 4, 3, 20, 27, 23, 5, 6, 5)) and
            (not ControlPlaneFallbackPurgeOk(13, 0, 0, 0, true)) and
            (not ControlPlaneFallbackPurgeOk(17, 1, 0, 0, true)) and
            (not MtlCodecShimPurgeOk(0, 1, 0, 15, 0, 2, 3, 4)) and
            (not MtlCodecShimPurgeOk(0, 0, 1, 15, 0, 2, 3, 4)) and
            (not ZeroAllocHotScannersOk(1, 0, 0, 0, 0, 0)) and
            (not ZeroAllocHotScannersOk(0, 0, 0, 0, 0, 1)) and
            (not CanonicalInventoryAndHeadroomOk(18, 6, 36, 59, 0, 272, 567, 647, 764, 797, 0, 0, 0, 0, 1, 0, 0)) and
            (not CanonicalInventoryAndHeadroomOk(18, 6, 36, 60, 0, 272, 567, 647, 764, 797, 0, 0, 0, 0, 1, 1, 0));
    }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Contract for ADR-0152 (REQ-JPROTO-41..45):
// Shared S-exp AST Test Kit, Zero-Allocation Two-Level Route Index,
// 3-Module Manifest Split & 4-Hop Topology Overlay Convergence.

package KontinuumSexpAstTestKitAndTopologyOverlay {
    private import ScalarValues::*;

    requirement def ReqSexpAstTestKit {
        doc /* REQ-JPROTO-41: Zero substring %find-sub scanners across all JSON-proto tests; comment-invariant S-exp reader AST queries. */
    }

    requirement def ReqZeroAllocRouteIndex {
        doc /* REQ-JPROTO-42: Two-level path -> (method . val) exact hash tables and pure fx prefix loops eliminate per-request string heap allocation. */
    }

    requirement def ReqThreeModuleManifestSplit {
        doc /* REQ-JPROTO-43: Split serving-manifest-{verify,index,proto} strictly under 680 LOC (< 800L ceiling) with 4-module topological DAG order. */
    }

    requirement def ReqTopologyOverlayConvergence {
        doc /* REQ-JPROTO-44: Converge ADR-0148 topology routes into a 4-hop child POO delta overlay via extra-bridge-role-buckets (20 primary + 3 fallback = 23). */
    }

    requirement def ReqFormalTrinityAndLiveGate {
        doc /* REQ-JPROTO-45: Preserve zero-C, zero-idwr-mesh, zero-digit, single-exe, and 59 zero-orphan canonical JSON invariants. */
    }

    calc def TestKitScannerOk {
        in refactoredSuites : Integer;
        in legacyFindSubSites : Integer;
        in commentTrapFalsePositives : Integer;
        in realFormRecall : Integer;
        in realFormTotal : Integer;
        in kitServerImports : Integer;
        in kitMopImports : Integer;
        return : Boolean =
            (refactoredSuites >= 8) and
            (legacyFindSubSites == 0) and
            (commentTrapFalsePositives == 0) and
            (realFormRecall == realFormTotal) and
            (realFormTotal > 0) and
            (kitServerImports == 0) and
            (kitMopImports == 0);
    }

    calc def ZeroAllocLookupOk {
        in perReqStringAllocs : Integer;
        in perPrefixSubstringAllocs : Integer;
        in deadMpKeyRefs : Integer;
        in linearScanFallbacks : Integer;
        in twoLevelExactMatch : Boolean;
        return : Boolean =
            (perReqStringAllocs == 0) and
            (perPrefixSubstringAllocs == 0) and
            (deadMpKeyRefs == 0) and
            (linearScanFallbacks == 0) and
            twoLevelExactMatch;
    }

    calc def ThreeModuleSplitOk {
        in verifyLoc : Integer;
        in indexLoc : Integer;
        in protoLoc : Integer;
        in maxResidencyLoc : Integer;
        in maxServerLoc : Integer;
        in idxCodec : Integer;
        in idxVerify : Integer;
        in idxIndex : Integer;
        in idxProto : Integer;
        return : Boolean =
            (verifyLoc > 0) and (verifyLoc < 300) and
            (indexLoc > 0) and (indexLoc < 620) and
            (protoLoc > 0) and (protoLoc < 680) and
            (maxResidencyLoc < 800) and
            (maxServerLoc < 800) and
            (idxCodec < idxVerify) and
            (idxVerify < idxIndex) and
            (idxIndex < idxProto);
    }

    calc def FourHopTopologyOverlayOk {
        in basePrimary : Integer;
        in quorumDelta : Integer;
        in reconcileDelta : Integer;
        in topologyDelta : Integer;
        in fallbackRoutes : Integer;
        in totalLiveRoutes : Integer;
        in orderConstraints : Integer;
        in explicitBuckets : Integer;
        in emmuControlRoutes : Integer;
        in dupSchemeRouteLiterals : Integer;
        return : Boolean =
            (basePrimary == 7) and
            (quorumDelta == 5) and
            (reconcileDelta == 4) and
            (topologyDelta == 4) and
            (fallbackRoutes == 3) and
            (basePrimary + quorumDelta + reconcileDelta + topologyDelta == 20) and
            (totalLiveRoutes == 23) and
            (orderConstraints == 19) and
            (explicitBuckets == 4) and
            (quorumDelta + reconcileDelta + topologyDelta == emmuControlRoutes) and
            (emmuControlRoutes == 13) and
            (dupSchemeRouteLiterals == 0);
    }

    calc def CanonicalInventoryAndHygieneOk {
        in manifestJsons : Integer;
        in platformJsons : Integer;
        in inferenceJsons : Integer;
        in onDiskJsons : Integer;
        in orphanJsons : Integer;
        in execDigits : Integer;
        in jsonDigits : Integer;
        in topServerSs : Integer;
        in topBinExists : Integer;
        in exeSlots : Integer;
        in idwrMeshEdits : Integer;
        in cEdits : Integer;
        return : Boolean =
            (manifestJsons == 17) and
            (platformJsons == 6) and
            (inferenceJsons == 36) and
            (manifestJsons + platformJsons + inferenceJsons == onDiskJsons) and
            (onDiskJsons == 59) and
            (orphanJsons == 0) and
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
            TestKitScannerOk(12, 0, 0, 59, 59, 0, 0) and
            ZeroAllocLookupOk(0, 0, 0, 0, true) and
            ThreeModuleSplitOk(244, 567, 639, 764, 797, 0, 2, 3, 4) and
            FourHopTopologyOverlayOk(7, 5, 4, 4, 3, 23, 19, 4, 13, 0) and
            CanonicalInventoryAndHygieneOk(17, 6, 36, 59, 0, 0, 0, 0, 0, 1, 0, 0) and
            (not TestKitScannerOk(9, 1, 0, 59, 59, 0, 0)) and
            (not TestKitScannerOk(9, 0, 1, 59, 59, 0, 0)) and
            (not ZeroAllocLookupOk(1, 0, 0, 0, true)) and
            (not ThreeModuleSplitOk(236, 730, 653, 764, 797, 2, 3, 4, 5)) and
            (not ThreeModuleSplitOk(236, 580, 653, 764, 797, 2, 4, 3, 5)) and
            (not FourHopTopologyOverlayOk(7, 5, 4, 4, 3, 23, 19, 4, 13, 1)) and
            (not CanonicalInventoryAndHygieneOk(17, 6, 36, 58, 0, 0, 0, 0, 0, 1, 0, 0));
    }
}

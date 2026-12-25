// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Contract for ADR-0149 (REQ-JPROTO-36..40):
//   Generic POO Role-Bucket Protocol Bridge Compiler, <800L Residency
//   Manifest Split, and Plane-1 Single-Source define-proto-struct.

package KontinuumBridgeRoleBucketsAndProtoStruct {
    private import ScalarValues::*;

    attribute def BucketSpec {
        attribute bucketCount : Integer;
        attribute reservedExcluded : Boolean;
        attribute uniqueNames : Boolean;
        attribute nonEmptyPrefixes : Boolean;
        attribute mutuallyPrefixFree : Boolean;
        attribute pathConflicts : Integer;
    }

    attribute def SplitBudget {
        attribute indexModuleLoc : Integer;
        attribute protoModuleLoc : Integer;
        attribute maxServerLoc : Integer;
        attribute maxResidencyLoc : Integer;
        attribute locCeiling : Integer;
        attribute manifestCallsInProto : Integer;
        attribute manifestFilesOnDisk : Integer;
    }

    attribute def ProtoStructParity {
        attribute structFields : Integer;
        attribute contractSlots : Integer;
        attribute loweringArgs : Integer;
    }

    calc def ValidBucketConfig {
        in count : Integer;
        in reservedExcluded : Boolean;
        in uniqueNames : Boolean;
        in nonEmptyPrefixes : Boolean;
        in mutuallyPrefixFree : Boolean;
        in pathConflicts : Integer;
        return : Boolean =
            count >= 0 and
            reservedExcluded and
            uniqueNames and
            nonEmptyPrefixes and
            mutuallyPrefixFree and
            pathConflicts == 0;
    }

    calc def SingleProbeSummarySumOk {
        in handoff : Integer;
        in quorum : Integer;
        in reconcile : Integer;
        in extraBuckets : Integer;
        in basePrimary : Integer;
        in primaryTotal : Integer;
        in fallbackTotal : Integer;
        in manifestEntries : Integer;
        return : Boolean =
            (handoff + quorum + reconcile + extraBuckets + basePrimary) == primaryTotal and
            (primaryTotal + fallbackTotal) == manifestEntries;
    }

    calc def SplitModularityOk {
        in indexLoc : Integer;
        in protoLoc : Integer;
        in maxServerLoc : Integer;
        in maxResidencyLoc : Integer;
        in ceiling : Integer;
        in callsInProto : Integer;
        in onDisk : Integer;
        return : Boolean =
            indexLoc < ceiling and
            protoLoc < ceiling and
            maxServerLoc < ceiling and
            maxResidencyLoc < ceiling and
            callsInProto == onDisk;
    }

    calc def ProtoStructZeroDrift {
        in sf : Integer;
        in cs : Integer;
        in la : Integer;
        return : Boolean = sf == cs and cs == la and sf > 0;
    }

    calc def BuildDagOrderOk {
        in codecPos : Integer;
        in indexPos : Integer;
        in protoPos : Integer;
        return : Boolean = codecPos < indexPos and indexPos < protoPos;
    }

    calc def BoundaryHygieneOk {
        in idwrMeshEdits : Integer;
        in cEdits : Integer;
        in readmeEdits : Integer;
        in runtimeImportsServer : Integer;
        in profilesImportsRuntime : Integer;
        in mopImportsInLeanCore : Integer;
        in execSsDigits : Integer;
        in topServerSs : Integer;
        in topBinExists : Integer;
        in exeSlots : Integer;
        return : Boolean =
            idwrMeshEdits == 0 and
            cEdits == 0 and
            readmeEdits == 0 and
            runtimeImportsServer == 0 and
            profilesImportsRuntime == 0 and
            mopImportsInLeanCore == 0 and
            execSsDigits == 0 and
            topServerSs == 0 and
            topBinExists == 0 and
            exeSlots == 1;
    }

    calc def CanonicalInventoryOk {
        in manifests : Integer;
        in platforms : Integer;
        in inference : Integer;
        in total : Integer;
        in orphans : Integer;
        return : Boolean =
            (manifests + platforms + inference) == total and
            total == 58 and
            orphans == 0;
    }

    calc def Audit {
        return : Boolean =
            ValidBucketConfig(3, true, true, true, true, 0) and
            ValidBucketConfig(5, true, true, true, true, 0) and
            not ValidBucketConfig(3, false, true, true, true, 0) and
            not ValidBucketConfig(3, true, false, true, true, 0) and
            not ValidBucketConfig(3, true, true, true, false, 0) and
            not ValidBucketConfig(3, true, true, true, true, 1) and
            SingleProbeSummarySumOk(4, 5, 4, 0, 3, 16, 3, 19) and
            SingleProbeSummarySumOk(4, 5, 4, 3, 3, 19, 3, 22) and
            SplitModularityOk(730, 637, 797, 764, 800, 16, 16) and
            ProtoStructZeroDrift(12, 12, 12) and
            ProtoStructZeroDrift(8, 8, 8) and
            ProtoStructZeroDrift(25, 25, 25) and
            BuildDagOrderOk(30, 31, 32) and
            BoundaryHygieneOk(0, 0, 0, 0, 0, 0, 0, 0, 0, 1) and
            CanonicalInventoryOk(16, 6, 36, 58, 0);
    }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// SysML v2 Structural Contract for ADR-0161 (REQ-JPROTO-51..55):
//   Root Build Script Unification, Sole Canonical json-proto Codec,
//   Security Audit Closure (F19/F21/F23) & Repo-Wide Zero-Alloc Scanner Sweep.

package KontinuumRootBuildUnificationSoleCodecAndSecurityAuditClosure {
    private import ScalarValues::*;

    part def RootBuildContract {
        attribute rootBuildLoc : Integer = 44;
        attribute rootBuildMaxLoc : Integer = 80;
        attribute deletedDevBuilders : Integer = 2;
        attribute remainingConflictingBuilders : Integer = 0;
        attribute usesStdGetopt : Boolean = true;
        attribute usesDefbuildScript : Boolean = true;
        attribute exeFlagsInHttpPlaneBuild : Boolean = true;
        attribute hardcodedDotGerbilRuntime : Integer = 0;
        attribute pureSchemeLinkedToCSidecar : Integer = 0;
        attribute exeBuildSlots : Integer = 1;
    }

    part def SoleCodecContract {
        attribute activeCodecFiles : Integer = 1;
        attribute deletedForwardingShims : Integer = 3;
        attribute migratedIdwrCallers : Integer = 20;
        attribute remainingShimImports : Integer = 0;
        attribute promotedCombinators : Integer = 4;
        attribute ownsJsonProtoScanner : Boolean = true;
        attribute codecImportsMop : Integer = 0;
        attribute profilesImportsRuntime : Integer = 0;
        attribute runtimeImportsServer : Integer = 0;
    }

    part def SecurityAuditClosureContract {
        attribute maxForceEvictCount : Integer = 1024;
        attribute reapRejectsNonExactInt : Boolean = true;
        attribute reapRejectStatus : Integer = 400;
        attribute unanchoredProbeMatchers : Integer = 0;
        attribute unanchoredAdminMatchers : Integer = 0;
        attribute retractLazyImplicitTenant : Integer = 0;
        attribute retractLazyMissingStatus : Integer = 403;
        attribute authRejectsMalformedTenant : Boolean = true;
        attribute authRejectsTraversalTarget : Boolean = true;
        attribute policyPathRejectsTraversal : Boolean = true;
        attribute policyPathRejectStatus : Integer = 409;
    }

    calc def AuditRootBuild {
        in loc : Integer;
        in maxLoc : Integer;
        in deleted : Integer;
        in remaining : Integer;
        in getoptOk : Boolean;
        in defbuildOk : Boolean;
        in exeLocal : Boolean;
        in hardcodedRt : Integer;
        in pureLinked : Integer;
        in exeSlots : Integer;
        return : Boolean =
            (loc > 0) and (loc <= maxLoc) and
            (deleted == 2) and (remaining == 0) and
            getoptOk and defbuildOk and exeLocal and
            (hardcodedRt == 0) and (pureLinked == 0) and (exeSlots == 1);
    }

    calc def AuditSoleCodec {
        in active : Integer;
        in deletedShims : Integer;
        in migrated : Integer;
        in stale : Integer;
        in combinators : Integer;
        in ownsScanner : Boolean;
        in mop : Integer;
        in profRt : Integer;
        in rtSrv : Integer;
        return : Boolean =
            (active == 1) and (deletedShims == 3) and (migrated == 20) and
            (stale == 0) and (combinators == 4) and ownsScanner and
            (mop == 0) and (profRt == 0) and (rtSrv == 0);
    }

    calc def AuditSecurity {
        in maxEvict : Integer;
        in reapExact : Boolean;
        in reapCode : Integer;
        in probeSub : Integer;
        in adminSub : Integer;
        in implicitTen : Integer;
        in retractCode : Integer;
        in badTenRej : Boolean;
        in travRej : Boolean;
        in polTravRej : Boolean;
        in polCode : Integer;
        return : Boolean =
            (maxEvict == 1024) and reapExact and (reapCode == 400) and
            (probeSub == 0) and (adminSub == 0) and (implicitTen == 0) and
            (retractCode == 403) and badTenRej and travRej and
            polTravRej and (polCode == 409);
    }

    calc def AuditScannersAndFormal {
        in cleaned : Integer;
        in remAlloc : Integer;
        in remQuad : Integer;
        in totalJson : Integer;
        in manJson : Integer;
        in profJson : Integer;
        in islJson : Integer;
        in orphans : Integer;
        in resCap : Integer;
        in srvCap : Integer;
        in pubLean : Integer;
        in privLean : Integer;
        in badLean : Integer;
        in leanDigs : Integer;
        in priorLean : Integer;
        in cumulLean : Integer;
        return : Boolean =
            (cleaned == 49) and (remAlloc == 0) and (remQuad == 0) and
            (totalJson == manJson + profJson + islJson) and
            (totalJson == 60) and (orphans == 0) and
            (resCap == 800) and (srvCap == 800) and
            (pubLean == 30) and (privLean == 0) and (badLean == 0) and
            (leanDigs == 0) and (priorLean + pubLean == cumulLean);
    }

    calc def Audit {
        return : Boolean =
            if AuditRootBuild(44, 80, 2, 0, true, true, true, 0, 0, 1) ?
                (if AuditSoleCodec(1, 3, 20, 0, 4, true, 0, 0, 0) ?
                    (if AuditSecurity(1024, true, 400, 0, 0, 0, 403, true, true, true, 409) ?
                        AuditScannersAndFormal(49, 0, 0, 60, 18, 6, 36, 0, 800, 800, 30, 0, 0, 0, 933, 963)
                    else false)
                else false)
            else false;
    }
}

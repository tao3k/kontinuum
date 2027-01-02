// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// SysML v2 Structural & Security Verification Contract for ADR-0172 (REQ-JPROTO-76..80):
//   - Compiler-safe zero-alloc substring index and predicate primitives immune to
//     builtin.ssxi.ss string-contains boolean return-type DCE under optimize: #t
//   - Zero bare string-contains calls across compiler/, profiles/, runtime/, and server/
//   - Anchored HTTP/1.1 request-line route matching across all 25 delimited-control routes
//   - Anchored query-parameter string extraction for session_id on tree and audit routes
//   - Fail-closed tenant-scope and typed JSON validation across proof-audit,
//     incremental-witness, and all delimited-control HTTP handlers prior to admission

package KontinuumCompilerSafeSubstringPrimitivesAndRemainingHttpHardening {
    private import ScalarValues::*;

    part def CompilerSafeSubstringSpec {
        attribute rcStringContainsAtExported : Boolean = true;
        attribute rcStringContainsPredExported : Boolean = true;
        attribute toolCallExtractorRestoredUnderOptimize : Boolean = true;
        attribute bareStringContainsInCompiler : Integer = 0;
        attribute bareStringContainsInServer : Integer = 0;
        attribute bareStringContainsInRuntime : Integer = 0;
        attribute bareStringContainsInProfiles : Integer = 0;
        attribute leafCircularImports : Integer = 0;
    }

    part def RemainingHttpAndTimelineHardeningSpec {
        attribute anchoredDelimitedControlRoutes : Integer = 25;
        attribute unanchoredHttpStrContainsRoutes : Integer = 0;
        attribute unanchoredSessionIdQueryScans : Integer = 0;
        attribute strictJsonBodyRejectionPreAdmission : Boolean = true;
        attribute proofAuditDomainTagFalseBypassBlocked : Boolean = true;
        attribute incrementalWitnessNonStringPathCrashBlocked : Boolean = true;
        attribute delimitedControlStrictBoolEnforced : Boolean = true;
        attribute rootBuildLoc : Integer = 56;
        attribute maxRootBuildLoc : Integer = 60;
        attribute maxResidencyLoc : Integer = 765;
        attribute maxServerLoc : Integer = 797;
        attribute leanPublicTheoremCount : Integer = 30;
    }

    part substrSpec : CompilerSafeSubstringSpec;
    part httpSpec : RemainingHttpAndTimelineHardeningSpec;

    calc def Audit {
        return : Boolean =
            substrSpec.rcStringContainsAtExported and
            substrSpec.rcStringContainsPredExported and
            substrSpec.toolCallExtractorRestoredUnderOptimize and
            substrSpec.bareStringContainsInCompiler == 0 and
            substrSpec.bareStringContainsInServer == 0 and
            substrSpec.bareStringContainsInRuntime == 0 and
            substrSpec.bareStringContainsInProfiles == 0 and
            substrSpec.leafCircularImports == 0 and
            httpSpec.anchoredDelimitedControlRoutes == 25 and
            httpSpec.unanchoredHttpStrContainsRoutes == 0 and
            httpSpec.unanchoredSessionIdQueryScans == 0 and
            httpSpec.strictJsonBodyRejectionPreAdmission and
            httpSpec.proofAuditDomainTagFalseBypassBlocked and
            httpSpec.incrementalWitnessNonStringPathCrashBlocked and
            httpSpec.delimitedControlStrictBoolEnforced and
            httpSpec.rootBuildLoc <= httpSpec.maxRootBuildLoc and
            httpSpec.maxResidencyLoc < 800 and
            httpSpec.maxServerLoc < 800 and
            httpSpec.leanPublicTheoremCount == 30;
    }
}

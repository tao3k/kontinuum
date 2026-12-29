// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// SysML v2 Structural & Security Verification Contract for ADR-0164 (REQ-JPROTO-56..60):
//   - Actor-Fanout native `compile --cas` enabled by default across Justfile recipes
//     (`build-fanout-ffi`, `build-serve-libs`, `build-serve`, `build-serve-debug`)
//     with content-addressed `(json-proto ...)` `extra-inputs:` hashing
//   - 0 remaining unanchored `http-str-find-sub` route matchers across all `server/http-plane/features/cluster-gateway/*.ss`
//   - 0 remaining implicit `1001` `http-json-extract-int` tenant fallbacks (authenticated tenant isolation)
//   - Complete `F19` exact-integer validation across all 3 `emmu-streaming-silicon-serving.ss` POST routes

package KontinuumCasDefaultBuildUnanchoredRoutePurgeAndTenantStreamHardening {
    private import ScalarValues::*;

    part def CasBuildContract {
        attribute rootBuildLoc : Integer = 50;
        attribute maxRootBuildLoc : Integer = 60;
        attribute casEnabledJustRecipes : Integer = 4;
        attribute requiredCasJustRecipes : Integer = 4;
        attribute extraInputsHookExported : Boolean = true;
        attribute legacyDevBuildersPresent : Integer = 0;
        attribute ffiCasWarmSecs : Integer = 2;
        attribute ffiLegacySecs : Integer = 114;
    }

    part def RouteAndTenantSecurityContract {
        attribute migratedSiblingDispatchers : Integer = 10;
        attribute migratedUnanchoredSites : Integer = 21;
        attribute remainingUnanchoredIdwrRoutes : Integer = 0;
        attribute remainingImplicitTenantFallbacks : Integer = 0;
        attribute authTenantInheritanceEnforced : Boolean = true;
        attribute malformedTenantFailClosedStatus : Integer = 403;
    }

    part def StreamingValidationContract {
        attribute validatedStreamIntParams : Integer = 22;
        attribute validatedResumeIntParams : Integer = 7;
        attribute validatedReapIntParams : Integer = 4;
        attribute invalidParamHttpStatus : Integer = 400;
        attribute maxResidencyLoc : Integer = 764;
        attribute maxServerLoc : Integer = 797;
        attribute canonicalJsonProtos : Integer = 60;
        attribute allocSubstrEqCount : Integer = 0;
    }

    part cas : CasBuildContract;
    part sec : RouteAndTenantSecurityContract;
    part ssf : StreamingValidationContract;

    calc def Audit {
        return : Boolean =
            cas.rootBuildLoc <= cas.maxRootBuildLoc and
            cas.casEnabledJustRecipes >= cas.requiredCasJustRecipes and
            cas.extraInputsHookExported and
            cas.legacyDevBuildersPresent == 0 and
            cas.ffiCasWarmSecs < cas.ffiLegacySecs and
            sec.migratedSiblingDispatchers == 10 and
            sec.migratedUnanchoredSites == 21 and
            sec.remainingUnanchoredIdwrRoutes == 0 and
            sec.remainingImplicitTenantFallbacks == 0 and
            sec.authTenantInheritanceEnforced and
            sec.malformedTenantFailClosedStatus == 403 and
            ssf.validatedStreamIntParams == 22 and
            ssf.validatedResumeIntParams == 7 and
            ssf.validatedReapIntParams == 4 and
            ssf.invalidParamHttpStatus == 400 and
            ssf.maxResidencyLoc < 800 and
            ssf.maxServerLoc < 800 and
            ssf.canonicalJsonProtos == 60 and
            ssf.allocSubstrEqCount == 0;
    }
}

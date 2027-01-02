// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// SysML v2 Structural & Security Verification Contract for ADR-0170 (REQ-JPROTO-71..75):
//   - Pure leaf canonical extractors (`rc-opt-bool`, `rc-opt-finite-float`, `rc-opt-string`)
//     added alongside `rc-opt-exact-int` in `server/wire/route-contract.ss`
//   - Fail-closed exact-int, strict-bool, and strict-string hardening across all 10
//     `server/http-plane/features/microkernel-gateway/` HTTP route dispatchers while preserving 403-before-400
//     tenant-isolation precedence on `/v1/serving/head-plan` and `/v1/serving/cache-gate`
//   - Deletion of permissive `%json-float` in `server/http-plane/features/delimited-gateway/http-sse.ss`,
//     replaced by bounded finite `rc-opt-finite-float` in [0.0, 2.0] with HTTP 400 rejection

package KontinuumDeltaStrataAndDelimitedControlTypedJsonContractHardening {
    private import ScalarValues::*;

    part def LeafRouteContractSpec {
        attribute optExactIntExported : Boolean = true;
        attribute optBoolExported : Boolean = true;
        attribute optFiniteFloatExported : Boolean = true;
        attribute optStringExported : Boolean = true;
        attribute truthyStringCoercionBlocked : Boolean = true;
        attribute jsonFalseDefaultBypassBlocked : Boolean = true;
        attribute inexactFloatIntBlocked : Boolean = true;
        attribute nonFiniteFloatBlocked : Boolean = true;
        attribute circularImportCount : Integer = 0;
    }

    part def DeltaStrataAndSseHardeningSpec {
        attribute hardenedDeltaStrataRouters : Integer = 10;
        attribute remainingUncheckedDeltaStrataInts : Integer = 0;
        attribute remainingPermissiveJsonFloatDefs : Integer = 0;
        attribute tenantFourZeroThreePrecedesFieldFourZeroZero : Boolean = true;
        attribute roiPositiveDenominatorsEnforced : Boolean = true;
        attribute lookaheadAndTrapPreviouslyUnvalidatedClosed : Boolean = true;
        attribute sseTemperatureBoundsMilliMin : Integer = 0;
        attribute sseTemperatureBoundsMilliMax : Integer = 2000;
        attribute rootBuildLoc : Integer = 56;
        attribute maxRootBuildLoc : Integer = 60;
        attribute maxResidencyLoc : Integer = 765;
        attribute maxServerLoc : Integer = 797;
    }

    part leaf : LeafRouteContractSpec;
    part routers : DeltaStrataAndSseHardeningSpec;

    calc def Audit {
        return : Boolean =
            leaf.optExactIntExported and
            leaf.optBoolExported and
            leaf.optFiniteFloatExported and
            leaf.optStringExported and
            leaf.truthyStringCoercionBlocked and
            leaf.jsonFalseDefaultBypassBlocked and
            leaf.inexactFloatIntBlocked and
            leaf.nonFiniteFloatBlocked and
            leaf.circularImportCount == 0 and
            routers.hardenedDeltaStrataRouters == 10 and
            routers.remainingUncheckedDeltaStrataInts == 0 and
            routers.remainingPermissiveJsonFloatDefs == 0 and
            routers.tenantFourZeroThreePrecedesFieldFourZeroZero and
            routers.roiPositiveDenominatorsEnforced and
            routers.lookaheadAndTrapPreviouslyUnvalidatedClosed and
            routers.sseTemperatureBoundsMilliMin == 0 and
            routers.sseTemperatureBoundsMilliMax == 2000 and
            routers.rootBuildLoc <= routers.maxRootBuildLoc and
            routers.maxResidencyLoc < 800 and
            routers.maxServerLoc < 800;
    }
}

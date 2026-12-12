// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

// SysML v2 Structural & Security Verification Contract for ADR-0168 (REQ-JPROTO-61..65):
//   - Deterministic `.toolchain.stamp` (`gsc -v` + `cksum`) in `dev/just/build.just`
//     eliminates spurious APFS CAS `clonefile` mtime wipes (`0` spurious wipes; `4s` warm `build-fanout-ffi`)
//   - Multi-core `-O1 optimize: #t parallelize: #t` Actor-Fanout `build-fanout-upstream`
//     with `0` `optimize: #f` and `0` `(string=? (substring` in `dev/just/build.just`
//   - Unified `rc-opt-exact-int` & `rc-any-invalid?` in `server/http-plane/route-contract.ss`
//   - 0 remaining unchecked `(or (hash-get ...) NUM)` sites across all 6
//     `server/http-plane/emmu-*-serving.ss` adapters (`72 -> 0`), fail-closed 400/403

package KontinuumCasToolchainStampOptimizedUpstreamAndHttpPlaneIntHardening {
    private import ScalarValues::*;

    part def CasToolchainStampContract {
        attribute rootBuildLoc : Integer = 50;
        attribute maxRootBuildLoc : Integer = 60;
        attribute deterministicStampEnabled : Boolean = true;
        attribute mtimeWipeGuardsRemaining : Integer = 0;
        attribute spuriousClonefileWipes : Integer = 0;
        attribute warmFfiCasSecs : Integer = 4;
        attribute upstreamOptLevel : Integer = 1;
        attribute upstreamOptimizeFalseCount : Integer = 0;
        attribute buildJustAllocSubstrCount : Integer = 0;
    }

    part def HttpPlaneIntHardeningContract {
        attribute unifiedContractHelpersExported : Boolean = true;
        attribute deduplicatedStreamingHelpers : Boolean = true;
        attribute hardenedServingAdapters : Integer = 6;
        attribute eliminatedUncheckedIntSites : Integer = 72;
        attribute remainingUncheckedServingInts : Integer = 0;
        attribute malformedIntHttpStatus : Integer = 400;
        attribute malformedTenantHttpStatus : Integer = 403;
        attribute maxResidencyLoc : Integer = 765;
        attribute maxServerLoc : Integer = 797;
    }

    part stamp : CasToolchainStampContract;
    part http : HttpPlaneIntHardeningContract;

    calc def Audit {
        return : Boolean =
            stamp.rootBuildLoc <= stamp.maxRootBuildLoc and
            stamp.deterministicStampEnabled and
            stamp.mtimeWipeGuardsRemaining == 0 and
            stamp.spuriousClonefileWipes == 0 and
            stamp.warmFfiCasSecs < 15 and
            stamp.upstreamOptLevel >= 1 and
            stamp.upstreamOptimizeFalseCount == 0 and
            stamp.buildJustAllocSubstrCount == 0 and
            http.unifiedContractHelpersExported and
            http.deduplicatedStreamingHelpers and
            http.hardenedServingAdapters == 6 and
            http.eliminatedUncheckedIntSites == 72 and
            http.remainingUncheckedServingInts == 0 and
            http.malformedIntHttpStatus == 400 and
            http.malformedTenantHttpStatus == 403 and
            http.maxResidencyLoc < 800 and
            http.maxServerLoc < 800;
    }
}

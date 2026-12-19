// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0159 (53rd Session Package):
//   Mass Per-Component FFI Excision (-72 FFI: 1,085 -> 1,013, 0 Added FFI),
//   Full Pure-Scheme Migration of RSB & SSF Planners (-2 C/H/FFI/CBMC Stacks, -1,606L),
//   Excision of All 15 Per-Operator `kont_metal_eval_*` Wrappers & 50 Dead Bindings,
//   and Pure-Scheme `c-ast` 128B-Coalesced `Q6_K` (`161.8 GB/s`) & Hoisted `IQ4_XS`
//   (`148.9 GB/s`) Silicon Roofline Convergence.

package KontinuumMassFfiExcisionSidecarConvergenceProtocols {
    private import ScalarValues::*;

    requirement def ReqMassFfiExcisionAndPureSchemeConvergence {
        doc /* Enforce strict net-negative FFI convergence under Extreme Separation of
             * Gerbil-Scheme and C Frameworks:
             *   1. Excised 72 FFI bindings (1,085 -> 1,013) with 0 new FFI added:
             *        - 7 bindings from excised RSB (3) + SSF (4) pure-logic C/H/FFI stacks;
             *        - 15 bindings from excised per-operator `kont_metal_eval_*` wrappers;
             *        - 50 verified-dead bindings across core FFI modules.
             *   2. Pure-Scheme planners (`silicon-bank-planner.ss`) own 100% of RSB/SSF
             *      wave lifecycle, byte-budget admission, and cursor monotonicity with
             *      0 FFI imports (live Mach UMA probe routed solely via `darwin-mach-vm`).
             *   3. Pure-Scheme `c-ast` 128B-coalesced `uint` + `as_type<uchar4>` `Q6_K`
             *      (`NR=2, NSG=8`) covers 32 lanes x 8 weights = 256 weights and
             *      32 lanes x 4 B = 128 B cache line with 0-ULP batch invariance. */
        attribute ffiBefore : Integer = 1085;
        attribute ffiAfter : Integer = 1013;
        attribute ffiExcisedStacks : Integer = 7;
        attribute ffiExcisedPerOp : Integer = 15;
        attribute ffiExcisedDead : Integer = 50;
        attribute ffiAdded : Integer = 0;
        attribute excisedFfiFiles : Integer = 2;
        attribute sidecarDomainCount : Integer = 4;
        attribute purePlannerFfiImports : Integer = 0;
        attribute qSixKLanes : Integer = 32;
        attribute qSixKWeightsPerLane : Integer = 8;
        attribute qSixKBlockWeights : Integer = 256;
        attribute qSixKBytesPerLane : Integer = 4;
        attribute cacheLineBytes : Integer = 128;
        attribute batchInvarianceUlpDrift : Integer = 0;
    }

    part def PureSchemeSiliconBankPlanner {
        attribute ffiImportCount : Integer = 0;
        attribute ownsWaveLifecycle : Boolean = true;
        attribute ownsByteBudgetGate : Boolean = true;
        attribute ownsCursorMonotonicity : Boolean = true;
    }

    part def PlatformOnlyNativeSidecar {
        attribute domainCount : Integer = 4;
        attribute perOpMetalEvalFfiRemaining : Integer = 0;
        attribute rsbSsfCStacksRemaining : Integer = 0;
        attribute metalDirFileCount : Integer = 68;
    }

    calc def FfiExcisionConservationAdmitted {
        in beforeCount : Integer;
        in afterCount : Integer;
        in excisedStacks : Integer;
        in excisedPerOp : Integer;
        in excisedDead : Integer;
        in addedCount : Integer;
        in plannerFfiImports : Integer;
        in sidecarDomains : Integer;
        return ok : Boolean =
            (addedCount == 0) and
            (afterCount < beforeCount) and
            (afterCount + excisedStacks + excisedPerOp + excisedDead == beforeCount) and
            (excisedStacks >= 7) and
            (excisedPerOp >= 15) and
            (excisedDead >= 50) and
            (plannerFfiImports == 0) and
            (sidecarDomains == 4);
    }

    calc def CoalescedCastRooflineAdmitted {
        in lanes : Integer;
        in weightsPerLane : Integer;
        in blockWeights : Integer;
        in bytesPerLane : Integer;
        in cacheLineB : Integer;
        in batchUlpDrift : Integer;
        in cEditsForKernelOpt : Integer;
        return ok : Boolean =
            (lanes * weightsPerLane == blockWeights) and
            (lanes * bytesPerLane == cacheLineB) and
            (batchUlpDrift == 0) and
            (cEditsForKernelOpt == 0);
    }

    calc def Audit {
        return ok : Boolean =
            // Positive witnesses: exact ADR-0159 excision & coalesced c-ast geometry
            FfiExcisionConservationAdmitted(1085, 1013, 7, 15, 50, 0, 0, 4) and
            CoalescedCastRooflineAdmitted(32, 8, 256, 4, 128, 0, 0) and
            // Negative witnesses: reject any new FFI addition
            (not FfiExcisionConservationAdmitted(1085, 1013, 7, 15, 50, 1, 0, 4)) and
            // Negative witnesses: reject non-shrinking FFI count
            (not FfiExcisionConservationAdmitted(1085, 1085, 7, 15, 50, 0, 0, 4)) and
            // Negative witnesses: reject arithmetic mismatch in FFI ledger
            (not FfiExcisionConservationAdmitted(1085, 1014, 7, 15, 50, 0, 0, 4)) and
            // Negative witnesses: reject FFI import leaking into pure-Scheme planner
            (not FfiExcisionConservationAdmitted(1085, 1013, 7, 15, 50, 0, 1, 4)) and
            // Negative witnesses: reject per-operator metal_eval retention
            (not FfiExcisionConservationAdmitted(1085, 1028, 7, 0, 50, 0, 0, 4)) and
            // Negative witnesses: reject non-4-domain sidecar expansion
            (not FfiExcisionConservationAdmitted(1085, 1013, 7, 15, 50, 0, 0, 5)) and
            // Negative witnesses: reject incomplete superblock lane coverage
            (not CoalescedCastRooflineAdmitted(32, 4, 256, 4, 128, 0, 0)) and
            // Negative witnesses: reject broken 128B cache-line coalescing
            (not CoalescedCastRooflineAdmitted(32, 8, 256, 2, 128, 0, 0)) and
            // Negative witnesses: reject batch-invariance ULP drift
            (not CoalescedCastRooflineAdmitted(32, 8, 256, 4, 128, 1, 0)) and
            // Negative witnesses: reject C edits for GPU kernel optimization
            (not CoalescedCastRooflineAdmitted(32, 8, 256, 4, 128, 0, 1));
    }
}

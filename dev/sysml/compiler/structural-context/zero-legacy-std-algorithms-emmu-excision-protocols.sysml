// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0184 (58th Session Package):
//   Wave-6 Complete Zero-Legacy EMMU C/FFI Eradication (-24 FFI: 662 -> 638,
//   csrc/ffi-emmu.ss 100% deleted) & Top-Level Yuanxu `Std.Algorithms` POO Plane
//   (+stratified-quant, +interval-pruner, +content-packstore, +residency-vm)
//   with Architectural Module-Boundary Non-Overlap (0 FFI in Std, 0 EMMU FFI overlap).

package ZeroLegacyStdAlgorithmsEmmuExcisionProtocols {
    private import ScalarValues::*;

    attribute def ExcisionAuditResult {
        attribute ffiBefore : Integer;
        attribute ffiExcised : Integer;
        attribute ffiAfter : Integer;
        attribute newFfiAdded : Integer;
        attribute stdFfiImports : Integer;
        attribute emmuFfiOverlaps : Integer;
        attribute deletedLegacyFiles : Integer;
        attribute purePrefixFiles : Integer;
        attribute stdPooFeatures : Integer;
        attribute restoreSyscalls : Integer;
    }

    calc def AuditModuleBoundaryExcision {
        in ffiBefore : Integer;
        in ffiExcised : Integer;
        in ffiAfter : Integer;
        in newFfiAdded : Integer;
        in stdFfiImports : Integer;
        in emmuFfiOverlaps : Integer;
        in deletedLegacyFiles : Integer;
        in purePrefixFiles : Integer;
        in stdPooFeatures : Integer;
        in restoreSyscalls : Integer;
        return ok : Boolean =
            (ffiAfter + ffiExcised == ffiBefore) and
            (ffiExcised > 0) and
            (newFfiAdded == 0) and
            (stdFfiImports == 0) and
            (emmuFfiOverlaps == 0) and
            (deletedLegacyFiles >= 16) and
            (purePrefixFiles == 0) and
            (stdPooFeatures >= 4) and
            (restoreSyscalls == 0);
    }

    part def StdPooAlgorithmsPlane {
        attribute stratifiedQuantModule : String = "std/algorithms/stratified-quant.ss";
        attribute intervalPrunerModule : String = "std/algorithms/interval-pruner.ss";
        attribute contentPackStoreModule : String = "std/algorithms/content-packstore.ss";
        attribute residencyVmModule : String = "std/algorithms/residency-vm.ss";
        attribute ffiImports : Integer = 0;
        attribute emmuFfiOverlaps : Integer = 0;
    }

    part def WaveSixExcisionVerificationSuite {
        part stdPlane : StdPooAlgorithmsPlane;

        calc def Audit {
            return passed : Boolean =
                // Positive witness: exact ADR-0184 Wave-6 complete EMMU FFI eradication (662 -> 638, -24 FFI, -16 files, 4 POO Std features)
                AuditModuleBoundaryExcision(662, 24, 638, 0, 0, 0, 16, 0, 4, 0) and
                // Negative witness 1: any new FFI added MUST fail closed
                not AuditModuleBoundaryExcision(662, 24, 638, 1, 0, 0, 16, 0, 4, 0) and
                // Negative witness 2: any C FFI import inside top-level Std plane MUST fail closed
                not AuditModuleBoundaryExcision(662, 24, 638, 0, 1, 0, 16, 0, 4, 0) and
                // Negative witness 3: any EMMU C FFI overlap MUST fail closed
                not AuditModuleBoundaryExcision(662, 24, 638, 0, 0, 1, 16, 0, 4, 0) and
                // Negative witness 4: any pure-* filename prefix MUST fail closed
                not AuditModuleBoundaryExcision(662, 24, 638, 0, 0, 0, 16, 1, 4, 0) and
                // Negative witness 5: non-zero hot restore syscalls MUST fail closed
                not AuditModuleBoundaryExcision(662, 24, 638, 0, 0, 0, 16, 0, 4, 1) and
                // Negative witness 6: FFI accounting mismatch MUST fail closed
                not AuditModuleBoundaryExcision(662, 24, 639, 0, 0, 0, 16, 0, 4, 0);
        }
    }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for Single-Stream
// Weight Reduction & Top-Level Yuanxu `Std.Algorithms` POO Convergence:
//   - Converges +suffix-automaton, +ngram-engram, and +latent-micro-propagator
//     into top-level `Std.Algorithms` (8 -> 11 zero-FFI POO engines).
//   - Eliminates per-wave thread spawns (persistent Actor: spawns <= 1/session),
//     per-node mid-layer row copies (zero-copy slice sketching), and per-step
//     scratch vector allocations on single-stream decode hotpaths.
//   - Excises `csrc/core/offheap_session_kdf.c` (-340L C) and `c-kont-oh-random-bytes`
//     (-1 FFI: 638 -> 637) using native Gerbil `:std/crypto/random`.

package StdAlgorithmsSingleStreamConvergence {
    private import ScalarValues::*;

    attribute def SingleStreamConvergenceAudit {
        attribute ffiBefore : Integer;
        attribute ffiExcised : Integer;
        attribute ffiAfter : Integer;
        attribute newFfiAdded : Integer;
        attribute stdFfiImports : Integer;
        attribute stdEngineCount : Integer;
        attribute perWaveThreadSpawns : Integer;
        attribute perWaveRowCopies : Integer;
        attribute dramBytesPerDraft : Integer;
        attribute bigramTableBytes : Integer;
        attribute excisedCFiles : Integer;
    }

    calc def AuditSingleStreamConvergence {
        in ffiBefore : Integer;
        in ffiExcised : Integer;
        in ffiAfter : Integer;
        in newFfiAdded : Integer;
        in stdFfiImports : Integer;
        in stdEngineCount : Integer;
        in perWaveThreadSpawns : Integer;
        in perWaveRowCopies : Integer;
        in dramBytesPerDraft : Integer;
        in bigramTableBytes : Integer;
        in excisedCFiles : Integer;
        return ok : Boolean =
            (ffiAfter + ffiExcised == ffiBefore) and
            (ffiExcised >= 1) and
            (newFfiAdded == 0) and
            (stdFfiImports == 0) and
            (stdEngineCount >= 11) and
            (perWaveThreadSpawns == 0) and
            (perWaveRowCopies == 0) and
            (dramBytesPerDraft == 0) and
            (bigramTableBytes <= 65536) and
            (excisedCFiles >= 1);
    }

    part def SingleStreamStdEngines {
        attribute suffixModule : String = "std/algorithms/suffix-automaton.ss";
        attribute engramModule : String = "std/algorithms/ngram-engram.ss";
        attribute latentModule : String = "std/algorithms/latent-micro-propagator.ss";
        attribute ffiImports : Integer = 0;
        attribute engineCount : Integer = 11;
    }

    part def SingleStreamConvergenceSuite {
        part engines : SingleStreamStdEngines;

        calc def Audit {
            return passed : Boolean =
                // Positive witness: 638 -> 637 (-1 FFI, -1 dead C file), 11 Std POO engines, 0 spawns/copies/DRAM
                AuditSingleStreamConvergence(638, 1, 637, 0, 0, 11, 0, 0, 0, 65536, 1) and
                // Negative witness 1: adding any new FFI MUST fail closed
                not AuditSingleStreamConvergence(638, 1, 637, 1, 0, 11, 0, 0, 0, 65536, 1) and
                // Negative witness 2: any C FFI import in Std MUST fail closed
                not AuditSingleStreamConvergence(638, 1, 637, 0, 1, 11, 0, 0, 0, 65536, 1) and
                // Negative witness 3: per-wave thread spawn regression MUST fail closed
                not AuditSingleStreamConvergence(638, 1, 637, 0, 0, 11, 1, 0, 0, 65536, 1) and
                // Negative witness 4: per-node mid-layer row copy regression MUST fail closed
                not AuditSingleStreamConvergence(638, 1, 637, 0, 0, 11, 0, 1, 0, 65536, 1) and
                // Negative witness 5: external DRAM traffic during L2 draft MUST fail closed
                not AuditSingleStreamConvergence(638, 1, 637, 0, 0, 11, 0, 0, 64, 65536, 1) and
                // Negative witness 6: FFI accounting mismatch MUST fail closed
                not AuditSingleStreamConvergence(638, 1, 638, 0, 0, 11, 0, 0, 0, 65536, 1);
        }
    }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0162 (54th Session Package):
//   Bulk Pure-Logic / Lazy-Expert / EMMU-Tree FFI Excision (-96 FFI: 964 -> 868;
//   cumulative -217 FFI / -20.0% from 1,085), Native `:std/crypto/digest`
//   HKDF-SHA256 & Split-Merkle, and Pure-Scheme C4 Lazy Overclock State-Machine.

package KontinuumLazyExpertTreeBulkFfiExcisionProtocols {
    private import ScalarValues::*;

    calc def BulkFfiWaveMonotoneOk {
        in beforeCount : Integer;
        in excisedCount : Integer;
        in addedCount : Integer;
        in afterCount : Integer;
        return : Boolean =
            addedCount == 0 and
            excisedCount > 0 and
            excisedCount < beforeCount and
            afterCount == (beforeCount - excisedCount) and
            afterCount > 0;
    }

    calc def LazyOverclockBudgetSafeOk {
        in usableBytes : Integer;
        in floorBytes : Integer;
        in hotBytes : Integer;
        in ocBytes : Integer;
        return : Boolean =
            floorBytes >= 0 and
            floorBytes <= usableBytes and
            hotBytes >= 0 and
            ocBytes >= 0 and
            (floorBytes + hotBytes + ocBytes) <= usableBytes;
    }

    calc def LazyDrainAndQsbrGuardOk {
        in pins : Integer;
        in c4Rank : Integer;
        in retireEpoch : Integer;
        in cpuSafeEpoch : Integer;
        in gpuFenceEpoch : Integer;
        in minParkedEpoch : Integer;
        return : Boolean =
            pins == 0 and
            c4Rank > 0 and
            cpuSafeEpoch > retireEpoch and
            gpuFenceEpoch > retireEpoch and
            minParkedEpoch > retireEpoch;
    }

    calc def EmmuTreeAndMerkleOk {
        in treeK : Integer;
        in maxTreeK : Integer;
        in weaverDomain : Integer;
        in expectedDomain : Integer;
        in bLogical : Integer;
        in bUnique : Integer;
        in savedTokens : Integer;
        return : Boolean =
            treeK >= 1 and
            treeK <= maxTreeK and
            weaverDomain > 0 and
            weaverDomain == expectedDomain and
            bUnique >= 1 and
            bUnique <= bLogical and
            (bUnique + savedTokens) == bLogical;
    }

    calc def NativeStdlibCryptoBoundaryOk {
        in customCCryptoFfi : Integer;
        in pureSchemeModules : Integer;
        in pureSchemeFfiImports : Integer;
        return : Boolean =
            customCCryptoFfi == 0 and
            pureSchemeModules >= 4 and
            pureSchemeFfiImports == 0;
    }

    calc def Audit {
        return : Boolean =
            // Positive witnesses: exact ADR-0162 bulk excision (-96 FFI: 964 -> 868)
            BulkFfiWaveMonotoneOk(964, 96, 0, 868) and
            BulkFfiWaveMonotoneOk(1085, 217, 0, 868) and
            // Pure-Scheme C4 Lazy Overclock budget & QSBR invariants
            LazyOverclockBudgetSafeOk(24576, 5120, 12288, 7168) and
            LazyDrainAndQsbrGuardOk(0, 3, 10, 11, 11, 11) and
            // Pure-Scheme EMMU Tree & Super-Wave Radix Merkle compaction
            EmmuTreeAndMerkleOk(8, 16, 42, 42, 1024, 192, 832) and
            // Native `:std/crypto/digest` zero-FFI boundary (4 zero-FFI modules)
            NativeStdlibCryptoBoundaryOk(0, 4, 0) and
            // Negative witnesses: fail-closed rejections
            not BulkFfiWaveMonotoneOk(964, 96, 1, 869) and
            not LazyOverclockBudgetSafeOk(24576, 5120, 16384, 4096) and
            not LazyDrainAndQsbrGuardOk(0, 0, 10, 11, 11, 11) and
            not LazyDrainAndQsbrGuardOk(1, 3, 10, 11, 11, 11) and
            not LazyDrainAndQsbrGuardOk(0, 3, 10, 10, 11, 11) and
            not EmmuTreeAndMerkleOk(8, 16, 42, 99, 1024, 192, 832) and
            not NativeStdlibCryptoBoundaryOk(1, 4, 0);
    }
}

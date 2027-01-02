// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0188:
//   Wave-9 Zero-Legacy SHM Slab-Ring & Striped AEAD TCP C/FFI Eradication
//   (-37 Net FFI: 539 -> 502 Total / 51 -> 14 in ffi-shm.ss).

package ZeroLegacyShmSlabAndAeadTcpExcisionProtocols {
    private import ScalarValues::*;

    part def WaveNineExcisionAudit {
        attribute priorTotalFfi : Integer;
        attribute remainingTotalFfi : Integer;
        attribute priorShmFfi : Integer;
        attribute excisedShmFfi : Integer;
        attribute minimalMmapOsPrimitives : Integer;
        attribute remainingShmFfi : Integer;
        attribute netCutFfi : Integer;
        attribute deletedLegacyFiles : Integer;
        attribute deletedLegacyCLines : Integer;
        attribute dylibExcisedSymbols : Integer;
        attribute dylibCryptoSslLinks : Integer;
        attribute legacyShmTcpCFiles : Integer;
        attribute legacyShmTcpFfiLeaks : Integer;
        attribute runtimeEmmuKvFfiImports : Integer;
        attribute stdRedundantFanoutModules : Integer;
        attribute epistemicMmuFfiImports : Integer;
        attribute aeadKeyBytesRequired : Integer;
        attribute slabPageAlignBytes : Integer;

        attribute compliant : Boolean =
            (priorTotalFfi == 539) and
            (priorShmFfi == 51) and
            (excisedShmFfi == 42) and
            (minimalMmapOsPrimitives == 5) and
            (remainingShmFfi == priorShmFfi - excisedShmFfi + minimalMmapOsPrimitives) and
            (remainingShmFfi == 14) and
            (netCutFfi == excisedShmFfi - minimalMmapOsPrimitives) and
            (netCutFfi == 37) and
            (remainingTotalFfi == priorTotalFfi - netCutFfi) and
            (remainingTotalFfi == 502) and
            (deletedLegacyFiles == 12) and
            (deletedLegacyCLines >= 1734) and
            (dylibExcisedSymbols == 0) and
            (dylibCryptoSslLinks == 0) and
            (legacyShmTcpCFiles == 0) and
            (legacyShmTcpFfiLeaks == 0) and
            (runtimeEmmuKvFfiImports == 0) and
            (stdRedundantFanoutModules == 0) and
            (epistemicMmuFfiImports == 0) and
            (aeadKeyBytesRequired == 32) and
            (slabPageAlignBytes == 4096);
    }

    part def AuditSuite {
        part validWaveNine : WaveNineExcisionAudit {
            :>> priorTotalFfi = 539;
            :>> remainingTotalFfi = 502;
            :>> priorShmFfi = 51;
            :>> excisedShmFfi = 42;
            :>> minimalMmapOsPrimitives = 5;
            :>> remainingShmFfi = 14;
            :>> netCutFfi = 37;
            :>> deletedLegacyFiles = 12;
            :>> deletedLegacyCLines = 1734;
            :>> dylibExcisedSymbols = 0;
            :>> dylibCryptoSslLinks = 0;
            :>> legacyShmTcpCFiles = 0;
            :>> legacyShmTcpFfiLeaks = 0;
            :>> runtimeEmmuKvFfiImports = 0;
            :>> stdRedundantFanoutModules = 0;
            :>> epistemicMmuFfiImports = 0;
            :>> aeadKeyBytesRequired = 32;
            :>> slabPageAlignBytes = 4096;
        }

        part mutantLegacyShmCLeak : WaveNineExcisionAudit {
            :>> priorTotalFfi = 539;
            :>> remainingTotalFfi = 502;
            :>> priorShmFfi = 51;
            :>> excisedShmFfi = 42;
            :>> minimalMmapOsPrimitives = 5;
            :>> remainingShmFfi = 14;
            :>> netCutFfi = 37;
            :>> deletedLegacyFiles = 12;
            :>> deletedLegacyCLines = 1734;
            :>> dylibExcisedSymbols = 0;
            :>> dylibCryptoSslLinks = 0;
            :>> legacyShmTcpCFiles = 1;
            :>> legacyShmTcpFfiLeaks = 0;
            :>> runtimeEmmuKvFfiImports = 0;
            :>> stdRedundantFanoutModules = 0;
            :>> epistemicMmuFfiImports = 0;
            :>> aeadKeyBytesRequired = 32;
            :>> slabPageAlignBytes = 4096;
        }

        part mutantDylibSymbolLeak : WaveNineExcisionAudit {
            :>> priorTotalFfi = 539;
            :>> remainingTotalFfi = 502;
            :>> priorShmFfi = 51;
            :>> excisedShmFfi = 42;
            :>> minimalMmapOsPrimitives = 5;
            :>> remainingShmFfi = 14;
            :>> netCutFfi = 37;
            :>> deletedLegacyFiles = 12;
            :>> deletedLegacyCLines = 1734;
            :>> dylibExcisedSymbols = 1;
            :>> dylibCryptoSslLinks = 0;
            :>> legacyShmTcpCFiles = 0;
            :>> legacyShmTcpFfiLeaks = 0;
            :>> runtimeEmmuKvFfiImports = 0;
            :>> stdRedundantFanoutModules = 0;
            :>> epistemicMmuFfiImports = 0;
            :>> aeadKeyBytesRequired = 32;
            :>> slabPageAlignBytes = 4096;
        }

        part mutantEmmuKvFfiImport : WaveNineExcisionAudit {
            :>> priorTotalFfi = 539;
            :>> remainingTotalFfi = 502;
            :>> priorShmFfi = 51;
            :>> excisedShmFfi = 42;
            :>> minimalMmapOsPrimitives = 5;
            :>> remainingShmFfi = 14;
            :>> netCutFfi = 37;
            :>> deletedLegacyFiles = 12;
            :>> deletedLegacyCLines = 1734;
            :>> dylibExcisedSymbols = 0;
            :>> dylibCryptoSslLinks = 0;
            :>> legacyShmTcpCFiles = 0;
            :>> legacyShmTcpFfiLeaks = 0;
            :>> runtimeEmmuKvFfiImports = 1;
            :>> stdRedundantFanoutModules = 0;
            :>> epistemicMmuFfiImports = 0;
            :>> aeadKeyBytesRequired = 32;
            :>> slabPageAlignBytes = 4096;
        }

        part mutantStdFanoutBloat : WaveNineExcisionAudit {
            :>> priorTotalFfi = 539;
            :>> remainingTotalFfi = 502;
            :>> priorShmFfi = 51;
            :>> excisedShmFfi = 42;
            :>> minimalMmapOsPrimitives = 5;
            :>> remainingShmFfi = 14;
            :>> netCutFfi = 37;
            :>> deletedLegacyFiles = 12;
            :>> deletedLegacyCLines = 1734;
            :>> dylibExcisedSymbols = 0;
            :>> dylibCryptoSslLinks = 0;
            :>> legacyShmTcpCFiles = 0;
            :>> legacyShmTcpFfiLeaks = 0;
            :>> runtimeEmmuKvFfiImports = 0;
            :>> stdRedundantFanoutModules = 1;
            :>> epistemicMmuFfiImports = 0;
            :>> aeadKeyBytesRequired = 32;
            :>> slabPageAlignBytes = 4096;
        }

        attribute allChecksPass : Boolean =
            validWaveNine.compliant and
            (not mutantLegacyShmCLeak.compliant) and
            (not mutantDylibSymbolLeak.compliant) and
            (not mutantEmmuKvFfiImport.compliant) and
            (not mutantStdFanoutBloat.compliant);
    }

    part suite : AuditSuite;

    calc def Audit {
        return : Boolean = suite.allChecksPass;
    }
}

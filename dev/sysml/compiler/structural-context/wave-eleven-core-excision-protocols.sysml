// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for Wave-Eleven
// Sub-Two-Hundred FFI Core Excision (Lazy-Expert, MoE Strata, Sampler,
// Layer-Slice, Platform Catalog, Provider Plugin & Metal Self-Verifiers).

package WaveElevenCoreExcisionProtocols {
    private import ScalarValues::*;

    part def WaveElevenExcisionAudit {
        attribute priorTotalFfi : Integer;
        attribute remainingTotalFfi : Integer;
        attribute netCutFfi : Integer;
        attribute engineFfi : Integer;
        attribute loopedFfi : Integer;
        attribute gpuDeviceFfi : Integer;
        attribute platformFfi : Integer;
        attribute shmFfi : Integer;
        attribute idwrFfi : Integer;
        attribute survivingFfiFiles : Integer;
        attribute newCFilesCreated : Integer;
        attribute survivingMetalFiles : Integer;
        attribute metalHardcodedShaders : Integer;
        attribute allowlistedCsrcIncludeFiles : Integer;
        attribute allowlistedCsrcCoreFiles : Integer;
        attribute allowlistedCsrcVerifyFiles : Integer;
        attribute survivingCbmcHarnesses : Integer;
        attribute dylibCryptoSslLinks : Integer;

        attribute compliant : Boolean =
            (priorTotalFfi == 228) and
            (remainingTotalFfi == 183) and
            (remainingTotalFfi < 200) and
            (engineFfi + loopedFfi + gpuDeviceFfi + platformFfi + shmFfi + idwrFfi == remainingTotalFfi) and
            (netCutFfi == priorTotalFfi - remainingTotalFfi) and
            (netCutFfi == 45) and
            (idwrFfi == 0) and
            (survivingFfiFiles == 8) and
            (newCFilesCreated == 0) and
            (survivingMetalFiles <= 48) and
            (metalHardcodedShaders == 0) and
            (allowlistedCsrcIncludeFiles == 29) and
            (allowlistedCsrcCoreFiles == 31) and
            (allowlistedCsrcVerifyFiles == 2) and
            (survivingCbmcHarnesses == 27) and
            (dylibCryptoSslLinks == 0);
    }

    part def SamplerAndSliceSafetyContract {
        attribute topNArg : Integer;
        attribute computedLogprobs : Boolean;
        attribute effectiveTopN : Integer;
        attribute coldTailLow : Integer;
        attribute coldTailHigh : Integer;
        attribute evictOverlapsGlobal : Boolean;
        attribute slabTampered : Boolean;
        attribute importAccepted : Boolean;

        attribute compliant : Boolean =
            ((topNArg >= 0) == computedLogprobs) and
            (effectiveTopN >= 0) and
            (effectiveTopN <= 20) and
            (coldTailLow <= coldTailHigh) and
            (not evictOverlapsGlobal) and
            ((not slabTampered) or (not importAccepted));
    }

    part def AuditSuite {
        part validWaveEleven : WaveElevenExcisionAudit {
            :>> priorTotalFfi = 228;
            :>> remainingTotalFfi = 183;
            :>> netCutFfi = 45;
            :>> engineFfi = 90;
            :>> loopedFfi = 40;
            :>> gpuDeviceFfi = 27;
            :>> platformFfi = 17;
            :>> shmFfi = 9;
            :>> idwrFfi = 0;
            :>> survivingFfiFiles = 8;
            :>> newCFilesCreated = 0;
            :>> survivingMetalFiles = 48;
            :>> metalHardcodedShaders = 0;
            :>> allowlistedCsrcIncludeFiles = 29;
            :>> allowlistedCsrcCoreFiles = 31;
            :>> allowlistedCsrcVerifyFiles = 2;
            :>> survivingCbmcHarnesses = 27;
            :>> dylibCryptoSslLinks = 0;
        }

        part validSamplerAndSlice : SamplerAndSliceSafetyContract {
            :>> topNArg = -1;
            :>> computedLogprobs = false;
            :>> effectiveTopN = 0;
            :>> coldTailLow = 8192;
            :>> coldTailHigh = 16384;
            :>> evictOverlapsGlobal = false;
            :>> slabTampered = true;
            :>> importAccepted = false;
        }

        part invalidOverBudgetFfi : WaveElevenExcisionAudit {
            :>> priorTotalFfi = 228;
            :>> remainingTotalFfi = 205;
            :>> netCutFfi = 23;
            :>> engineFfi = 112;
            :>> loopedFfi = 40;
            :>> gpuDeviceFfi = 27;
            :>> platformFfi = 17;
            :>> shmFfi = 9;
            :>> idwrFfi = 0;
            :>> survivingFfiFiles = 8;
            :>> newCFilesCreated = 0;
            :>> survivingMetalFiles = 48;
            :>> metalHardcodedShaders = 0;
            :>> allowlistedCsrcIncludeFiles = 29;
            :>> allowlistedCsrcCoreFiles = 31;
            :>> allowlistedCsrcVerifyFiles = 2;
            :>> survivingCbmcHarnesses = 27;
            :>> dylibCryptoSslLinks = 0;
        }

        part invalidTamperAccept : SamplerAndSliceSafetyContract {
            :>> topNArg = 5;
            :>> computedLogprobs = true;
            :>> effectiveTopN = 5;
            :>> coldTailLow = 8192;
            :>> coldTailHigh = 16384;
            :>> evictOverlapsGlobal = false;
            :>> slabTampered = true;
            :>> importAccepted = true;
        }

        attribute allChecksPass : Boolean =
            validWaveEleven.compliant and
            validSamplerAndSlice.compliant and
            (not invalidOverBudgetFfi.compliant) and
            (not invalidTamperAccept.compliant);
    }

    part suite : AuditSuite;

    calc def Audit {
        return : Boolean = suite.allChecksPass;
    }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for Wave-Ten Zero-Legacy
// Arena, EMMU, SIMD, IDWR, DFA, Lineage, Spec & CBMC Eradication into
// Pure-Gambit Short-Circuit EMMU with Positive-Allowlist C Boundary.

package ZeroLegacyArenaEmmuSimdIdwrExcisionProtocols {
    private import ScalarValues::*;

    part def WaveTenExcisionAudit {
        attribute priorTotalFfi : Integer;
        attribute remainingTotalFfi : Integer;
        attribute netCutFfi : Integer;
        attribute survivingFfiFiles : Integer;
        attribute idwrCffiCount : Integer;
        attribute newCFilesCreated : Integer;
        attribute survivingMetalFiles : Integer;
        attribute metalHardcodedShaders : Integer;
        attribute allowlistedCsrcIncludeFiles : Integer;
        attribute allowlistedCsrcCoreFiles : Integer;
        attribute allowlistedCsrcVerifyFiles : Integer;
        attribute survivingCbmcHarnesses : Integer;
        attribute dylibExcisedSymbols : Integer;
        attribute dylibCryptoSslLinks : Integer;
        attribute shortCircuitFeaturesMounted : Integer;
        attribute stillSlabCellBytes : Integer;
        attribute unboxedFixnumBits : Integer;
        attribute probationHitsRequired : Integer;
        attribute defaultTrustRadius : Integer;

        attribute compliant : Boolean =
            (priorTotalFfi == 502) and
            (remainingTotalFfi == 228) and
            (netCutFfi == priorTotalFfi - remainingTotalFfi) and
            (netCutFfi == 274) and
            (survivingFfiFiles == 8) and
            (idwrCffiCount == 0) and
            (newCFilesCreated == 0) and
            (survivingMetalFiles <= 52) and
            (metalHardcodedShaders == 0) and
            (allowlistedCsrcIncludeFiles == 33) and
            (allowlistedCsrcCoreFiles == 42) and
            (allowlistedCsrcVerifyFiles == 2) and
            (survivingCbmcHarnesses == 33) and
            (dylibExcisedSymbols == 0) and
            (dylibCryptoSslLinks == 0) and
            (shortCircuitFeaturesMounted == 4) and
            (stillSlabCellBytes == 128) and
            (unboxedFixnumBits == 60) and
            (probationHitsRequired == 3) and
            (defaultTrustRadius == 16);
    }

    part def ShortCircuitTranslationContract {
        attribute levelZeroDramBytes : Integer;
        attribute levelOneDramBytes : Integer;
        attribute trustRadiusBefore : Integer;
        attribute counterexampleDistance : Integer;
        attribute trustRadiusAfter : Integer;
        attribute rawTokens : Integer;
        attribute symbolicTokens : Integer;
        attribute residualTokens : Integer;
        attribute probationHits : Integer;
        attribute nvmeEvicted : Boolean;

        attribute compliant : Boolean =
            (levelZeroDramBytes == 0) and
            (levelOneDramBytes == 0) and
            (trustRadiusBefore <= 16) and
            (trustRadiusAfter <= trustRadiusBefore) and
            (trustRadiusAfter < counterexampleDistance) and
            (symbolicTokens + residualTokens == rawTokens) and
            ((not nvmeEvicted) or (probationHits >= 3));
    }

    part def AuditSuite {
        part validWaveTen : WaveTenExcisionAudit {
            :>> priorTotalFfi = 502;
            :>> remainingTotalFfi = 228;
            :>> netCutFfi = 274;
            :>> survivingFfiFiles = 8;
            :>> idwrCffiCount = 0;
            :>> newCFilesCreated = 0;
            :>> survivingMetalFiles = 52;
            :>> metalHardcodedShaders = 0;
            :>> allowlistedCsrcIncludeFiles = 33;
            :>> allowlistedCsrcCoreFiles = 42;
            :>> allowlistedCsrcVerifyFiles = 2;
            :>> survivingCbmcHarnesses = 33;
            :>> dylibExcisedSymbols = 0;
            :>> dylibCryptoSslLinks = 0;
            :>> shortCircuitFeaturesMounted = 4;
            :>> stillSlabCellBytes = 128;
            :>> unboxedFixnumBits = 60;
            :>> probationHitsRequired = 3;
            :>> defaultTrustRadius = 16;
        }

        part validShortCircuit : ShortCircuitTranslationContract {
            :>> levelZeroDramBytes = 0;
            :>> levelOneDramBytes = 0;
            :>> trustRadiusBefore = 16;
            :>> counterexampleDistance = 12;
            :>> trustRadiusAfter = 11;
            :>> rawTokens = 1024;
            :>> symbolicTokens = 768;
            :>> residualTokens = 256;
            :>> probationHits = 3;
            :>> nvmeEvicted = true;
        }

        part invalidIdwrFfi : WaveTenExcisionAudit {
            :>> priorTotalFfi = 502;
            :>> remainingTotalFfi = 228;
            :>> netCutFfi = 274;
            :>> survivingFfiFiles = 8;
            :>> idwrCffiCount = 1;
            :>> newCFilesCreated = 0;
            :>> survivingMetalFiles = 52;
            :>> metalHardcodedShaders = 0;
            :>> allowlistedCsrcIncludeFiles = 33;
            :>> allowlistedCsrcCoreFiles = 42;
            :>> allowlistedCsrcVerifyFiles = 2;
            :>> survivingCbmcHarnesses = 33;
            :>> dylibExcisedSymbols = 0;
            :>> dylibCryptoSslLinks = 0;
            :>> shortCircuitFeaturesMounted = 4;
            :>> stillSlabCellBytes = 128;
            :>> unboxedFixnumBits = 60;
            :>> probationHitsRequired = 3;
            :>> defaultTrustRadius = 16;
        }

        part invalidPrematureEvict : ShortCircuitTranslationContract {
            :>> levelZeroDramBytes = 0;
            :>> levelOneDramBytes = 0;
            :>> trustRadiusBefore = 16;
            :>> counterexampleDistance = 12;
            :>> trustRadiusAfter = 11;
            :>> rawTokens = 1024;
            :>> symbolicTokens = 768;
            :>> residualTokens = 256;
            :>> probationHits = 2;
            :>> nvmeEvicted = true;
        }

        attribute allChecksPass : Boolean =
            validWaveTen.compliant and
            validShortCircuit.compliant and
            (not invalidIdwrFfi.compliant) and
            (not invalidPrematureEvict.compliant);
    }

    part suite : AuditSuite;

    calc def Audit {
        return : Boolean = suite.allChecksPass;
    }
}

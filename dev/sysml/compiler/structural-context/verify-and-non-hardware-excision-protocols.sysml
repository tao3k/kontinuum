// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0186 (59th Session Package):
//   Wave-7 Aggressive Verification, Dead-Zombie & Non-Hardware C/FFI Eradication
//   & Top-Level `Std.Algorithms` `QuantCodecEngine.` (`+quant-codecs`).

package ZeroLegacyVerifyAndNonHardwareExcisionProtocols {
    private import ScalarValues::*;

    attribute def NonNegInt :> Integer;

    part def WaveSevenExcisionAudit {
        attribute priorExplicitFfi : Integer;
        attribute remainingExplicitFfi : Integer;
        attribute explicitCutFfi : Integer;
        attribute macroCustodyCutFfi : Integer;
        attribute totalCutFfi : Integer;
        attribute newFfiCount : Integer;
        attribute duplicateFfiCount : Integer;
        attribute deletedFileCount : Integer;
        attribute strippedDylibCLines : Integer;
        attribute stdFfiImportCount : Integer;
        attribute verifyFfiOverlapCount : Integer;
        attribute nonProdVerifyFfiLeaks : Integer;
        attribute dylibVerifySymbols : Integer;
        attribute purePrefixFiles : Integer;
        attribute fpEightFiniteCodes : Integer;
        attribute ptqBlockElems : Integer;

        attribute compliant : Boolean =
            (priorExplicitFfi == 638) and
            (remainingExplicitFfi == priorExplicitFfi - explicitCutFfi) and
            (remainingExplicitFfi == 559) and
            (explicitCutFfi == 79) and
            (macroCustodyCutFfi == 3) and
            (totalCutFfi == explicitCutFfi + macroCustodyCutFfi) and
            (newFfiCount == 0) and
            (duplicateFfiCount == 0) and
            (deletedFileCount >= 15) and
            (strippedDylibCLines == 9623) and
            (stdFfiImportCount == 0) and
            (verifyFfiOverlapCount == 0) and
            (nonProdVerifyFfiLeaks == 0) and
            (dylibVerifySymbols == 0) and
            (purePrefixFiles == 0) and
            (fpEightFiniteCodes == 254) and
            (ptqBlockElems == 128);
    }

    part def AuditSuite {
        part validWaveSeven : WaveSevenExcisionAudit {
            :>> priorExplicitFfi = 638;
            :>> remainingExplicitFfi = 559;
            :>> explicitCutFfi = 79;
            :>> macroCustodyCutFfi = 3;
            :>> totalCutFfi = 82;
            :>> newFfiCount = 0;
            :>> duplicateFfiCount = 0;
            :>> deletedFileCount = 15;
            :>> strippedDylibCLines = 9623;
            :>> stdFfiImportCount = 0;
            :>> verifyFfiOverlapCount = 0;
            :>> nonProdVerifyFfiLeaks = 0;
            :>> dylibVerifySymbols = 0;
            :>> purePrefixFiles = 0;
            :>> fpEightFiniteCodes = 254;
            :>> ptqBlockElems = 128;
        }

        part mutantVerifyOverlap : WaveSevenExcisionAudit {
            :>> priorExplicitFfi = 638;
            :>> remainingExplicitFfi = 559;
            :>> explicitCutFfi = 79;
            :>> macroCustodyCutFfi = 3;
            :>> totalCutFfi = 82;
            :>> newFfiCount = 0;
            :>> duplicateFfiCount = 0;
            :>> deletedFileCount = 15;
            :>> strippedDylibCLines = 9623;
            :>> stdFfiImportCount = 0;
            :>> verifyFfiOverlapCount = 1;
            :>> nonProdVerifyFfiLeaks = 0;
            :>> dylibVerifySymbols = 0;
            :>> purePrefixFiles = 0;
            :>> fpEightFiniteCodes = 254;
            :>> ptqBlockElems = 128;
        }

        part mutantDylibVerifyLeak : WaveSevenExcisionAudit {
            :>> priorExplicitFfi = 638;
            :>> remainingExplicitFfi = 559;
            :>> explicitCutFfi = 79;
            :>> macroCustodyCutFfi = 3;
            :>> totalCutFfi = 82;
            :>> newFfiCount = 0;
            :>> duplicateFfiCount = 0;
            :>> deletedFileCount = 15;
            :>> strippedDylibCLines = 9623;
            :>> stdFfiImportCount = 0;
            :>> verifyFfiOverlapCount = 0;
            :>> nonProdVerifyFfiLeaks = 0;
            :>> dylibVerifySymbols = 1;
            :>> purePrefixFiles = 0;
            :>> fpEightFiniteCodes = 254;
            :>> ptqBlockElems = 128;
        }

        part mutantStdFfiViolation : WaveSevenExcisionAudit {
            :>> priorExplicitFfi = 638;
            :>> remainingExplicitFfi = 559;
            :>> explicitCutFfi = 79;
            :>> macroCustodyCutFfi = 3;
            :>> totalCutFfi = 82;
            :>> newFfiCount = 0;
            :>> duplicateFfiCount = 0;
            :>> deletedFileCount = 15;
            :>> strippedDylibCLines = 9623;
            :>> stdFfiImportCount = 1;
            :>> verifyFfiOverlapCount = 0;
            :>> nonProdVerifyFfiLeaks = 0;
            :>> dylibVerifySymbols = 0;
            :>> purePrefixFiles = 0;
            :>> fpEightFiniteCodes = 254;
            :>> ptqBlockElems = 128;
        }

        part mutantNonProdFfiLeak : WaveSevenExcisionAudit {
            :>> priorExplicitFfi = 638;
            :>> remainingExplicitFfi = 559;
            :>> explicitCutFfi = 79;
            :>> macroCustodyCutFfi = 3;
            :>> totalCutFfi = 82;
            :>> newFfiCount = 0;
            :>> duplicateFfiCount = 0;
            :>> deletedFileCount = 15;
            :>> strippedDylibCLines = 9623;
            :>> stdFfiImportCount = 0;
            :>> verifyFfiOverlapCount = 0;
            :>> nonProdVerifyFfiLeaks = 1;
            :>> dylibVerifySymbols = 0;
            :>> purePrefixFiles = 0;
            :>> fpEightFiniteCodes = 254;
            :>> ptqBlockElems = 128;
        }
    }

    calc def Audit {
        part suite : AuditSuite;
        return result : Boolean =
            suite.validWaveSeven.compliant and
            (not suite.mutantVerifyOverlap.compliant) and
            (not suite.mutantDylibVerifyLeak.compliant) and
            (not suite.mutantStdFfiViolation.compliant) and
            (not suite.mutantNonProdFfiLeak.compliant);
    }
}

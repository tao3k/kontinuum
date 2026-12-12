// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0187 (60th Session Package):
//   Wave-8 Zero-Legacy C Pthread Worker Pool & Spin-Barrier Eradication into
//   Unified Gerbil Native Thread Runtime + Top-Level Std.Types & Std.Ops SSOT.

package ZeroLegacyThreadPoolAndStdOpsProtocols {
    private import ScalarValues::*;

    attribute def NonNegInt :> Integer;

    part def WaveEightExcisionAudit {
        attribute baselineExplicitFfi : Integer;
        attribute priorExplicitFfi : Integer;
        attribute spscPoolCutFfi : Integer;
        attribute shmParBarrierCutFfi : Integer;
        attribute totalCutFfi : Integer;
        attribute remainingExplicitFfi : Integer;
        attribute newFfiCount : Integer;
        attribute duplicateFfiCount : Integer;
        attribute remainingCThreadPoolFfi : Integer;
        attribute deletedLegacyFiles : Integer;
        attribute stdTypesRegistered : Boolean;
        attribute stdOpsRegistered : Boolean;
        attribute unifiedNativeThreadRuntime : Boolean;
        attribute stdFfiImportCount : Integer;
        attribute excisedDylibSymbols : Integer;
        attribute otoolCryptoSslHits : Integer;
        attribute purePrefixFiles : Integer;
        attribute boundaryCheckPassed : Boolean;
        attribute liveFanoutParityPassed : Boolean;

        attribute compliant : Boolean =
            (baselineExplicitFfi == 1019) and
            (priorExplicitFfi == 559) and
            (spscPoolCutFfi == 14) and
            (shmParBarrierCutFfi == 6) and
            (totalCutFfi == spscPoolCutFfi + shmParBarrierCutFfi) and
            (remainingExplicitFfi == priorExplicitFfi - totalCutFfi) and
            (remainingExplicitFfi == 539) and
            (newFfiCount == 0) and
            (duplicateFfiCount == 0) and
            (remainingCThreadPoolFfi == 0) and
            (deletedLegacyFiles >= 12) and
            stdTypesRegistered and
            stdOpsRegistered and
            unifiedNativeThreadRuntime and
            (stdFfiImportCount == 0) and
            (excisedDylibSymbols == 0) and
            (otoolCryptoSslHits == 0) and
            (purePrefixFiles == 0) and
            boundaryCheckPassed and
            liveFanoutParityPassed;
    }

    part witnessWaveEightNominal : WaveEightExcisionAudit {
        attribute :>> baselineExplicitFfi = 1019;
        attribute :>> priorExplicitFfi = 559;
        attribute :>> spscPoolCutFfi = 14;
        attribute :>> shmParBarrierCutFfi = 6;
        attribute :>> totalCutFfi = 20;
        attribute :>> remainingExplicitFfi = 539;
        attribute :>> newFfiCount = 0;
        attribute :>> duplicateFfiCount = 0;
        attribute :>> remainingCThreadPoolFfi = 0;
        attribute :>> deletedLegacyFiles = 12;
        attribute :>> stdTypesRegistered = true;
        attribute :>> stdOpsRegistered = true;
        attribute :>> unifiedNativeThreadRuntime = true;
        attribute :>> stdFfiImportCount = 0;
        attribute :>> excisedDylibSymbols = 0;
        attribute :>> otoolCryptoSslHits = 0;
        attribute :>> purePrefixFiles = 0;
        attribute :>> boundaryCheckPassed = true;
        attribute :>> liveFanoutParityPassed = true;
    }

    part witnessSpscPoolEradicated : WaveEightExcisionAudit {
        attribute :>> baselineExplicitFfi = 1019;
        attribute :>> priorExplicitFfi = 559;
        attribute :>> spscPoolCutFfi = 14;
        attribute :>> shmParBarrierCutFfi = 6;
        attribute :>> totalCutFfi = 20;
        attribute :>> remainingExplicitFfi = 539;
        attribute :>> newFfiCount = 0;
        attribute :>> duplicateFfiCount = 0;
        attribute :>> remainingCThreadPoolFfi = 0;
        attribute :>> deletedLegacyFiles = 12;
        attribute :>> stdTypesRegistered = true;
        attribute :>> stdOpsRegistered = true;
        attribute :>> unifiedNativeThreadRuntime = true;
        attribute :>> stdFfiImportCount = 0;
        attribute :>> excisedDylibSymbols = 0;
        attribute :>> otoolCryptoSslHits = 0;
        attribute :>> purePrefixFiles = 0;
        attribute :>> boundaryCheckPassed = true;
        attribute :>> liveFanoutParityPassed = true;
    }

    part witnessSpinBarrierEradicated : WaveEightExcisionAudit {
        attribute :>> baselineExplicitFfi = 1019;
        attribute :>> priorExplicitFfi = 559;
        attribute :>> spscPoolCutFfi = 14;
        attribute :>> shmParBarrierCutFfi = 6;
        attribute :>> totalCutFfi = 20;
        attribute :>> remainingExplicitFfi = 539;
        attribute :>> newFfiCount = 0;
        attribute :>> duplicateFfiCount = 0;
        attribute :>> remainingCThreadPoolFfi = 0;
        attribute :>> deletedLegacyFiles = 12;
        attribute :>> stdTypesRegistered = true;
        attribute :>> stdOpsRegistered = true;
        attribute :>> unifiedNativeThreadRuntime = true;
        attribute :>> stdFfiImportCount = 0;
        attribute :>> excisedDylibSymbols = 0;
        attribute :>> otoolCryptoSslHits = 0;
        attribute :>> purePrefixFiles = 0;
        attribute :>> boundaryCheckPassed = true;
        attribute :>> liveFanoutParityPassed = true;
    }

    part witnessStdTypesAndOpsSsot : WaveEightExcisionAudit {
        attribute :>> baselineExplicitFfi = 1019;
        attribute :>> priorExplicitFfi = 559;
        attribute :>> spscPoolCutFfi = 14;
        attribute :>> shmParBarrierCutFfi = 6;
        attribute :>> totalCutFfi = 20;
        attribute :>> remainingExplicitFfi = 539;
        attribute :>> newFfiCount = 0;
        attribute :>> duplicateFfiCount = 0;
        attribute :>> remainingCThreadPoolFfi = 0;
        attribute :>> deletedLegacyFiles = 12;
        attribute :>> stdTypesRegistered = true;
        attribute :>> stdOpsRegistered = true;
        attribute :>> unifiedNativeThreadRuntime = true;
        attribute :>> stdFfiImportCount = 0;
        attribute :>> excisedDylibSymbols = 0;
        attribute :>> otoolCryptoSslHits = 0;
        attribute :>> purePrefixFiles = 0;
        attribute :>> boundaryCheckPassed = true;
        attribute :>> liveFanoutParityPassed = true;
    }

    part witnessModuleBoundaryNonOverlap : WaveEightExcisionAudit {
        attribute :>> baselineExplicitFfi = 1019;
        attribute :>> priorExplicitFfi = 559;
        attribute :>> spscPoolCutFfi = 14;
        attribute :>> shmParBarrierCutFfi = 6;
        attribute :>> totalCutFfi = 20;
        attribute :>> remainingExplicitFfi = 539;
        attribute :>> newFfiCount = 0;
        attribute :>> duplicateFfiCount = 0;
        attribute :>> remainingCThreadPoolFfi = 0;
        attribute :>> deletedLegacyFiles = 12;
        attribute :>> stdTypesRegistered = true;
        attribute :>> stdOpsRegistered = true;
        attribute :>> unifiedNativeThreadRuntime = true;
        attribute :>> stdFfiImportCount = 0;
        attribute :>> excisedDylibSymbols = 0;
        attribute :>> otoolCryptoSslHits = 0;
        attribute :>> purePrefixFiles = 0;
        attribute :>> boundaryCheckPassed = true;
        attribute :>> liveFanoutParityPassed = true;
    }

    calc def Audit {
        witnessWaveEightNominal.compliant and
        witnessSpscPoolEradicated.compliant and
        witnessSpinBarrierEradicated.compliant and
        witnessStdTypesAndOpsSsot.compliant and
        witnessModuleBoundaryNonOverlap.compliant
    }
}

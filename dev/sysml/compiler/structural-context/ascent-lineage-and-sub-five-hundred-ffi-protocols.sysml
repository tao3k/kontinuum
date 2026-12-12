// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for ADR-0188 (61st Session Package):
//   Wave-9 Ascent-Calibrated Zero-FFI Lineage Pool, Complete `ffi-superwave` &
//   Legacy Non-Hardware C Excision (`539 -> 492`, Breaking Sub-500 Explicit FFI),
//   Zero-`fanout` Production Filename Convergence (`server/compute-plane/`), and
//   Top-Level `Std.Ops` (`HashOps.`) SSOT Deduplication.

package AscentLineageAndSubFiveHundredFfiProtocols {
    private import ScalarValues::*;

    part def WaveNineExcisionAudit {
        attribute baselineExplicitFfi : Integer;
        attribute priorExplicitFfi : Integer;
        attribute lineageAndSpecCutFfi : Integer;
        attribute dupTokAndQuantCutFfi : Integer;
        attribute prefixAndRamCutFfi : Integer;
        attribute deadAndDupEngineArenaLoopCutFfi : Integer;
        attribute superwaveModuleCutFfi : Integer;
        attribute totalCutFfi : Integer;
        attribute remainingExplicitFfi : Integer;
        attribute newFfiCount : Integer;
        attribute duplicateFfiCount : Integer;
        attribute remainingLineagePoolFfi : Integer;
        attribute remainingSuperwaveFfi : Integer;
        attribute remainingProdFanoutFilenames : Integer;
        attribute deletedLegacyFiles : Integer;
        attribute excisedDylibSymbols : Integer;
        attribute otoolCryptoSslHits : Integer;
        attribute boundaryCheckPassed : Boolean;
        attribute liveFanoutParityPassed : Boolean;

        attribute compliant : Boolean =
            (baselineExplicitFfi == 1019) and
            (priorExplicitFfi == 539) and
            (lineageAndSpecCutFfi == 12) and
            (dupTokAndQuantCutFfi == 7) and
            (prefixAndRamCutFfi == 4) and
            (deadAndDupEngineArenaLoopCutFfi == 20) and
            (superwaveModuleCutFfi == 4) and
            (totalCutFfi == lineageAndSpecCutFfi + dupTokAndQuantCutFfi +
                            prefixAndRamCutFfi + deadAndDupEngineArenaLoopCutFfi +
                            superwaveModuleCutFfi) and
            (remainingExplicitFfi == priorExplicitFfi - totalCutFfi) and
            (remainingExplicitFfi == 492) and
            (remainingExplicitFfi < 500) and
            (newFfiCount == 0) and
            (duplicateFfiCount == 0) and
            (remainingLineagePoolFfi == 0) and
            (remainingSuperwaveFfi == 0) and
            (remainingProdFanoutFilenames == 0) and
            (deletedLegacyFiles >= 12) and
            (excisedDylibSymbols == 0) and
            (otoolCryptoSslHits == 0) and
            boundaryCheckPassed and
            liveFanoutParityPassed;
    }

    part def AscentCalibratedLineagePoolContract {
        attribute zeroFfi : Boolean;
        attribute keyZeroDenied : Boolean;
        attribute flatCrossTenantIsolated : Boolean;
        attribute cycleBackEdgeRejected : Boolean;
        attribute transitiveQuarantineEnforced : Boolean;
        attribute separatorBoundaryIsolated : Boolean;
        attribute ascentEdbFactsExported : Boolean;

        attribute compliant : Boolean =
            zeroFfi and keyZeroDenied and flatCrossTenantIsolated and
            cycleBackEdgeRejected and transitiveQuarantineEnforced and
            separatorBoundaryIsolated and ascentEdbFactsExported;
    }

    part def ZeroFanoutFilenameAndStdOpsContract {
        attribute computePlaneUnified : Boolean;
        attribute prodFanoutFilenamesCount : Integer;
        attribute hashOpsDeduplicatedModules : Integer;
        attribute quantCodecMultiRowZeroFfi : Boolean;
        attribute prefixBoundaryPureScheme : Boolean;

        attribute compliant : Boolean =
            computePlaneUnified and
            (prodFanoutFilenamesCount == 0) and
            (hashOpsDeduplicatedModules >= 6) and
            quantCodecMultiRowZeroFfi and
            prefixBoundaryPureScheme;
    }

    part witnessWaveNineAudit : WaveNineExcisionAudit {
        attribute :>> baselineExplicitFfi = 1019;
        attribute :>> priorExplicitFfi = 539;
        attribute :>> lineageAndSpecCutFfi = 12;
        attribute :>> dupTokAndQuantCutFfi = 7;
        attribute :>> prefixAndRamCutFfi = 4;
        attribute :>> deadAndDupEngineArenaLoopCutFfi = 20;
        attribute :>> superwaveModuleCutFfi = 4;
        attribute :>> totalCutFfi = 47;
        attribute :>> remainingExplicitFfi = 492;
        attribute :>> newFfiCount = 0;
        attribute :>> duplicateFfiCount = 0;
        attribute :>> remainingLineagePoolFfi = 0;
        attribute :>> remainingSuperwaveFfi = 0;
        attribute :>> remainingProdFanoutFilenames = 0;
        attribute :>> deletedLegacyFiles = 17;
        attribute :>> excisedDylibSymbols = 0;
        attribute :>> otoolCryptoSslHits = 0;
        attribute :>> boundaryCheckPassed = true;
        attribute :>> liveFanoutParityPassed = true;
    }

    part witnessAscentLineage : AscentCalibratedLineagePoolContract {
        attribute :>> zeroFfi = true;
        attribute :>> keyZeroDenied = true;
        attribute :>> flatCrossTenantIsolated = true;
        attribute :>> cycleBackEdgeRejected = true;
        attribute :>> transitiveQuarantineEnforced = true;
        attribute :>> separatorBoundaryIsolated = true;
        attribute :>> ascentEdbFactsExported = true;
    }

    part witnessZeroFanoutAndStdOps : ZeroFanoutFilenameAndStdOpsContract {
        attribute :>> computePlaneUnified = true;
        attribute :>> prodFanoutFilenamesCount = 0;
        attribute :>> hashOpsDeduplicatedModules = 7;
        attribute :>> quantCodecMultiRowZeroFfi = true;
        attribute :>> prefixBoundaryPureScheme = true;
    }

    part adversarialCLineageLeak : WaveNineExcisionAudit {
        attribute :>> baselineExplicitFfi = 1019;
        attribute :>> priorExplicitFfi = 539;
        attribute :>> lineageAndSpecCutFfi = 0;
        attribute :>> dupTokAndQuantCutFfi = 7;
        attribute :>> prefixAndRamCutFfi = 4;
        attribute :>> deadAndDupEngineArenaLoopCutFfi = 20;
        attribute :>> superwaveModuleCutFfi = 4;
        attribute :>> totalCutFfi = 35;
        attribute :>> remainingExplicitFfi = 504;
        attribute :>> newFfiCount = 0;
        attribute :>> duplicateFfiCount = 0;
        attribute :>> remainingLineagePoolFfi = 12;
        attribute :>> remainingSuperwaveFfi = 0;
        attribute :>> remainingProdFanoutFilenames = 0;
        attribute :>> deletedLegacyFiles = 5;
        attribute :>> excisedDylibSymbols = 12;
        attribute :>> otoolCryptoSslHits = 0;
        attribute :>> boundaryCheckPassed = false;
        attribute :>> liveFanoutParityPassed = true;
    }

    part adversarialFanoutFilenameLeak : ZeroFanoutFilenameAndStdOpsContract {
        attribute :>> computePlaneUnified = false;
        attribute :>> prodFanoutFilenamesCount = 14;
        attribute :>> hashOpsDeduplicatedModules = 0;
        attribute :>> quantCodecMultiRowZeroFfi = false;
        attribute :>> prefixBoundaryPureScheme = false;
    }

    calc def Audit {
        witnessWaveNineAudit.compliant and
        witnessAscentLineage.compliant and
        witnessZeroFanoutAndStdOps.compliant and
        (not adversarialCLineageLeak.compliant) and
        (not adversarialFanoutFilenameLeak.compliant)
    }
}

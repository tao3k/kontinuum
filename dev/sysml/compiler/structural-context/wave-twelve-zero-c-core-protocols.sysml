// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural & Behavioral Contract for Wave-Twelve
// Zero C Core, Sub-Fifty FFI, and Blind Metal Hardware Actuator Convergence
// (ADR-0198).

package WaveTwelveZeroCCoreProtocols {
    private import ScalarValues::*;

    part def WaveTwelveConvergenceAudit {
        attribute priorTotalFfi : Integer;
        attribute remainingTotalFfi : Integer;
        attribute netCutFfi : Integer;
        attribute engineTokenizerFfi : Integer;
        attribute gpuDeviceFfi : Integer;
        attribute platformProcessFfi : Integer;
        attribute shmProbeFfi : Integer;
        attribute survivingCsrcSsFiles : Integer;
        attribute newCFilesCreated : Integer;
        attribute allowlistedCsrcCoreFiles : Integer;
        attribute survivingMetalFiles : Integer;
        attribute metalHardcodedShaders : Integer;
        attribute allowlistedCsrcIncludeFiles : Integer;
        attribute allowlistedCsrcVerifyFiles : Integer;
        attribute survivingCbmcHarnesses : Integer;
        attribute stdFfiImports : Integer;
        attribute emmuKvFfiImports : Integer;
        attribute dylibCryptoSslLinks : Integer;

        attribute compliant : Boolean =
            (priorTotalFfi == 183) and
            (remainingTotalFfi == 48) and
            (remainingTotalFfi < 50) and
            (engineTokenizerFfi + gpuDeviceFfi + platformProcessFfi + shmProbeFfi == remainingTotalFfi) and
            (netCutFfi == priorTotalFfi - remainingTotalFfi) and
            (netCutFfi == 135) and
            (survivingCsrcSsFiles == 7) and
            (newCFilesCreated == 0) and
            (allowlistedCsrcCoreFiles == 0) and
            (survivingMetalFiles == 4) and
            (metalHardcodedShaders == 0) and
            (allowlistedCsrcIncludeFiles == 6) and
            (allowlistedCsrcVerifyFiles == 2) and
            (survivingCbmcHarnesses == 13) and
            (stdFfiImports == 0) and
            (emmuKvFfiImports == 0) and
            (dylibCryptoSslLinks == 0);
    }

    part def BlindMetalEvaluatorAndSliceContract {
        attribute fastMathDisabled : Boolean;
        attribute weightMutated : Boolean;
        attribute workerHealthyAfterEval : Boolean;
        attribute candidatePromoted : Boolean;
        attribute wbtRequiredRoleMissing : Boolean;
        attribute checkpointLoaded : Boolean;
        attribute planScheduleMismatch : Boolean;
        attribute batchRowsExecuted : Integer;
        attribute sliceStart : Integer;
        attribute sliceEnd : Integer;
        attribute totalLayers : Integer;
        attribute embeddedInput : Boolean;
        attribute finalizedLogits : Boolean;

        attribute compliant : Boolean =
            fastMathDisabled and
            ((not weightMutated) or ((not workerHealthyAfterEval) and (not candidatePromoted))) and
            ((not wbtRequiredRoleMissing) or (not checkpointLoaded)) and
            ((not planScheduleMismatch) or (batchRowsExecuted == 0)) and
            (sliceStart >= 0) and
            (sliceStart <= sliceEnd) and
            (sliceEnd <= totalLayers) and
            ((sliceStart == 0) == embeddedInput) and
            ((sliceEnd == totalLayers) == finalizedLogits);
    }

    part def AuditSuite {
        part validWaveTwelve : WaveTwelveConvergenceAudit {
            :>> priorTotalFfi = 183;
            :>> remainingTotalFfi = 48;
            :>> netCutFfi = 135;
            :>> engineTokenizerFfi = 11;
            :>> gpuDeviceFfi = 27;
            :>> platformProcessFfi = 1;
            :>> shmProbeFfi = 9;
            :>> survivingCsrcSsFiles = 7;
            :>> newCFilesCreated = 0;
            :>> allowlistedCsrcCoreFiles = 0;
            :>> survivingMetalFiles = 4;
            :>> metalHardcodedShaders = 0;
            :>> allowlistedCsrcIncludeFiles = 6;
            :>> allowlistedCsrcVerifyFiles = 2;
            :>> survivingCbmcHarnesses = 13;
            :>> stdFfiImports = 0;
            :>> emmuKvFfiImports = 0;
            :>> dylibCryptoSslLinks = 0;
        }

        part validWeightMutationFaultLatch : BlindMetalEvaluatorAndSliceContract {
            :>> fastMathDisabled = true;
            :>> weightMutated = true;
            :>> workerHealthyAfterEval = false;
            :>> candidatePromoted = false;
            :>> wbtRequiredRoleMissing = true;
            :>> checkpointLoaded = false;
            :>> planScheduleMismatch = true;
            :>> batchRowsExecuted = 0;
            :>> sliceStart = 1;
            :>> sliceEnd = 3;
            :>> totalLayers = 4;
            :>> embeddedInput = false;
            :>> finalizedLogits = false;
        }

        part validFinalSliceFinalize : BlindMetalEvaluatorAndSliceContract {
            :>> fastMathDisabled = true;
            :>> weightMutated = false;
            :>> workerHealthyAfterEval = true;
            :>> candidatePromoted = true;
            :>> wbtRequiredRoleMissing = false;
            :>> checkpointLoaded = true;
            :>> planScheduleMismatch = false;
            :>> batchRowsExecuted = 4;
            :>> sliceStart = 0;
            :>> sliceEnd = 4;
            :>> totalLayers = 4;
            :>> embeddedInput = true;
            :>> finalizedLogits = true;
        }

        part invalidNonZeroCCore : WaveTwelveConvergenceAudit {
            :>> priorTotalFfi = 183;
            :>> remainingTotalFfi = 48;
            :>> netCutFfi = 135;
            :>> engineTokenizerFfi = 11;
            :>> gpuDeviceFfi = 27;
            :>> platformProcessFfi = 1;
            :>> shmProbeFfi = 9;
            :>> survivingCsrcSsFiles = 7;
            :>> newCFilesCreated = 0;
            :>> allowlistedCsrcCoreFiles = 1;
            :>> survivingMetalFiles = 4;
            :>> metalHardcodedShaders = 0;
            :>> allowlistedCsrcIncludeFiles = 6;
            :>> allowlistedCsrcVerifyFiles = 2;
            :>> survivingCbmcHarnesses = 13;
            :>> stdFfiImports = 0;
            :>> emmuKvFfiImports = 0;
            :>> dylibCryptoSslLinks = 0;
        }

        part invalidMetalOverFourFiles : WaveTwelveConvergenceAudit {
            :>> priorTotalFfi = 183;
            :>> remainingTotalFfi = 48;
            :>> netCutFfi = 135;
            :>> engineTokenizerFfi = 11;
            :>> gpuDeviceFfi = 27;
            :>> platformProcessFfi = 1;
            :>> shmProbeFfi = 9;
            :>> survivingCsrcSsFiles = 7;
            :>> newCFilesCreated = 0;
            :>> allowlistedCsrcCoreFiles = 0;
            :>> survivingMetalFiles = 5;
            :>> metalHardcodedShaders = 0;
            :>> allowlistedCsrcIncludeFiles = 6;
            :>> allowlistedCsrcVerifyFiles = 2;
            :>> survivingCbmcHarnesses = 13;
            :>> stdFfiImports = 0;
            :>> emmuKvFfiImports = 0;
            :>> dylibCryptoSslLinks = 0;
        }

        part invalidPromotedAfterWeightMutation : BlindMetalEvaluatorAndSliceContract {
            :>> fastMathDisabled = true;
            :>> weightMutated = true;
            :>> workerHealthyAfterEval = true;
            :>> candidatePromoted = true;
            :>> wbtRequiredRoleMissing = false;
            :>> checkpointLoaded = true;
            :>> planScheduleMismatch = false;
            :>> batchRowsExecuted = 1;
            :>> sliceStart = 0;
            :>> sliceEnd = 4;
            :>> totalLayers = 4;
            :>> embeddedInput = true;
            :>> finalizedLogits = true;
        }

        attribute allChecksPass : Boolean =
            validWaveTwelve.compliant and
            validWeightMutationFaultLatch.compliant and
            validFinalSliceFinalize.compliant and
            (not invalidNonZeroCCore.compliant) and
            (not invalidMetalOverFourFiles.compliant) and
            (not invalidPromotedAfterWeightMutation.compliant);
    }

    part suite : AuditSuite;

    calc def Audit {
        return : Boolean = suite.allChecksPass;
    }
}

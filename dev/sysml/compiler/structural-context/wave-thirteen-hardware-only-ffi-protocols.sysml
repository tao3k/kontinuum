// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-Thirteen Zero C Tokenizer, Legacy Non-Actuator C Backend Excision,
// POO/MOP Std.Ops Convergence, and Thirty-Seven Hardware-Only FFI Protocol
// (ADR-0204).

package WaveThirteenHardwareOnlyFfiProtocols {
    private import ScalarValues::*;

    attribute def FfiCeilingContract {
        attribute waveNineBaselineFfi : Integer = 502;
        attribute waveTwelveFfi : Integer = 48;
        attribute waveThirteenFfi : Integer = 37;
        attribute gpuDeviceFfi : Integer = 27;
        attribute posixShmSysctlFfi : Integer = 9;
        attribute osProcessRssFfi : Integer = 1;
        attribute tokenizerFfi : Integer = 0;
    }

    attribute def PositiveAllowlistV6 {
        attribute boundaryVersion : Integer = 6;
        attribute allowedCsrcSubdirs : Integer = 2;
        attribute allowedBackendSubdirs : Integer = 5;
        attribute activeMetalSubdirs : Integer = 1;
        attribute placeholderBackendSlots : Integer = 4;
        attribute placeholderNativeFiles : Integer = 0;
        attribute allowedCsrcSsFiles : Integer = 6;
        attribute allowedCsrcIncludeTopHeaders : Integer = 5;
        attribute allowedCsrcMetalFiles : Integer = 4;
        attribute allowedCsrcDotCFiles : Integer = 0;
        attribute allowedKontAbiHeaders : Integer = 0;
        attribute hardcodedMetalKernels : Integer = 0;
        attribute stdFfiImports : Integer = 0;
        attribute emmuKvFfiImports : Integer = 0;
    }

    attribute def StdOpsPooMopConvergence {
        attribute stdOpsPooPrototypes : Integer = 9;
        attribute tokenizerPooPrototypes : Integer = 5;
        attribute executionEnginePrototypes : Integer = 6;
        attribute mopReceiverGenerics : Integer = 14;
        attribute bpeHeapPushFactor : Integer = 3;
        attribute gpuDispatchTapeBytes : Integer = 256;
        attribute maxSourceLocLimit : Integer = 800;
    }

    part def HardwareOnlySidecarArchitecture {
        attribute ffi : FfiCeilingContract;
        attribute boundary : PositiveAllowlistV6;
        attribute convergence : StdOpsPooMopConvergence;
    }

    calc def Audit {
        in ffi : FfiCeilingContract;
        in boundary : PositiveAllowlistV6;
        in conv : StdOpsPooMopConvergence;
        return ok : Boolean =
            (ffi.waveThirteenFfi == ffi.gpuDeviceFfi + ffi.posixShmSysctlFfi + ffi.osProcessRssFfi) and
            (ffi.waveThirteenFfi < ffi.waveTwelveFfi) and
            (ffi.waveTwelveFfi < ffi.waveNineBaselineFfi) and
            (ffi.tokenizerFfi == 0) and
            (boundary.boundaryVersion == 6) and
            (boundary.allowedCsrcSubdirs == 2) and
            (boundary.allowedBackendSubdirs == boundary.activeMetalSubdirs + boundary.placeholderBackendSlots) and
            (boundary.allowedBackendSubdirs == 5) and
            (boundary.placeholderNativeFiles == 0) and
            (boundary.allowedCsrcSsFiles == 6) and
            (boundary.allowedCsrcIncludeTopHeaders == 5) and
            (boundary.allowedCsrcMetalFiles == 4) and
            (boundary.allowedCsrcDotCFiles == 0) and
            (boundary.allowedKontAbiHeaders == 0) and
            (boundary.hardcodedMetalKernels == 0) and
            (boundary.stdFfiImports == 0) and
            (boundary.emmuKvFfiImports == 0) and
            (conv.stdOpsPooPrototypes >= 9) and
            (conv.tokenizerPooPrototypes >= 5) and
            (conv.executionEnginePrototypes == 6) and
            (conv.mopReceiverGenerics >= 14) and
            (conv.bpeHeapPushFactor == 3) and
            (conv.gpuDispatchTapeBytes == 256) and
            (conv.maxSourceLocLimit == 800);
    }
}

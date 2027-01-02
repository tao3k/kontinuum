// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-Fourteen Cross-Plane POO/MOP Std.Ops Convergence, Pure-Scheme GGUF/SHM/OS
// Elimination & Thirteen GPU-Only FFI Floor Protocol (ADR-0207).

package WaveFourteenStdOpsConvergenceProtocols {
    private import ScalarValues::*;

    attribute def SealedStdOpsSurface {
        attribute stdOpsPrototypes : Integer = 20;
        attribute stdOpsGenerics : Integer = 12;
        attribute codecPrototypes : Integer = 6;
        attribute cursorAndTapePrototypes : Integer = 5;
        attribute tensorOpPrototypes : Integer = 7;
        attribute hashOpPrototypes : Integer = 1;
        attribute tensorEnginePrototypes : Integer = 1;
        attribute gpuTapeRecordBytes : Integer = 256;
        attribute stdFfiImports : Integer = 0;
    }

    attribute def CrossPlaneDeduplicationBudget {
        attribute convergedConsumerModules : Integer = 98;
        attribute duplicateHexTablesOutsideStd : Integer = 0;
        attribute duplicateBatchedRmsNormLoops : Integer = 0;
        attribute duplicateCtDigestComparators : Integer = 0;
        attribute deadFfiImportsRemaining : Integer = 0;
        attribute csrcDotCFiles : Integer = 0;
        attribute metalActuatorFiles : Integer = 1;
        attribute explicitHardwareFfiCap : Integer = 13;
        attribute gpuHardwareFfiBindings : Integer = 13;
        attribute osPosixFfiBindings : Integer = 0;
        attribute placeholderBackendSlots : Integer = 4;
        attribute placeholderNativeFiles : Integer = 0;
        attribute maxSourceLocLimit : Integer = 800;
    }

    requirement def <R1> ZeroDuplicateCodecAndKernelSprawl {
        doc /* Every cross-plane hex/UTF-8 codec, constant-time comparator,
               LE/BE binary cursor, zero-bignum split-limb FNV-64 hasher,
               batched weighted/unit RMSNorm, JSON escaper, and 256B blind GPU
               dispatch-tape packer delegates directly to Std.Ops POO/MOP
               prototypes and Gerbil stdlib. */
    }

    requirement def <R2> SealedStdOpsContractPreservation {
        doc /* All 20 Std.Ops POO prototypes and 12 MOP generics satisfy the
               sealed Record and Function. StdOpsScopeType contract alongside
               all Yuanxu Std domains with strictly zero FFI dependencies. */
    }

    requirement def <R3> MinimalThirteenGpuOnlyFfiFloor {
        doc /* Excising the Objective-C GGUF store, ffi-shm, ffi-platform, and
               ffi umbrella into pure Scheme strictly lowers explicit FFI from
               37 to 13 GPU-only hardware bindings (0 OS/SHM/CPU/GGUF FFI),
               leaves 1 sole Metal file (metal_device_actuator.m), 0 tracked .c
               files, 0 dead csrc/ffi imports, and 4 zero-C backend placeholders
               (cuda, ascend, rocm, vulkan). */
    }

    part def WaveFourteenStdOpsSpine {
        attribute opsSurface : SealedStdOpsSurface;
        attribute dedupBudget : CrossPlaneDeduplicationBudget;

        part byteCodecOps;
        part binaryCursorAndGpuTapeOps;
        part splitLimbHashOps;
        part fusedTensorOps;
        part pureSchemeGgufMmapStore;
        part blindMetalActuator;
        part crossPlaneConsumers;
    }
}

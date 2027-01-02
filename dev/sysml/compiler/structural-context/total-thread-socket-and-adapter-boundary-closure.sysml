// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural Architecture Specification:
// Total OS/VM Thread-Scheduler, Physical Socket-Handle & Blind-GPU Caller
// Boundary Closure — elevating `TotalHermeticWorldCap.` to 26 orthogonal
// capability slices (16 physical host/device + 10 substrate control/probe/ISA),
// sealing ALL raw OS/VM thread/spawn/mailbox/VM-hash primitives behind Tier-1
// `HostThreadCap.`, sealing ALL physical `:std/io` socket-handle methods behind
// Tier-1 `HostTransportCap.`, and locking the exact 2-file positive allowlist
// for `runtime/substrate-bridge/blind-gpu-device-adapter` under 45 hard gates.

package KontinuumTotalThreadSocketAndAdapterBoundaryClosure {
    private import ScalarValues::*;

    requirement def TotalThreadSocketAndAdapterClosureReq {
        doc /* Every production file outside std/contracts has zero direct
             * calls to raw OS/VM thread/spawn/mailbox primitives, zero direct
             * calls to raw :std/io physical socket-handle interfaces, and zero
             * direct calls to raw VM object-serial or eq?-hash identity probes.
             * TotalHermeticWorldCap. unifies 26 orthogonal capability slices
             * (16 physical + 10 substrate) with zero OS thread leaks in hermetic
             * scope and an exact 2-file positive allowlist on blind-gpu-device-adapter. */
        attribute totalCapabilitySlices : Integer = 26;
        attribute physicalWorldSlices : Integer = 16;
        attribute substratePortSlices : Integer = 10;
        attribute hostThreadPortOps : Integer = 14;
        attribute hostSocketHandleOps : Integer = 5;
        attribute allowedBlindGpuCallers : Integer = 2;
        attribute maxRawThreadCallsOutsidePort : Integer = 0;
        attribute maxRawSocketHandleCallsOutsidePort : Integer = 0;
        attribute maxRawVmObjectHashOutsidePort : Integer = 0;
        attribute maxBlindGpuCallerViolations : Integer = 0;
        attribute maxGlobalScc : Integer = 0;
        attribute totalHardGates : Integer = 45;
    }

    part def Tier0StillSlabYieldHook {
        doc /* Tier-0 std/types/still-slab (rank 0):
             * Exposes a strictly zero-allocation atomic yield hook docked
             * downward by Tier-1 HostThreadCap. without introducing any
             * upward dependency from std/types to std/contracts. */
        attribute tierRank : Integer = 0;
        attribute zeroAllocFastPath : Boolean = true;
        attribute rawThreadCalls : Integer = 0;
    }

    part def Tier1HostThreadPortCapability {
        doc /* Tier-1 std/contracts/host-thread-port-capability (rank 1):
             * HostThreadCap. (slice host.thread, index 15) encapsulates all
             * 14 thread/spawn/yield/identity/mailbox primitives with both a
             * zero-overhead native fast-path and a deterministic virtual
             * hermetic thread engine spawning zero OS threads. */
        attribute tierRank : Integer = 1;
        attribute sliceIndex : Integer = 15;
        attribute encapsulatedOpCount : Integer = 14;
        attribute hermeticOsThreadsSpawned : Integer = 0;
    }

    part def Tier1HostSocketHandlePort {
        doc /* Tier-1 std/contracts/host-http-port-capability (rank 1):
             * Polymorphic socket-handle operations (socket-reader, socket-writer,
             * server-socket-accept, server-socket-address, socket-close!)
             * supporting both native :std/io sockets and pure-Scheme hermetic
             * virtual sockets. */
        attribute tierRank : Integer = 1;
        attribute encapsulatedSocketOps : Integer = 5;
        attribute supportsHermeticVirtualSockets : Boolean = true;
    }

    part def ExactTwoCallerBlindGpuEdge {
        doc /* runtime/substrate-bridge/blind-gpu-device-adapter (rank 7):
             * Sole functional C/FFI physical hardware adapter; external
             * production imports are strictly restricted to the exact 2-file
             * positive allowlist (runtime/wavefront/device-program.ss and
             * runtime/inference-engine/device-evaluator.ss). */
        attribute tierRank : Integer = 7;
        attribute allowedExternalCallerCount : Integer = 2;
    }
}

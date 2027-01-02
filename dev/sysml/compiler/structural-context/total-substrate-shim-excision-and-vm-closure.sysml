// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural Architecture Specification:
// Total Substrate Shim Excision, Tier-1 Host-OS-Probe Lift & Processor-ID VM
// Closure — permanently excising all 18 redundant shims / pure-Scheme modules
// from `runtime/substrate-bridge/`, closing the sole remaining raw VM
// processor-id call behind Tier-1 `HostOsTelemetryCap.`, and locking the
// 5-file physical edge allowlist under 41 permanent zero-escape hard gates.

package KontinuumTotalSubstrateShimExcisionAndVmClosure {
    private import ScalarValues::*;

    requirement def TotalShimExcisionAndVmClosureReq {
        doc /* All 18 pure-Scheme / ported modules previously hosted in
             * runtime/substrate-bridge are physically excised and owned
             * strictly by Tier-1 std/contracts (3), std/ops (1), and
             * std/lease (14). runtime/substrate-bridge retains strictly a
             * 5-file positive allowlist centered on blind-gpu-device-adapter.
             * All production code outside std/contracts has zero direct calls
             * to current-processor, processor-id, system-version, or machine-type. */
        attribute excisedModuleCount : Integer = 18;
        attribute contractsSsotCount : Integer = 3;
        attribute opsSsotCount : Integer = 1;
        attribute leaseSsotCount : Integer = 14;
        attribute substrateBridgeAllowlistFiles : Integer = 5;
        attribute maxRedundantShims : Integer = 0;
        attribute maxRawProcessorIdCallsOutsidePort : Integer = 0;
        attribute maxExcisedShimRefsAcrossRepo : Integer = 0;
        attribute maxGlobalScc : Integer = 0;
        attribute totalHardGates : Integer = 41;
    }

    part def Tier1HostTelemetryProcessorPort {
        doc /* Tier-1 std/contracts/host-os-port-capability (rank 1):
             * HostOsTelemetryCap. provides current-processor-id
             * (host-os-port-current-processor-id), deterministic under
             * with-total-hermetic-world and bounded for 16-stripe counters. */
        attribute tierRank : Integer = 1;
        attribute counterStripeCount : Integer = 16;
        attribute hermeticDeterministic : Boolean = true;
    }

    part def Tier1LeaseHostOsProbe {
        doc /* Tier-1 std/lease/host-os-probe (rank 4):
             * Pure-Scheme cached OS telemetry, RSS watchdog, and thread QoS
             * operating exclusively over Tier-1 std/contracts and std/ops ports
             * with zero direct OS/FFI/path coupling. */
        attribute tierRank : Integer = 4;
        attribute rawOsPrimitiveCount : Integer = 0;
        attribute dependsOnSubstrateBridge : Boolean = false;
    }

    part def MinimalFiveFilePhysicalEdge {
        doc /* Minimal runtime/substrate-bridge package (rank 7):
             * Strictly 5 files: build.ss, blind-gpu-device-adapter.ss,
             * interface.ss, objects.ss, types.ss. Zero redundant shims. */
        attribute tierRank : Integer = 7;
        attribute allowedFileCount : Integer = 5;
        attribute functionalPhysicalAdapters : Integer = 1;
        attribute redundantShims : Integer = 0;
    }

    part def TotalShimExcisionAndVmClosureArchitecture {
        part procPort : Tier1HostTelemetryProcessorPort;
        part leaseProbe : Tier1LeaseHostOsProbe;
        part physicalEdge : MinimalFiveFilePhysicalEdge;
        requirement closureReq : TotalShimExcisionAndVmClosureReq;
    }
}

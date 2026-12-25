// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural Architecture Specification:
// Total Substrate-Edge Pure Physical Closure — lifting all 18 pure-Scheme
// substrate/slab/SIMD modules into Tier-1 `std/contracts/`, `std/ops/`, and
// `std/lease/`, leaving `blind-gpu-device-adapter` as the sole external
// physical hardware docking edge with 38-gate zero-escape enforcement.

package KontinuumTotalSubstrateEdgePurePhysicalClosure {
    private import ScalarValues::*;

    requirement def PurePhysicalEdgeClosureReq {
        doc /* Across all 8 production planes outside runtime/substrate-bridge,
             * zero production files may import any non-adapter module from
             * runtime/substrate-bridge. Only blind-gpu-device-adapter may be
             * imported at explicit hardware-docking bootstrap points. */
        attribute totalLiftedModules : Integer = 18;
        attribute contractsSsotCount : Integer = 4;
        attribute opsSsotCount : Integer = 1;
        attribute leaseSsotCount : Integer = 13;
        attribute maxExternalNonAdapterBridgeEdges : Integer = 0;
        attribute maxGlobalScc : Integer = 0;
        attribute totalHardGates : Integer = 38;
    }

    part def Tier1ContractsPorts {
        doc /* Tier-1 std/contracts SSOT ports (rank 1, zero upward deps):
             * host-os-probe-port-capability, substrate-isa-caps-port-capability,
             * execution-platform-port-capability, platform-catalog-port-capability. */
        attribute tierRank : Integer = 1;
        attribute moduleCount : Integer = 4;
        attribute hermeticWorldSlices : Integer = 25;
    }

    part def Tier1OpsSimdKernels {
        doc /* Tier-1 std/ops pure-Scheme SIMD kernel SSOT (rank 2):
             * simd-kernels (depends only on std/ops/binary-cursor-ops and tensor-ops). */
        attribute tierRank : Integer = 2;
        attribute moduleCount : Integer = 1;
        attribute dependsOnSubstrateBridge : Boolean = false;
    }

    part def Tier1LeaseResidencyAndSlabEngines {
        doc /* Tier-1 std/lease SSOT residency governors and slab arena engines (rank 4):
             * 10 residency/policy modules + shm-slab-engine, emmu-slab-storage,
             * and emmu-slab-arena. Zero dependencies on runtime/substrate-bridge. */
        attribute tierRank : Integer = 4;
        attribute moduleCount : Integer = 13;
        attribute dependsOnSubstrateBridge : Boolean = false;
    }

    part def SolePhysicalDockingEdge {
        doc /* Physical hardware/OS docking edge (rank 7):
             * blind-gpu-device-adapter (sole external hardware bootstrap) and
             * host-os-probe (native OS docking), plus thin downward SSOT re-exports. */
        attribute tierRank : Integer = 7;
        attribute soleExternalAdapterCount : Integer = 1;
        attribute thinDownwardReexportCount : Integer = 17;
    }

    part def TotalPurePhysicalClosureArchitecture {
        part contractsPorts : Tier1ContractsPorts;
        part opsSimd : Tier1OpsSimdKernels;
        part leaseEngines : Tier1LeaseResidencyAndSlabEngines;
        part physicalEdge : SolePhysicalDockingEdge;
        requirement closureReq : PurePhysicalEdgeClosureReq;
    }
}

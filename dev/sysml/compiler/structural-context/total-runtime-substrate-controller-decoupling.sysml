// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Structural Architecture Specification:
// Total Runtime Substrate-Controller Decoupling into Tier-1 Pure-Scheme
// `std/contracts/` and `std/lease/` with 37-Gate Zero-Escape Enforcement.

package KontinuumTotalRuntimeSubstrateControllerDecoupling {
    private import ScalarValues::*;

    requirement def DecoupledSubstrateControllerBoundaryReq {
        doc /* Zero production files outside runtime/substrate-bridge may
             * import any of the 14 decoupled substrate-controller, probe,
             * ISA, platform, catalog, profile-bundle, or residency modules
             * directly from runtime/substrate-bridge. */
        attribute decoupledModuleCount : Integer = 14;
        attribute contractsSsotCount : Integer = 4;
        attribute leaseSsotCount : Integer = 10;
        attribute maxExternalBridgeEdges : Integer = 0;
        attribute maxGlobalScc : Integer = 0;
        attribute totalHardGates : Integer = 37;
    }

    part def Tier1ContractsPlatformPorts {
        doc /* Tier-1 std/contracts SSOT modules (zero upward deps, rank 1):
             * host-os-probe-port-capability, substrate-isa-caps-port-capability,
             * execution-platform-port-capability, platform-catalog-port-capability. */
        attribute tierRank : Integer = 1;
        attribute moduleCount : Integer = 4;
        attribute hermeticWorldSlices : Integer = 25;
    }

    part def Tier1LeaseResidencyGovernors {
        doc /* Tier-1 std/lease SSOT pure-Scheme residency and policy engines (rank 3):
             * residency-headroom, memory-floor-reclaim, memory-floor-governor,
             * dispatch-residency-governor, slice-residency-governor,
             * hybrid-compute-offload-router, moe-exfold-tripath,
             * sparse-expert-residency, execution-residency-governor, profile-bundle. */
        attribute tierRank : Integer = 3;
        attribute moduleCount : Integer = 10;
        attribute dependsOnSubstrateBridge : Boolean = false;
    }

    part def SubstrateBridgePhysicalEdge {
        doc /* Physical hardware/OS docking edge (rank 6): blind-gpu-device-adapter
             * and host-os-probe native docking, plus thin zero-duplication re-exports
             * pointing strictly downward to Tier-1 std/contracts and std/lease SSOTs. */
        attribute tierRank : Integer = 6;
        attribute soleFfiAdapterCount : Integer = 1;
        attribute reexportAdapterCount : Integer = 13;
    }

    part def DecoupledControlPlaneArchitecture {
        part contractsPorts : Tier1ContractsPlatformPorts;
        part leaseGovernors : Tier1LeaseResidencyGovernors;
        part physicalEdge : SubstrateBridgePhysicalEdge;
        requirement boundaryReq : DecoupledSubstrateControllerBoundaryReq;
    }
}

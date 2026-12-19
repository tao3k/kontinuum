// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Architectural Specification for Total Substrate-Bridge and
// Higher-Plane Physical Boundary Decoupling.

package KontinuumTotalSubstrateBoundaryDecoupling {
    private import ScalarValues::*;

    attribute def NonRuntimeSubstrateImportBudget {
        attribute maxAllowedDirectEdges : Integer = 0;
    }

    attribute def HardcodedOsPrefixPathBudget {
        attribute maxAllowedExternalLiterals : Integer = 0;
    }

    part def Tier1SubstratePortSlice {
        attribute sliceIndex : Integer;
        attribute sliceName : String;
        attribute tierRank : Integer = 0;
        attribute supportsHermeticOverride : Boolean = true;
    }

    part def SubstrateBridgeProviderAdapter {
        attribute adapterModule : String;
        attribute targetSliceName : String;
        attribute tierRank : Integer = 6;
    }

    part def HigherPlaneConsumer {
        attribute planeName : String;
        attribute directSubstrateBridgeImports : Integer = 0;
        attribute externalOsPrefixPaths : Integer = 0;
    }

    part def TotalSubstrateBoundaryArchitecture {
        part sparseExpertPort : Tier1SubstratePortSlice {
            attribute :>> sliceIndex = 0;
            attribute :>> sliceName = "substrate.sparse-expert-port";
        }
        part dispatchResidencyPort : Tier1SubstratePortSlice {
            attribute :>> sliceIndex = 1;
            attribute :>> sliceName = "substrate.dispatch-residency-port";
        }
        part sliceResidencyPort : Tier1SubstratePortSlice {
            attribute :>> sliceIndex = 2;
            attribute :>> sliceName = "substrate.slice-residency-port";
        }
        part memoryFloorPort : Tier1SubstratePortSlice {
            attribute :>> sliceIndex = 3;
            attribute :>> sliceName = "substrate.memory-floor-port";
        }
        part hybridOffloadPort : Tier1SubstratePortSlice {
            attribute :>> sliceIndex = 4;
            attribute :>> sliceName = "substrate.hybrid-offload-port";
        }
        part executionPlatformPort : Tier1SubstratePortSlice {
            attribute :>> sliceIndex = 5;
            attribute :>> sliceName = "substrate.execution-platform-port";
        }
        part platformCatalogPort : Tier1SubstratePortSlice {
            attribute :>> sliceIndex = 6;
            attribute :>> sliceName = "substrate.platform-catalog-port";
        }
        part profileBundlePort : Tier1SubstratePortSlice {
            attribute :>> sliceIndex = 7;
            attribute :>> sliceName = "substrate.profile-bundle-port";
        }

        part sparseExpertAdapter : SubstrateBridgeProviderAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/sparse-expert-residency";
            attribute :>> targetSliceName = "substrate.sparse-expert-port";
        }
        part dispatchResidencyAdapter : SubstrateBridgeProviderAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/dispatch-residency-governor";
            attribute :>> targetSliceName = "substrate.dispatch-residency-port";
        }
        part sliceResidencyAdapter : SubstrateBridgeProviderAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/slice-residency-governor";
            attribute :>> targetSliceName = "substrate.slice-residency-port";
        }
        part memoryFloorAdapter : SubstrateBridgeProviderAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/memory-floor-governor";
            attribute :>> targetSliceName = "substrate.memory-floor-port";
        }
        part hybridOffloadAdapter : SubstrateBridgeProviderAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/hybrid-compute-offload-router";
            attribute :>> targetSliceName = "substrate.hybrid-offload-port";
        }
        part executionPlatformAdapter : SubstrateBridgeProviderAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/execution-residency-platforms";
            attribute :>> targetSliceName = "substrate.execution-platform-port";
        }
        part platformCatalogAdapter : SubstrateBridgeProviderAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/platform-catalog";
            attribute :>> targetSliceName = "substrate.platform-catalog-port";
        }
        part profileBundleAdapter : SubstrateBridgeProviderAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/profile-bundle";
            attribute :>> targetSliceName = "substrate.profile-bundle-port";
        }

        part modelsPlane : HigherPlaneConsumer {
            attribute :>> planeName = "models";
        }
        part serverPlane : HigherPlaneConsumer {
            attribute :>> planeName = "server";
        }

        attribute totalPhysicalAndSubstrateHardGates : Integer = 34;
    }

    requirement def TotalSubstrateBoundaryZeroEscapeReq {
        doc /* Zero non-runtime planes import runtime/substrate-bridge/* directly, and zero hardcoded OS prefix paths exist outside std/contracts/host-*. */
        attribute requiredDirectEdges : Integer = 0;
        attribute requiredExternalOsPrefixes : Integer = 0;
    }
}

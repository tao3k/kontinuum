// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Strict SysML v2 Architectural Specification for Total Runtime Host-Probe,
// Substrate ISA Capability Port Decoupling, and Unified 25-Slice Total Hermetic World.

package KontinuumTotalRuntimeHostProbeAndIsaDecoupling {
    private import ScalarValues::*;

    attribute def RuntimeSensingZeroEscapeBudget {
        attribute maxNonSubstrateHostOsProbeImports : Integer = 0;
        attribute maxNonSubstrateIsaBridgeImports : Integer = 0;
        attribute maxHermeticOsForkEscapes : Integer = 0;
    }

    part def Tier1SubstrateSensingPort {
        attribute sliceIndex : Integer;
        attribute sliceName : String;
        attribute contractModule : String;
        attribute tierRank : Integer = 0;
        attribute supportsHermeticOverride : Boolean = true;
    }

    part def SubstrateSensingNativeAdapter {
        attribute adapterModule : String;
        attribute targetSliceName : String;
        attribute tierRank : Integer = 6;
    }

    part def UnifiedTotalHermeticWorld {
        attribute physicalHostDeviceSlices : Integer = 15;
        attribute substrateControlSlices : Integer = 8;
        attribute substrateSensingSlices : Integer = 2;
        attribute totalOrthogonalSlices : Integer = 25;
        attribute lifoDynamicWindUnwind : Boolean = true;
    }

    part def RuntimeControlPlaneConsumer {
        attribute packageName : String;
        attribute directHostOsProbeImports : Integer = 0;
        attribute directIsaBridgeImports : Integer = 0;
    }

    part def TotalRuntimeSensingArchitecture {
        part hostOsProbePort : Tier1SubstrateSensingPort {
            attribute :>> sliceIndex = 23;
            attribute :>> sliceName = "substrate.host-os-probe-port";
            attribute :>> contractModule = "std/contracts/host-os-probe-port-capability";
        }

        part isaCapsPort : Tier1SubstrateSensingPort {
            attribute :>> sliceIndex = 24;
            attribute :>> sliceName = "substrate.isa-caps-port";
            attribute :>> contractModule = "std/contracts/substrate-isa-caps-port-capability";
        }

        part hostOsProbeNativeAdapter : SubstrateSensingNativeAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/host-os-probe";
            attribute :>> targetSliceName = "substrate.host-os-probe-port";
        }

        part isaCapsNativeAdapter : SubstrateSensingNativeAdapter {
            attribute :>> adapterModule = "runtime/substrate-bridge/substrate-bridge";
            attribute :>> targetSliceName = "substrate.isa-caps-port";
        }

        part totalHermeticWorld : UnifiedTotalHermeticWorld;

        part runtimeConcurrency : RuntimeControlPlaneConsumer {
            attribute :>> packageName = "runtime/concurrency";
        }
        part runtimeDecode : RuntimeControlPlaneConsumer {
            attribute :>> packageName = "runtime/decode";
        }
        part runtimeEmmuKv : RuntimeControlPlaneConsumer {
            attribute :>> packageName = "runtime/emmu-kv";
        }
        part runtimeResidency : RuntimeControlPlaneConsumer {
            attribute :>> packageName = "runtime/residency";
        }
        part runtimeWaveCompiler : RuntimeControlPlaneConsumer {
            attribute :>> packageName = "runtime/wave-compiler";
        }

        attribute budget : RuntimeSensingZeroEscapeBudget;
    }
}

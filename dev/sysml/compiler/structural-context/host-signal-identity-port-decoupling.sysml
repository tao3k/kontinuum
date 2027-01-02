// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumHostSignalIdentityPortDecoupling {
    private import ScalarValues::*;

    doc /*
     * Architectural structural contract for Kontinuum's complete 8-Slice
     * Orthogonal Physical-World Port Architecture:
     *   1. BlindGpuDeviceCap. (`device.blind-gpu`)
     *   2. HostEnvCap.        (`host.env`)
     *   3. HostProcessCap.    (`host.process` — exec/spawn/signal/pid/cwd)
     *   4. HostOsTelemetryCap.(`host.telemetry` — os-kind/page-size/footprint/
     *                                             processor-count/arch/headroom)
     *   5. HostClockCap.      (`host.clock`)
     *   6. HostStorageCap.    (`host.storage` — file I/O + advisory flock)
     *   7. HostTransportCap.  (`host.transport`)
     *   8. HostSignalCap.     (`host.signal` — symbolic SIGHUP/SIGTERM/SIGINT)
     *
     * Also enforces permanent eradication of obsolete numeric-opcode sidecar
     * dispatch (`idwr-sidecar-cap-query!`) and zero raw PID/signal/CPU-count/
     * system-type/current-directory escapes outside `std/contracts/`.
     */

    port def HostSignalPort {
        attribute symbolicSignalsOnly : Boolean = true;
        attribute zeroOsKillInHermeticMode : Boolean = true;
    }

    port def HostIdentityTopologyPort {
        attribute pidIsolated : Boolean = true;
        attribute cwdIsolated : Boolean = true;
        attribute processorCountIsolated : Boolean = true;
        attribute systemTypeIsolated : Boolean = true;
        attribute memoryHeadroomTyped : Boolean = true;
    }

    port def HostAdvisoryFlockPort {
        attribute mutualExclusionEnforced : Boolean = true;
        attribute zeroOsFlockInHermeticMode : Boolean = true;
    }

    part def TierOneHostOsPortOwner {
        attribute modulePath : String = "std/contracts/host-os-port-capability.ss";
        port signalPort : HostSignalPort;
        port identityTopologyPort : HostIdentityTopologyPort;
    }

    part def TierOneHostIoClockPortOwner {
        attribute modulePath : String = "std/contracts/host-io-clock-port-capability.ss";
        port flockPort : HostAdvisoryFlockPort;
    }

    part def PureSchemeEightPlaneCore {
        attribute rawPidCallsOutsidePort : Integer = 0;
        attribute rawSignalCallsOutsidePort : Integer = 0;
        attribute rawProcCountCallsOutsidePort : Integer = 0;
        attribute rawSystemTypeCallsOutsidePort : Integer = 0;
        attribute rawCurrentDirCallsOutsidePort : Integer = 0;
        attribute obsoleteSidecarCapQueryRefs : Integer = 0;
        port usesSignal : ~HostSignalPort;
        port usesIdentityTopology : ~HostIdentityTopologyPort;
        port usesAdvisoryFlock : ~HostAdvisoryFlockPort;
    }

    part def EightSlicePhysicalWorldSystem {
        part osPort : TierOneHostOsPortOwner;
        part ioPort : TierOneHostIoClockPortOwner;
        part pureCore : PureSchemeEightPlaneCore;

        interface signalBinding connect pureCore.usesSignal to osPort.signalPort;
        interface identityBinding connect pureCore.usesIdentityTopology to osPort.identityTopologyPort;
        interface flockBinding connect pureCore.usesAdvisoryFlock to ioPort.flockPort;
    }
}

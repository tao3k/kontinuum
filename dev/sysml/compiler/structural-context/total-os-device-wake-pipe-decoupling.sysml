// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumTotalOsDeviceWakePipeDecoupling {
    private import ScalarValues::*;

    doc /*
     * Architectural structural contract for Kontinuum's Complete 10-Slice
     * Orthogonal Physical-World Port Architecture across all 8 production planes:
     *   1. BlindGpuDeviceCap.  (`device.blind-gpu`)
     *   2. HostEnvCap.         (`host.env`)
     *   3. HostProcessCap.     (`host.process` — exec/spawn/signal/pid/cwd/argv/exit)
     *   4. HostOsTelemetryCap. (`host.telemetry` — dynamic os-kind/page-size/...)
     *   5. HostSignalCap.      (`host.signal`)
     *   6. HostClockCap.       (`host.clock`)
     *   7. HostStorageCap.     (`host.storage`)
     *   8. HostTransportCap.   (`host.transport`)
     *   9. HostBlockDeviceCap. (`host.block-device` — file-backed slab device & flock)
     *  10. HostWakePipeCap.    (`host.wake-pipe` — hardware-fence event wake channel)
     *
     * Permanently locks:
     *   - RAW_STD_OS_IMPORTS_OUTSIDE_PORT = 0
     *   - RAW_COMMAND_LINE_OUTSIDE_PORT   = 0
     *   - RAW_PROCESS_EXIT_OUTSIDE_PORT   = 0
     *   - RAW_COND_EXPAND_OS_OUTSIDE_PORT = 0
     */

    port def HostBlockDevicePort {
        attribute exactOnceClose : Boolean = true;
        attribute flockMutualExclusion : Boolean = true;
        attribute zeroOsFdInHermeticMode : Boolean = true;
    }

    port def HostWakePipePort {
        attribute lostWakeupFreeDrainOrder : Boolean = true;
        attribute zeroOsPipeInHermeticMode : Boolean = true;
    }

    port def HostProcessLifecyclePort {
        attribute argvIsolated : Boolean = true;
        attribute exitTrappableInHermeticMode : Boolean = true;
    }

    part def TierOneHostDevicePortOwner {
        attribute modulePath : String = "std/contracts/host-device-port-capability.ss";
        port blockDevicePort : HostBlockDevicePort;
        port wakePipePort : HostWakePipePort;
    }

    part def TierOneHostOsLifecycleOwner {
        attribute modulePath : String = "std/contracts/host-os-port-capability.ss";
        port lifecyclePort : HostProcessLifecyclePort;
    }

    part def PureSchemeEightPlaneZeroOsCore {
        attribute rawStdOsImportsOutsidePort : Integer = 0;
        attribute rawCommandLineOutsidePort : Integer = 0;
        attribute rawProcessExitOutsidePort : Integer = 0;
        attribute rawCondExpandOsOutsidePort : Integer = 0;
        port usesBlockDevice : ~HostBlockDevicePort;
        port usesWakePipe : ~HostWakePipePort;
        port usesProcessLifecycle : ~HostProcessLifecyclePort;
    }

    part def TenSliceTotalDecoupledSystem {
        part devicePort : TierOneHostDevicePortOwner;
        part osPort : TierOneHostOsLifecycleOwner;
        part pureCore : PureSchemeEightPlaneZeroOsCore;

        interface blockBinding connect pureCore.usesBlockDevice to devicePort.blockDevicePort;
        interface wakeBinding connect pureCore.usesWakePipe to devicePort.wakePipePort;
        interface lifecycleBinding connect pureCore.usesProcessLifecycle to osPort.lifecyclePort;
    }
}

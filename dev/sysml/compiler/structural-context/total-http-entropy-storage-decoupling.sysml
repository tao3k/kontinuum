// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package KontinuumTotalHttpEntropyStorageDecoupling {
    private import ScalarValues::*;

    doc /*
     * Architectural structural contract for Kontinuum's Complete 12-Slice
     * Orthogonal Physical-World Port Architecture across all 8 production planes:
     *   1. BlindGpuDeviceCap.  (`device.blind-gpu`)
     *   2. HostEnvCap.         (`host.env`)
     *   3. HostProcessCap.     (`host.process`)
     *   4. HostOsTelemetryCap. (`host.telemetry`)
     *   5. HostClockCap.       (`host.clock`)
     *   6. HostStorageCap.     (`host.storage` — including polymorphic file-info)
     *   7. HostTransportCap.   (`host.transport` — including polymorphic HTTP client response)
     *   8. HostSignalCap.      (`host.signal`)
     *   9. HostBlockDeviceCap. (`host.block-device`)
     *  10. HostWakePipeCap.    (`host.wake-pipe`)
     *  11. HostHttpServerCap.  (`host.http-server` — HTTP server lifecycle, mux, wire facade)
     *  12. HostEntropyCap.     (`host.entropy` — CSPRNG & deterministic hermetic PRNG)
     *
     * Permanently locks:
     *   - RAW_STD_NET_HTTP_SERVER_OUTSIDE_PORT = 0
     *   - RAW_STD_NET_HTTP_CLIENT_OUTSIDE_PORT = 0
     *   - RAW_OS_ENTROPY_OUTSIDE_PORT          = 0
     *   - RAW_FILE_INFO_ACCESSORS_OUTSIDE_PORT = 0
     *   - RAW_STD_MISC_PORTS_OUTSIDE_PORT      = 0
     */

    port def HostHttpServerPort {
        attribute zeroOsSocketBindInHermeticMode : Boolean = true;
        attribute exactOnceIdempotentStop : Boolean = true;
        attribute failClosedDispatchAfterStop : Boolean = true;
    }

    port def HostEntropyPort {
        attribute zeroOsUrandomInHermeticMode : Boolean = true;
        attribute deterministicReplayBySeed : Boolean = true;
    }

    port def HostStorageMetadataPort {
        attribute polymorphicFileInfoTotal : Boolean = true;
        attribute hermeticVfsCompatible : Boolean = true;
    }

    port def HostHttpClientResponsePort {
        attribute polymorphicResponseAccessors : Boolean = true;
        attribute zeroHttpClientOutsidePort : Boolean = true;
    }

    part def TierOneHostHttpEntropyOwner {
        attribute modulePath : String = "std/contracts/host-http-port-capability.ss";
        port httpServerPort : HostHttpServerPort;
        port entropyPort : HostEntropyPort;
    }

    part def TierOneHostIoClockOwner {
        attribute modulePath : String = "std/contracts/host-io-clock-port-capability.ss";
        port storageMetadataPort : HostStorageMetadataPort;
        port httpClientResponsePort : HostHttpClientResponsePort;
    }

    part def PureSchemeEightPlaneZeroEscapeCore {
        attribute rawHttpServerOutsidePort : Integer = 0;
        attribute rawHttpClientOutsidePort : Integer = 0;
        attribute rawOsEntropyOutsidePort : Integer = 0;
        attribute rawFileInfoAccessorsOutsidePort : Integer = 0;
        attribute rawMiscPortsOutsidePort : Integer = 0;
        port usesHttpServer : ~HostHttpServerPort;
        port usesEntropy : ~HostEntropyPort;
        port usesStorageMetadata : ~HostStorageMetadataPort;
        port usesHttpClientResponse : ~HostHttpClientResponsePort;
    }

    part def TwelveSliceTotalDecoupledSystem {
        part httpEntropyPort : TierOneHostHttpEntropyOwner;
        part ioClockPort : TierOneHostIoClockOwner;
        part pureCore : PureSchemeEightPlaneZeroEscapeCore;

        interface httpServerBinding connect pureCore.usesHttpServer to httpEntropyPort.httpServerPort;
        interface entropyBinding connect pureCore.usesEntropy to httpEntropyPort.entropyPort;
        interface storageMetaBinding connect pureCore.usesStorageMetadata to ioClockPort.storageMetadataPort;
        interface httpClientBinding connect pureCore.usesHttpClientResponse to ioClockPort.httpClientResponsePort;
    }
}

package KontinuumTotalConsoleAddressPathRuntimeDecoupling {
  doc /*
   * Structural SysML v2 Architecture Contract for 13-Slice Total Physical-World
   * Decoupling across all 8 Kontinuum Pure-Scheme production planes:
   *   - Slice #13: HostConsoleCap (`host.console`) in `std/contracts/host-console-port-capability.ss`
   *   - Network Address Port Isolation (`:std/net/*` confined solely to `std/contracts/`)
   *   - Pure-Scheme Lexical Path Expansion & Normalization (`HostStorageCap.`)
   *   - Portable Executable Resolution (`HostProcessCap.`, zero hardcoded OS binary paths)
   *   - VM Telemetry & Foreign Handle Isolation (`HostOsTelemetryCap.` / `HostDeviceCap.`)
   */

  port def HostConsolePort {
    attribute sliceName : ScalarValues::String = "host.console";
    attribute zeroOsFdWritesInHermetic : ScalarValues::Boolean = true;
    attribute monotonicTranscript : ScalarValues::Boolean = true;
  }

  port def HostNetworkAddressPort {
    attribute solePortOwner : ScalarValues::String = "std/contracts/host-http-port-capability.ss";
    attribute rawStdNetOutsidePortZero : ScalarValues::Boolean = true;
  }

  port def HostLexicalPathPort {
    attribute solePortOwner : ScalarValues::String = "std/contracts/host-io-clock-port-capability.ss";
    attribute idempotentLexicalNormalize : ScalarValues::Boolean = true;
    attribute zeroOsPathSyscallInHermetic : ScalarValues::Boolean = true;
  }

  port def HostVmTelemetryIntrinsicPort {
    attribute solePortOwner : ScalarValues::String = "std/contracts/host-os-port-capability.ss";
    attribute rawVmIntrinsicsOutsidePortZero : ScalarValues::Boolean = true;
  }

  part def PureSchemeEightPlaneBackbone {
    port consolePort : ~HostConsolePort;
    port netAddrPort : ~HostNetworkAddressPort;
    port lexicalPathPort : ~HostLexicalPathPort;
    port vmIntrinsicPort : ~HostVmTelemetryIntrinsicPort;
  }

  part def Tier1HostCapabilityPorts {
    port consolePort : HostConsolePort;
    port netAddrPort : HostNetworkAddressPort;
    port lexicalPathPort : HostLexicalPathPort;
    port vmIntrinsicPort : HostVmTelemetryIntrinsicPort;
  }

  part def KontinuumThirteenSliceHermeticSystem {
    part backbone : PureSchemeEightPlaneBackbone;
    part tier1Ports : Tier1HostCapabilityPorts;

    connect backbone.consolePort to tier1Ports.consolePort;
    connect backbone.netAddrPort to tier1Ports.netAddrPort;
    connect backbone.lexicalPathPort to tier1Ports.lexicalPathPort;
    connect backbone.vmIntrinsicPort to tier1Ports.vmIntrinsicPort;
  }
}

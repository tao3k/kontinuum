package KontinuumTotalStdIoPortAndHostTopologyClosure {
  private import ScalarValues::*;

  part def HermeticWorld27SliceArchitecture {
    attribute physicalSliceCount : Integer = 17;
    attribute substrateSliceCount : Integer = 10;
    attribute totalSliceCount : Integer = 27;
    attribute hardGateCount : Integer = 50;
    attribute globalSccCount : Integer = 0;

    part hostEndpointsAndPathsCap : HostEndpointsAndPathsCapability;
    part hostTransportStreamPort : HostTransportStreamAndBufferedIoPort;
    part hostBinaryPortLifecycle : HostBinaryPortLifecyclePort;
    part fiftyGateEnforcer : FiftyGateBoundaryEnforcer;
  }

  part def HostEndpointsAndPathsCapability {
    attribute sliceId : String = "host.endpoints-paths";
    attribute sliceIndex : Integer = 17;
    attribute operationCount : Integer = 11;
    attribute nativeLoopback : String = "127.0.0.1";
    attribute nativeCacheRoot : String = ".cache";
    attribute nativeBuildRuntimeRoot : String = ".gerbil";
    attribute nativeModelsRoot : String = ".cache/models";
    attribute hermeticCacheRoot : String = "/hermetic/cache";
    attribute hermeticBuildRuntimeRoot : String = "/hermetic/runtime";
    attribute hermeticModelsRoot : String = "/hermetic/models";
  }

  part def HostTransportStreamAndBufferedIoPort {
    attribute ownsStdIoBoundary : Boolean = true;
    attribute streamOpCount : Integer = 10;
    attribute externalStdIoImportsAllowed : Integer = 0;
  }

  part def HostBinaryPortLifecyclePort {
    attribute binaryPortOpCount : Integer = 5;
    attribute externalRawPortOpsAllowed : Integer = 0;
  }

  part def FiftyGateBoundaryEnforcer {
    attribute gate46RawStdIoImportOutsidePort : Integer = 0;
    attribute gate47RawPortLifecycleSubu8OutsidePort : Integer = 0;
    attribute gate48HardcodedCacheBuildPathOutsidePort : Integer = 0;
    attribute gate49HardcodedLoopbackAddrOutsidePort : Integer = 0;
    attribute gate50HardcodedToolchainBinOutsidePort : Integer = 0;
  }
}

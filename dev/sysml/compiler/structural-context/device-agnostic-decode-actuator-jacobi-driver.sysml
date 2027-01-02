package DeviceAgnosticDecodeActuatorJacobiDriver {
  private import ScalarValues::*;

  part def WaveActuatorProtocol {
    attribute supportsExactPruner : Boolean;
    attribute supportsSeedUpdate : Boolean;
    attribute supportsCertifiedMoeSparse : Boolean;
  }

  part def HardwareBlindDecodeEngine {
    attribute importsConcreteDeviceAdapter : Boolean = false;
    attribute exportsLegacyMetalWrapper : Boolean = false;
    attribute usesExplicitSlotProbing : Boolean = true;
    attribute silentFaultSwallowing : Boolean = false;
    part actuator : WaveActuatorProtocol;
  }

  part def DeviceAgnosticJacobiDriver {
    attribute canonicalStructName : String = "jacobi-device-driver";
    attribute canonicalPooObject : String = "JacobiDeviceDriver.";
    attribute legacyMetalAliasCount : Integer = 0;
  }

  part def LosslessSixCounterSiliconTelemetry {
    attribute exportedCounterCount : Integer = 6;
    attribute preservesSlcRingCounters : Boolean = true;
    attribute legacyFourCounterWrapperCount : Integer = 0;
  }

  requirement def HardwareBlindActuatorDispatchReq {
    doc /* DecodeEngine consumes only WaveActuatorProtocol via explicit POO slot checks without swallowing actuator faults. */
  }

  requirement def SingleAuthorityJacobiDriverReq {
    doc /* Jacobi lookahead driver exposes only device-agnostic jacobi-device-* and JacobiDeviceDriver. interfaces with zero Metal compatibility aliases. */
  }

  requirement def LosslessSiliconTelemetryReq {
    doc /* Holographic MoE co-router exposes only the full 6-counter silicon telemetry reader preserving SLC ring hits and writes. */
  }

  part systemClosure {
    part decodeEngine : HardwareBlindDecodeEngine;
    part jacobiDriver : DeviceAgnosticJacobiDriver;
    part siliconTelemetry : LosslessSixCounterSiliconTelemetry;
  }
}

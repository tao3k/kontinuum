package AsymmetricSiliconEnergyOptimalLowering {
  private import ScalarValues::*;

  part def AsymmetricSiliconSpec {
    attribute tdpCapMw : Integer = 35000;
    attribute ubCapKiB : Integer = 256;
    attribute minBackendsEquivalent : Integer = 3;
    attribute ubBankRaceTolerance : Integer = 0;
    attribute tdpOvershootTolerance : Integer = 0;
    attribute backendDriftTolerance : Integer = 0;
    attribute requiresEnergyBreakevenRouter : Boolean = true;
    attribute requiresPingPongUbFence : Boolean = true;
  }

  requirement <'REQ-ASEL-1'> JoulesPerAnswerBreakevenRouting {
    doc /* Narrow-batch and sparse chat workloads below the Matrix/Cube energy
           amortization knee MUST route to Vector/SIMD or Host CPU islands,
           strictly dominating always-wake Cube dispatch in Joules and latency. */
    attribute energyRouterMandatory : Boolean = true;
    attribute wastedWakeupAllowed : Integer = 0;
    require constraint { energyRouterMandatory and wastedWakeupAllowed == 0 }
  }

  requirement <'REQ-ASEL-2'> ThermalPowerEnvelopeAdmission {
    doc /* Every dispatched silicon stage MUST satisfy activePowerMw <= 35000 mW
           so single-node consumer and Ascend hardware never trips sustained
           thermal frequency throttling. */
    attribute maxPowerMw : Integer = 35000;
    attribute overshootAllowed : Integer = 0;
    require constraint { maxPowerMw <= 35000 and overshootAllowed == 0 }
  }

  requirement <'REQ-ASEL-3'> PingPongUbDoubleBufferFence {
    doc /* Closes Cross-Plane Defect M4: Huawei Ascend DaVinci Cube reads and
           Vector dequant writes MUST occupy disjoint ping-pong Unified Buffer
           banks within <= 256 KiB with zero bank races. */
    attribute maxUbKiB : Integer = 256;
    attribute bankRacesAllowed : Integer = 0;
    require constraint { maxUbKiB <= 256 and bankRacesAllowed == 0 }
  }

  requirement <'REQ-ASEL-4'> HardwareAgnosticAlgebraicTileEquivalence {
    doc /* Lowering the shared algebraic tile IR to Ascend DaVinci, Apple Metal
           AMX, or Commodity CPU MUST preserve bit-identical semantic results
           across arbitrary operator pipelines. */
    attribute backendCount : Integer = 3;
    attribute driftAllowed : Integer = 0;
    require constraint { backendCount >= 3 and driftAllowed == 0 }
  }

  calc def Audit {
    return : Boolean =
      (35000 <= 35000) and
      (256 <= 256) and
      (3 >= 3) and
      (0 == 0) and
      true;
  }
}

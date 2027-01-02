// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Strict SysML v2 Structural & Behavioral Contract for Holistic Physical-World
// Port Decoupling (`std/contracts/blind-gpu-device-capability.ss`,
// `std/contracts/host-os-port-capability.ss`, and
// `runtime/substrate-bridge/blind-gpu-device-adapter.ss`).

package KontinuumPhysicalWorldPortDecoupling {
  private import ScalarValues::*;

  requirement def SoleEdgeFfiConfinementReq {
    doc /* Across all 8 pure-Scheme planes (std, profiles, compiler, kernel, models, reasoning, runtime, server), zero modules may import csrc/ffi-gpu-device except the single physical adapter runtime/substrate-bridge/blind-gpu-device-adapter.ss. */
  }

  requirement def ThirteenOpBlindGpuPortReq {
    doc /* All 13 blind GPU hardware primitives cross strictly through Tier-1 POO CLOS-MOP BlindGpuDeviceCap. with exact fail-closed sentinels when unregistered and LIFO hermetic override restoration. */
  }

  requirement def OrthogonalHostOsPortReq {
    doc /* All non-boot environment reads, OS subprocess spawns, portable executable resolution, POSIX signal delivery, and OS telemetry probes cross strictly through Tier-1 HostEnvCap., HostProcessCap., and HostOsTelemetryCap. */
  }

  part def PhysicalWorldPortDecouplingContract {
    attribute blindGpuPrimitives : Integer = 13;
    attribute allowedFfiAdaptersOutsideCsrc : Integer = 1;
    attribute controlPlaneDirectFfiImports : Integer = 0;
    attribute orthogonalPhysicalSlices : Integer = 4;
    attribute rawOsProcessSpawnsOutsidePort : Integer = 0;
    attribute nonBootRawGetenvInKernelAndRuntime : Integer = 0;
    attribute lifoScopedOverrideRestored : Boolean = true;
    attribute unregisteredGpuFailClosed : Boolean = true;
  }

  part contract : PhysicalWorldPortDecouplingContract;

  attribute witnessSoleFfiAdapter : Boolean =
    (contract.allowedFfiAdaptersOutsideCsrc == 1 and contract.controlPlaneDirectFfiImports == 0);
  attribute witnessBlindGpuSurface : Boolean =
    (contract.blindGpuPrimitives == 13 and contract.unregisteredGpuFailClosed);
  attribute witnessHostOsPortDecoupled : Boolean =
    (contract.orthogonalPhysicalSlices == 4 and
     contract.rawOsProcessSpawnsOutsidePort == 0 and
     contract.nonBootRawGetenvInKernelAndRuntime == 0 and
     contract.lifoScopedOverrideRestored);
}

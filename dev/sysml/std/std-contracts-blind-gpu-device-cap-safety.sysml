// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdContractsBlindGpuDeviceCapSafety {
  requirement def BlindGpuDeviceCapabilityPortSafety {
    doc /* std/contracts/blind-gpu-device-capability.ss enforces fail-closed
         * 13-op CLOS-MOP capability construction, O(1) wait-free CAS-prepend
         * hermetic GPU allocations with 64 MiB ceiling, checked byte-range
         * transfers, and O(1) canonical op-set sealing. */
  }

  part def BlindGpuDeviceCapabilityPort {
    attribute sourcePath : String = "std/contracts/blind-gpu-device-capability.ss";
    attribute leanProof  : String = "dev/proofs/lean/ProductionServeEnsembleDualPlane.lean";
    attribute quintSpec  : String = "dev/proofs/quint/std_contracts_blind_gpu_device_cap_safety_spec.qnt";
  }
}

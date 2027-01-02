// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdHostDevicePortCapSafety {
  requirement def StdHostDevicePortCapSafetyReq {
    doc /* Two-slice host block-device and hardware-fence wake-pipe capability
           ports enforce strict non-empty paths, valid whence and lock modes,
           buffer slice bounds before cursor CAS, exact-once close, and finite
           non-negative wake-pipe timeouts. */
  }
  part def HostDevicePortCapability {
    attribute sourceModule = "std/contracts/host-device-port-capability.ss";
    attribute quintSpec = "dev/proofs/quint/std_host_device_port_cap_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/EmmuAntiTrapFirewalls.lean";
    attribute deviceSliceCount = 2;
  }
}

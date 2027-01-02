// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdHostOsPortCapabilitySafety {
  requirement def HostOsPortCapabilitySafetyReq {
    doc /* 3-layer POO/CLOS materialization, fail-closed telemetry/signal/pid validation, and O(1) cached POSIX constants in std/contracts/host-os-port-capability.ss. */
  }
  part def HostOsPortCapabilitySubsystem {
    attribute sourceFile : String = "std/contracts/host-os-port-capability.ss";
    attribute leanProof : String = "dev/proofs/lean/UniversalExceptionAccountingAndDirectCapabilitySafety.lean";
    attribute quintSpec : String = "dev/proofs/quint/std_host_os_port_capability_safety_spec.qnt";
    attribute oracle : String = "t/conformance/std-host-os-port-capability-safety-itf-conformance.ss";
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package HostEndpointsAndPathsCapabilityConfinementAndBytePortSafety {
  requirement def R_HostEndpointsConfinementAndBytePortSafety {
    doc /* std/contracts/host-endpoints-and-paths-capability.ss must reject traversal,
           NUL, and backslash subpath injections, reject empty topology strings, and
           validate slice bounds before atomic CAS cursor transitions on byte ports. */
  }
  part def HostEndpointsAndPathsCapabilitySlice {
    attribute modulePath = "std/contracts/host-endpoints-and-paths-capability.ss";
    attribute proofFile = "dev/proofs/lean/EmmuExpertBundleSafety.lean";
    attribute quintSpec = "dev/proofs/quint/host_endpoints_and_paths_capability_confinement_and_byte_port_safety_spec.qnt";
  }
}

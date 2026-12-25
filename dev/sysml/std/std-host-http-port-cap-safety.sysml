// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package StdHostHttpPortCapSafety {
  requirement def StdHostHttpPortCapSafetyReq {
    doc /* Host HTTP server and entropy capability ports enforce 2-slice
           orthogonality, O(1) route mux dispatch, positive server connection
           and timeout bounds, strict stream slice bounds, and fail-closed EOF
           on closed hermetic readers. */
  }
  part def HostHttpPortCapability {
    attribute sourceModule = "std/contracts/host-http-port-capability.ss";
    attribute quintSpec = "dev/proofs/quint/std_host_http_port_cap_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/StateAwareCheckpointMoeAndCudaSsm.lean";
    attribute sliceCount = 2;
  }
}

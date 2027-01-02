// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerHttpPlaneEmmuFbiServingSafety {
  requirement def EmmuFbiServingReq {
    doc /* Closed 4-route O(1) LUT HTTP serving adapter for EMMU federated bloom inventory
         * telemetry, gossip, discover-peers, and prewarm with fail-closed zero-tenant and
         * non-string body guards plus eager POO contract sealing. */
  }
  part def EmmuFbiServingComponent {
    attribute sourcePath     = "server/http-plane/emmu-federated-bloom-serving.ss";
    attribute quintSpec      = "dev/proofs/quint/server_http_plane_emmu_fbi_serving_safety_spec.qnt";
    attribute leanProof      = "dev/proofs/lean/AscentTrafficGovernanceCanonicalCartridgeSealingAndAtomicResidencyHardeningSafety.lean";
    attribute admittedRoutes = 4;
  }
}

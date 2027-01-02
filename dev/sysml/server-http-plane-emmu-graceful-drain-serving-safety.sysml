// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerHttpPlaneEmmuGracefulDrainServingSafety {
  requirement def EmmuGracefulDrainServingReq {
    doc /* Closed 4-route O(1) LUT HTTP serving adapter for single-writer
         * graceful drain and staged atomic checkpoint handoff with fail-closed
         * non-string/invalid JSON guards and eager POO contract sealing. */
  }
  part def EmmuGracefulDrainServingComponent {
    attribute sourcePath     = "server/http-plane/emmu-graceful-drain-serving.ss";
    attribute quintSpec      = "dev/proofs/quint/server_http_plane_emmu_graceful_drain_serving_safety_spec.qnt";
    attribute leanProof      = "dev/proofs/lean/HandoffMeshAndPolicyJsonProtoSafety.lean";
    attribute admittedRoutes = 4;
  }
}

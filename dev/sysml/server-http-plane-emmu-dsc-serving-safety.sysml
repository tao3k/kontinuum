// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerHttpPlaneEmmuDscServingSafety {
  requirement def EmmuDscServingReq {
    doc /* Closed 4-route O(1) LUT HTTP serving adapter for crash-resumable
         * dual-slot durable streaming checkpoints with fail-closed non-string
         * body and zero-tenant guards plus eager POO contract sealing. */
  }
  part def EmmuDscServingComponent {
    attribute sourcePath     = "server/http-plane/emmu-durable-checkpoint-serving.ss";
    attribute quintSpec      = "dev/proofs/quint/server_http_plane_emmu_dsc_serving_safety_spec.qnt";
    attribute leanProof      = "dev/proofs/lean/JsonProtoServingManifestConvergenceSafety.lean";
    attribute admittedRoutes = 4;
  }
}

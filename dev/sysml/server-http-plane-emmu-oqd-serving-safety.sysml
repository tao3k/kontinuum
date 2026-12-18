// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerHttpPlaneEmmuOqdServingSafety {
  requirement def EmmuOqdServingReq {
    doc /* Plane-3 EMMU observability, quota admission, and POSIX signal auto-drain
         * HTTP adapter with 5 closed routes, lazy zero-singleton-touch unmatched
         * exit, fail-closed zero-tenant/action/signal guards, and eager POO sealing. */
  }
  part def EmmuOqdServingComponent {
    attribute sourcePath  = "server/http-plane/emmu-observability-quota-serving.ss";
    attribute quintSpec   = "dev/proofs/quint/server_http_plane_emmu_oqd_serving_safety_spec.qnt";
    attribute leanProof   = "dev/proofs/lean/ActorZeroGcPoolAndStripedMeshSafety.lean";
    attribute routeCount  = 5;
    attribute actionCount = 3;
  }
}

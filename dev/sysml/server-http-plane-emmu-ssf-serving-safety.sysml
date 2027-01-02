// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerHttpPlaneEmmuSsfServingSafety {
  requirement def EmmuSsfServingReq {
    doc /* Closed 4-route O(1) LUT short-circuit admission prior to singleton init,
         * fail-closed JSON body/tenant/cursor validation, bounded force-evict,
         * zero redundant hash-copy, and eager POO contract sealing. */
  }
  part def EmmuSsfServingComponent {
    attribute sourcePath = "server/http-plane/emmu-streaming-silicon-serving.ss";
    attribute quintSpec  = "dev/proofs/quint/server_http_plane_emmu_ssf_serving_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/TotalHttpEntropyStorageDecouplingSafety.lean";
    attribute routeCount = 4;
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerHttpPlaneEmmuRsbServingSafety {
  requirement def EmmuRsbServingReq {
    doc /* Zero-FFI 4-route O(1) LUT resumable silicon bank serving adapter,
         * zero-singleton-touch miss fast path, zero-copy JSON envelope,
         * fail-closed tenant isolation, and eager POO sealing. */
  }
  part def EmmuRsbServingComponent {
    attribute sourcePath = "server/http-plane/emmu-resumable-silicon-serving.ss";
    attribute quintSpec  = "dev/proofs/quint/server_http_plane_emmu_rsb_serving_safety_spec.qnt";
    attribute leanProof  = "dev/proofs/lean/BatchedTreeEpistemicOomSafety.lean";
    attribute routeCount = 4;
  }
}

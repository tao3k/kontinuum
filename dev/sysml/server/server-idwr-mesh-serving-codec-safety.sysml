// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerIdwrMeshServingCodecSafety {
  requirement def StandardServingCodecFirewallSafety {
    doc /* Standard Serving Protocol codec enforces fail-closed response-ID (rejecting ..
           and path separators), cache-key, and token-bound firewalls, zero-alloc ASCII
           model-family canonicalization, and O(1) immutable RFC 8594 deprecation headers. */
  }
  part def StandardServingCodec {
    attribute sourceModule = "server/http-plane/features/cluster-gateway/standard-serving-codec.ss";
    attribute quintSpec = "dev/proofs/quint/server_idwr_mesh_serving_codec_safety_spec.qnt";
    attribute leanProof = "dev/proofs/lean/Ptq1Q2tBijectionAndServeDag.lean";
    attribute deprecationRoutes = 7;
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ServerHttpDecisionStreamTypesSafety {
  requirement def DecoupledDecisionStreamTypesSafety {
    doc /* server/http-plane/features/decision-stream/types.ss enforces
         * eagerly materialized multi-family POO profiles, O(1) family and
         * chunk-kind LUTs, fail-closed checked SSE chunk construction, and
         * strict zero lock-held IO policy invariants. */
  }

  part def DecoupledDecisionStreamTypes {
    attribute sourcePath : String = "server/http-plane/features/decision-stream/types.ss";
    attribute leanProof  : String = "dev/proofs/lean/ZeroAllocStillSlabAndBitplaneTier4Safety.lean";
    attribute quintSpec  : String = "dev/proofs/quint/server_http_decision_stream_types_safety_spec.qnt";
  }
}

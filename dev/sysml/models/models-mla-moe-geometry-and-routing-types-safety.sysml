// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

package ModelsMlaMoeGeometryAndRoutingTypesSafety {
  requirement <'REQ-MODELS-MLA-MOE-TYPES-01'> MlaMoeGeometryAndRoutingTypesSafety {
    doc /* models/mla-moe/types.ss enforces positive MLA dims with even qk-rope-dim, DSA sparse-topk-blocks == 0 or >= 2, Sparse MoE 1 <= K <= E with positive moe-ffn-dim and non-negative shared-ffn-dim, and closed routing-kind alphabet. */
  }
}

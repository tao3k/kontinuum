// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ThoughtGraphAstBase.lean`
// via `LeanPoo.Quint` (`.library` pure module projection).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module thought_graph_ast_constants {
  pure val TAU_CERT_MILLI = 105
  pure val MAX_REWINDS = 3
  pure val MAX_UB_KIB = 256
  pure val MAX_CAP_BYTES = 2048
  pure val MAX_CAP_IB_BITS = 1024

  pure def maxInt(a: int, b: int): int =
    (if ((a >= b)) a else b)
}

// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Shared pure constants and arithmetic helpers for `thought_graph_ast_ascent_cegar`.

module thought_graph_ast_constants {
  pure val TAU_CERT_MILLI: int  = 105
  pure val MAX_REWINDS: int     = 3
  pure val MAX_UB_KIB: int      = 256
  pure val MAX_CAP_BYTES: int   = 2048
  pure val MAX_CAP_IB_BITS: int = 1024

  pure def maxInt(a: int, b: int): int =
    if (a >= b) a else b
}

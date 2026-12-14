// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoBase.lean`.
// Shared pure helper functions for `persistent_cps_mimo_trace_jit`.

module persistent_cps_mimo_helpers {
  pure def canonicalClass(tok: int): int =
    ((tok / 2) * 2)

  pure def sramForChunk(h: int, cf: int): int =
    ((h + cf) * 4)
}

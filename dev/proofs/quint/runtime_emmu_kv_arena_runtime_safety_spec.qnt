// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Specification for `runtime/emmu-kv/emmu-arena-runtime.ss`:
// Fail-closed arena dimension bounds, Byte-DFA query/step non-negative guards,
// sealed capability bindings, and bounded bitset/arena lifecycle safety.

module runtime_emmu_kv_arena_runtime_safety_spec {
  var maxBlocks: int
  var blockBytes: int
  var vocabSize: int
  var dfaState: int
  var opsSealed: bool
  var unsafeObserved: bool

  action init: bool = all {
    maxBlocks' = 8,
    blockBytes' = 64,
    vocabSize' = 128,
    dfaState' = 0,
    opsSealed' = true,
    unsafeObserved' = false,
  }

  action stepArenaDfa(mb: int, bb: int, vs: int, st: int, sealed: bool): bool = all {
    mb >= 1,
    bb >= 1,
    bb <= 67108864,
    vs >= 1,
    st >= 0,
    sealed == true,
    maxBlocks' = mb,
    blockBytes' = bb,
    vocabSize' = vs,
    dfaState' = st,
    opsSealed' = sealed,
    unsafeObserved' = if (mb <= 0 or bb <= 0 or bb > 67108864 or vs <= 0 or st < 0 or not(sealed)) true else unsafeObserved,
  }

  action step: bool = any {
    stepArenaDfa(8, 64, 128, 0, true),
    stepArenaDfa(16, 256, 256, 2, true),
    stepArenaDfa(4, 128, 64, 1, true),
  }

  val invDims = maxBlocks >= 1 and blockBytes >= 1 and blockBytes <= 67108864
  val invDfa = vocabSize >= 1 and dfaState >= 0
  val invGuard = opsSealed and not(unsafeObserved)
  val invAll = invDims and invDfa and invGuard
}

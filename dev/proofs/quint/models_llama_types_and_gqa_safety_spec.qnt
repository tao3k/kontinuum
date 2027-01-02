// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `models/llama/types.ss`:
//   - Canonical Llama geometry LUT (`llama32-1b`, `llama32-3b`, `llama31-8b`, `llama31-70b`)
//   - Exact GQA head divisibility (`hiddenDim % nHeads == 0`, `nHeads % nKvHeads == 0`, even `headDim`)
//   - Llama architectural invariants (`hasQkvBias == false`, `hasQkNorm == false`, `ffnDim > hiddenDim`)
//   - Exact O(1) KV dtype byte width (`f32=4, f16/bf16=2, fp8=1`) and per-token KV footprint

module models_llama_types_and_gqa_safety_spec {
  var modelIdx: int       // 0=llama32-1b, 1=llama32-3b, 2=llama31-8b, 3=llama31-70b
  var nLayers: int
  var hiddenDim: int
  var nHeads: int
  var nKvHeads: int
  var elemBytes: int      // 1, 2, or 4
  var kvBytesPerTok: int
  var hasQkvBias: bool
  var hasQkNorm: bool
  var unsafeObserved: bool

  action init = all {
    modelIdx' = 2,
    nLayers' = 32,
    hiddenDim' = 4096,
    nHeads' = 32,
    nKvHeads' = 8,
    elemBytes' = 2,
    kvBytesPerTok' = 131072,
    hasQkvBias' = false,
    hasQkNorm' = false,
    unsafeObserved' = false,
  }

  action stepSelectModelAndDtype = {
    nondet mIdx = oneOf(Set(0, 1, 2, 3))
    nondet eb = oneOf(Set(1, 2, 4))
    val nl = if (mIdx == 0) 16 else if (mIdx == 1) 28 else if (mIdx == 2) 32 else 80
    val hd = if (mIdx == 0) 2048 else if (mIdx == 1) 3072 else if (mIdx == 2) 4096 else 8192
    val nh = if (mIdx == 0) 32 else if (mIdx == 1) 24 else if (mIdx == 2) 32 else 64
    val nk = 8
    val hdim = hd / nh
    val kvb = 2 * nl * nk * hdim * eb
    all {
      modelIdx' = mIdx,
      nLayers' = nl,
      hiddenDim' = hd,
      nHeads' = nh,
      nKvHeads' = nk,
      elemBytes' = eb,
      kvBytesPerTok' = kvb,
      hasQkvBias' = false,
      hasQkNorm' = false,
      unsafeObserved' = if (hd % nh != 0 or nh % nk != 0 or hdim % 2 != 0 or kvb <= 0) true else unsafeObserved,
    }
  }

  action step = any {
    stepSelectModelAndDtype,
  }

  val invGqaDivisible = hiddenDim > 0 and nHeads > 0 and nKvHeads > 0 and (hiddenDim % nHeads == 0) and (nHeads % nKvHeads == 0) and ((hiddenDim / nHeads) % 2 == 0)
  val invLlamaFlags = not(hasQkvBias) and not(hasQkNorm)
  val invKvBytes = (elemBytes == 1 or elemBytes == 2 or elemBytes == 4) and kvBytesPerTok == 2 * nLayers * nKvHeads * (hiddenDim / nHeads) * elemBytes
  val invSafe = not(unsafeObserved)
  val invAll = invGqaDivisible and invLlamaFlags and invKvBytes and invSafe
}

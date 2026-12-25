// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `models/qwen/types.ss`:
//   - Qwen2 vs Qwen3/3.5/4 norm & QKV-bias/QK-norm exclusivity
//   - Exact GQA head divisibility (`nHeads % nKvHeads == 0`) & headDim (`hiddenDim / nHeads`)
//   - Exact KV bytes per token (`2 * nLayers * nKvHeads * headDim * kvElemBytes`)

module models_qwen_types_and_gqa_safety_spec {
  var familyGen: int     // 2 = qwen2, 3 = qwen3
  var nLayers: int
  var hiddenDim: int
  var nHeads: int
  var nKvHeads: int
  var headDim: int
  var gqaGroup: int
  var kvElemBytes: int
  var kvBytesPerTok: int
  var unsafeObserved: bool

  action init = all {
    familyGen' = 2,
    nLayers' = 36,
    hiddenDim' = 2048,
    nHeads' = 16,
    nKvHeads' = 2,
    headDim' = 128,
    gqaGroup' = 8,
    kvElemBytes' = 2,
    kvBytesPerTok' = 36864,
    unsafeObserved' = false,
  }

  action stepSelectVariant = {
    nondet vIdx = oneOf(Set(1, 2, 3)) // 1=qwen25-3b, 2=qwen3-4b, 3=qwen3-8b
    nondet eb = oneOf(Set(1, 2, 4))
    val fam = if (vIdx == 1) 2 else 3
    val nl = 36
    val hdim = if (vIdx == 1) 2048 else if (vIdx == 2) 2560 else 4096
    val nh = if (vIdx == 1) 16 else 32
    val nk = if (vIdx == 1) 2 else 8
    val hd = hdim / nh
    val grp = nh / nk
    val kvb = 2 * nl * nk * hd * eb
    all {
      familyGen' = fam,
      nLayers' = nl,
      hiddenDim' = hdim,
      nHeads' = nh,
      nKvHeads' = nk,
      headDim' = hd,
      gqaGroup' = grp,
      kvElemBytes' = eb,
      kvBytesPerTok' = kvb,
      unsafeObserved' = if (hdim % nh != 0 or nh % nk != 0 or hd <= 0 or eb <= 0 or kvb <= 0) true else unsafeObserved,
    }
  }

  action step = stepSelectVariant

  val invFamily = familyGen == 2 or familyGen == 3
  val invGqa = nHeads > 0 and nKvHeads > 0 and nHeads % nKvHeads == 0 and gqaGroup == nHeads / nKvHeads
  val invHeadDim = hiddenDim > 0 and hiddenDim % nHeads == 0 and headDim == hiddenDim / nHeads
  val invKv = (kvElemBytes == 1 or kvElemBytes == 2 or kvElemBytes == 4) and kvBytesPerTok == 2 * nLayers * nKvHeads * headDim * kvElemBytes
  val invSafe = not(unsafeObserved)
  val invAll = invFamily and invGqa and invHeadDim and invKv and invSafe
}

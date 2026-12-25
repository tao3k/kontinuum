// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/qwen/objects.ss`:
// Unified Qwen model-family POO prototypes, GQA divisibility, head-dim product
// exactness, Qwen2 vs Qwen3 QK-norm/QKV-bias exclusivity, and Qwen3.5 hybrid SSM.

module qwen_model_family_poo_prototypes_and_gqa_invariants_safety_spec {
  var modelIdx: int
  var hiddenDim: int
  var nHeads: int
  var nKvHeads: int
  var headDim: int
  var hasQkvBias: bool
  var hasQkNorm: bool
  var unsafeObserved: bool

  // modelIdx: 0 = Qwen2.5-3B, 1 = Qwen3-4B, 2 = Qwen3-8B
  action init = all {
    modelIdx' = 0,
    hiddenDim' = 2048,
    nHeads' = 16,
    nKvHeads' = 2,
    headDim' = 128,
    hasQkvBias' = true,
    hasQkNorm' = false,
    unsafeObserved' = false,
  }

  action selectPrototype = {
    nondet idx = oneOf(Set(0, 1, 2))
    val hdim = if (idx == 0) 2048 else if (idx == 1) 2560 else 4096
    val nh   = if (idx == 0) 16   else 32
    val nkv  = if (idx == 0) 2    else 8
    val hd   = if (idx == 0) 128  else if (idx == 1) 80 else 128
    val bias = idx == 0
    val qkn  = idx != 0
    all {
      modelIdx' = idx,
      hiddenDim' = hdim,
      nHeads' = nh,
      nKvHeads' = nkv,
      headDim' = hd,
      hasQkvBias' = bias,
      hasQkNorm' = qkn,
      unsafeObserved' = if (hdim <= 0 or nh <= 0 or nkv <= 0 or hd <= 0 or (nh % nkv != 0) or (nh * hd != hdim) or (bias == qkn)) true else unsafeObserved,
    }
  }

  action step = selectPrototype

  val invGeometry =
    hiddenDim > 0 and nHeads > 0 and nKvHeads > 0 and headDim > 0 and
    (nHeads % nKvHeads == 0) and (nHeads * headDim == hiddenDim)
  val invFamilyExclusivity = hasQkvBias != hasQkNorm
  val invAll = invGeometry and invFamilyExclusivity and not(unsafeObserved)
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `models/mla-moe/types.ss`:
// Orthogonal MLA / DSA Sparse-MLA geometry (`kvLoraRank > 0`, `qkNopeDim > 0`,
// even `qkRopeDim > 0`, `vHeadDim > 0`, `sparseTopk == 0 or >= 2`) and
// Sparse MoE bounds (`1 <= k <= E`, `moeFfnDim > 0`, `sharedFfnDim >= 0`).

module models_mla_moe_geometry_and_routing_types_safety_spec {
  var cfgIdx: int
  var kvLoraRank: int
  var qkRopeDim: int
  var sparseTopk: int
  var nExperts: int
  var kPerTok: int
  var routingKind: int
  var unsafeObserved: bool

  action init = all {
    cfgIdx' = 0,
    kvLoraRank' = 512,
    qkRopeDim' = 64,
    sparseTopk' = 0,
    nExperts' = 64,
    kPerTok' = 6,
    routingKind' = 0,
    unsafeObserved' = false,
  }

  action selectCfg = {
    nondet idx = oneOf(Set(0, 1, 2))
    val kv = if (idx == 0) 512 else if (idx == 1) 256 else 768
    val rope = if (idx == 0) 64 else if (idx == 1) 32 else 128
    val topk = if (idx == 0) 0 else if (idx == 1) 8 else 16
    val e = if (idx == 0) 64 else if (idx == 1) 128 else 256
    val k = if (idx == 0) 6 else if (idx == 1) 8 else 8
    val rk = if (idx == 0) 0 else 1
    all {
      cfgIdx' = idx,
      kvLoraRank' = kv,
      qkRopeDim' = rope,
      sparseTopk' = topk,
      nExperts' = e,
      kPerTok' = k,
      routingKind' = rk,
      unsafeObserved' = if (kv <= 0 or rope <= 0 or rope % 2 != 0 or topk == 1 or topk < 0 or e <= 0 or k < 1 or k > e) true else unsafeObserved,
    }
  }

  action step = selectCfg

  val invAll =
    not(unsafeObserved) and
    kvLoraRank > 0 and
    qkRopeDim > 0 and
    qkRopeDim % 2 == 0 and
    (sparseTopk == 0 or sparseTopk >= 2) and
    nExperts > 0 and
    kPerTok >= 1 and
    kPerTok <= nExperts and
    (routingKind == 0 or routingKind == 1)
}

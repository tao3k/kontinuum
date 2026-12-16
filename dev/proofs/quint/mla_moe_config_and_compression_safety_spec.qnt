// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `models/mla-moe/objects.ss`:
// MLA attention geometry validation, DSA top-k sink+tail guard, Sparse MoE
// geometry/routing admission, strict dtype latent slot bytes, and positive
// integer compression ratio invariants.

module mla_moe_config_and_compression_safety_spec {
  var kvLoraRank : int
  var qkRopeDim : int
  var sparseTopkBlocks : int
  var routedExperts : int
  var expertsPerTok : int
  var slotBytes : int
  var compressionX100 : int
  var rejectedCount : int
  var unsafeConfig : bool
  var lastAction : str

  action init = all {
    kvLoraRank' = 512,
    qkRopeDim' = 64,
    sparseTopkBlocks' = 0,
    routedExperts' = 64,
    expertsPerTok' = 8,
    slotBytes' = 1152,
    compressionX100' = 2844,
    rejectedCount' = 0,
    unsafeConfig' = false,
    lastAction' = "init",
  }

  action buildValidMlaConfig(rank: int, rope: int, topk: int, q8: bool): bool = all {
    rank > 0,
    rope > 0,
    rope % 2 == 0,
    (topk == 0 or topk >= 2),
    (not(q8) or (rank + rope) % 32 == 0),
    kvLoraRank' = rank,
    qkRopeDim' = rope,
    sparseTopkBlocks' = topk,
    routedExperts' = routedExperts,
    expertsPerTok' = expertsPerTok,
    slotBytes' = if (q8) ((rank + rope) / 32) * 34 else (rank + rope) * 2,
    compressionX100' = (2 * 64 * 128 * 100) / (rank + rope),
    rejectedCount' = rejectedCount,
    unsafeConfig' = unsafeConfig,
    lastAction' = "buildValidMlaConfig",
  }

  action buildValidMoeConfig(e: int, k: int): bool = all {
    e >= 2,
    k >= 1,
    k <= e,
    kvLoraRank' = kvLoraRank,
    qkRopeDim' = qkRopeDim,
    sparseTopkBlocks' = sparseTopkBlocks,
    routedExperts' = e,
    expertsPerTok' = k,
    slotBytes' = slotBytes,
    compressionX100' = compressionX100,
    rejectedCount' = rejectedCount,
    unsafeConfig' = unsafeConfig,
    lastAction' = "buildValidMoeConfig",
  }

  action rejectInvalidDtypeOrGeometry = all {
    kvLoraRank' = kvLoraRank,
    qkRopeDim' = qkRopeDim,
    sparseTopkBlocks' = sparseTopkBlocks,
    routedExperts' = routedExperts,
    expertsPerTok' = expertsPerTok,
    slotBytes' = slotBytes,
    compressionX100' = compressionX100,
    rejectedCount' = rejectedCount + 1,
    unsafeConfig' = if (rejectedCount < 0) true else unsafeConfig,
    lastAction' = "rejectInvalidDtypeOrGeometry",
  }

  action step = any {
    nondet r = oneOf(Set(256, 512))
    nondet d = oneOf(Set(32, 64))
    nondet t = oneOf(Set(0, 2, 8))
    nondet q8 = oneOf(Set(true, false))
    buildValidMlaConfig(r, d, t, q8),
    nondet e = oneOf(Set(16, 64, 256))
    nondet k = oneOf(Set(2, 8))
    buildValidMoeConfig(e, k),
    rejectInvalidDtypeOrGeometry,
  }

  val invAll =
    kvLoraRank > 0 and
    qkRopeDim > 0 and
    qkRopeDim % 2 == 0 and
    (sparseTopkBlocks == 0 or sparseTopkBlocks >= 2) and
    expertsPerTok >= 1 and
    expertsPerTok <= routedExperts and
    slotBytes > 0 and
    compressionX100 > 0 and
    not(unsafeConfig)
}

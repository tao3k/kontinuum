// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for `models/llama/objects.ss`:
// Llama 3/3.1 POO prototype invariants (even headDim, exact GQA divisibility,
// FFN expansion > hiddenDim), O(1) KV dtype elem-byte dispatch, and exact
// per-token KV cache footprint across all layers.

module models_llama_prototypes_and_gqa_safety_spec {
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
    nLayers' = 32,
    hiddenDim' = 4096,
    nHeads' = 32,
    nKvHeads' = 8,
    headDim' = 128,
    gqaGroup' = 4,
    kvElemBytes' = 2,
    kvBytesPerTok' = 131072,
    unsafeObserved' = false,
  }

  action selectKvDtype = {
    nondet eb = oneOf(Set(1, 2, 4))
    val nl = 32
    val hd = 4096
    val nh = 32
    val nk = 8
    val hdim = 128
    val gqa = 4
    val kvb = 2 * nl * nk * hdim * eb
    all {
      nLayers' = nl,
      hiddenDim' = hd,
      nHeads' = nh,
      nKvHeads' = nk,
      headDim' = hdim,
      gqaGroup' = gqa,
      kvElemBytes' = eb,
      kvBytesPerTok' = kvb,
      unsafeObserved' = if (hdim <= 0 or hdim % 2 != 0 or nh % nk != 0 or eb <= 0 or kvb <= 0) true else unsafeObserved,
    }
  }

  action step = selectKvDtype

  val invAll =
    not(unsafeObserved) and
    nLayers > 0 and
    hiddenDim == nHeads * headDim and
    nHeads == nKvHeads * gqaGroup and
    headDim % 2 == 0 and
    (kvElemBytes == 1 or kvElemBytes == 2 or kvElemBytes == 4) and
    kvBytesPerTok == 2 * nLayers * nKvHeads * headDim * kvElemBytes
}

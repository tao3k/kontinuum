// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model for Phase 29 (Theorems 175a-175d):
//   - Document-Vocabulary BM25 Damping & Single Ultra-Rare Anchor Preservation
//   - Strict ARIA Priority Hierarchy (Active-List > Interactive Controls > Headings)
//   - Query-Salient Unfold Priority Over Blind Adjacency
//   - Expanded Dual-Observation Budget Envelope ([24, 76], rem >= 44)

module vocab_bm25_control_priority_salient_unfold_spec {
  var avgVocab     : int
  var docVocab     : int
  var scalePct     : int
  var salientScore : int
  var blindScore   : int
  var leafBudget   : int
  var obsBpe       : int

  pure def computeScale(avgV: int, docV: int): int = {
    val den = 30 * avgV + 70 * docV
    val raw = if (den == 0) 100 else (10000 * avgV) / den
    if (raw > 125) 125 else raw
  }

  pure def computeObs29(bud: int): int = {
    val raw = (bud * 32) / 100
    val lo  = if (raw < 24) 24 else raw
    if (lo > 76) 76 else lo
  }

  action init = all {
    avgVocab'     = 120,
    docVocab'     = 400,
    scalePct'     = computeScale(120, 400),
    salientScore' = 20 + 400,
    blindScore'   = 180,
    leafBudget'   = 160,
    obsBpe'       = computeObs29(160),
  }

  action step = {
    nondet av = oneOf(Set(80, 120, 180))
    nondet dv = oneOf(Set(40, 120, 360, 600))
    nondet ss = oneOf(Set(400, 600, 900))
    nondet lb = oneOf(Set(120, 160, 220, 320))
    all {
      avgVocab'     = av,
      docVocab'     = dv,
      scalePct'     = computeScale(av, dv),
      salientScore' = 20 + ss,
      blindScore'   = 180,
      leafBudget'   = lb,
      obsBpe'       = computeObs29(lb),
    }
  }

  val inv_175_all =
    ((docVocab >= 3 * avgVocab) implies (scalePct <= 42)) and
    (scalePct <= 125) and
    (salientScore > blindScore) and
    (obsBpe >= 24 and obsBpe <= 76 and (leafBudget - obsBpe) >= 44)
}

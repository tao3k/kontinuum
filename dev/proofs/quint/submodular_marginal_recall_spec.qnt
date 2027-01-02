// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model Specification for Stage 9 Submodular Marginal-Gain Multi-Facet
// Recall, Intra-Doc Action-Transition Reserve, Unicode `Co` PUA Icon-Adjacent
// Status Capture, and BM25 Unfold Length-Normalization Monotonicity.

module submodular_marginal_recall_spec {
  var topS: int
  var directPicked: int
  var subUsed: int
  var transUsed: int
  var hop1Used: int
  var uncoveredBefore: int
  var uncoveredAfter: int
  var codepoint: int
  var isPua: bool
  var lenShort: int
  var lenLong: int
  var bm25Short: int
  var bm25Long: int

  action init = all {
    topS' = 6,
    directPicked' = 3,
    subUsed' = 1,
    transUsed' = 1,
    hop1Used' = 1,
    uncoveredBefore' = 2,
    uncoveredAfter' = 1,
    codepoint' = 58925, // 0xE62D
    isPua' = true,
    lenShort' = 40,
    lenLong' = 200,
    bm25Short' = 1400,
    bm25Long' = 450,
  }

  action stepSlotAllocation = {
    nondet ts = Set(4, 5, 6, 8).oneOf()
    nondet dp = Set(2, 3, 4).oneOf()
    nondet ub = Set(0, 1, 2, 3).oneOf()
    val effDp = if (dp > ts) ts else dp
    val rem1 = ts - effDp
    val su = if (ub > 0 and rem1 > 0) 1 else 0
    val rem2 = rem1 - su
    val tu = if (rem2 > 0) 1 else 0
    val rem3 = rem2 - tu
    val hu = if (rem3 > 0) 1 else 0
    val ua = if (su > 0 and ub > 0) ub - 1 else ub
    all {
      topS' = ts,
      directPicked' = effDp,
      subUsed' = su,
      transUsed' = tu,
      hop1Used' = hu,
      uncoveredBefore' = ub,
      uncoveredAfter' = ua,
      codepoint' = codepoint,
      isPua' = isPua,
      lenShort' = lenShort,
      lenLong' = lenLong,
      bm25Short' = bm25Short,
      bm25Long' = bm25Long,
    }
  }

  action stepPuaAndBm25 = {
    nondet cp = Set(65, 97, 20013, 30000, 57344, 58925, 63743).oneOf()
    nondet ls = Set(24, 40, 80).oneOf()
    nondet ll = Set(80, 160, 320).oneOf()
    val raw = 1000
    val avg = 64
    val s1 = (raw * 100 * avg) / (35 * avg + 65 * ls)
    val s2 = (raw * 100 * avg) / (35 * avg + 65 * ll)
    all {
      topS' = topS,
      directPicked' = directPicked,
      subUsed' = subUsed,
      transUsed' = transUsed,
      hop1Used' = hop1Used,
      uncoveredBefore' = uncoveredBefore,
      uncoveredAfter' = uncoveredAfter,
      codepoint' = cp,
      isPua' = (cp >= 57344 and cp <= 63743),
      lenShort' = ls,
      lenLong' = ll,
      bm25Short' = s1,
      bm25Long' = s2,
    }
  }

  action step = any {
    stepSlotAllocation,
    stepPuaAndBm25,
  }

  val invSlotBudgetConserved = (directPicked + subUsed + transUsed + hop1Used) <= topS
  val invNoWastedSubmodularSlot = (uncoveredBefore == 0) implies (subUsed == 0)
  val invCoverageMonotone = uncoveredAfter <= uncoveredBefore
  val invPuaDisjointAsciiAndCjk =
    ((codepoint <= 127) or (codepoint >= 19968 and codepoint <= 40959)) implies not(isPua)
  val invBm25ShorterDominates = (lenShort <= lenLong) implies (bm25Short >= bm25Long)

  val invAll =
    invSlotBudgetConserved and
    invNoWastedSubmodularSlot and
    invCoverageMonotone and
    invPuaDisjointAsciiAndCjk and
    invBm25ShorterDominates
}

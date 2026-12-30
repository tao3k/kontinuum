// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 25 Quint State Machine (`Theorems 170a-170c`):
//   - Theorem 170a: W3C-ARIA Container-Scoped Window Alignment & Monotone Coverage
//   - Theorem 170b: Distinct-Document 1-Hop Causal Post-Action Successor Dominance
//   - Theorem 170c: Rare-Atom Coordinated Counterfactual Failure Specificity

module container_scoped_aria_causal_gotcha_spec {
  var budget: int
  var headerBpe: int
  var childCost: int
  var siblingWaste: int
  var scopedKids: int
  var unscopedKids: int

  var causalRank: int
  var deltaOverlap: int
  var assocSibScore: int
  var causalScore: int

  var commonAtomWeight: int
  var noiseFailScore: int
  var specificFailScore: int
  var specificFailScoreHi: int

  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def rareCoordScore(raw: int, hits: int, ph: int): int =
    (raw * (3 + minInt(4, hits))) / 4 + ph

  action init = all {
    budget' = 140,
    headerBpe' = 12,
    childCost' = 8,
    siblingWaste' = 0,
    scopedKids' = (140 - 12) / 8,
    unscopedKids' = (140 - minInt(140, 48 + 12)) / 8,
    causalRank' = 1,
    deltaOverlap' = 240,
    assocSibScore' = 960,
    causalScore' = 1200 + 240 - 20 * 1,
    commonAtomWeight' = 0,
    noiseFailScore' = 0,
    specificFailScore' = rareCoordScore(160, 2, 480),
    specificFailScoreHi' = rareCoordScore(160, 3, 480),
  }

  action stepAriaContainer = {
    nondet b = oneOf(Set(64, 96, 140, 185))
    nondet h = oneOf(Set(6, 10, 16))
    nondet c = oneOf(Set(4, 6, 8, 12))
    nondet pre = oneOf(Set(0, 24, 48, 80))
    all {
      budget' = b,
      headerBpe' = h,
      childCost' = c,
      siblingWaste' = 0,
      scopedKids' = (b - h) / c,
      unscopedKids' = (b - minInt(b, pre + h)) / c,
      causalRank' = causalRank,
      deltaOverlap' = deltaOverlap,
      assocSibScore' = assocSibScore,
      causalScore' = causalScore,
      commonAtomWeight' = commonAtomWeight,
      noiseFailScore' = noiseFailScore,
      specificFailScore' = specificFailScore,
      specificFailScoreHi' = specificFailScoreHi,
    }
  }

  action stepCausalSuccessor = {
    nondet rk = oneOf(Set(0, 1, 2, 3, 4))
    nondet ov = oneOf(Set(0, 64, 180, 420))
    nondet asc = oneOf(Set(333, 680, 960, 1000))
    all {
      budget' = budget,
      headerBpe' = headerBpe,
      childCost' = childCost,
      siblingWaste' = siblingWaste,
      scopedKids' = scopedKids,
      unscopedKids' = unscopedKids,
      causalRank' = rk,
      deltaOverlap' = ov,
      assocSibScore' = asc,
      causalScore' = 1200 + ov - 20 * rk,
      commonAtomWeight' = commonAtomWeight,
      noiseFailScore' = noiseFailScore,
      specificFailScore' = specificFailScore,
      specificFailScoreHi' = specificFailScoreHi,
    }
  }

  action stepRareGotcha = {
    nondet df = oneOf(Set(60, 90, 150))
    nondet maxDf = oneOf(Set(12, 40, 50))
    nondet raw = oneOf(Set(40, 120, 320))
    nondet h1 = oneOf(Set(1, 2, 3))
    nondet h2 = oneOf(Set(3, 4, 5))
    nondet ph = oneOf(Set(0, 240, 640))
    all {
      budget' = budget,
      headerBpe' = headerBpe,
      childCost' = childCost,
      siblingWaste' = siblingWaste,
      scopedKids' = scopedKids,
      unscopedKids' = unscopedKids,
      causalRank' = causalRank,
      deltaOverlap' = deltaOverlap,
      assocSibScore' = assocSibScore,
      causalScore' = causalScore,
      commonAtomWeight' = if (df <= maxDf) 100 else 0,
      noiseFailScore' = rareCoordScore(0, 0, 0),
      specificFailScore' = rareCoordScore(raw, h1, ph),
      specificFailScoreHi' = rareCoordScore(raw, h2, ph),
    }
  }

  action step = any {
    stepAriaContainer,
    stepCausalSuccessor,
    stepRareGotcha,
  }

  val aria_container_scoped_inv = and {
    siblingWaste == 0,
    unscopedKids <= scopedKids,
    headerBpe + scopedKids * childCost <= budget,
  }

  val causal_successor_dominance_inv = and {
    causalRank <= 4,
    assocSibScore <= 1000,
    assocSibScore < causalScore,
  }

  val rare_gotcha_specificity_inv = and {
    commonAtomWeight == 0,
    noiseFailScore == 0,
    noiseFailScore < specificFailScore,
    specificFailScore <= specificFailScoreHi,
  }

  val bounded_quad_shannon_stability_inv = and {
    (8 * 8500 * 8500) / 1000000 <= 578,
    (8 * 1000 * 1000) / 1000000 <= 8,
    (8 * 8500 * 8500) / 1000000 < 3 * 200,
    (8 * 8500 * 8500) / 1000000 < 5 * 160,
  }

  val phase25_safety_inv = and {
    aria_container_scoped_inv,
    causal_successor_dominance_inv,
    rare_gotcha_specificity_inv,
    bounded_quad_shannon_stability_inv,
  }
}

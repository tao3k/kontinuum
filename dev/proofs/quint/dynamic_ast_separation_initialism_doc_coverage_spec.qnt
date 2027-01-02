// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Phase 26 (`Theorems 171a-171e`): Dynamic Code-Signature AST Separation,
// Pure Unicode All-Caps Initialism Projection, Document-Level Rare-Atom Union
// Coverage, Bounded Lineage/Wave-1 KV Ceiling (`< 4096`), and Dusa Open Race.

module dynamic_ast_separation_initialism_doc_coverage_spec {
  var proseAtoms: int
  var sigNoise: int
  var effSigNoise: int
  var initLen: int
  var initDf: int
  var initBonusMatch: int
  var initBonusMiss: int
  var docStarBonus: int
  var docNoiseBonus: int
  var linLabelLen: int
  var wave1TotalToks: int
  var dusaForks: int
  var mimoLanes: int
  var swaCap: int
  var leakedDeltas: int

  pure def min2(a: int, b: int): int = if (a <= b) a else b
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  pure def coord(k: int): int =
    if (k <= 0) 0 else 1 + min2(4, k - 1)

  action init = all {
    proseAtoms' = 10,
    sigNoise' = 28,
    effSigNoise' = 0,
    initLen' = 3,
    initDf' = 0,
    initBonusMatch' = 1400,
    initBonusMiss' = 0,
    docStarBonus' = 2800,
    docNoiseBonus' = 400,
    linLabelLen' = 28,
    wave1TotalToks' = 3850,
    dusaForks' = 2,
    mimoLanes' = 2,
    swaCap' = 2,
    leakedDeltas' = 0,
  }

  action stepAstAndInitialism = {
    nondet p = oneOf(Set(2, 4, 8, 14))
    nondet sn = oneOf(Set(0, 12, 32))
    nondet il = oneOf(Set(3, 4, 5, 6))
    nondet idf = oneOf(Set(0, 1, 3, 8))
    nondet eidf = oneOf(Set(120, 280, 450))
    all {
      proseAtoms' = p,
      sigNoise' = sn,
      effSigNoise' = if (p >= 4) 0 else sn,
      initLen' = il,
      initDf' = idf,
      initBonusMatch' = 5 * max2(1, eidf),
      initBonusMiss' = 0,
      docStarBonus' = docStarBonus,
      docNoiseBonus' = docNoiseBonus,
      linLabelLen' = linLabelLen,
      wave1TotalToks' = wave1TotalToks,
      dusaForks' = dusaForks,
      mimoLanes' = mimoLanes,
      swaCap' = swaCap,
      leakedDeltas' = 0,
    }
  }

  action stepDocUnionAndKvRace = {
    nondet sumN = oneOf(Set(200, 500, 900))
    nondet delta = oneOf(Set(200, 600, 1200))
    nondet kN = oneOf(Set(0, 1, 2))
    nondet kS = oneOf(Set(2, 3, 4, 5))
    nondet rawLbl = oneOf(Set(8, 28, 150))
    nondet sysT = oneOf(Set(1400, 1628))
    nondet ctxT = oneOf(Set(1200, 1550))
    nondet ansT = oneOf(Set(120, 280))
    nondet unfT = oneOf(Set(220, 420))
    nondet models = oneOf(Set(1, 2, 3, 5))
    nondet voi = oneOf(Set(1, 2, 4))
    nondet ml = oneOf(Set(1, 2, 3))
    nondet sc = oneOf(Set(1, 2, 3))
    val effKS = if (kS >= kN) kS else kN
    all {
      proseAtoms' = proseAtoms,
      sigNoise' = sigNoise,
      effSigNoise' = effSigNoise,
      initLen' = initLen,
      initDf' = initDf,
      initBonusMatch' = initBonusMatch,
      initBonusMiss' = initBonusMiss,
      docStarBonus' = ((sumN + delta) * coord(effKS)) / 2,
      docNoiseBonus' = (sumN * coord(kN)) / 2,
      linLabelLen' = min2(rawLbl, 28),
      wave1TotalToks' = sysT + ctxT + ansT + unfT,
      dusaForks' = if (models <= 1) 0 else min2(min2(voi, 3), min2(ml, sc)),
      mimoLanes' = ml,
      swaCap' = sc,
      leakedDeltas' = 0,
    }
  }

  action step = any {
    stepAstAndInitialism,
    stepDocUnionAndKvRace,
  }

  val inv171a_ast_sig_zero_interference = (proseAtoms >= 4) implies (effSigNoise == 0)
  val inv171b_initialism_strict_pos = (initLen >= 3 and initLen <= 6 and initDf <= 8) implies (initBonusMatch > initBonusMiss)
  val inv171c_doc_rare_union_dominance = docStarBonus > docNoiseBonus
  val inv171d_lineage_and_kv_ceiling = linLabelLen <= 28 and wave1TotalToks < 4096
  val inv171e_dusa_race_bounded_zero_leak =
    dusaForks <= 3 and dusaForks <= mimoLanes and dusaForks <= swaCap and leakedDeltas == 0

  val safety_inv =
    inv171a_ast_sig_zero_interference and
    inv171b_initialism_strict_pos and
    inv171c_doc_rare_union_dominance and
    inv171d_lineage_and_kv_ceiling and
    inv171e_dusa_race_bounded_zero_leak
}

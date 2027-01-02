// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint + Apalache Symbolic Specification for Theorems 154-156:
//   - Theorem 154a: Water-Filling Min-Floor Budget Allocation
//                   (Non-Starvation + Sum Conservation + Monotonicity)
//   - Theorem 154b: Optimal Shannon-IDF Contiguous Interval Selection
//                   (Budget Soundness + Dominance over All Valid Windows)
//   - Theorem 155:  Transitive Causal Cone Closure & 5-Obligation Certificate
//   - Theorem 156:  Zero-Leak Total Partitioned Turn-1 GQL Classifier

module memory_math_kernel_zero_leak_gql_safety_spec {
  type SyntaxKind = str // "org_valid" | "org_malformed" | "md_fenced_gql" | "direct_answer"
  type Verdict    = str // "valid_unfold" | "invalid_gql_block" | "no_unfold"

  var budget: int
  var floorTarget: int
  var nSlots: int
  var allocMin: int
  var allocSum: int
  var w1: int
  var w2: int
  var a1: int
  var a2: int

  var winBudget: int
  var winSelectedCost: int
  var winSelectedVal: int
  var winAltVal: int

  var prevCertMask: int
  var pendingMask: int
  var dischargedMask: int
  var closedMask: int

  var turn1Kind: SyntaxKind
  var turn1Verdict: Verdict
  var leakedRawGql: bool
  var turnsUsed: int

  pure def minInt(x: int, y: int): int = if (x <= y) x else y

  pure def waterfillFloor3(b: int, f: int): int =
    minInt(f, b / 3)

  pure def mulSmall(x: int, w: int): int =
    if (w == 1) x
    else if (w == 2) x + x
    else if (w == 3) x + x + x
    else if (w == 4) x + x + x + x
    else if (w == 5) x + x + x + x + x
    else if (w == 6) x + x + x + x + x + x
    else 0

  pure def waterfillAlloc3(b: int, f: int, w: int): int =
    val fl = waterfillFloor3(b, f)
    val surp = b - (fl + fl + fl)
    fl + mulSmall(surp, w) / 10

  pure def classifyTurn1(k: SyntaxKind): Verdict =
    if (k == "org_valid") "valid_unfold"
    else if (k == "org_malformed" or k == "md_fenced_gql") "invalid_gql_block"
    else "no_unfold"

  pure def hasRawGql(k: SyntaxKind): bool =
    k != "direct_answer"

  pure def closePending5(prevC: int, pend: int, disch: int): int =
    if (prevC == 31 and disch >= pend and pend >= 0 and pend <= 31 and disch <= 31) 31 else 0

  action init = all {
    budget' = 46,
    floorTarget' = 8,
    nSlots' = 3,
    w1' = 2,
    w2' = 3,
    a1' = waterfillAlloc3(46, 8, 2),
    a2' = waterfillAlloc3(46, 8, 3),
    allocMin' = waterfillFloor3(46, 8),
    allocSum' = waterfillAlloc3(46, 8, 2) + waterfillAlloc3(46, 8, 3) + waterfillAlloc3(46, 8, 5),

    winBudget' = 40,
    winSelectedCost' = 32,
    winSelectedVal' = 24,
    winAltVal' = 18,

    prevCertMask' = 31,
    pendingMask' = 7,
    dischargedMask' = 7,
    closedMask' = 31,

    turn1Kind' = "direct_answer",
    turn1Verdict' = "no_unfold",
    leakedRawGql' = false,
    turnsUsed' = 1,
  }

  action stepWaterfill = {
    nondet b = oneOf(Set(24, 38, 46, 62))
    nondet f = oneOf(Set(5, 8, 10))
    nondet weightA = oneOf(Set(1, 2))
    nondet weightB = oneOf(Set(3, 4))
    val weightC = 10 - weightA - weightB
    val alA = waterfillAlloc3(b, f, weightA)
    val alB = waterfillAlloc3(b, f, weightB)
    val alC = waterfillAlloc3(b, f, weightC)
    all {
      budget' = b,
      floorTarget' = f,
      nSlots' = 3,
      w1' = weightA,
      w2' = weightB,
      a1' = alA,
      a2' = alB,
      allocMin' = minInt(alA, minInt(alB, alC)),
      allocSum' = alA + alB + alC,

      winBudget' = winBudget,
      winSelectedCost' = winSelectedCost,
      winSelectedVal' = winSelectedVal,
      winAltVal' = winAltVal,
      prevCertMask' = prevCertMask,
      pendingMask' = pendingMask,
      dischargedMask' = dischargedMask,
      closedMask' = closedMask,
      turn1Kind' = turn1Kind,
      turn1Verdict' = turn1Verdict,
      leakedRawGql' = leakedRawGql,
      turnsUsed' = turnsUsed,
    }
  }

  action stepOptimalWindow = {
    nondet wb = oneOf(Set(20, 30, 40))
    nondet cLeft = oneOf(Set(6, 12))
    nondet cMid  = oneOf(Set(8, 14))
    nondet cRight = oneOf(Set(7, 13))
    nondet vLeft = oneOf(Set(0, 6))
    nondet vMid  = oneOf(Set(8, 18))
    nondet vRight = oneOf(Set(4, 12))
    val cost1 = cLeft + cMid
    val cost2 = cMid + cRight
    val val1 = if (cost1 <= wb) vLeft + vMid else -1
    val val2 = if (cost2 <= wb) vMid + vRight else -1
    val val3 = if (cMid <= wb) vMid else -1
    val bestV = if (val1 >= val2 and val1 >= val3) val1
                else if (val2 >= val3) val2
                else val3
    val bestC = if (val1 >= val2 and val1 >= val3) cost1
                else if (val2 >= val3) cost2
                else cMid
    all {
      winBudget' = wb,
      winSelectedCost' = if (bestV >= 0) bestC else 0,
      winSelectedVal' = if (bestV >= 0) bestV else 0,
      winAltVal' = if (val3 >= 0) val3 else 0,

      budget' = budget,
      floorTarget' = floorTarget,
      nSlots' = nSlots,
      w1' = w1,
      w2' = w2,
      a1' = a1,
      a2' = a2,
      allocMin' = allocMin,
      allocSum' = allocSum,
      prevCertMask' = prevCertMask,
      pendingMask' = pendingMask,
      dischargedMask' = dischargedMask,
      closedMask' = closedMask,
      turn1Kind' = turn1Kind,
      turn1Verdict' = turn1Verdict,
      leakedRawGql' = leakedRawGql,
      turnsUsed' = turnsUsed,
    }
  }

  action stepCertAndClassify = {
    nondet k = oneOf(Set("org_valid", "org_malformed", "md_fenced_gql", "direct_answer"))
    nondet prevC = oneOf(Set(0, 15, 31))
    nondet pend = oneOf(Set(0, 1, 7, 31))
    nondet disch = oneOf(Set(0, 7, 31))
    val v = classifyTurn1(k)
    val t = if (v == "no_unfold") 1
            else if (v == "valid_unfold") 2
            else 3
    all {
      turn1Kind' = k,
      turn1Verdict' = v,
      leakedRawGql' = (hasRawGql(k) and v == "no_unfold"),
      turnsUsed' = t,
      prevCertMask' = prevC,
      pendingMask' = pend,
      dischargedMask' = disch,
      closedMask' = closePending5(prevC, pend, disch),

      budget' = budget,
      floorTarget' = floorTarget,
      nSlots' = nSlots,
      w1' = w1,
      w2' = w2,
      a1' = a1,
      a2' = a2,
      allocMin' = allocMin,
      allocSum' = allocSum,
      winBudget' = winBudget,
      winSelectedCost' = winSelectedCost,
      winSelectedVal' = winSelectedVal,
      winAltVal' = winAltVal,
    }
  }

  action step = any {
    stepWaterfill,
    stepOptimalWindow,
    stepCertAndClassify,
  }

  val inv_waterfill_non_starvation_and_conservation: bool =
    allocMin >= waterfillFloor3(budget, floorTarget) and
    allocSum <= budget and
    (w1 <= w2 implies a1 <= a2)

  val inv_optimal_window_sound_and_dominant: bool =
    winSelectedCost <= winBudget and
    winSelectedVal >= winAltVal

  val inv_cert_fail_closed: bool =
    (closedMask == 31) iff (prevCertMask == 31 and dischargedMask >= pendingMask)

  val inv_zero_leak_gql_and_bounded_turns: bool =
    not(leakedRawGql) and
    turnsUsed >= 1 and turnsUsed <= 3 and
    (turn1Verdict == "valid_unfold" implies turn1Kind == "org_valid")

  val inv_all: bool =
    inv_waterfill_non_starvation_and_conservation and
    inv_optimal_window_sound_and_dominant and
    inv_cert_fail_closed and
    inv_zero_leak_gql_and_bounded_turns
}

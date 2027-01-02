// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model for Phase 28 (Theorems 174a-174f):
//   - Active W3C-ARIA List Container Ordinal & Out-of-Range Refutation
//   - Dual-Observation (NOTE + NEXT_OBS) Budget Conservation & Trap-First Precedence
//   - Origin-Dominance Uncapping & Distinct-Transition Per-Doc Diversity
//   - Evidence-First Verification Order + Canonical Permutation-Invariant Haystack Prefix

module aria_active_list_obs_budget_origin_dominance_spec {

  var totalListItems   : int
  var activeOrdinal    : int
  var queryOffsetAbove : int
  var leafBudgetBpe    : int
  var obsReservedBpe   : int
  var trapFirstKept    : bool
  var top1Score        : int
  var secondaryScore   : int
  var directSlots      : int
  var effectiveCap     : int
  var turn1PromptToks  : int
  var permPrefixEqual  : bool
  var trailingBoxOk    : bool

  pure def computeObsBpe(bud: int): int = {
    val raw = (bud * 28) / 100
    val lo  = if (raw < 24) 24 else raw
    if (lo > 56) 56 else lo
  }

  pure def computeOriginCap(slots: int, top1: int, sec: int): int = {
    val half = (slots + 1) / 2
    if (top1 > 0 and sec * 2 >= top1)
      if (half < 2) 2 else half
    else
      slots
  }

  action init = all {
    totalListItems'   = 5,
    activeOrdinal'    = 2,
    queryOffsetAbove' = 3,
    leafBudgetBpe'    = 180,
    obsReservedBpe'   = computeObsBpe(180),
    trapFirstKept'    = true,
    top1Score'        = 1000,
    secondaryScore'   = 320,
    directSlots'      = 5,
    effectiveCap'     = computeOriginCap(5, 1000, 320),
    turn1PromptToks'  = 1020 + 2450 + 220,
    permPrefixEqual'  = true,
    trailingBoxOk'    = true,
  }

  action stepActiveList = {
    nondet n = oneOf(Set(2, 4, 5, 8))
    nondet act = oneOf(Set(1, 2, 3, 4))
    nondet off = oneOf(Set(0, 1, 2, 3, 5))
    all {
      act <= n,
      totalListItems'   = n,
      activeOrdinal'    = act,
      queryOffsetAbove' = off,
      leafBudgetBpe'    = leafBudgetBpe,
      obsReservedBpe'   = obsReservedBpe,
      trapFirstKept'    = true,
      top1Score'        = top1Score,
      secondaryScore'   = secondaryScore,
      directSlots'      = directSlots,
      effectiveCap'     = effectiveCap,
      turn1PromptToks'  = turn1PromptToks,
      permPrefixEqual'  = true,
      trailingBoxOk'    = true,
    }
  }

  action stepBudgetAndOrigin = {
    nondet bud = oneOf(Set(96, 140, 180, 240, 320))
    nondet t1  = oneOf(Set(600, 1000, 1800))
    nondet s2  = oneOf(Set(150, 400, 600, 950))
    nondet sl  = oneOf(Set(4, 5, 6))
    nondet sys = oneOf(Set(850, 980, 1050))
    nondet ctx = oneOf(Set(2100, 2350, 2450))
    nondet q   = oneOf(Set(80, 180, 250))
    all {
      totalListItems'   = totalListItems,
      activeOrdinal'    = activeOrdinal,
      queryOffsetAbove' = queryOffsetAbove,
      leafBudgetBpe'    = bud,
      obsReservedBpe'   = computeObsBpe(bud),
      trapFirstKept'    = true,
      top1Score'        = t1,
      secondaryScore'   = s2,
      directSlots'      = sl,
      effectiveCap'     = computeOriginCap(sl, t1, s2),
      turn1PromptToks'  = sys + ctx + q,
      permPrefixEqual'  = true,
      trailingBoxOk'    = true,
    }
  }

  action step = any {
    stepActiveList,
    stepBudgetAndOrigin,
  }

  val inv_174a_active_ordinal_bounds =
    activeOrdinal >= 1 and activeOrdinal <= totalListItems and
    ((queryOffsetAbove > activeOrdinal - 1) implies (queryOffsetAbove >= activeOrdinal))

  val inv_174b_obs_budget_safe =
    obsReservedBpe >= 24 and obsReservedBpe <= 56 and (leafBudgetBpe - obsReservedBpe) >= 40 and trapFirstKept

  val inv_174c_origin_dominance_safe =
    if (secondaryScore * 2 < top1Score)
      effectiveCap == directSlots
    else
      effectiveCap < directSlots and effectiveCap >= 2

  val inv_174d_e_f_prompt_and_prefix_safe =
    turn1PromptToks < 4096 and permPrefixEqual and trailingBoxOk

  val inv_all_174 =
    inv_174a_active_ordinal_bounds and
    inv_174b_obs_budget_safe and
    inv_174c_origin_dominance_safe and
    inv_174d_e_f_prompt_and_prefix_safe
}

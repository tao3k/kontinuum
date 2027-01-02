// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint specification for `profiles/config/objects.ss`:
// HostSymbioticServing budget bounds (including think-min-budget <= thinking-max-tokens),
// wave pacing monotonicity, and acyclic ConfigDomainAlias resolution.

module profiles_config_domain_validation_and_alias_resolution_safety_spec {
  var sliceUs: int
  var hostSharePct: int
  var thinkMinBudget: int
  var thinkingMaxTokens: int
  var jitterPct: int
  var pacedYieldUs: int
  var aliasHops: int
  var unsafeObserved: bool

  action init = all {
    sliceUs' = 1200,
    hostSharePct' = 75,
    thinkMinBudget' = 32,
    thinkingMaxTokens' = 256,
    jitterPct' = 5,
    pacedYieldUs' = 200,
    aliasHops' = 0,
    unsafeObserved' = false,
  }

  action evaluateConfig = {
    nondet sl = oneOf(Set(100, 1200, 1500))
    nondet hs = oneOf(Set(50, 75, 100))
    nondet tmb = oneOf(Set(32, 64, 256))
    nondet tmx = oneOf(Set(256, 512, 1024))
    nondet jp = oneOf(Set(0, 5, 20))
    nondet hops = oneOf(Set(0, 1))
    val baseYield = 200
    val py = if (jp > 15) baseYield + 800 else if (hs < 60) baseYield + 300 else baseYield
    all {
      sliceUs' = sl,
      hostSharePct' = hs,
      thinkMinBudget' = tmb,
      thinkingMaxTokens' = tmx,
      jitterPct' = jp,
      pacedYieldUs' = py,
      aliasHops' = hops,
      unsafeObserved' = if (sl < 100 or sl > 1500 or hs < 10 or hs > 100 or tmb < 32 or tmx < 64 or tmb > tmx or jp < 0 or py < baseYield or hops > 8) true else unsafeObserved,
    }
  }

  action step = evaluateConfig

  val invBounds =
    sliceUs >= 100 and sliceUs <= 1500 and
    hostSharePct >= 10 and hostSharePct <= 100 and
    thinkMinBudget >= 32 and thinkingMaxTokens >= 64 and
    thinkMinBudget <= thinkingMaxTokens and
    jitterPct >= 0 and pacedYieldUs >= 200 and
    aliasHops >= 0 and aliasHops <= 8
  val invAll = invBounds and not(unsafeObserved)
}

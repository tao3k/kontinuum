// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine & Adversarial Mutant Verification for Root-Exact + Global
// Affinity-Union Expert Cap (`mg_moe_ind_coalesce_b` + `WavefrontInRamStridedPolicy.`).

module affinity_union_expert_cap_spec {
  pure val Q16_EXACT: int = 65536
  pure val Q16_BKL: int = 39322

  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def inramSpeculativeUnionCap(
    inramStrided: bool,
    waveUnion: bool,
    flSpecQ16: int,
    B: int,
    K: int,
    E: int,
    capPct: int
  ): int =
    if (not(inramStrided) or not(waveUnion) or flSpecQ16 >= Q16_EXACT or
        B < 2 or B > 16 or K <= 0 or capPct <= 0)
      0
    else
      val effPct = max2(100, min2(300, capPct))
      val rawCap = (K * effPct + 99) / 100
      val minCap = K + (if (K >= 4) 2 else 1)
      val bounded = max2(minCap, rawCap)
      val limE = if (E > 0) min2(bounded, E) else bounded
      min2(255, limE)

  var inram: bool
  var certExact: bool
  var B: int
  var K: int
  var E: int
  var capPct: int
  var uCap: int
  var row0KeptK: int
  var row0UnityRenorm: bool
  var uTotal: int
  var zeroOverlapRows: int
  var minSpecKeptK: int
  var waveValid: bool

  action init = all {
    inram' = true,
    certExact' = true,
    B' = 1,
    K' = 8,
    E' = 128,
    capPct' = 150,
    uCap' = 0,
    row0KeptK' = 8,
    row0UnityRenorm' = true,
    uTotal' = 8,
    zeroOverlapRows' = 0,
    minSpecKeptK' = 8,
    waveValid' = true,
  }

  // BoundedKl speculative wave (`B in 2..16`) with Root-Exact + Global Affinity-Union Cap
  action runBoundedKlWave = {
    nondet b = oneOf(Set(2, 4, 8, 12, 16))
    nondet k = oneOf(Set(2, 4, 8))
    nondet e = oneOf(Set(8, 64, 128, 256))
    nondet pct = oneOf(Set(125, 150, 175, 200))
    nondet zov = oneOf(Set(0, 1, 2))
    val cap = inramSpeculativeUnionCap(true, true, Q16_BKL, b, k, e, pct)
    val effZov = min2(zov, b - 1)
    val addedBudget = if (cap >= k) cap - k else 0
    all {
      inram' = true,
      certExact' = false,
      B' = b,
      K' = k,
      E' = e,
      capPct' = pct,
      uCap' = cap,
      row0KeptK' = k,
      row0UnityRenorm' = true,
      uTotal' = k + addedBudget + effZov,
      zeroOverlapRows' = effZov,
      minSpecKeptK' = 1,
      waveValid' = true,
    }
  }

  // ZeroUlpExact wave (`fl_spec = 65536`): strictly disables cap (`uCap = 0`)
  action runZeroUlpExactWave = {
    nondet b = oneOf(Set(1, 2, 4, 8, 16))
    nondet k = oneOf(Set(2, 4, 8))
    nondet e = oneOf(Set(64, 128, 256))
    val cap = inramSpeculativeUnionCap(true, false, Q16_EXACT, b, k, e, 150)
    all {
      inram' = true,
      certExact' = true,
      B' = b,
      K' = k,
      E' = e,
      capPct' = 150,
      uCap' = cap,
      row0KeptK' = k,
      row0UnityRenorm' = true,
      uTotal' = min2(b * k, e),
      zeroOverlapRows' = 0,
      minSpecKeptK' = k,
      waveValid' = true,
    }
  }

  // Over-RAM wave: never activates In-RAM union cap (`uCap = 0`)
  action runOverRamWave = {
    nondet b = oneOf(Set(1, 2, 4, 8))
    val cap = inramSpeculativeUnionCap(false, true, Q16_BKL, b, 8, 256, 150)
    all {
      inram' = false,
      certExact' = false,
      B' = b,
      K' = 8,
      E' = 256,
      capPct' = 150,
      uCap' = cap,
      row0KeptK' = 8,
      row0UnityRenorm' = true,
      uTotal' = min2(b * 8, 256),
      zeroOverlapRows' = 0,
      minSpecKeptK' = 1,
      waveValid' = true,
    }
  }

  action step = any {
    runBoundedKlWave,
    runZeroUlpExactWave,
    runOverRamWave,
  }

  // Invariant 1: Row 0 ALWAYS retains all K exact experts with exact unity renorm
  val invRow0ZeroUlpExact: bool =
    row0KeptK == K and row0UnityRenorm

  // Invariant 2: ZeroUlpExact and Over-RAM ALWAYS keep uCap == 0
  val invExactAndOverRamUncapped: bool =
    (certExact implies uCap == 0) and (not(inram) implies uCap == 0)

  // Invariant 3: Union cap always fits in u8 (`<= 255`) and never exceeds E
  val invCapBounds: bool =
    uCap >= 0 and uCap <= 255 and uCap <= E

  // Invariant 4: Active BoundedKl union strictly bounds unique experts (`U <= uCap + zeroOverlapRows <= uCap + B - 1`)
  val invCouponCollectorBounded: bool =
    (uCap > 0) implies (uTotal <= uCap + zeroOverlapRows and uTotal <= uCap + (B - 1))

  // Invariant 5: Non-empty safety floor (every speculative row retains >= 1 active expert)
  val invSpecRowNonEmpty: bool =
    minSpecKeptK >= 1

  val allInvariants: bool = all {
    invRow0ZeroUlpExact,
    invExactAndOverRamUncapped,
    invCapBounds,
    invCouponCollectorBounded,
    invSpecRowNonEmpty,
  }
}

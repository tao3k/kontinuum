// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint State Machine & Adversarial Mutant Specification for:
//   1. 4-Warp (128t) BM=8 BK=64 Compact-SRAM Hot-MoE & TG-Cached Coalescer
//   2. Protected-Span Thought Exit & Asymmetric Root-Exact Margin Certification
//   3. Scale-Invariant Near-RAM vs Deep Over-RAM Residency & Split-Ind Miss Budget

module hot_moe_w4_coalescer_asym_span_and_nearram_spec {

  pure val CERT_BKL : int = 0
  pure val CERT_ARGMAX : int = 1
  pure val CERT_ZERO_ULP : int = 2

  pure val H_LO : int = 1000
  pure val H_HI : int = 3500
  pure val H_HYST : int = 250
  pure val MIN_MARGIN_STRICT : int = 250
  pure val MIN_MARGIN_ASYM_SPAN : int = 1000
  pure val MIN_DWELL : int = 2

  pure val SRAM_CAP : int = 32768
  pure val W4_GU_SRAM : int = 5440
  pure val W4_DN_SRAM : int = 5440

  pure def minInt(a: int, b: int): int = if (a <= b) a else b
  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def clampCert(r: int): int = maxInt(0, minInt(2, r))

  pure def hotPkW4Admissible(B: int, H: int, ffE: int): bool =
    B >= 3 and B <= 8 and H > 0 and ffE > 0 and H % 64 == 0 and ffE % 64 == 0

  pure def coalTgCacheSafe(B: int, K: int): bool =
    B >= 1 and B <= 16 and K >= 1 and K <= 8 and B * K <= 128

  pure def asymSpanNextCert(curGov: int, flr: int, guard: int, dw: int,
                            fresh: bool, hMb: int, mrg: int): { gov: int, eff: int, dwell: int } = {
    val c = clampCert(curGov)
    val f = clampCert(flr)
    val g = clampCert(guard)
    val sf = maxInt(f, CERT_ARGMAX)
    if (not(fresh) or hMb < 0 or hMb > H_HI or mrg < MIN_MARGIN_STRICT) {
      val snap = maxInt(f, g)
      { gov: snap, eff: snap, dwell: 0 }
    } else if (mrg < MIN_MARGIN_ASYM_SPAN) {
      { gov: sf, eff: sf, dwell: 0 }
    } else if (hMb > H_LO) {
      if (c < CERT_ARGMAX) { gov: CERT_ARGMAX, eff: sf, dwell: 0 }
      else if (c == CERT_ZERO_ULP and hMb + H_HYST <= H_HI) {
        if (dw >= MIN_DWELL) { gov: CERT_ARGMAX, eff: sf, dwell: 0 }
        else { gov: CERT_ZERO_ULP, eff: CERT_ZERO_ULP, dwell: dw + 1 }
      } else { gov: maxInt(CERT_ARGMAX, c), eff: maxInt(sf, c), dwell: 0 }
    } else {
      if (c <= CERT_ARGMAX) { gov: CERT_ARGMAX, eff: sf, dwell: dw + 1 }
      else if (hMb + H_HYST <= H_LO) {
        if (dw >= MIN_DWELL) {
          val nxt = maxInt(CERT_ARGMAX, c - 1)
          { gov: nxt, eff: maxInt(sf, nxt), dwell: 0 }
        } else { gov: c, eff: maxInt(sf, c), dwell: dw + 1 }
      } else { gov: c, eff: maxInt(sf, c), dwell: 0 }
    }
  }

  pure def tieredOverRamCap(rawCap: int, nExp: int, topK: int,
                            modelPct: int, nearPct: int, deepPct: int): int =
    if (nExp <= 0) rawCap
    else if (modelPct >= 95) minInt(rawCap, maxInt(topK, (nExp * deepPct) / 100))
    else if (modelPct >= 55) minInt(rawCap, maxInt(topK, (nExp * nearPct) / 100))
    else rawCap

  pure def tieredMmapReserve(modelPct: int, nearRes: int, deepRes: int): int =
    if (modelPct >= 95) maxInt(nearRes, deepRes)
    else if (modelPct > 50) nearRes
    else 0

  pure def propMaxMisses(m: int, rawMm: int, cfgMin: int): int =
    minInt(m, maxInt(rawMm, minInt(12, maxInt(cfgMin, m / 4))))

  // Live state variables
  var inThought: bool
  var inCodeFence: bool
  var govRank: int
  var effRank: int
  var floorRank: int
  var calmDwell: int
  var lastModerateSnapBad: bool
  var lastW4CntOverflow: bool
  var lastTgCacheOverflow: bool
  var lastOverRamCapViolation: bool
  var lastDeepReserveViolation: bool
  var lastMissBoundViolation: bool

  action init = all {
    inThought' = true,
    inCodeFence' = false,
    govRank' = CERT_ARGMAX,
    effRank' = CERT_ARGMAX,
    floorRank' = CERT_BKL,
    calmDwell' = 0,
    lastModerateSnapBad' = false,
    lastW4CntOverflow' = false,
    lastTgCacheOverflow' = false,
    lastOverRamCapViolation' = false,
    lastDeepReserveViolation' = false,
    lastMissBoundViolation' = false,
  }

  // Action 1: Close thinking span cleanly via `streamSpanExitThought`
  action stepCloseThink = all {
    inThought' = false,
    inCodeFence' = inCodeFence,
    govRank' = if (inCodeFence) maxInt(floorRank, CERT_ARGMAX) else floorRank,
    effRank' = if (inCodeFence) maxInt(floorRank, CERT_ARGMAX) else floorRank,
    floorRank' = floorRank,
    calmDwell' = 0,
    lastModerateSnapBad' = false,
    lastW4CntOverflow' = lastW4CntOverflow,
    lastTgCacheOverflow' = lastTgCacheOverflow,
    lastOverRamCapViolation' = lastOverRamCapViolation,
    lastDeepReserveViolation' = lastDeepReserveViolation,
    lastMissBoundViolation' = lastMissBoundViolation,
  }

  // Action 2: Toggle code fence span
  action stepToggleCode = all {
    inThought' = inThought,
    inCodeFence' = not(inCodeFence),
    govRank' = if (not(inCodeFence)) maxInt(govRank, CERT_ARGMAX) else govRank,
    effRank' = if (not(inCodeFence)) maxInt(effRank, CERT_ARGMAX) else effRank,
    floorRank' = floorRank,
    calmDwell' = 0,
    lastModerateSnapBad' = false,
    lastW4CntOverflow' = lastW4CntOverflow,
    lastTgCacheOverflow' = lastTgCacheOverflow,
    lastOverRamCapViolation' = lastOverRamCapViolation,
    lastDeepReserveViolation' = lastDeepReserveViolation,
    lastMissBoundViolation' = lastMissBoundViolation,
  }

  // Action 3: Observe wave entropy & margin under protected span
  action stepObserveProtectedSpan = {
    nondet fresh = oneOf(Set(true, false))
    nondet hMb = oneOf(Set(200, 750, 1200, 2200, 3200, 4000))
    nondet mrg = oneOf(Set(100, 249, 250, 500, 999, 1000, 2500))
    val res = asymSpanNextCert(govRank, floorRank, CERT_ZERO_ULP, calmDwell, fresh, hMb, mrg)
    val modBad = fresh and hMb <= H_HI and mrg >= MIN_MARGIN_STRICT and mrg < MIN_MARGIN_ASYM_SPAN and
                 floorRank < CERT_ZERO_ULP and res.eff == CERT_ZERO_ULP
    all {
      inThought' = inThought,
      inCodeFence' = inCodeFence,
      govRank' = res.gov,
      effRank' = res.eff,
      floorRank' = floorRank,
      calmDwell' = res.dwell,
      lastModerateSnapBad' = modBad,
      lastW4CntOverflow' = lastW4CntOverflow,
      lastTgCacheOverflow' = lastTgCacheOverflow,
      lastOverRamCapViolation' = lastOverRamCapViolation,
      lastDeepReserveViolation' = lastDeepReserveViolation,
      lastMissBoundViolation' = lastMissBoundViolation,
    }
  }

  // Action 4: Exercise Hot-MoE w4 dispatch + Coalescer TG cache
  action stepDispatchHotMoe = {
    nondet B = oneOf(Set(2, 3, 4, 6, 8, 12, 16))
    nondet K = oneOf(Set(2, 4, 8))
    nondet cnt = oneOf(Set(2, 3, 4, 6, 8, 12))
    val useW4 = hotPkW4Admissible(B, 2816, 704)
    val effCnt = minInt(cnt, B)
    all {
      inThought' = inThought,
      inCodeFence' = inCodeFence,
      govRank' = govRank,
      effRank' = effRank,
      floorRank' = floorRank,
      calmDwell' = calmDwell,
      lastModerateSnapBad' = lastModerateSnapBad,
      lastW4CntOverflow' = ((useW4 and effCnt > 8) or (SRAM_CAP / W4_GU_SRAM < 5) or (SRAM_CAP / W4_DN_SRAM < 5)),
      lastTgCacheOverflow' = not(coalTgCacheSafe(B, K)),
      lastOverRamCapViolation' = lastOverRamCapViolation,
      lastDeepReserveViolation' = lastDeepReserveViolation,
      lastMissBoundViolation' = lastMissBoundViolation,
    }
  }

  // Action 5: Exercise Near-RAM vs Deep Over-RAM residency cap & Split-Ind miss bound
  action stepNearRamResidency = {
    nondet modelPct = oneOf(Set(45, 55, 69, 85, 95, 106))
    nondet rawCap = oneOf(Set(64, 120, 160, 220, 256))
    nondet layers = oneOf(Set(24, 30, 40, 64))
    val cap = tieredOverRamCap(rawCap, 256, 8, modelPct, 72, 50)
    val resMib = tieredMmapReserve(modelPct, 768, 3584)
    val mm = propMaxMisses(layers, 4, 6)
    all {
      inThought' = inThought,
      inCodeFence' = inCodeFence,
      govRank' = govRank,
      effRank' = effRank,
      floorRank' = floorRank,
      calmDwell' = calmDwell,
      lastModerateSnapBad' = lastModerateSnapBad,
      lastW4CntOverflow' = lastW4CntOverflow,
      lastTgCacheOverflow' = lastTgCacheOverflow,
      lastOverRamCapViolation' = ((cap > rawCap) or (modelPct >= 95 and cap > 128) or (modelPct == 69 and rawCap == 160 and cap < 160)),
      lastDeepReserveViolation' = ((modelPct >= 95 and resMib < 3584) or (modelPct == 69 and resMib > 768)),
      lastMissBoundViolation' = ((mm > layers) or (layers == 40 and mm != 10)),
    }
  }

  action step = any {
    stepCloseThink,
    stepToggleCode,
    stepObserveProtectedSpan,
    stepDispatchHotMoe,
    stepNearRamResidency,
  }

  val invAllSafe: bool =
    effRank >= floorRank and
    not(lastModerateSnapBad) and
    not(lastW4CntOverflow) and
    not(lastTgCacheOverflow) and
    not(lastOverRamCapViolation) and
    not(lastDeepReserveViolation) and
    not(lastMissBoundViolation)
}

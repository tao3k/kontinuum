// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine model for Asymmetric Regime Decoupling:
//   1. Regime-Stratified `tau(cert, B)` Isolation under In-RAM Asymmetric Wave-Union
//   2. Asymmetric Root-Exact Protected-Span Margin-Certified Guard (`margin >= 1000` inside spans)
//   3. Prompt-Pinned FR-Spec Tail Core Immutability & Zero-Work Idempotency

module asymmetric_regime_decoupling_spec {
  pure val H_LO: int = 1800
  pure val H_HI: int = 3500
  pure val HYST: int = 200
  pure val MIN_MARGIN_PROSE: int = 250
  pure val MIN_MARGIN_SPAN: int = 1000
  pure val MIN_DWELL: int = 4
  pure val K_FR: int = 32768
  pure val MAX_PIN: int = 1024
  pure val K_HEAD: int = 31744

  pure def clampRank(r: int): int =
    if (r <= 0) 0 else if (r == 1) 1 else 2

  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def asymmetricTauLane(inram: bool, coal: bool, rk: int): int =
    if (inram and not(coal)) 0 else clampRank(rk)

  pure def ewmaMilli(prev: int, obs: int): int =
    (prev * 4 + max2(850, min2(6000, obs))) / 5

  pure def monoTriple(t2: int, t4: int, t8: int): (int, int, int) = {
    val e8 = max2(1000, t8)
    val e4 = min2(e8, max2(1000, t4))
    val e2 = min2(e4, max2(1000, t2))
    (e2, e4, e8)
  }

  pure def nextCertState(
    asym: bool,
    curGov: int,
    callerFloor: int,
    spanGuard: int,
    dwell: int,
    inSpan: bool,
    fresh: bool,
    hMbits: int,
    marginMilli: int
  ): (int, int, int) = {
    val c = clampRank(curGov)
    val f = clampRank(callerFloor)
    val g = clampRank(spanGuard)
    val snap = max2(f, g)
    if (not(asym) and inSpan) {
      (snap, snap, 0)
    } else if (inSpan) {
      val spFloor = max2(f, 1)
      if (not(fresh) or hMbits < 0 or hMbits > H_HI or marginMilli < MIN_MARGIN_SPAN) {
        (snap, snap, 0)
      } else if (hMbits > H_LO) {
        if (c < 1) (1, spFloor, 0)
        else if (c == 2 and hMbits + HYST <= H_HI) {
          if (dwell >= MIN_DWELL) (1, spFloor, 0)
          else (2, 2, dwell + 1)
        } else (max2(1, c), max2(spFloor, c), 0)
      } else {
        if (c <= 1) (1, spFloor, dwell + 1)
        else if (hMbits + HYST <= H_LO) {
          if (dwell >= MIN_DWELL) (max2(1, c - 1), max2(spFloor, c - 1), 0)
          else (c, max2(spFloor, c), dwell + 1)
        } else (c, max2(spFloor, c), 0)
      }
    } else {
      if (not(fresh) or hMbits < 0 or hMbits > H_HI or marginMilli < MIN_MARGIN_PROSE) {
        (2, 2, 0)
      } else if (hMbits > H_LO) {
        if (c < 1) (1, max2(f, 1), 0)
        else if (c == 2 and hMbits + HYST <= H_HI) {
          if (dwell >= MIN_DWELL) (1, max2(f, 1), 0)
          else (2, 2, dwell + 1)
        } else (c, max2(f, c), 0)
      } else {
        if (c == 0) (0, f, dwell + 1)
        else if (hMbits + HYST <= H_LO) {
          if (dwell >= MIN_DWELL) (c - 1, max2(f, c - 1), 0)
          else (c, max2(f, c), dwell + 1)
        } else (c, max2(f, c), 0)
      }
    }
  }

  var inram: bool
  var coal: bool
  var asym: bool
  var callerFloor: int
  var spanGuard: int
  var inSpan: bool
  var govRank: int
  var effRank: int
  var dwell: int
  var prevGovRank: int
  var lastUnsafeSpan: bool
  var tau0_2: int
  var tau0_4: int
  var tau0_8: int
  var tau1_2: int
  var tau1_4: int
  var tau1_8: int
  var tau2_2: int
  var tau2_4: int
  var tau2_8: int
  var bklLaneTouchedByExact: bool
  var coreOverwritten: bool
  var tapeCacheInvalidated: bool
  var tailRepacks: int
  var lastTailAdded: int

  action init = all {
    nondet ir = oneOf(Set(true, false))
    nondet cl = oneOf(Set(true, false))
    nondet cf = oneOf(Set(0, 1, 2))
    val asy = ir and cl
    all {
      inram' = ir,
      coal' = cl,
      asym' = asy,
      callerFloor' = cf,
      spanGuard' = 2,
      inSpan' = false,
      govRank' = 2,
      effRank' = 2,
      dwell' = 0,
      prevGovRank' = 2,
      lastUnsafeSpan' = false,
      tau0_2' = 1250, tau0_4' = 1550, tau0_8' = 1950,
      tau1_2' = 1350, tau1_4' = 1750, tau1_8' = 2250,
      tau2_2' = 1450, tau2_4' = 1950, tau2_8' = 2550,
      bklLaneTouchedByExact' = false,
      coreOverwritten' = false,
      tapeCacheInvalidated' = false,
      tailRepacks' = 0,
      lastTailAdded' = 0,
    }
  }

  action toggleSpan = all {
    nondet sp = oneOf(Set(true, false))
    val snap = max2(callerFloor, spanGuard)
    val nextGov = if (sp and not(asym)) snap else if (sp) max2(govRank, 1) else govRank
    val nextEff = if (sp and not(asym)) snap else if (sp) max2(effRank, max2(callerFloor, 1)) else effRank
    all {
      inSpan' = sp,
      govRank' = nextGov,
      effRank' = nextEff,
      dwell' = if (sp != inSpan) 0 else dwell,
      prevGovRank' = govRank,
      lastUnsafeSpan' = false,
      inram' = inram, coal' = coal, asym' = asym, callerFloor' = callerFloor, spanGuard' = spanGuard,
      tau0_2' = tau0_2, tau0_4' = tau0_4, tau0_8' = tau0_8,
      tau1_2' = tau1_2, tau1_4' = tau1_4, tau1_8' = tau1_8,
      tau2_2' = tau2_2, tau2_4' = tau2_4, tau2_8' = tau2_8,
      bklLaneTouchedByExact' = bklLaneTouchedByExact,
      coreOverwritten' = coreOverwritten,
      tapeCacheInvalidated' = tapeCacheInvalidated,
      tailRepacks' = tailRepacks, lastTailAdded' = lastTailAdded,
    }
  }

  action observeWave = all {
    nondet fresh = oneOf(Set(true, false))
    nondet h = oneOf(Set(400, 1200, 1700, 2400, 3400, 4200))
    nondet m = oneOf(Set(100, 500, 999, 1000, 3500))
    val res = nextCertState(asym, govRank, callerFloor, spanGuard, dwell, inSpan, fresh, h, m)
    val unsafeSp = inSpan and (not(asym) or not(fresh) or h < 0 or h > H_HI or m < (4 * MIN_MARGIN_PROSE))
    all {
      prevGovRank' = govRank,
      govRank' = res._1,
      effRank' = res._2,
      dwell' = res._3,
      lastUnsafeSpan' = unsafeSp,
      inram' = inram, coal' = coal, asym' = asym, callerFloor' = callerFloor, spanGuard' = spanGuard, inSpan' = inSpan,
      tau0_2' = tau0_2, tau0_4' = tau0_4, tau0_8' = tau0_8,
      tau1_2' = tau1_2, tau1_4' = tau1_4, tau1_8' = tau1_8,
      tau2_2' = tau2_2, tau2_4' = tau2_4, tau2_8' = tau2_8,
      bklLaneTouchedByExact' = bklLaneTouchedByExact,
      coreOverwritten' = coreOverwritten,
      tapeCacheInvalidated' = tapeCacheInvalidated,
      tailRepacks' = tailRepacks, lastTailAdded' = lastTailAdded,
    }
  }

  action observeTau = all {
    nondet rk = oneOf(Set(0, 1, 2))
    nondet b = oneOf(Set(2, 4, 8))
    nondet obs = oneOf(Set(1200, 1600, 2100, 2900, 3600))
    val lane = asymmetricTauLane(inram, coal, rk)
    val t0 = if (lane == 0) monoTriple(
               if (b <= 3) ewmaMilli(tau0_2, obs) else tau0_2,
               if (b > 3 and b <= 5) ewmaMilli(tau0_4, obs) else tau0_4,
               if (b > 5) ewmaMilli(tau0_8, obs) else tau0_8
             ) else (tau0_2, tau0_4, tau0_8)
    val t1 = if (lane == 1) monoTriple(
               if (b <= 3) ewmaMilli(tau1_2, obs) else tau1_2,
               if (b > 3 and b <= 5) ewmaMilli(tau1_4, obs) else tau1_4,
               if (b > 5) ewmaMilli(tau1_8, obs) else tau1_8
             ) else (tau1_2, tau1_4, tau1_8)
    val t2 = if (lane == 2) monoTriple(
               if (b <= 3) ewmaMilli(tau2_2, obs) else tau2_2,
               if (b > 3 and b <= 5) ewmaMilli(tau2_4, obs) else tau2_4,
               if (b > 5) ewmaMilli(tau2_8, obs) else tau2_8
             ) else (tau2_2, tau2_4, tau2_8)
    val badTouch = asym and rk >= 1 and (t0._1 != tau0_2 or t0._2 != tau0_4 or t0._3 != tau0_8)
    all {
      tau0_2' = t0._1, tau0_4' = t0._2, tau0_8' = t0._3,
      tau1_2' = t1._1, tau1_4' = t1._2, tau1_8' = t1._3,
      tau2_2' = t2._1, tau2_4' = t2._2, tau2_8' = t2._3,
      bklLaneTouchedByExact' = (bklLaneTouchedByExact or badTouch),
      inram' = inram, coal' = coal, asym' = asym, callerFloor' = callerFloor, spanGuard' = spanGuard,
      inSpan' = inSpan, govRank' = govRank, effRank' = effRank, dwell' = dwell,
      prevGovRank' = prevGovRank, lastUnsafeSpan' = lastUnsafeSpan,
      coreOverwritten' = coreOverwritten, tapeCacheInvalidated' = tapeCacheInvalidated,
      tailRepacks' = tailRepacks, lastTailAdded' = lastTailAdded,
    }
  }

  action refreshFrspecTail = all {
    nondet added = oneOf(Set(0, 1, 64, 512, 1024))
    val writeIdx = K_HEAD
    val badCore = writeIdx < K_HEAD or (writeIdx + added > K_FR)
    val didPack = added > 0
    all {
      coreOverwritten' = (coreOverwritten or badCore),
      tapeCacheInvalidated' = (tapeCacheInvalidated or false),
      tailRepacks' = if (didPack) tailRepacks + 1 else tailRepacks,
      lastTailAdded' = added,
      inram' = inram, coal' = coal, asym' = asym, callerFloor' = callerFloor, spanGuard' = spanGuard,
      inSpan' = inSpan, govRank' = govRank, effRank' = effRank, dwell' = dwell,
      prevGovRank' = prevGovRank, lastUnsafeSpan' = lastUnsafeSpan,
      tau0_2' = tau0_2, tau0_4' = tau0_4, tau0_8' = tau0_8,
      tau1_2' = tau1_2, tau1_4' = tau1_4, tau1_8' = tau1_8,
      tau2_2' = tau2_2, tau2_4' = tau2_4, tau2_8' = tau2_8,
      bklLaneTouchedByExact' = bklLaneTouchedByExact,
    }
  }

  action calmObserveWave = all {
    val res = nextCertState(asym, govRank, callerFloor, spanGuard, dwell, inSpan, true, 400, 3500)
    val unsafeSp = inSpan and not(asym)
    all {
      prevGovRank' = govRank,
      govRank' = res._1,
      effRank' = res._2,
      dwell' = res._3,
      lastUnsafeSpan' = unsafeSp,
      inram' = inram, coal' = coal, asym' = asym, callerFloor' = callerFloor, spanGuard' = spanGuard, inSpan' = inSpan,
      tau0_2' = tau0_2, tau0_4' = tau0_4, tau0_8' = tau0_8,
      tau1_2' = tau1_2, tau1_4' = tau1_4, tau1_8' = tau1_8,
      tau2_2' = tau2_2, tau2_4' = tau2_4, tau2_8' = tau2_8,
      bklLaneTouchedByExact' = bklLaneTouchedByExact,
      coreOverwritten' = coreOverwritten,
      tapeCacheInvalidated' = tapeCacheInvalidated,
      tailRepacks' = tailRepacks, lastTailAdded' = lastTailAdded,
    }
  }

  action step = any {
    toggleSpan,
    observeWave,
    calmObserveWave,
    observeTau,
    refreshFrspecTail,
  }

  val inv_caller_floor_respected = effRank >= callerFloor
  val inv_zero_ulp_immutable = (callerFloor == 2) implies (effRank == 2)
  val inv_unsafe_span_snaps_exact = lastUnsafeSpan implies (effRank == max2(callerFloor, spanGuard) and dwell == 0)
  val inv_non_asym_span_always_exact = (not(asym) and inSpan) implies (effRank >= max2(callerFloor, spanGuard))
  val inv_span_at_least_argmax = inSpan implies (effRank >= max2(callerFloor, 1))
  val inv_no_two_level_drop = (prevGovRank == 2) implies (govRank >= 1)
  val inv_tau_non_interference = not(bklLaneTouchedByExact)
  val inv_tau_monotone_all_lanes =
    1000 <= tau0_2 and tau0_2 <= tau0_4 and tau0_4 <= tau0_8 and
    1000 <= tau1_2 and tau1_2 <= tau1_4 and tau1_4 <= tau1_8 and
    1000 <= tau2_2 and tau2_2 <= tau2_4 and tau2_4 <= tau2_8
  val inv_frspec_core_and_tape_safe = not(coreOverwritten) and not(tapeCacheInvalidated)

  val all_invariants = all {
    inv_caller_floor_respected,
    inv_zero_ulp_immutable,
    inv_unsafe_span_snaps_exact,
    inv_non_asym_span_always_exact,
    inv_span_at_least_argmax,
    inv_no_two_level_drop,
    inv_tau_non_interference,
    inv_tau_monotone_all_lanes,
    inv_frspec_core_and_tape_safe,
  }
}

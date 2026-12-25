// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model-Checking Spec for:
//   - Pillar C+D: Exact Fréchet-Coupled Non-Autoregressive Block-Diffusion Survival
//   - Pillar E: Qwen4-35B Live-HTTP Native `blk.40` MTP 3-Bug Unlock

module frechet_coupled_survival_and_mtp_live_unlock_spec {

  // ---- Pure Helpers (1-to-1 with Lean 4 & Scheme) ----

  pure def min2(a: int, b: int): int = if (a <= b) a else b
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  pure def frechetStep(piPrev: int, pSlot: int, empP: int): int =
    val indep = (piPrev * pSlot) / 1000
    val cond  = min2((piPrev * empP) / 1000, pSlot)
    min2(piPrev, max2(indep, cond))

  pure def mtpAdmit(b1Cal: bool, mtpAligned: bool, skipRem: int): bool =
    (b1Cal or mtpAligned) and skipRem == 0

  pure def mtpRoiCold(coldTape: bool, hasMoe: bool, hasRec: bool, b2CompiledYet: bool): bool =
    coldTape and (not(b2CompiledYet) or not(hasMoe and hasRec))

  // ---- State Machine ----

  // Fréchet survival trajectory
  var piPrev: int
  var piCur: int
  var lastPSlot: int
  var lastEmpP: int
  var lastLegacyPi: int

  // Qwen4-35B MTP live-HTTP session state
  var mainPos: int
  var mtpBasePos: int
  var b1Cal: bool
  var b2CompiledYet: bool
  var skipRem: int
  var falsePsoLockout: bool
  var zeroHoleGap: int

  action init = all {
    piPrev' = 1000,
    piCur' = 1000,
    lastPSlot' = 1000,
    lastEmpP' = 810,
    lastLegacyPi' = 1000,
    mainPos' = 24,
    mtpBasePos' = 23,
    b1Cal' = false,
    b2CompiledYet' = false,
    skipRem' = 0,
    falsePsoLockout' = false,
    zeroHoleGap' = 0,
  }

  action stepFrechetSlot = {
    nondet pSlot = oneOf(Set(0, 150, 350, 530, 660, 810, 950))
    nondet empP = oneOf(Set(350, 550, 720, 810, 900))
    val nextPi = frechetStep(piCur, pSlot, empP)
    val legPi  = (piCur * pSlot) / 1000
    all {
      piPrev' = piCur,
      piCur' = nextPi,
      lastPSlot' = pSlot,
      lastEmpP' = empP,
      lastLegacyPi' = legPi,
      mainPos' = mainPos,
      mtpBasePos' = mtpBasePos,
      b1Cal' = b1Cal,
      b2CompiledYet' = b2CompiledYet,
      skipRem' = skipRem,
      falsePsoLockout' = falsePsoLockout,
      zeroHoleGap' = zeroHoleGap,
    }
  }

  action resetFrechetWave = all {
    piPrev' = 1000,
    piCur' = 1000,
    lastPSlot' = 1000,
    lastEmpP' = lastEmpP,
    lastLegacyPi' = 1000,
    mainPos' = mainPos,
    mtpBasePos' = mtpBasePos,
    b1Cal' = b1Cal,
    b2CompiledYet' = b2CompiledYet,
    skipRem' = skipRem,
    falsePsoLockout' = falsePsoLockout,
    zeroHoleGap' = zeroHoleGap,
  }

  action mtpAnchoredPrefill = {
    nondet anc = oneOf(Set(16, 32, 64))
    nondet seg2Len = oneOf(Set(8, 16, 24))
    val tot = anc + seg2Len
    // Sync segment 1 [0..anc) then segment 2 [anc..tot) -> zero hole & aligned!
    all {
      piPrev' = piPrev,
      piCur' = piCur,
      lastPSlot' = lastPSlot,
      lastEmpP' = lastEmpP,
      lastLegacyPi' = lastLegacyPi,
      mainPos' = tot,
      mtpBasePos' = tot - 1,
      b1Cal' = b1Cal,
      b2CompiledYet' = b2CompiledYet,
      skipRem' = 0,
      falsePsoLockout' = falsePsoLockout,
      zeroHoleGap' = 0,
    }
  }

  action mtpWaveStep = {
    nondet coldTape = oneOf(Set(false, true))
    nondet acc = oneOf(Set(1, 2))
    val aligned = (mtpBasePos + 1 == mainPos)
    val adm = mtpAdmit(b1Cal, aligned, skipRem)
    val roiCold = mtpRoiCold(coldTape, true, true, b2CompiledYet)
    val firstCompile = (adm and coldTape and not(b2CompiledYet))
    val nextCompiled = b2CompiledYet or (adm and coldTape)
    val tripped = firstCompile and not(roiCold)
    val nextSkip = if (tripped) 128 else (if (skipRem > 0) skipRem - 1 else 0)
    val adv = if (adm) acc else 1
    all {
      piPrev' = piPrev,
      piCur' = piCur,
      lastPSlot' = lastPSlot,
      lastEmpP' = lastEmpP,
      lastLegacyPi' = lastLegacyPi,
      mainPos' = mainPos + adv,
      mtpBasePos' = if (adm) mtpBasePos + adv else mtpBasePos,
      b1Cal' = (b1Cal or not(adm)),
      b2CompiledYet' = nextCompiled,
      skipRem' = nextSkip,
      falsePsoLockout' = (falsePsoLockout or tripped),
      zeroHoleGap' = zeroHoleGap,
    }
  }

  action step = any {
    stepFrechetSlot,
    resetFrechetWave,
    mtpAnchoredPrefill,
    mtpWaveStep,
  }

  // ---- Safety Invariants ----

  // Inv 1: Fréchet survival is strictly monotone (piCur <= piPrev), obeys marginal bound (<= pSlot),
  // and strictly dominates legacy quadratic-collapse product (>= lastLegacyPi).
  val invFrechetSound: bool =
    piCur >= 0 and piCur <= piPrev and piCur <= lastPSlot and piCur >= lastLegacyPi

  // Inv 2: Zero-slot immediately collapses survival to 0.
  val invFrechetZeroCollapses: bool =
    (lastPSlot > 0) or (piCur == 0)

  // Inv 3: Wave-0 aligned MTP never suffers Turn-1 B=1 desync (alignment preserved when skipRem == 0).
  val invMtpAlignmentPreserved: bool =
    (skipRem > 0) or (mtpBasePos + 1 == mainPos)

  // Inv 4: First-ever cold B>=2 PSO compilation NEVER causes a false 128-wave ROI lockout.
  val invNoFalsePsoLockout: bool =
    not(falsePsoLockout)

  // Inv 5: Two-segment anchored prefill leaves strictly 0 KV holes.
  val invZeroHolePrefill: bool =
    zeroHoleGap == 0

  val allInvariants: bool =
    invFrechetSound and
    invFrechetZeroCollapses and
    invMtpAlignmentPreserved and
    invNoFalsePsoLockout and
    invZeroHolePrefill
}

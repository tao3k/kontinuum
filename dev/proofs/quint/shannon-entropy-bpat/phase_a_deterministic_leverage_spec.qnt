// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Coupled Quint Model for Phase A Deterministic Leverage Amplification:
//   1. Over-RAM 1-CB Split-Indirect `B in 1..8` with byte-level recurrent
//      safety verification, cold-expert misses, and in-place post-A_m recovery
//      (ZERO GDN persistent-state mutations on B in 2..8).
//   2. DFlash Single-Authority In-RAM Governor + Bellman Post-Diffusion
//      Sunk-Cost Width Selector + 4-Point Monotone `tau(2, 4, 8, 16)`.

module phase_a_deterministic_leverage_spec {
  pure val MAX_IND_B = 8
  pure val N_LAYERS = 40
  pure val RES_BYTES = 8192

  // --- Pure Functions (1-to-1 with Lean 4 & Gerbil Scheme) ---

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b
  pure def minInt(a: int, b: int): int = if (a <= b) a else b

  pure def sunkCostWidthAdmissible(
    elMilli: int, tauMilli: int, cObsMilli: int, epsMilli: int, maxObsMilli: int
  ): bool =
    and {
      cObsMilli <= maxObsMilli,
      elMilli > 1000,
      elMilli * (1000 + cObsMilli) > (1000 + epsMilli) * (maxInt(1000, tauMilli) + cObsMilli)
    }

  pure def singleAuthorityDflashAdmissible(
    inramStrided: bool, roiAdmitted: bool, vetoCdRem: int, innerCdRem: int, overramPreDraftOk: bool
  ): bool =
    if (not(roiAdmitted)) false
    else if (vetoCdRem > 0) false
    else if (inramStrided) true
    else (innerCdRem == 0 and overramPreDraftOk)

  pure def monotoneTauQuad(t2: int, t4: int, t8: int, t16: int): { e2: int, e4: int, e8: int, e16: int } = {
    val e16 = maxInt(1000, t16)
    val e8  = minInt(e16, maxInt(1000, t8))
    val e4  = minInt(e8,  maxInt(1000, t4))
    val e2  = minInt(e4,  maxInt(1000, t2))
    { e2: e2, e4: e4, e8: e8, e16: e16 }
  }

  // Tape recurrent safety check for B in 1..8
  // `gdnWriteS`: whether any GDN recurrence in tape writes S_all
  // `convRo`: whether GDN conv1d has ro_flag bit0 set
  // `patchedGated`: whether stateful ops are patched to `_gated`
  pure def splitIndTapeSafe(B: int, hasRec: bool, patchedGated: bool, convRo: bool, gdnWriteS: bool): bool =
    if (not(hasRec)) true
    else if (B == 1) patchedGated and (not(gdnWriteS))
    else if (B >= 2 and B <= MAX_IND_B) patchedGated and convRo and (not(gdnWriteS))
    else false

  pure def splitIndRowFloor(B: int, rowIdx: int, flEff: int, rawFloor: int): int =
    if (rawFloor >= 65536) 65536
    else if (B <= 1 or rowIdx == 0) flEff
    else minInt(flEff, 39322)

  // --- Coupled State Machine ---
  var gdnCorrupted: bool
  var zeroUlpViolated: bool
  var saveResOverflow: bool
  var sunkCostViolated: bool
  var vetoViolated: bool
  var tau2: int
  var tau4: int
  var tau8: int
  var tau16: int
  var vetoCd: int
  var innerCd: int
  var splitWavesOk: int
  var splitRecoveries: int
  var dflashAdmits: int
  var dflashSunkSaves: int

  action init = all {
    gdnCorrupted' = false,
    zeroUlpViolated' = false,
    saveResOverflow' = false,
    sunkCostViolated' = false,
    vetoViolated' = false,
    tau2' = 1250,
    tau4' = 1550,
    tau8' = 1950,
    tau16' = 2400,
    vetoCd' = 0,
    innerCd' = 0,
    splitWavesOk' = 0,
    splitRecoveries' = 0,
    dflashAdmits' = 0,
    dflashSunkSaves' = 0,
  }

  // Step 1: Execute a 1-CB Split-Indirect wave for B in 1..8 with adversarial
  // recurrent flags, certificate floors, and random cold-expert misses.
  action stepSplitIndWave = {
    nondet B = oneOf(Set(1, 2, 4, 6, 8))
    nondet hasRec = oneOf(Set(true, false))
    nondet patchedGated = oneOf(Set(true, false))
    nondet convRo = oneOf(Set(true, false))
    nondet gdnWriteS = oneOf(Set(true, false))
    nondet rawFloor = oneOf(Set(39322, 52429, 65536))
    nondet missLayer = oneOf(Set(-1, 0, 12, 39))
    val safe = splitIndTapeSafe(B, hasRec, patchedGated, convRo, gdnWriteS)
    val flRoot = splitIndRowFloor(B, 0, 42598, rawFloor)
    val flSpec = splitIndRowFloor(B, 1, 42598, rawFloor)
    val exactBad = (rawFloor >= 65536) and (flRoot != 65536 or flSpec != 65536)
    val rootOrderBad = flRoot < flSpec
    val endByte = (if (missLayer >= 0) missLayer else 0) * MAX_IND_B * RES_BYTES + B * RES_BYTES
    val overflow = safe and (endByte > N_LAYERS * MAX_IND_B * RES_BYTES)
    val recMutOnBatchMiss = safe and hasRec and (B >= 2) and (missLayer >= 0) and (gdnWriteS or not(convRo))
    all {
      gdnCorrupted' = (gdnCorrupted or recMutOnBatchMiss),
      zeroUlpViolated' = (zeroUlpViolated or exactBad or rootOrderBad),
      saveResOverflow' = (saveResOverflow or overflow),
      sunkCostViolated' = sunkCostViolated,
      vetoViolated' = vetoViolated,
      tau2' = tau2, tau4' = tau4, tau8' = tau8, tau16' = tau16,
      vetoCd' = vetoCd, innerCd' = innerCd,
      splitWavesOk' = if (safe) splitWavesOk + 1 else splitWavesOk,
      splitRecoveries' = if (safe and missLayer >= 0) splitRecoveries + 1 else splitRecoveries,
      dflashAdmits' = dflashAdmits,
      dflashSunkSaves' = dflashSunkSaves,
    }
  }

  // Step 2: Execute a DFlash Single-Authority + Bellman Post-Diffusion wave
  // with noisy tau updates and periodic loop veto transitions.
  action stepDflashWave = {
    nondet inram = oneOf(Set(true, false))
    nondet roiAdm = oneOf(Set(true, false))
    nondet preOk = oneOf(Set(true, false))
    nondet elMilli = oneOf(Set(1100, 1650, 2400, 4850, 6230))
    nondet cObsMilli = oneOf(Set(0, 180, 200, 300))
    nondet widthIdx = oneOf(Set(2, 4, 8, 16))
    nondet obsTau = oneOf(Set(1100, 1450, 2100, 2600, 3300))
    nondet triggerVeto = oneOf(Set(true, false))
    val allowed = singleAuthorityDflashAdmissible(inram, roiAdm, vetoCd, innerCd, preOk)
    val badVeto = allowed and (vetoCd > 0)
    val tauSel =
      if (widthIdx == 2) tau2
      else if (widthIdx == 4) tau4
      else if (widthIdx == 8) tau8
      else tau16
    val adm = allowed and sunkCostWidthAdmissible(elMilli, tauSel, cObsMilli, 20, 600)
    // Verify Bellman invariant: whenever admitted, realized cost/tok strictly beats B=1 rejection!
    val badSunk = adm and not((maxInt(1000, tauSel) + cObsMilli) * 1000 < elMilli * (1000 + cObsMilli))
    val legacyWouldReject = not(elMilli * 1000 > 1030 * (maxInt(1000, tauSel) + cObsMilli))
    val raw2  = if (adm and widthIdx == 2)  (tau2 * 4 + obsTau) / 5 else tau2
    val raw4  = if (adm and widthIdx == 4)  (tau4 * 4 + obsTau) / 5 else tau4
    val raw8  = if (adm and widthIdx == 8)  (tau8 * 4 + obsTau) / 5 else tau8
    val raw16 = if (adm and widthIdx == 16) (tau16 * 4 + obsTau) / 5 else tau16
    val proj  = monotoneTauQuad(raw2, raw4, raw8, raw16)
    val nextVeto = if (triggerVeto) 3 else maxInt(0, vetoCd - 1)
    val nextInner = if (not(adm) and allowed) minInt(8, innerCd + 2) else maxInt(0, innerCd - 1)
    all {
      gdnCorrupted' = gdnCorrupted,
      zeroUlpViolated' = zeroUlpViolated,
      saveResOverflow' = saveResOverflow,
      sunkCostViolated' = (sunkCostViolated or badSunk),
      vetoViolated' = (vetoViolated or badVeto),
      tau2' = proj.e2, tau4' = proj.e4, tau8' = proj.e8, tau16' = proj.e16,
      vetoCd' = nextVeto,
      innerCd' = nextInner,
      splitWavesOk' = splitWavesOk,
      splitRecoveries' = splitRecoveries,
      dflashAdmits' = if (adm) dflashAdmits + 1 else dflashAdmits,
      dflashSunkSaves' = if (adm and legacyWouldReject) dflashSunkSaves + 1 else dflashSunkSaves,
    }
  }

  action step = any { stepSplitIndWave, stepDflashWave }

  val invZeroGdnCorruption = not(gdnCorrupted)
  val invZeroUlpExactPreserved = not(zeroUlpViolated)
  val invSaveResBounds = not(saveResOverflow)
  val invSunkCostDominance = not(sunkCostViolated)
  val invHardLoopVeto = not(vetoViolated)
  val invMonotoneTauQuad = (1000 <= tau2) and (tau2 <= tau4) and (tau4 <= tau8) and (tau8 <= tau16)

  val allInvariants = and {
    invZeroGdnCorruption,
    invZeroUlpExactPreserved,
    invSaveResBounds,
    invSunkCostDominance,
    invHardLoopVeto,
    invMonotoneTauQuad,
  }
}

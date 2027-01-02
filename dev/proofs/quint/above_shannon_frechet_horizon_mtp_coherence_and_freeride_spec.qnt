// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine: Above-Shannon Fréchet-Coupled DFlash Horizon Activation,
// Cooldown & Non-MTP-Wave-Invariant Inductive MTP KV Alignment, and Zero-Byte Over-RAM
// Decode Wave-Union Free-Ride Mass Recovery.

module above_shannon_frechet_horizon_mtp_coherence_and_freeride_spec {
  pure def MAX_SEQ = 64

  pure def mtpAligned(basePos: int, mainPos: int): bool =
    mainPos >= 1 and basePos + 1 == mainPos

  pure def frechetEmpP(rawEmpP: int): int =
    if (rawEmpP <= 0) 0
    else if (rawEmpP < 250) 250
    else if (rawEmpP > 920) 920
    else rawEmpP

  pure def calQ16Cap(fEmpP: int): int =
    if (fEmpP > 0) 88474 else 147456

  pure def effectiveCalQ16(p1Milli: int, calQ16: int, fEmpP: int): int =
    if (p1Milli < 300) 65536
    else {
      val cap = calQ16Cap(fEmpP)
      val c1 = if (calQ16 > cap) cap else calQ16
      if (c1 < 65536) 65536 else c1
    }

  pure def nonMtpPostSync(nAcc: int, baseAfterPre: int, newMain: int): int =
    if (nAcc >= 2 and baseAfterPre + nAcc == newMain and newMain + 1 < MAX_SEQ)
      nAcc - 1
    else 0

  // State variables
  var hasMtpSlot: bool
  var mtpBasePos: int
  var mainPos: int
  var mtpInCooldown: bool
  var hardEscape: bool

  // DFlash Fréchet horizon & quantum-fill calibration parity
  var rawEmpPMilli: int
  var mainCalCap: int
  var qfillCalCap: int
  var lastP1Milli: int
  var lastEffCalQ16: int

  // Over-RAM decode wave-union free-ride recovery accounting
  var extraColdDma: int
  var lastPrunedMass: int
  var lastRecoveredMass: int

  action init = all {
    hasMtpSlot' = true,
    mtpBasePos' = 3,
    mainPos' = 4,
    mtpInCooldown' = false,
    hardEscape' = false,
    rawEmpPMilli' = 550,
    mainCalCap' = 88474,
    qfillCalCap' = 88474,
    lastP1Milli' = 750,
    lastEffCalQ16' = 78643,
    extraColdDma' = 0,
    lastPrunedMass' = 600,
    lastRecoveredMass' = 850,
  }

  // Action 1: MTP B=2 speculative wave (accepts 1 or 2 tokens)
  action stepMtpWave = {
    nondet nAcc = oneOf(Set(1, 2))
    all {
      hasMtpSlot,
      not(mtpInCooldown),
      not(hardEscape),
      mtpAligned(mtpBasePos, mainPos),
      mainPos + nAcc + 1 < MAX_SEQ,
      // dr = 1 -> keep = min(nAcc, 1) = 1; bonus = 1 iff nAcc == 2 -> delta = nAcc!
      mtpBasePos' = mtpBasePos + nAcc,
      mainPos' = mainPos + nAcc,
      mtpInCooldown' = (nAcc == 1),
      hasMtpSlot' = hasMtpSlot,
      hardEscape' = hardEscape,
      rawEmpPMilli' = rawEmpPMilli,
      mainCalCap' = mainCalCap,
      qfillCalCap' = qfillCalCap,
      lastP1Milli' = lastP1Milli,
      lastEffCalQ16' = lastEffCalQ16,
      extraColdDma' = extraColdDma,
      lastPrunedMass' = lastPrunedMass,
      lastRecoveredMass' = lastRecoveredMass,
    }
  }

  // Action 2: Non-MTP B=1 wave during cooldown or hard-escape (MUST still run pre-sync!)
  action stepB1Wave = {
    nondet nxtCd = oneOf(Set(true, false))
    nondet nxtEsc = oneOf(Set(true, false))
    all {
      hasMtpSlot,
      mtpAligned(mtpBasePos, mainPos),
      mtpBasePos + 2 < MAX_SEQ,
      // Cooldown-invariant pre-sync advances mtpBasePos by +1 BEFORE B=1 target step
      mtpBasePos' = mtpBasePos + 1,
      mainPos' = mainPos + 1,
      mtpInCooldown' = nxtCd,
      hardEscape' = nxtEsc,
      hasMtpSlot' = hasMtpSlot,
      rawEmpPMilli' = rawEmpPMilli,
      mainCalCap' = mainCalCap,
      qfillCalCap' = qfillCalCap,
      lastP1Milli' = lastP1Milli,
      lastEffCalQ16' = lastEffCalQ16,
      extraColdDma' = extraColdDma,
      lastPrunedMass' = lastPrunedMass,
      lastRecoveredMass' = lastRecoveredMass,
    }
  }

  // Action 3: Non-MTP B>=2 wave (suffix / epistemic-ctx winning priority over MTP)
  action stepNonMtpBatchWave = {
    nondet nAcc = oneOf(Set(1, 2, 3, 4))
    val base1 = mtpBasePos + 1
    val newMain = mainPos + nAcc
    val post = nonMtpPostSync(nAcc, base1, newMain)
    all {
      hasMtpSlot,
      mtpAligned(mtpBasePos, mainPos),
      newMain + 1 < MAX_SEQ,
      mtpBasePos' = base1 + post,
      mainPos' = newMain,
      hasMtpSlot' = hasMtpSlot,
      mtpInCooldown' = mtpInCooldown,
      hardEscape' = hardEscape,
      rawEmpPMilli' = rawEmpPMilli,
      mainCalCap' = mainCalCap,
      qfillCalCap' = qfillCalCap,
      lastP1Milli' = lastP1Milli,
      lastEffCalQ16' = lastEffCalQ16,
      extraColdDma' = extraColdDma,
      lastPrunedMass' = lastPrunedMass,
      lastRecoveredMass' = lastRecoveredMass,
    }
  }

  // Action 4: DFlash Fréchet horizon & quantum-fill calibration wave
  action stepDflashFrechetWave = {
    nondet emp = oneOf(Set(0, 200, 550, 750, 950))
    nondet p1 = oneOf(Set(150, 299, 300, 750, 920))
    nondet calQ = oneOf(Set(65536, 80000, 88474, 120000, 147456))
    val fEmp = frechetEmpP(emp)
    val cap = calQ16Cap(fEmp)
    val eff = effectiveCalQ16(p1, calQ, fEmp)
    all {
      rawEmpPMilli' = emp,
      mainCalCap' = cap,
      qfillCalCap' = cap,
      lastP1Milli' = p1,
      lastEffCalQ16' = eff,
      hasMtpSlot' = hasMtpSlot,
      mtpBasePos' = mtpBasePos,
      mainPos' = mainPos,
      mtpInCooldown' = mtpInCooldown,
      hardEscape' = hardEscape,
      extraColdDma' = extraColdDma,
      lastPrunedMass' = lastPrunedMass,
      lastRecoveredMass' = lastRecoveredMass,
    }
  }

  // Action 5: Over-RAM decode wave-union free-ride recovery wave
  action stepOverRamFreerideWave = {
    nondet tier1Mass = oneOf(Set(100, 250, 400, 600))
    nondet coldStagedRow0 = oneOf(Set(0, 150, 300))
    nondet freeRideOverlap = oneOf(Set(0, 100, 250))
    val pruned = tier1Mass + coldStagedRow0
    val recovered = pruned + freeRideOverlap
    all {
      // Zero extra cold DMA reads because freeRideOverlap comes strictly from Tier1 U waveColdUnion
      extraColdDma' = extraColdDma,
      lastPrunedMass' = pruned,
      lastRecoveredMass' = recovered,
      hasMtpSlot' = hasMtpSlot,
      mtpBasePos' = mtpBasePos,
      mainPos' = mainPos,
      mtpInCooldown' = mtpInCooldown,
      hardEscape' = hardEscape,
      rawEmpPMilli' = rawEmpPMilli,
      mainCalCap' = mainCalCap,
      qfillCalCap' = qfillCalCap,
      lastP1Milli' = lastP1Milli,
      lastEffCalQ16' = lastEffCalQ16,
    }
  }

  // Action 6: Turn reset / delta prefill preserves alignment
  action stepTurnReset = {
    nondet promptLen = oneOf(Set(2, 8, 16))
    all {
      mtpBasePos' = promptLen - 1,
      mainPos' = promptLen,
      mtpInCooldown' = false,
      hardEscape' = false,
      hasMtpSlot' = hasMtpSlot,
      rawEmpPMilli' = rawEmpPMilli,
      mainCalCap' = mainCalCap,
      qfillCalCap' = qfillCalCap,
      lastP1Milli' = lastP1Milli,
      lastEffCalQ16' = lastEffCalQ16,
      extraColdDma' = extraColdDma,
      lastPrunedMass' = lastPrunedMass,
      lastRecoveredMass' = lastRecoveredMass,
    }
  }

  action step = any {
    stepMtpWave,
    stepB1Wave,
    stepNonMtpBatchWave,
    stepDflashFrechetWave,
    stepOverRamFreerideWave,
    stepTurnReset,
  }

  val InvMtpInductiveAligned = mtpAligned(mtpBasePos, mainPos)
  val InvFrechetCapParity = mainCalCap == qfillCalCap
  val InvFrechetNoDoubleBoost =
    (rawEmpPMilli > 0) implies (mainCalCap == 88474 and lastEffCalQ16 <= 88474)
  val InvOodNoiseFloor =
    (lastP1Milli < 300) implies (lastEffCalQ16 == 65536)
  val InvZeroExtraColdDma = extraColdDma == 0
  val InvFreerideMassDominance = lastRecoveredMass >= lastPrunedMass

  val Inv = and {
    InvMtpInductiveAligned,
    InvFrechetCapParity,
    InvFrechetNoDoubleBoost,
    InvOodNoiseFloor,
    InvZeroExtraColdDma,
    InvFreerideMassDominance,
  }

  // Adversarial Mutants (MUST be caught by Inv!)
  // m1: Cooldown skips B=1 pre-sync -> breaks InvMtpInductiveAligned
  action m1CooldownSkipsPresync = all {
    mtpInCooldown' = true,
    mainPos' = mainPos + 1,
    mtpBasePos' = mtpBasePos,
    hasMtpSlot' = hasMtpSlot,
    hardEscape' = hardEscape,
    rawEmpPMilli' = rawEmpPMilli,
    mainCalCap' = mainCalCap,
    qfillCalCap' = qfillCalCap,
    lastP1Milli' = lastP1Milli,
    lastEffCalQ16' = lastEffCalQ16,
    extraColdDma' = extraColdDma,
    lastPrunedMass' = lastPrunedMass,
    lastRecoveredMass' = lastRecoveredMass,
  }

  // m2: Non-MTP B>=2 wave omits post-sync -> breaks InvMtpInductiveAligned
  action m2NonMtpBatchOmitsPostSync = all {
    mainPos + 4 < MAX_SEQ,
    mtpBasePos' = mtpBasePos + 1,
    mainPos' = mainPos + 3,
    hasMtpSlot' = hasMtpSlot,
    mtpInCooldown' = mtpInCooldown,
    hardEscape' = hardEscape,
    rawEmpPMilli' = rawEmpPMilli,
    mainCalCap' = mainCalCap,
    qfillCalCap' = qfillCalCap,
    lastP1Milli' = lastP1Milli,
    lastEffCalQ16' = lastEffCalQ16,
    extraColdDma' = extraColdDma,
    lastPrunedMass' = lastPrunedMass,
    lastRecoveredMass' = lastRecoveredMass,
  }

  // m3: Quantum-fill forgets Fréchet 88474 cap (uses 147456) -> breaks InvFrechetCapParity
  action m3QfillDoubleBoost = all {
    rawEmpPMilli' = 750,
    mainCalCap' = 88474,
    qfillCalCap' = 147456,
    lastP1Milli' = 750,
    lastEffCalQ16' = 88474,
    hasMtpSlot' = hasMtpSlot,
    mtpBasePos' = mtpBasePos,
    mainPos' = mainPos,
    mtpInCooldown' = mtpInCooldown,
    hardEscape' = hardEscape,
    extraColdDma' = extraColdDma,
    lastPrunedMass' = lastPrunedMass,
    lastRecoveredMass' = lastRecoveredMass,
  }

  // m4: OOD noise-floor bypassed -> inflates calibration on p1 < 300
  action m4OodInflation = all {
    rawEmpPMilli' = 750,
    mainCalCap' = 88474,
    qfillCalCap' = 88474,
    lastP1Milli' = 150,
    lastEffCalQ16' = 88474,
    hasMtpSlot' = hasMtpSlot,
    mtpBasePos' = mtpBasePos,
    mainPos' = mainPos,
    mtpInCooldown' = mtpInCooldown,
    hardEscape' = hardEscape,
    extraColdDma' = extraColdDma,
    lastPrunedMass' = lastPrunedMass,
    lastRecoveredMass' = lastRecoveredMass,
  }

  // m5: Free-ride recovery pulls un-admitted cold expert -> breaks InvZeroExtraColdDma
  action m5FreerideExtraColdDma = all {
    extraColdDma' = extraColdDma + 1,
    lastPrunedMass' = lastPrunedMass,
    lastRecoveredMass' = lastRecoveredMass + 50,
    hasMtpSlot' = hasMtpSlot,
    mtpBasePos' = mtpBasePos,
    mainPos' = mainPos,
    mtpInCooldown' = mtpInCooldown,
    hardEscape' = hardEscape,
    rawEmpPMilli' = rawEmpPMilli,
    mainCalCap' = mainCalCap,
    qfillCalCap' = qfillCalCap,
    lastP1Milli' = lastP1Milli,
    lastEffCalQ16' = lastEffCalQ16,
  }

  action stepM1 = any { step, m1CooldownSkipsPresync }
  action stepM2 = any { step, m2NonMtpBatchOmitsPostSync }
  action stepM3 = any { step, m3QfillDoubleBoost }
  action stepM4 = any { step, m4OodInflation }
  action stepM5 = any { step, m5FreerideExtraColdDma }
}

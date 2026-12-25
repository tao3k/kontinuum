// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Executable State Machine & Adversarial Invariant Model for:
//   - Headroom-Dominant In-RAM MoE Q4GpuWeightArena Admission & Phase-1 Sync Pack
//   - Over-RAM 0-Byte Strict Isolation & Kernel Pressure Safety
//   - Std.Decoding Layer-Purity & EAGLE-3/EAGLE-4 Adaptive Tree Width Bounds

module inram_headroom_q4_arena_and_std_decoding_purity_spec {

  // Pure helper functions matching Lean 4 proofs & Scheme implementation 1-to-1
  pure def clampFloor(flr: int): int =
    val c1 = if (flr < 8192) flr else 8192
    if (c1 > 2048) c1 else 2048

  pure def clampSwap(swm: int): int =
    val c1 = if (swm < 16384) swm else 16384
    if (c1 > 4096) c1 else 4096

  pure def inramHeadroomAdmissible(
    hasMoe: bool,
    inramStrided: bool,
    arenaAttached: bool,
    allowSyncPack: bool,
    activeTurns: int,
    availRamMb: int,
    estPackMb: int,
    floorRamMb: int,
    swapUsedMb: int,
    pressureLevel: int,
    maxIdleSwapMb: int,
    maxMoePackMb: int
  ): bool =
    val flr = clampFloor(floorRamMb)
    val swm = clampSwap(maxIdleSwapMb)
    val baseOk =
      hasMoe and inramStrided and (not(arenaAttached)) and allowSyncPack and
      (activeTurns == 0) and (estPackMb > 0) and (estPackMb <= maxMoePackMb) and
      (pressureLevel == 0) and (availRamMb >= estPackMb + flr)
    val swapOk =
      (swapUsedMb < swm) or
      ((availRamMb >= estPackMb + 2 * flr) and (swapUsedMb < 2 * swm))
    baseOk and swapOk

  pure def phase1SyncPackAllowed(hasPdrv: bool, inramStrided: bool, activeTurns: int): bool =
    ((not(hasPdrv)) or inramStrided) and (activeTurns == 0)

  pure def eagleAdaptiveWidth(expB2: int, tau2: int, desired: int, maxW: int, hwCap: int): int =
    val cap = if (maxW < hwCap) maxW else hwCap
    if (cap <= 1) 1
    else if (expB2 <= tau2) 1
    else
      val w = if (desired < cap) desired else cap
      if (w > 2) w else 2

  pure def legalPlaneDep(ownerRank: int, depRank: int): bool =
    depRank <= ownerRank

  // State machine variables
  var activeSlotInram: bool
  var activeSlotHasMoe: bool
  var activeTurns: int
  var arenaAttached: bool
  var arenaBytesMb: int
  var availRamMb: int
  var swapUsedMb: int
  var pressureLevel: int
  var lastEagleWidth: int
  var lastEagleCap: int
  var lastEagleLossFallback: bool
  var purityViolation: bool

  action init = all {
    activeSlotInram' = true,
    activeSlotHasMoe' = true,
    activeTurns' = 0,
    arenaAttached' = false,
    arenaBytesMb' = 0,
    availRamMb' = 17347,
    swapUsedMb' = 11500,
    pressureLevel' = 0,
    lastEagleWidth' = 1,
    lastEagleCap' = 8,
    lastEagleLossFallback' = true,
    purityViolation' = false,
  }

  // Switch between In-RAM 26B Q4_0, Over-RAM 35B, and Dense 4B slots (frees arena cleanly on switch)
  action switchSlot(hasMoe: bool, inram: bool): bool = all {
    activeTurns == 0,
    activeSlotHasMoe' = hasMoe,
    activeSlotInram' = inram,
    arenaAttached' = false,
    arenaBytesMb' = 0,
    availRamMb' = availRamMb,
    swapUsedMb' = swapUsedMb,
    pressureLevel' = pressureLevel,
    activeTurns' = activeTurns,
    lastEagleWidth' = lastEagleWidth,
    lastEagleCap' = lastEagleCap,
    lastEagleLossFallback' = lastEagleLossFallback,
    purityViolation' = purityViolation,
  }

  // Host telemetry drift (idle macOS swap, free RAM, pressure spikes)
  action driftTelemetry(newAvail: int, newSwap: int, newPrs: int): bool = all {
    availRamMb' = newAvail,
    swapUsedMb' = newSwap,
    pressureLevel' = newPrs,
    activeSlotInram' = activeSlotInram,
    activeSlotHasMoe' = activeSlotHasMoe,
    activeTurns' = activeTurns,
    arenaAttached' = arenaAttached,
    arenaBytesMb' = arenaBytesMb,
    lastEagleWidth' = lastEagleWidth,
    lastEagleCap' = lastEagleCap,
    lastEagleLossFallback' = lastEagleLossFallback,
    purityViolation' = purityViolation,
  }

  action startTurn: bool = all {
    activeTurns < 4,
    activeTurns' = activeTurns + 1,
    activeSlotInram' = activeSlotInram,
    activeSlotHasMoe' = activeSlotHasMoe,
    arenaAttached' = arenaAttached,
    arenaBytesMb' = arenaBytesMb,
    availRamMb' = availRamMb,
    swapUsedMb' = swapUsedMb,
    pressureLevel' = pressureLevel,
    lastEagleWidth' = lastEagleWidth,
    lastEagleCap' = lastEagleCap,
    lastEagleLossFallback' = lastEagleLossFallback,
    purityViolation' = purityViolation,
  }

  action endTurn: bool = all {
    activeTurns > 0,
    activeTurns' = activeTurns - 1,
    activeSlotInram' = activeSlotInram,
    activeSlotHasMoe' = activeSlotHasMoe,
    arenaAttached' = arenaAttached,
    arenaBytesMb' = arenaBytesMb,
    availRamMb' = availRamMb,
    swapUsedMb' = swapUsedMb,
    pressureLevel' = pressureLevel,
    lastEagleWidth' = lastEagleWidth,
    lastEagleCap' = lastEagleCap,
    lastEagleLossFallback' = lastEagleLossFallback,
    purityViolation' = purityViolation,
  }

  action attemptArenaPack(estMb: int): bool =
    val allowP1 = phase1SyncPackAllowed(activeSlotHasMoe, activeSlotInram, activeTurns)
    val ok = inramHeadroomAdmissible(
      activeSlotHasMoe, activeSlotInram, arenaAttached, allowP1,
      activeTurns, availRamMb, estMb, 4096, swapUsedMb, pressureLevel, 12288, 2048
    )
    all {
      arenaAttached' = if (ok) true else arenaAttached,
      arenaBytesMb' = if (ok) estMb else arenaBytesMb,
      activeSlotInram' = activeSlotInram,
      activeSlotHasMoe' = activeSlotHasMoe,
      activeTurns' = activeTurns,
      availRamMb' = availRamMb,
      swapUsedMb' = swapUsedMb,
      pressureLevel' = pressureLevel,
      lastEagleWidth' = lastEagleWidth,
      lastEagleCap' = lastEagleCap,
      lastEagleLossFallback' = lastEagleLossFallback,
      purityViolation' = purityViolation,
    }

  action attemptDeferredArenaUpgrade(estMb: int): bool =
    val ok = inramHeadroomAdmissible(
      activeSlotHasMoe, activeSlotInram, arenaAttached, true,
      activeTurns, availRamMb, estMb, 4096, swapUsedMb, pressureLevel, 12288, 2048
    )
    all {
      arenaAttached' = if (ok) true else arenaAttached,
      arenaBytesMb' = if (ok) estMb else arenaBytesMb,
      activeSlotInram' = activeSlotInram,
      activeSlotHasMoe' = activeSlotHasMoe,
      activeTurns' = activeTurns,
      availRamMb' = availRamMb,
      swapUsedMb' = swapUsedMb,
      pressureLevel' = pressureLevel,
      lastEagleWidth' = lastEagleWidth,
      lastEagleCap' = lastEagleCap,
      lastEagleLossFallback' = lastEagleLossFallback,
      purityViolation' = purityViolation,
    }

  action stepEagleGovernor(expB2: int, tau2: int, desired: int, maxW: int, hwCap: int): bool =
    val cap = if (maxW < hwCap) maxW else hwCap
    val w = eagleAdaptiveWidth(expB2, tau2, desired, maxW, hwCap)
    all {
      lastEagleWidth' = w,
      lastEagleCap' = if (cap < 1) 1 else cap,
      lastEagleLossFallback' = if (expB2 <= tau2) (w == 1) else true,
      activeSlotInram' = activeSlotInram,
      activeSlotHasMoe' = activeSlotHasMoe,
      activeTurns' = activeTurns,
      arenaAttached' = arenaAttached,
      arenaBytesMb' = arenaBytesMb,
      availRamMb' = availRamMb,
      swapUsedMb' = swapUsedMb,
      pressureLevel' = pressureLevel,
      purityViolation' = purityViolation,
    }

  action verifyLayerDep(ownerRank: int, depRank: int): bool = all {
    legalPlaneDep(ownerRank, depRank),
    purityViolation' = (purityViolation or (depRank > ownerRank)),
    activeSlotInram' = activeSlotInram,
    activeSlotHasMoe' = activeSlotHasMoe,
    activeTurns' = activeTurns,
    arenaAttached' = arenaAttached,
    arenaBytesMb' = arenaBytesMb,
    availRamMb' = availRamMb,
    swapUsedMb' = swapUsedMb,
    pressureLevel' = pressureLevel,
    lastEagleWidth' = lastEagleWidth,
    lastEagleCap' = lastEagleCap,
    lastEagleLossFallback' = lastEagleLossFallback,
  }

  action step = any {
    nondet hm = oneOf(Set(true, false))
    nondet ir = oneOf(Set(true, false))
    switchSlot(hm, ir),
    nondet av = oneOf(Set(3500, 6000, 10000, 17347))
    nondet sw = oneOf(Set(4000, 11500, 12500, 18000, 26000))
    nondet pr = oneOf(Set(0, 1, 2))
    driftTelemetry(av, sw, pr),
    startTurn,
    endTurn,
    nondet est = oneOf(Set(0, 883, 1800, 2500))
    attemptArenaPack(est),
    nondet est2 = oneOf(Set(0, 883, 1800, 2500))
    attemptDeferredArenaUpgrade(est2),
    nondet eb2 = oneOf(Set(1050, 1300, 1650, 1950))
    nondet t2  = oneOf(Set(1250, 1400, 1550))
    nondet des = oneOf(Set(1, 2, 4, 8, 16, 32))
    nondet mw  = oneOf(Set(8, 16, 32))
    nondet hc  = oneOf(Set(4, 8, 16))
    stepEagleGovernor(eb2, t2, des, mw, hc),
    nondet o = oneOf(Set(0, 1, 2))
    nondet d = oneOf(Set(0, 1, 2))
    verifyLayerDep(o, d),
  }

  // Core safety invariants
  val invOverRamZeroBytes =
    (activeSlotHasMoe and not(activeSlotInram)) implies (not(arenaAttached) and arenaBytesMb == 0)

  val invArenaBoundedCap =
    arenaAttached implies (arenaBytesMb > 0 and arenaBytesMb <= 2048)

  val invEagleBounds =
    lastEagleWidth >= 1 and lastEagleWidth <= lastEagleCap

  val invEagleZeroRegret =
    lastEagleLossFallback

  val invLayerPurity =
    not(purityViolation)

  val allInvariants =
    invOverRamZeroBytes and invArenaBoundedCap and invEagleBounds and invEagleZeroRegret and invLayerPurity
}

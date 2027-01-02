// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Specification for Closed-Loop Certificate Morphing, Swap-Pressure
// Residency Admission, and Trace-JIT Stage Commit Accounting
// (`dev/proofs/quint/certificate_morph_and_swap_guard_spec.qnt`).

module certificate_morph_and_swap_guard_spec {

  pure val CERT_BOUNDED_KL: int = 0
  pure val CERT_ARGMAX: int = 1
  pure val CERT_ZERO_ULP: int = 2
  pure val MIN_MARGIN_MILLI: int = 250
  pure val H_LO_MBITS: int = 1000
  pure val H_HI_MBITS: int = 3500
  pure val HYST_MBITS: int = 250
  pure val MIN_DWELL: int = 2
  pure val SWAP_ARENA_MAX_MB: int = 4096
  pure val SWAP_WIRING_MAX_MB: int = 6144

  pure def clampRank(r: int): int =
    if (r < CERT_BOUNDED_KL) CERT_BOUNDED_KL
    else if (r > CERT_ZERO_ULP) CERT_ZERO_ULP
    else r

  pure def maxInt(a: int, b: int): int = if (a >= b) a else b

  pure def morphNextGovRank(curRank: int, calmDwell: int, fresh: bool, hMbits: int, marginMilli: int): int =
    val c = clampRank(curRank)
    val dw = maxInt(0, calmDwell)
    if ((not(fresh)) or hMbits < 0 or hMbits > H_HI_MBITS or marginMilli < MIN_MARGIN_MILLI)
      CERT_ZERO_ULP
    else if (hMbits > H_LO_MBITS)
      if (c < CERT_ARGMAX) CERT_ARGMAX
      else if (c == CERT_ZERO_ULP and hMbits + HYST_MBITS <= H_HI_MBITS)
        if (dw >= MIN_DWELL) CERT_ARGMAX else CERT_ZERO_ULP
      else c
    else
      if (c == CERT_BOUNDED_KL) CERT_BOUNDED_KL
      else if (hMbits + HYST_MBITS <= H_LO_MBITS)
        if (dw >= MIN_DWELL) c - 1 else c
      else c

  pure def morphNextDwell(curRank: int, calmDwell: int, fresh: bool, hMbits: int, marginMilli: int): int =
    val c = clampRank(curRank)
    val dw = maxInt(0, calmDwell)
    if ((not(fresh)) or hMbits < 0 or hMbits > H_HI_MBITS or marginMilli < MIN_MARGIN_MILLI)
      0
    else if (hMbits > H_LO_MBITS)
      if (c < CERT_ARGMAX) 0
      else if (c == CERT_ZERO_ULP and hMbits + HYST_MBITS <= H_HI_MBITS)
        if (dw >= MIN_DWELL) 0 else dw + 1
      else 0
    else
      if (c == CERT_BOUNDED_KL) dw + 1
      else if (hMbits + HYST_MBITS <= H_LO_MBITS)
        if (dw >= MIN_DWELL) 0 else dw + 1
      else 0

  pure def morphEffectiveRank(floorRank: int, govRank: int): int =
    maxInt(clampRank(floorRank), clampRank(govRank))

  pure def syncPairValid(effRank: int, cs32Rank: int, holoRank: int, cs32On: bool, holoOn: bool): bool =
    ((not(cs32On)) or cs32Rank == effRank) and ((not(holoOn)) or holoRank == effRank)

  pure def swapGuardAdmitArena(availMb: int, estPackMb: int, floorMb: int, swapUsedMb: int, pressure: int): bool =
    estPackMb > 0
      and availMb >= estPackMb + floorMb
      and pressure == 0
      and swapUsedMb < SWAP_ARENA_MAX_MB

  pure def swapGuardAdmitWiring(availMb: int, floorMb: int, swapUsedMb: int, pressure: int): bool =
    availMb >= floorMb
      and pressure < 2
      and (pressure == 0 or swapUsedMb < SWAP_WIRING_MAX_MB)

  pure def traceJitStageCommit(peekHit: bool, useTree: bool, treeGrew: bool, linearUsed: bool): bool =
    peekHit and (if (useTree) treeGrew else linearUsed)

  var floorRank: int
  var govRank: int
  var effRank: int
  var calmDwell: int
  var cs32Attached: bool
  var holoAttached: bool
  var cs32Rank: int
  var holoRank: int
  var arenaPacked: bool
  var arenaPackedUnderSwap: bool
  var wiringActive: bool
  var swapUsedMb: int
  var pressureLevel: int
  var availRamMb: int
  var morphTransitions: int
  var tjitHitsRecorded: int
  var tjitPeekCommits: int

  action init = all {
    floorRank' = CERT_ARGMAX,
    govRank' = CERT_ZERO_ULP,
    effRank' = CERT_ZERO_ULP,
    calmDwell' = 0,
    cs32Attached' = true,
    holoAttached' = true,
    cs32Rank' = CERT_ZERO_ULP,
    holoRank' = CERT_ZERO_ULP,
    arenaPacked' = false,
    arenaPackedUnderSwap' = false,
    wiringActive' = false,
    swapUsedMb' = 1024,
    pressureLevel' = 0,
    availRamMb' = 16384,
    morphTransitions' = 0,
    tjitHitsRecorded' = 0,
    tjitPeekCommits' = 0,
  }

  action observeWaveSafe(fresh: bool, hMbits: int, marginMilli: int): bool = {
    val ng = morphNextGovRank(govRank, calmDwell, fresh, hMbits, marginMilli)
    val ne = morphEffectiveRank(floorRank, ng)
    val nd = morphNextDwell(govRank, calmDwell, fresh, hMbits, marginMilli)
    all {
      floorRank' = floorRank,
      govRank' = ng,
      effRank' = ne,
      calmDwell' = nd,
      cs32Attached' = cs32Attached,
      holoAttached' = holoAttached,
      cs32Rank' = if (cs32Attached) ne else cs32Rank,
      holoRank' = if (holoAttached) ne else holoRank,
      arenaPacked' = arenaPacked,
      arenaPackedUnderSwap' = arenaPackedUnderSwap,
      wiringActive' = wiringActive,
      swapUsedMb' = swapUsedMb,
      pressureLevel' = pressureLevel,
      availRamMb' = availRamMb,
      morphTransitions' = if (ne != effRank) morphTransitions + 1 else morphTransitions,
      tjitHitsRecorded' = tjitHitsRecorded,
      tjitPeekCommits' = tjitPeekCommits,
    }
  }

  action setFloorSafe(newFloor: int): bool = {
    val nf = clampRank(newFloor)
    val ne = morphEffectiveRank(nf, govRank)
    all {
      floorRank' = nf,
      govRank' = govRank,
      effRank' = ne,
      calmDwell' = calmDwell,
      cs32Attached' = cs32Attached,
      holoAttached' = holoAttached,
      cs32Rank' = if (cs32Attached) ne else cs32Rank,
      holoRank' = if (holoAttached) ne else holoRank,
      arenaPacked' = arenaPacked,
      arenaPackedUnderSwap' = arenaPackedUnderSwap,
      wiringActive' = wiringActive,
      swapUsedMb' = swapUsedMb,
      pressureLevel' = pressureLevel,
      availRamMb' = availRamMb,
      morphTransitions' = if (ne != effRank) morphTransitions + 1 else morphTransitions,
      tjitHitsRecorded' = tjitHitsRecorded,
      tjitPeekCommits' = tjitPeekCommits,
    }
  }

  action updateHostMemory(newAvailMb: int, newSwapMb: int, newPressure: int): bool = all {
    floorRank' = floorRank,
    govRank' = govRank,
    effRank' = effRank,
    calmDwell' = calmDwell,
    cs32Attached' = cs32Attached,
    holoAttached' = holoAttached,
    cs32Rank' = cs32Rank,
    holoRank' = holoRank,
    arenaPacked' = arenaPacked,
    arenaPackedUnderSwap' = arenaPackedUnderSwap,
    wiringActive' = if (swapGuardAdmitWiring(newAvailMb, 8192, newSwapMb, newPressure)) wiringActive else false,
    swapUsedMb' = newSwapMb,
    pressureLevel' = newPressure,
    availRamMb' = newAvailMb,
    morphTransitions' = morphTransitions,
    tjitHitsRecorded' = tjitHitsRecorded,
    tjitPeekCommits' = tjitPeekCommits,
  }

  action packArenaSafe(estPackMb: int): bool = all {
    not(arenaPacked),
    swapGuardAdmitArena(availRamMb, estPackMb, 8192, swapUsedMb, pressureLevel),
    floorRank' = floorRank,
    govRank' = govRank,
    effRank' = effRank,
    calmDwell' = calmDwell,
    cs32Attached' = cs32Attached,
    holoAttached' = holoAttached,
    cs32Rank' = cs32Rank,
    holoRank' = holoRank,
    arenaPacked' = true,
    arenaPackedUnderSwap' = (arenaPackedUnderSwap or (swapUsedMb >= SWAP_ARENA_MAX_MB)),
    wiringActive' = wiringActive,
    swapUsedMb' = swapUsedMb,
    pressureLevel' = pressureLevel,
    availRamMb' = availRamMb,
    morphTransitions' = morphTransitions,
    tjitHitsRecorded' = tjitHitsRecorded,
    tjitPeekCommits' = tjitPeekCommits,
  }

  action startWiringSafe: bool = all {
    swapGuardAdmitWiring(availRamMb, 8192, swapUsedMb, pressureLevel),
    floorRank' = floorRank,
    govRank' = govRank,
    effRank' = effRank,
    calmDwell' = calmDwell,
    cs32Attached' = cs32Attached,
    holoAttached' = holoAttached,
    cs32Rank' = cs32Rank,
    holoRank' = holoRank,
    arenaPacked' = arenaPacked,
    arenaPackedUnderSwap' = arenaPackedUnderSwap,
    wiringActive' = true,
    swapUsedMb' = swapUsedMb,
    pressureLevel' = pressureLevel,
    availRamMb' = availRamMb,
    morphTransitions' = morphTransitions,
    tjitHitsRecorded' = tjitHitsRecorded,
    tjitPeekCommits' = tjitPeekCommits,
  }

  action stageTraceJitSafe(peekHit: bool, useTree: bool, treeGrew: bool, linearUsed: bool): bool = {
    val commit = traceJitStageCommit(peekHit, useTree, treeGrew, linearUsed)
    all {
      floorRank' = floorRank,
      govRank' = govRank,
      effRank' = effRank,
      calmDwell' = calmDwell,
      cs32Attached' = cs32Attached,
      holoAttached' = holoAttached,
      cs32Rank' = cs32Rank,
      holoRank' = holoRank,
      arenaPacked' = arenaPacked,
      arenaPackedUnderSwap' = arenaPackedUnderSwap,
      wiringActive' = wiringActive,
      swapUsedMb' = swapUsedMb,
      pressureLevel' = pressureLevel,
      availRamMb' = availRamMb,
      morphTransitions' = morphTransitions,
      tjitHitsRecorded' = if (commit) tjitHitsRecorded + 1 else tjitHitsRecorded,
      tjitPeekCommits' = if (commit) tjitPeekCommits + 1 else tjitPeekCommits,
    }
  }

  action stepSafe = any {
    observeWaveSafe(true, 200, 1500),
    observeWaveSafe(true, 1800, 1200),
    observeWaveSafe(true, 4200, 1200),
    observeWaveSafe(true, 100, 120),
    observeWaveSafe(false, 100, 2000),
    setFloorSafe(CERT_ZERO_ULP),
    setFloorSafe(CERT_ARGMAX),
    updateHostMemory(16384, 1024, 0),
    updateHostMemory(16384, 6700, 0),
    updateHostMemory(14000, 7200, 1),
    updateHostMemory(6000, 8192, 2),
    packArenaSafe(2400),
    startWiringSafe,
    stageTraceJitSafe(true, true, true, false),
    stageTraceJitSafe(true, false, false, true),
    stageTraceJitSafe(true, true, false, false),
  }

  action step = stepSafe

  val invCallerFloorNeverWeakened: bool = effRank >= floorRank and effRank >= govRank
  val invRanksBounded: bool =
    floorRank >= CERT_BOUNDED_KL and floorRank <= CERT_ZERO_ULP
      and govRank >= CERT_BOUNDED_KL and govRank <= CERT_ZERO_ULP
      and effRank >= CERT_BOUNDED_KL and effRank <= CERT_ZERO_ULP
      and calmDwell >= 0
  val invDualAcceleratorParity: bool =
    syncPairValid(effRank, cs32Rank, holoRank, cs32Attached, holoAttached)
  val invWiringRespectsSwapGuard: bool =
    (not(wiringActive)) or swapGuardAdmitWiring(availRamMb, 8192, swapUsedMb, pressureLevel)
  val invArenaNeverPackedUnderSwap: bool = not(arenaPackedUnderSwap)
  val invTraceJitHitsExact: bool = tjitHitsRecorded == tjitPeekCommits

  val invAll: bool =
    invCallerFloorNeverWeakened
      and invRanksBounded
      and invDualAcceleratorParity
      and invWiringRespectsSwapGuard
      and invArenaNeverPackedUnderSwap
      and invTraceJitHitsExact
}

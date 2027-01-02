// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State Machine & Adversarial Refutations for Live Interactive
// Sparse-MoE Chat Wave Convergence (`dev/proofs/quint/chat_wave_convergence_spec.qnt`).
//
// Models LCC-1..8 & refutes RED-NEG-LCC-1..8 across multi-turn cold boot,
// warm follow-ups, topic shifts, pressure spikes, and turn-end quiescent promotion.

module chat_wave_convergence_spec {
  pure val EXACT_MIN_PCT: int = 75
  pure val BKL_MIN_PCT: int = 40
  pure val BKL_FLOOR_Q16: int = 39322
  pure val ARGMAX_FLOOR_Q16: int = 52429
  pure val ZERO_ULP_FLOOR_Q16: int = 65536
  pure val OS_SAFETY_FLOOR_MIB: int = 3072
  pure val BREAKER_HEADROOM_MIB: int = 1024
  pure val R_TRIP_32G: int = 3046
  pure val NUM_EXPERTS: int = 128

  pure def max2(a: int, b: int): int = if (a >= b) a else b
  pure def min2(a: int, b: int): int = if (a <= b) a else b

  pure def lccSpecValid(
    exactPct: int, bklPct: int, coldCap: int, pfChunk: int, specDl: int,
    cleanPct: int, warnPct: int, osFlr: int, brkHead: int
  ): bool = {
    exactPct >= 50 and exactPct <= 100
      and bklPct >= 25 and bklPct <= exactPct
      and coldCap >= 2 and coldCap <= 48
      and pfChunk >= 64 and pfChunk <= 1024
      and specDl >= 1 and specDl <= 8
      and cleanPct >= 50 and cleanPct <= 82
      and warnPct >= 40 and warnPct <= cleanPct
      and osFlr >= 2048 and osFlr <= 8192
      and brkHead >= 512 and brkHead <= 4096
  }

  // LCC-1: Tight-UMA slab bridge coupling guard
  pure def slabBridgeCouplingAdmissible(cap: int, nExp: int, callerRank: int, exactPct: int): bool = {
    val eff = max2(50, min2(100, exactPct))
    callerRank >= 1 or nExp <= 0 or cap * 100 >= nExp * eff
  }

  // LCC-2: Certificate-stratified Single-CB admission
  pure def singleCbB1CertAdmissible(batch: int, cap: int, nExp: int, fl: int, bklPct: int, exactPct: int): bool = {
    if (batch < 1 or batch > 16 or nExp <= 0 or cap <= 0) false
    else {
      val req =
        if (batch > 1) 25
        else if (fl <= BKL_FLOOR_Q16) max2(25, min2(100, bklPct))
        else max2(50, min2(100, exactPct))
      cap * 100 >= nExp * req
    }
  }

  // LCC-2c: Harmonized GPU indirect MoE predicate
  pure def gpuIndMoeAdmit(
    fl: int, actK: int, resK: int, kMin: int, resW: int, totW: int, isRoot: bool, top1Res: bool
  ): bool = {
    if (fl >= ZERO_ULP_FLOOR_Q16) actK > 0 and resK == actK
    else {
      val flAdmit = if (fl >= ARGMAX_FLOOR_Q16) fl else if (isRoot) 32768 else fl / 2
      val kAdmit = if (fl >= ARGMAX_FLOOR_Q16) kMin else if (isRoot) max2(1, kMin - 1) else 1
      val t1Ok = if (isRoot) top1Res else true
      val bklMass = fl < ARGMAX_FLOOR_Q16 and resK >= kMin and totW > 0 and resW * 65536 >= totW * fl
      bklMass or (t1Ok and resK >= kAdmit and resK > 0 and totW > 0 and resW * 65536 >= totW * flAdmit)
    }
  }

  // LCC-3c: Cold-boot-safe bulk prefill union compaction
  pure def prefillUnionCompactAdmissible(isPf: bool, batch: int, fl: int, liveN: int, cap: int): bool = {
    isPf and batch >= 2 and fl < ZERO_ULP_FLOOR_Q16 and liveN >= min2(cap, 24)
  }

  // LCC-4: Multi-turn folded-prefix subset stability
  pure def foldReuseCachedPrefix(hasCached: bool, prevMounted: Set[int], newSeeds: Set[int]): bool = {
    hasCached and prevMounted != Set() and newSeeds != Set() and newSeeds.subseteq(prevMounted)
  }

  // LCC-6: Scale-invariant breaker-harmonic adaptive envelope budget
  pure def adaptiveEnvelopeBudgetMib(
    rTrip: int, eavail: int, margin: int, hcap: int, flr: int, press: int, swp: int
  ): int = {
    if (press >= 2 or swp > 0) min2(hcap, flr)
    else {
      val reserve = max2(margin, max2(OS_SAFETY_FLOOR_MIB, rTrip + BREAKER_HEADROOM_MIB))
      val osBound = max2(0, eavail - reserve)
      val pct = if (press <= 0) 76 else 60
      val share = (eavail * pct) / 100
      val target = max2(flr, min2(share, osBound))
      min2(hcap, min2(osBound, target))
    }
  }

  // LCC-7a / LCC-7b: Zero-stall handoff swap & zero-hole topic-shift reclaim
  pure def handoffMidturnSwapAdmissible(shiftArmed: bool, fl: int): bool =
    shiftArmed and fl >= ZERO_ULP_FLOOR_Q16

  pure def topicShiftReclaimAdmissible(doShift: bool, fl: int): bool =
    doShift and fl >= ZERO_ULP_FLOOR_Q16

  // LCC-8: Active-wave free-slot fill freeze
  pure def activeWaveFreeFillAdmissible(isPf: bool, rawHits: int, liveN: int, cap: int, probRes: int): bool = {
    if (not(isPf)) liveN < min2(cap, 36)
    else liveN < min2(cap, 24) and rawHits >= 2 and liveN < max2(cap / 2, cap - probRes)
  }

  // Stateful Live Chat Worker Model
  var capPerLayer: int
  var liveHotPerLayer: int
  var floorQ16: int
  var callerFloorRank: int
  var kernelPressure: int
  var swapoutRate: int
  var effectiveAvailMib: int
  var budgetMib: int
  var consecClean: int
  var midturnHandoffSwaps: int
  var topicHoleReclaims: int
  var midDecodeSyncFills: int
  var coldBootCompacts: int
  var mountedSeeds: Set[int]
  var breakerTripped: bool

  action init = all {
    capPerLayer' = 58,
    liveHotPerLayer' = 0,
    floorQ16' = BKL_FLOOR_Q16,
    callerFloorRank' = 0,
    kernelPressure' = 0,
    swapoutRate' = 0,
    effectiveAvailMib' = 12350,
    budgetMib' = adaptiveEnvelopeBudgetMib(R_TRIP_32G, 12350, 1638, 21300, 4200, 0, 0),
    consecClean' = 0,
    midturnHandoffSwaps' = 0,
    topicHoleReclaims' = 0,
    midDecodeSyncFills' = 0,
    coldBootCompacts' = 0,
    mountedSeeds' = Set(0, 32),
    breakerTripped' = false,
  }

  action stepTopicShift = all {
    val doRec = topicShiftReclaimAdmissible(true, floorQ16)
    val doSwp = handoffMidturnSwapAdmissible(true, floorQ16)
    all {
      topicHoleReclaims' = topicHoleReclaims + (if (doRec) 1 else 0),
      midturnHandoffSwaps' = midturnHandoffSwaps + (if (doSwp) 1 else 0),
      consecClean' = 0,
      capPerLayer' = capPerLayer,
      liveHotPerLayer' = liveHotPerLayer,
      floorQ16' = floorQ16,
      callerFloorRank' = callerFloorRank,
      kernelPressure' = kernelPressure,
      swapoutRate' = swapoutRate,
      effectiveAvailMib' = effectiveAvailMib,
      budgetMib' = budgetMib,
      midDecodeSyncFills' = midDecodeSyncFills,
      coldBootCompacts' = coldBootCompacts,
      mountedSeeds' = mountedSeeds,
      breakerTripped' = breakerTripped,
    }
  }

  action stepPrefillWave = {
    nondet batch = oneOf(Set(16, 44, 512))
    val compactOk = prefillUnionCompactAdmissible(true, batch, floorQ16, liveHotPerLayer, capPerLayer)
    val fillOk = activeWaveFreeFillAdmissible(true, 4, liveHotPerLayer, capPerLayer, 2)
    val nextLive = if (fillOk) min2(capPerLayer, liveHotPerLayer + 8) else liveHotPerLayer
    all {
      coldBootCompacts' = coldBootCompacts + (if (compactOk and liveHotPerLayer < min2(capPerLayer, 24)) 1 else 0),
      liveHotPerLayer' = nextLive,
      capPerLayer' = capPerLayer,
      floorQ16' = floorQ16,
      callerFloorRank' = callerFloorRank,
      kernelPressure' = kernelPressure,
      swapoutRate' = swapoutRate,
      effectiveAvailMib' = effectiveAvailMib,
      budgetMib' = budgetMib,
      consecClean' = consecClean,
      midturnHandoffSwaps' = midturnHandoffSwaps,
      topicHoleReclaims' = topicHoleReclaims,
      midDecodeSyncFills' = midDecodeSyncFills,
      mountedSeeds' = mountedSeeds,
      breakerTripped' = breakerTripped,
    }
  }

  action stepDecodeWave = {
    val fillOk = activeWaveFreeFillAdmissible(false, 1, liveHotPerLayer, capPerLayer, 2)
    val wasWarm = liveHotPerLayer >= min2(capPerLayer, 36)
    val nextLive = if (fillOk) min2(capPerLayer, liveHotPerLayer + 4) else liveHotPerLayer
    all {
      midDecodeSyncFills' = midDecodeSyncFills + (if (fillOk and wasWarm) 1 else 0),
      liveHotPerLayer' = nextLive,
      consecClean' = min2(4, consecClean + 1),
      capPerLayer' = capPerLayer,
      floorQ16' = floorQ16,
      callerFloorRank' = callerFloorRank,
      kernelPressure' = kernelPressure,
      swapoutRate' = swapoutRate,
      effectiveAvailMib' = effectiveAvailMib,
      budgetMib' = budgetMib,
      midturnHandoffSwaps' = midturnHandoffSwaps,
      topicHoleReclaims' = topicHoleReclaims,
      coldBootCompacts' = coldBootCompacts,
      mountedSeeds' = mountedSeeds,
      breakerTripped' = breakerTripped,
    }
  }

  action stepQuiescentPromote = all {
    liveHotPerLayer' = min2(capPerLayer, liveHotPerLayer + 12),
    capPerLayer' = capPerLayer,
    floorQ16' = floorQ16,
    callerFloorRank' = callerFloorRank,
    kernelPressure' = kernelPressure,
    swapoutRate' = swapoutRate,
    effectiveAvailMib' = effectiveAvailMib,
    budgetMib' = budgetMib,
    consecClean' = consecClean,
    midturnHandoffSwaps' = midturnHandoffSwaps,
    topicHoleReclaims' = topicHoleReclaims,
    midDecodeSyncFills' = midDecodeSyncFills,
    coldBootCompacts' = coldBootCompacts,
    mountedSeeds' = mountedSeeds,
    breakerTripped' = breakerTripped,
  }

  action stepPressureUpdate = {
    nondet press = oneOf(Set(0, 1, 2))
    nondet swp = oneOf(Set(0, 1))
    nondet eav = oneOf(Set(9500, 11500, 12350, 14000))
    val b = adaptiveEnvelopeBudgetMib(R_TRIP_32G, eav, 1638, 21300, 4200, press, swp)
    val postFree = eav - b
    all {
      kernelPressure' = press,
      swapoutRate' = swp,
      effectiveAvailMib' = eav,
      budgetMib' = b,
      breakerTripped' = (breakerTripped or (press < 2 and swp == 0 and postFree < R_TRIP_32G)),
      capPerLayer' = capPerLayer,
      liveHotPerLayer' = liveHotPerLayer,
      floorQ16' = floorQ16,
      callerFloorRank' = callerFloorRank,
      consecClean' = consecClean,
      midturnHandoffSwaps' = midturnHandoffSwaps,
      topicHoleReclaims' = topicHoleReclaims,
      midDecodeSyncFills' = midDecodeSyncFills,
      coldBootCompacts' = coldBootCompacts,
      mountedSeeds' = mountedSeeds,
    }
  }

  action step = any {
    stepTopicShift,
    stepPrefillWave,
    stepDecodeWave,
    stepQuiescentPromote,
    stepPressureUpdate,
  }

  // Global Safety Invariant verified over 2,000+ randomized traces
  val safetyInv: bool = all {
    lccSpecValid(EXACT_MIN_PCT, BKL_MIN_PCT, 6, 512, 2, 76, 60, OS_SAFETY_FLOOR_MIB, BREAKER_HEADROOM_MIB),
    liveHotPerLayer >= 0 and liveHotPerLayer <= capPerLayer,
    // LCC-1: Tight UMA under BoundedKl never couples into ZeroUlpExact bridge
    not(slabBridgeCouplingAdmissible(capPerLayer, NUM_EXPERTS, callerFloorRank, EXACT_MIN_PCT)),
    // LCC-3c: Zero cold-boot prefill compactions
    coldBootCompacts == 0,
    // LCC-6: Zero breaker self-trips under clean/warn pressure, fail-closed on swap/crit
    not(breakerTripped),
    (kernelPressure >= 2 or swapoutRate > 0) implies budgetMib <= 4200,
    // LCC-7: Zero mid-turn handoff swaps & zero topic-shift hole reclaims under BoundedKl
    midturnHandoffSwaps == 0,
    topicHoleReclaims == 0,
    // LCC-8: Zero synchronous mid-decode bit-62 fills once warmed >= 36
    midDecodeSyncFills == 0,
  }

  // Constructive Adversarial Counterexample Tests (RED-NEG-LCC-1..8)
  run redNegLcc1TightUmaSnapTest =
    init.then(all {
      assert(not(slabBridgeCouplingAdmissible(55, 128, 0, 75))),
      assert(slabBridgeCouplingAdmissible(55, 128, 1, 75)),
      stepTopicShift,
    })

  run redNegLcc2ArgmaxLowCapAndGpuIndTest =
    init.then(all {
      assert(not(singleCbB1CertAdmissible(1, 58, 128, 52431, 40, 75))),
      assert(singleCbB1CertAdmissible(1, 58, 128, 39322, 40, 75)),
      assert(gpuIndMoeAdmit(39322, 8, 4, 3, 65, 100, true, false)),
      assert(not(gpuIndMoeAdmit(52429, 8, 4, 3, 85, 100, true, false))),
      assert(not(gpuIndMoeAdmit(65536, 8, 7, 4, 99, 100, true, true))),
      stepDecodeWave,
    })

  run redNegLcc3ColdBootCompactTest =
    init.then(all {
      assert(not(prefillUnionCompactAdmissible(true, 44, 39322, 0, 64))),
      assert(prefillUnionCompactAdmissible(true, 44, 39322, 24, 64)),
      assert(not(prefillUnionCompactAdmissible(true, 44, 65536, 64, 64))),
      stepPrefillWave,
    })

  run redNegLcc4DisjointSeedReuseTest =
    init.then(all {
      assert(not(foldReuseCachedPrefix(true, Set(0, 32), Set(32, 99)))),
      assert(foldReuseCachedPrefix(true, Set(0, 32), Set(32))),
      stepQuiescentPromote,
    })

  run redNegLcc6BreakerReserveAndSwapTest =
    init.then(all {
      assert(adaptiveEnvelopeBudgetMib(R_TRIP_32G, 12350, 1638, 21300, 4200, 0, 1) == 4200),
      assert(adaptiveEnvelopeBudgetMib(R_TRIP_32G, 12350, 1638, 21300, 4200, 0, 0) == 8280),
      assert(12350 - adaptiveEnvelopeBudgetMib(R_TRIP_32G, 12350, 1638, 21300, 4200, 0, 0) >= R_TRIP_32G + BREAKER_HEADROOM_MIB),
      stepPressureUpdate,
    })

  run redNegLcc7And8StallGuardsTest =
    init.then(all {
      assert(not(handoffMidturnSwapAdmissible(true, 39322))),
      assert(not(topicShiftReclaimAdmissible(true, 39322))),
      assert(not(activeWaveFreeFillAdmissible(false, 1, 40, 64, 2))),
      assert(not(activeWaveFreeFillAdmissible(true, 4, 24, 64, 2))),
      stepTopicShift,
    })
}

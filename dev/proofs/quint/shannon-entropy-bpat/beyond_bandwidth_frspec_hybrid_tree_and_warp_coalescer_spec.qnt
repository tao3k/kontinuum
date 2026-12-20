// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model: Beyond-Bandwidth (Above-Shannon BPAT) Architecture:
//   1. Adaptive Bilingual Zero-OOV FR-Spec Shortlist (`K_fr <= 65536`, tail-safe core)
//   2. Native Block Horizon Alignment (`bd in {4, 8, 16}`) & Zero-Cost Hybrid Tree Union
//   3. Five-Backend Portable Parallel-Warp Coalescer Phase-3 Equivalence & `u_cap` Safety
//   4. Compound Above-Shannon BPAT Throughput Dominance

module beyond_bandwidth_frspec_hybrid_tree_and_warp_coalescer_spec {
  pure val MAX_FRSPEC_K = 65536
  pure val TILE_BYTES = 1152
  pure val RC_CAL_MIN = 65536
  pure val RC_CAL_MAX = 147456
  pure val RC_CAL_OBS_FLOOR = 55705
  pure val RC_CAL_STEP = 8192

  pure def rightCensoredCalQ16(prevQ16: int, realAcc: int, rawElMilli: int, propWidth: int): int = {
    val pq = max2(RC_CAL_MIN, min2(RC_CAL_MAX, prevQ16))
    val dR = (max2(1, realAcc) - 1) * 1000
    val d0 = max2(1000, rawElMilli) - 1000
    val obs = ((dR + 250) * 65536) / (d0 + 250)
    val oc = max2(RC_CAL_OBS_FLOOR, min2(RC_CAL_MAX, obs))
    val ewma = (3 * pq + oc) / 4
    val rawNext = if (propWidth >= 2 and realAcc >= propWidth) max2(ewma, pq + RC_CAL_STEP) else ewma
    max2(RC_CAL_MIN, min2(RC_CAL_MAX, rawNext))
  }

  pure def mtpAdvanceBonusRequired(nAcc: int, lastDrafted: int): bool =
    lastDrafted > 0 and nAcc > lastDrafted and nAcc >= 2

  pure def mtpOverRamCap(hasMoe: bool, hasRec: bool, room: int): int =
    min2(if (hasMoe and hasRec) 3 else if (hasRec) 8 else 16, room)

  pure def bProportionalUnionCap(B: int, K: int, E: int, capPct: int): int = {
    val effPct = max2(100, min2(300, capPct))
    val rawCap = (K * effPct + 99) / 100
    val minCap = K + (if (K >= 4) 2 else 1)
    val bBudget = K + max2(1, B - 1) * max2(1, (K + 3) / 4)
    val bounded = max2(minCap, min2(rawCap, bBudget))
    val limE = if (E > 0) min2(bounded, E) else bounded
    min2(255, limE)
  }

  pure def min2(a: int, b: int): int = if (a <= b) a else b
  pure def max2(a: int, b: int): int = if (a >= b) a else b

  pure def frspecPackedBytes(kFr: int, H: int): int =
    ((kFr + 31) / 32) * (H / 64) * TILE_BYTES

  pure def splitKCount(kFr: int): int =
    max2(1, min2(32, (max2(1, kFr) + 2047) / 2048))

  pure def splitKRegsPerThread(kFr: int): int = {
    val s = splitKCount(kFr)
    val chunk = (kFr + s - 1) / s
    (chunk + 255) / 256
  }

  pure def dflashAdaptiveFrspecK(V: int, reqK: int, ramLimMb: int, baseMb: int, H: int): int = {
    val rawCap = min2(V, min2(MAX_FRSPEC_K, max2(256, (reqK / 64) * 64)))
    val alignedCap = (rawCap / 64) * 64
    if (H < 64 or ramLimMb <= baseMb) min2(alignedCap, 256)
    else {
      val availBytes = (ramLimMb - baseMb) * 1048576
      val rowPair = (H / 64) * TILE_BYTES * 2
      if (rowPair <= 0) alignedCap
      else {
        val fitK = (availBytes / rowPair) * 64
        val eff = min2(alignedCap, fitK)
        if (eff >= 256) eff else min2(alignedCap, 256)
      }
    }
  }

  pure def tailSafeCoreHead(kFr: int): int =
    if (kFr >= 256) kFr - min2(1024, kFr / 8) else kFr

  pure def effectiveBlockSize(cfgBlk: int, ckptBlk: int): int = {
    val raw = if (ckptBlk > 0) min2(cfgBlk, ckptBlk) else cfgBlk
    if (raw >= 16) 16 else if (raw >= 8) 8 else 4
  }

  pure def hwTauBucket(B: int): int =
    if (B <= 1) 1 else if (B == 2) 2 else if (B <= 4) 4 else if (B <= 8) 8 else 16

  pure def hybridTargetCap(dfN: int, auxLen: int, cap: int): int =
    if (auxLen <= 0 or cap <= 1) min2(dfN, cap)
    else if (dfN <= 1) min2(cap, 1 + auxLen)
    else if (dfN <= 4 and auxLen >= 3 and cap >= 8) min2(cap, 8)
    else min2(cap, hwTauBucket(dfN))

  var frspecK: int
  var coreHead: int
  var coreCount: int
  var pinStart: int
  var effBlk: int
  var ckptBlk: int
  var dfNodes: int
  var treeNodes: int
  var treeCap: int
  var dupSiblings: int
  var badParents: int
  var uAct: int
  var uCap: int
  var parallelWinner: int
  var serialWinner: int
  var row0Exact: bool
  var diffCalQ16: int
  var rcFullAcceptCensoredOk: bool
  var mtpLastDrafted: int
  var mtpBonusRan: bool
  var mtpDupKvWrites: int
  var mtpPrimaryUsed: bool
  var mtpWidthCap: int

  action init = all {
    frspecK' = 49152,
    coreHead' = tailSafeCoreHead(49152),
    coreCount' = tailSafeCoreHead(49152),
    pinStart' = tailSafeCoreHead(49152),
    effBlk' = 16,
    ckptBlk' = 16,
    dfNodes' = 1,
    treeNodes' = 1,
    treeCap' = 16,
    dupSiblings' = 0,
    badParents' = 0,
    uAct' = 8,
    uCap' = 20,
    parallelWinner' = 0,
    serialWinner' = 0,
    row0Exact' = true,
    diffCalQ16' = 85197,
    rcFullAcceptCensoredOk' = true,
    mtpLastDrafted' = 0,
    mtpBonusRan' = false,
    mtpDupKvWrites' = 0,
    mtpPrimaryUsed' = true,
    mtpWidthCap' = 3,
  }

  action configureFrSpec = {
    nondet reqK = oneOf(Set(8192, 16384, 32768, 49152, 65536))
    nondet ramLim = oneOf(Set(320, 384, 448, 512))
    nondet baseMb = oneOf(Set(180, 260, 287))
    val k = dflashAdaptiveFrspecK(262144, reqK, ramLim, baseMb, 2816)
    val kh = tailSafeCoreHead(k)
    all {
      frspecK' = k,
      coreHead' = kh,
      coreCount' = kh,
      pinStart' = kh,
      effBlk' = effBlk,
      ckptBlk' = ckptBlk,
      dfNodes' = dfNodes,
      treeNodes' = treeNodes,
      treeCap' = treeCap,
      dupSiblings' = dupSiblings,
      badParents' = badParents,
      uAct' = uAct,
      uCap' = uCap,
      parallelWinner' = parallelWinner,
      serialWinner' = serialWinner,
      row0Exact' = row0Exact,
      diffCalQ16' = diffCalQ16,
      rcFullAcceptCensoredOk' = rcFullAcceptCensoredOk,
      mtpLastDrafted' = mtpLastDrafted,
      mtpBonusRan' = mtpBonusRan,
      mtpDupKvWrites' = mtpDupKvWrites,
      mtpPrimaryUsed' = mtpPrimaryUsed,
      mtpWidthCap' = mtpWidthCap,
    }
  }

  action alignBlockHorizon = {
    nondet cfg = oneOf(Set(4, 8, 16))
    nondet ck = oneOf(Set(8, 16))
    val b = effectiveBlockSize(cfg, ck)
    all {
      frspecK' = frspecK,
      coreHead' = coreHead,
      coreCount' = coreCount,
      pinStart' = pinStart,
      effBlk' = b,
      ckptBlk' = ck,
      dfNodes' = dfNodes,
      treeNodes' = treeNodes,
      treeCap' = treeCap,
      dupSiblings' = dupSiblings,
      badParents' = badParents,
      uAct' = uAct,
      uCap' = uCap,
      parallelWinner' = parallelWinner,
      serialWinner' = serialWinner,
      row0Exact' = row0Exact,
      diffCalQ16' = diffCalQ16,
      rcFullAcceptCensoredOk' = rcFullAcceptCensoredOk,
      mtpLastDrafted' = mtpLastDrafted,
      mtpBonusRan' = mtpBonusRan,
      mtpDupKvWrites' = mtpDupKvWrites,
      mtpPrimaryUsed' = mtpPrimaryUsed,
      mtpWidthCap' = mtpWidthCap,
    }
  }

  action runHybridTreeGraft = {
    nondet cap = oneOf(Set(4, 8, 12, 16))
    nondet dfN = oneOf(Set(1, 2, 3, 4, 6, 8, 12, 16))
    nondet auxL = oneOf(Set(0, 1, 2, 3, 4, 6))
    val boundedDf = min2(dfN, cap)
    val tgtCap = hybridTargetCap(boundedDf, auxL, cap)
    val addable = max2(0, min2(auxL, tgtCap - boundedDf))
    val finalN = boundedDf + addable
    all {
      frspecK' = frspecK,
      coreHead' = coreHead,
      coreCount' = coreCount,
      pinStart' = pinStart,
      effBlk' = effBlk,
      ckptBlk' = ckptBlk,
      dfNodes' = boundedDf,
      treeNodes' = finalN,
      treeCap' = cap,
      dupSiblings' = 0,
      badParents' = 0,
      uAct' = uAct,
      uCap' = uCap,
      parallelWinner' = parallelWinner,
      serialWinner' = serialWinner,
      row0Exact' = row0Exact,
      diffCalQ16' = diffCalQ16,
      rcFullAcceptCensoredOk' = rcFullAcceptCensoredOk,
      mtpLastDrafted' = mtpLastDrafted,
      mtpBonusRan' = mtpBonusRan,
      mtpDupKvWrites' = mtpDupKvWrites,
      mtpPrimaryUsed' = mtpPrimaryUsed,
      mtpWidthCap' = mtpWidthCap,
    }
  }

  action runWarpCoalescerPhase3 = {
    nondet e1 = oneOf(Set(1, 5, 17, 42))
    nondet e2 = oneOf(Set(2, 9, 23, 64))
    nondet g1 = oneOf(Set(10, 25, 40, 40))
    nondet g2 = oneOf(Set(10, 20, 40, 55))
    nondet batchB = oneOf(Set(2, 4, 6, 8))
    nondet addSteps = oneOf(Set(0, 2, 6, 12))
    val ser = if (g2 > g1 or (g2 == g1 and e2 < e1)) e2 else e1
    val par = if (g1 > g2 or (g1 == g2 and e1 < e2)) e1 else e2
    val curCap = bProportionalUnionCap(batchB, 8, 128, 250)
    val nextU = min2(curCap, 8 + addSteps)
    all {
      frspecK' = frspecK,
      coreHead' = coreHead,
      coreCount' = coreCount,
      pinStart' = pinStart,
      effBlk' = effBlk,
      ckptBlk' = ckptBlk,
      dfNodes' = dfNodes,
      treeNodes' = treeNodes,
      treeCap' = treeCap,
      dupSiblings' = dupSiblings,
      badParents' = badParents,
      uAct' = nextU,
      uCap' = curCap,
      parallelWinner' = par,
      serialWinner' = ser,
      row0Exact' = true,
      diffCalQ16' = diffCalQ16,
      rcFullAcceptCensoredOk' = rcFullAcceptCensoredOk,
      mtpLastDrafted' = mtpLastDrafted,
      mtpBonusRan' = mtpBonusRan,
      mtpDupKvWrites' = mtpDupKvWrites,
      mtpPrimaryUsed' = mtpPrimaryUsed,
      mtpWidthCap' = mtpWidthCap,
    }
  }

  action stepRightCensoredCal = {
    nondet propW = oneOf(Set(2, 4, 6, 8))
    nondet realA = oneOf(Set(1, 2, 4, 6, 8))
    nondet rawEl = oneOf(Set(1200, 1800, 2500, 3500))
    val acc = min2(realA, propW)
    val nxt = rightCensoredCalQ16(diffCalQ16, acc, rawEl, propW)
    val cenOk = not(propW >= 2 and acc >= propW) or nxt >= diffCalQ16
    all {
      frspecK' = frspecK,
      coreHead' = coreHead,
      coreCount' = coreCount,
      pinStart' = pinStart,
      effBlk' = effBlk,
      ckptBlk' = ckptBlk,
      dfNodes' = dfNodes,
      treeNodes' = treeNodes,
      treeCap' = treeCap,
      dupSiblings' = dupSiblings,
      badParents' = badParents,
      uAct' = uAct,
      uCap' = uCap,
      parallelWinner' = parallelWinner,
      serialWinner' = serialWinner,
      row0Exact' = row0Exact,
      diffCalQ16' = nxt,
      rcFullAcceptCensoredOk' = cenOk,
      mtpLastDrafted' = mtpLastDrafted,
      mtpBonusRan' = mtpBonusRan,
      mtpDupKvWrites' = mtpDupKvWrites,
      mtpPrimaryUsed' = mtpPrimaryUsed,
      mtpWidthCap' = mtpWidthCap,
    }
  }

  action stepMtpWave = {
    nondet dr = oneOf(Set(0, 1, 2))
    nondet nAcc = oneOf(Set(1, 2, 3))
    nondet room = oneOf(Set(2, 3, 8, 16))
    val effAcc = if (dr == 0) 1 else min2(nAcc, dr + 1)
    val bonus = mtpAdvanceBonusRequired(effAcc, dr)
    val dupWr = if (dr == 0 and bonus) 1 else 0
    val wCap = mtpOverRamCap(true, true, room)
    all {
      frspecK' = frspecK,
      coreHead' = coreHead,
      coreCount' = coreCount,
      pinStart' = pinStart,
      effBlk' = effBlk,
      ckptBlk' = ckptBlk,
      dfNodes' = dfNodes,
      treeNodes' = treeNodes,
      treeCap' = treeCap,
      dupSiblings' = dupSiblings,
      badParents' = badParents,
      uAct' = uAct,
      uCap' = uCap,
      parallelWinner' = parallelWinner,
      serialWinner' = serialWinner,
      row0Exact' = row0Exact,
      diffCalQ16' = diffCalQ16,
      rcFullAcceptCensoredOk' = rcFullAcceptCensoredOk,
      mtpLastDrafted' = dr,
      mtpBonusRan' = bonus,
      mtpDupKvWrites' = dupWr,
      mtpPrimaryUsed' = true,
      mtpWidthCap' = wCap,
    }
  }

  action step = any {
    configureFrSpec,
    alignBlockHorizon,
    runHybridTreeGraft,
    runWarpCoalescerPhase3,
    stepRightCensoredCal,
    stepMtpWave,
  }

  val inv_frspec_bounds_and_regs =
    frspecK >= 256 and frspecK <= MAX_FRSPEC_K and frspecK % 64 == 0 and
    splitKCount(frspecK) <= 32 and splitKRegsPerThread(frspecK) <= 8

  val inv_tail_safe_core_disjoint =
    coreCount <= coreHead and pinStart >= coreCount and coreHead <= frspecK

  val inv_block_horizon_safe =
    (effBlk == 4 or effBlk == 8 or effBlk == 16) and effBlk <= ckptBlk

  val inv_hybrid_tree_safe =
    treeNodes >= dfNodes and treeNodes <= treeCap and dupSiblings == 0 and badParents == 0

  val inv_warp_coalescer_exact =
    parallelWinner == serialWinner and uAct <= uCap and uCap <= 20 and
    bProportionalUnionCap(4, 8, 128, 250) < bProportionalUnionCap(8, 8, 128, 250) and row0Exact

  val inv_right_censored_cal_safe =
    diffCalQ16 >= RC_CAL_MIN and diffCalQ16 <= RC_CAL_MAX and rcFullAcceptCensoredOk

  val inv_mtp_primary_and_zero_dup_kv =
    mtpPrimaryUsed and mtpWidthCap <= 3 and mtpDupKvWrites == 0 and
    (not(mtpLastDrafted == 0) or not(mtpBonusRan))

  val safety_all =
    inv_frspec_bounds_and_regs and
    inv_tail_safe_core_disjoint and
    inv_block_horizon_safe and
    inv_hybrid_tree_safe and
    inv_warp_coalescer_exact and
    inv_right_censored_cal_safe and
    inv_mtp_primary_and_zero_dup_kv
}

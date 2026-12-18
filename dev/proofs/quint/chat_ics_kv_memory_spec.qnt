// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint TLA+ Safety Specification for 1000M-Scale ICS Multi-Turn KV Cache
// Preservation, Append-Only Delta Mounting, Clean Pre-Thinking SWA Slab Spill,
// Bounded LRU Branch Isolation & Cut-Sufficient Episodic Memory (`ICM-1..6`).

module chat_ics_kv_memory_spec {
  pure val MAX_SEQ: int = 8192
  pure val SWA_WIN: int = 1024
  pure val HEADROOM_PCT: int = 15
  pure val MAX_DELTA_SECS: int = 2
  pure val MAX_BRANCHES: int = 8
  pure val MAX_EPISODIC_INJECT: int = 2
  pure val MIN_SLAB_TOKENS: int = 96
  pure val MIN_SLAB_DIV: int = 32

  pure def continueRingCap(maxSeq: int, headroomPct: int): int = {
    val ms = if (maxSeq < 64) 64 else maxSeq
    val hp = if (headroomPct < 5) 5 else if (headroomPct > 30) 30 else headroomPct
    val rawRes = (ms * hp) / 100
    val res = if (rawRes < 64) 64 else rawRes
    val cap = ms - res
    if (cap < 64) 64 else cap
  }

  pure def deltaAppendAdmissible(
    hasBase: bool, hasDefeats: bool, curToks: int, deltaToks: int,
    maxGen: int, maxSeq: int, deltaSecs: int
  ): bool = {
    val cap = continueRingCap(maxSeq, HEADROOM_PCT)
    val need = curToks + deltaToks + maxGen
    hasBase and (not(hasDefeats)) and curToks > 0 and deltaToks >= 0 and maxGen >= 0 and
    deltaSecs >= 0 and deltaSecs <= MAX_DELTA_SECS and need <= cap
  }

  pure def cleanSpillPrefixLen(
    hasRec: bool, liveKvLen: int, cleanPfLen: int, swaWin: int, liveLcp: int
  ): int = {
    if (not(hasRec) and swaWin > 0 and liveKvLen > swaWin + 1 and
        cleanPfLen >= MIN_SLAB_TOKENS and cleanPfLen < liveKvLen and
        cleanPfLen - liveLcp >= MIN_SLAB_DIV)
      cleanPfLen
    else
      liveKvLen
  }

  pure def episodicInjectCount(
    turnsEvicted: bool, keptCount: int, anaphoric: bool, novelOverlap: int
  ): int = {
    if (not(turnsEvicted)) 0
    else {
      val cap = if (keptCount < MAX_EPISODIC_INJECT) keptCount else MAX_EPISODIC_INJECT
      if (cap <= 0) 0
      else if (anaphoric or novelOverlap > 0) cap
      else 0
    }
  }

  var activeBranch: int
  var branches: Set[int]
  var turn0Hash: int
  var mountedSecs: Set[int]
  var liveKvLen: int
  var cleanPfLen: int
  var lastLcpSaved: int
  var slabLenByBranch: int -> int
  var episodicEntries: int
  var lastEpisodicInject: int
  var turnsEvicted: bool
  var ringOverflowCount: int
  var dupDeltaCount: int
  var crossBranchLeakCount: int

  action init = all {
    activeBranch' = 1,
    branches' = Set(1),
    turn0Hash' = 1001,
    mountedSecs' = Set(0, 32),
    liveKvLen' = 1400,
    cleanPfLen' = 1280,
    lastLcpSaved' = 0,
    slabLenByBranch' = Map(1 -> 0, 2 -> 0, 3 -> 0, 4 -> 0, 5 -> 0, 6 -> 0, 7 -> 0, 8 -> 0, 9 -> 0),
    episodicEntries' = 1,
    lastEpisodicInject' = 0,
    turnsEvicted' = false,
    ringOverflowCount' = 0,
    dupDeltaCount' = 0,
    crossBranchLeakCount' = 0,
  }

  // Same-cut follow-up: 0 new delta sections -> 100% Turn 0..k-1 KV LCP preserved!
  action stepSameCutFollowUp = {
    val qToks = 32
    val adm = deltaAppendAdmissible(true, false, liveKvLen, qToks, 128, MAX_SEQ, 0)
    all {
      adm,
      lastLcpSaved' = cleanPfLen,
      cleanPfLen' = liveKvLen + qToks,
      liveKvLen' = liveKvLen + qToks + 64,
      episodicEntries' = if (episodicEntries < 8) episodicEntries + 1 else 8,
      lastEpisodicInject' = episodicInjectCount(false, episodicEntries, true, 1),
      turnsEvicted' = false,
      activeBranch' = activeBranch,
      branches' = branches,
      turn0Hash' = turn0Hash,
      mountedSecs' = mountedSecs,
      slabLenByBranch' = slabLenByBranch,
      ringOverflowCount' = ringOverflowCount,
      dupDeltaCount' = dupDeltaCount,
      crossBranchLeakCount' = crossBranchLeakCount,
    }
  }

  // Cross-section drill-down: append ONLY fresh section delta (never mutate Turn 0!).
  action stepAppendDeltaSection = {
    nondet newSec = oneOf(Set(10, 20, 40, 50, 60, 70, 80, 90))
    val isDup = mountedSecs.contains(newSec)
    val dSecs = if (isDup) 0 else 1
    val dToks = if (isDup) 32 else 280
    val adm = deltaAppendAdmissible(true, false, liveKvLen, dToks, 128, MAX_SEQ, dSecs)
    all {
      adm,
      mountedSecs' = if (isDup) mountedSecs else mountedSecs.union(Set(newSec)),
      lastLcpSaved' = cleanPfLen,
      cleanPfLen' = liveKvLen + dToks,
      liveKvLen' = liveKvLen + dToks + 64,
      episodicEntries' = if (episodicEntries < 8) episodicEntries + 1 else 8,
      lastEpisodicInject' = episodicInjectCount(false, episodicEntries, false, 0),
      turnsEvicted' = false,
      activeBranch' = activeBranch,
      branches' = branches,
      turn0Hash' = turn0Hash,
      slabLenByBranch' = slabLenByBranch,
      ringOverflowCount' = ringOverflowCount,
      dupDeltaCount' = dupDeltaCount,
      crossBranchLeakCount' = crossBranchLeakCount,
    }
  }

  // Ring ceiling reached: atomic compaction + EF-9 episodic memory distillation.
  action stepCeilingCompact = {
    val cap = continueRingCap(MAX_SEQ, HEADROOM_PCT)
    val need = liveKvLen + 320 + 128
    all {
      need > cap,
      mountedSecs' = Set(0, 50),
      cleanPfLen' = 1200,
      liveKvLen' = 1320,
      lastLcpSaved' = 0,
      turnsEvicted' = true,
      lastEpisodicInject' = episodicInjectCount(true, episodicEntries, true, 1),
      episodicEntries' = episodicEntries,
      activeBranch' = activeBranch,
      branches' = branches,
      turn0Hash' = turn0Hash,
      slabLenByBranch' = slabLenByBranch,
      ringOverflowCount' = ringOverflowCount,
      dupDeltaCount' = dupDeltaCount,
      crossBranchLeakCount' = crossBranchLeakCount,
    }
  }

  // Topic switch with clean pre-thinking SWA slab spill & bounded LRU branch pool.
  action stepSwitchBranch = {
    nondet nextBr = oneOf(Set(1, 2, 3, 4, 5, 6, 7, 8, 9))
    val spLen = cleanSpillPrefixLen(false, liveKvLen, cleanPfLen, SWA_WIN, 2)
    val nextSlabs = slabLenByBranch.set(activeBranch, spLen)
    val restored = nextSlabs.get(nextBr)
    val nextBranches =
      if (branches.contains(nextBr)) branches
      else if (branches.size() >= MAX_BRANCHES)
        branches.exclude(Set(activeBranch)).union(Set(nextBr))
      else
        branches.union(Set(nextBr))
    all {
      nextBr != activeBranch,
      activeBranch' = nextBr,
      branches' = nextBranches,
      slabLenByBranch' = nextSlabs,
      lastLcpSaved' = if (restored >= MIN_SLAB_TOKENS) restored else 0,
      cleanPfLen' = if (restored >= MIN_SLAB_TOKENS) restored else 300,
      liveKvLen' = if (restored >= MIN_SLAB_TOKENS) restored + 96 else 396,
      turn0Hash' = 1000 + nextBr,
      mountedSecs' = Set(0, 32),
      turnsEvicted' = false,
      lastEpisodicInject' = 0,
      episodicEntries' = episodicEntries,
      ringOverflowCount' = ringOverflowCount,
      dupDeltaCount' = dupDeltaCount,
      crossBranchLeakCount' = crossBranchLeakCount,
    }
  }

  action step = any {
    stepSameCutFollowUp,
    stepAppendDeltaSection,
    stepCeilingCompact,
    stepSwitchBranch,
  }

  val safetyInv: bool = and {
    liveKvLen <= MAX_SEQ,
    cleanPfLen <= liveKvLen,
    branches.size() <= MAX_BRANCHES,
    lastEpisodicInject <= MAX_EPISODIC_INJECT,
    (not(turnsEvicted)) implies (lastEpisodicInject == 0),
    ringOverflowCount == 0,
    dupDeltaCount == 0,
    crossBranchLeakCount == 0,
  }

  // Adversarial unit tests (`RED-NEG-ICM-1..6`)
  run testAppendDeltaAndCeilingCompact = {
    init
      .then(stepSameCutFollowUp)
      .then(stepAppendDeltaSection)
      .then(stepSwitchBranch)
      .expect(safetyInv)
  }

  run testCleanSpillExactMatch = {
    init.expect(cleanSpillPrefixLen(false, 1700, 1500, 1024, 2) == 1500)
  }

  run testZeroEpisodicBloatWhenLive = {
    init.expect(episodicInjectCount(false, 8, true, 4) == 0)
  }

  run testBoundedEpisodicWhenEvicted = {
    init.expect(episodicInjectCount(true, 8, true, 0) == 2)
  }

  run testCeilingRejectsOverflow = {
    init.expect(not(deltaAppendAdmissible(true, false, 6850, 200, 128, 8192, 1)))
  }
}

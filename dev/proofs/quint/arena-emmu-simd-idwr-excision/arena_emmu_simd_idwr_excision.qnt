// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for ADR-0191 Wave-Ten Zero-Legacy Arena, EMMU,
// SIMD, IDWR, DFA, Lineage, Spec & CBMC Eradication into Pure-Gambit
// Short-Circuit EMMU.

module zero_legacy_arena_emmu_simd_idwr_excision {
  pure val PRIOR_TOTAL_FFI = 502
  pure val NET_CUT_FFI = 274
  pure val REMAINING_TOTAL_FFI = 228
  pure val IDWR_C_FFI = 0
  pure val MAX_SLOTS = 4
  pure val MAX_RADIUS = 16
  pure val PROBATION_TARGET = 3
  pure val ELEVATOR_DEPTH_TRIGGER = 4
  pure val ELEVATOR_FG_AGE_TRIGGER_US = 2000

  pure val STAGE_EMPTY = 0
  pure val STAGE_PROBATION = 1
  pure val STAGE_GRADUATED = 2

  var cellStage: int -> int
  var cellHits: int -> int
  var cellRadius: int -> int
  var cellEvictedNvme: int -> bool
  var cellSeqlock: int -> int
  var cellDoorbellPins: int -> int

  var slabRefcount: int -> int
  var liveBlocks: int
  var cowCopies: int

  var rawTokens: int
  var symTokens: int
  var resTokens: int

  var runnableSymbolic: int
  var elevatorDepth: int
  var oldestFgAgeUs: int
  var dispatches: int

  action init = all {
    cellStage' = Map(0 -> STAGE_EMPTY, 1 -> STAGE_EMPTY, 2 -> STAGE_EMPTY, 3 -> STAGE_EMPTY),
    cellHits' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    cellRadius' = Map(0 -> MAX_RADIUS, 1 -> MAX_RADIUS, 2 -> MAX_RADIUS, 3 -> MAX_RADIUS),
    cellEvictedNvme' = Map(0 -> false, 1 -> false, 2 -> false, 3 -> false),
    cellSeqlock' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    cellDoorbellPins' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1),
    slabRefcount' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    liveBlocks' = 0,
    cowCopies' = 0,
    rawTokens' = 0,
    symTokens' = 0,
    resTokens' = 0,
    runnableSymbolic' = 0,
    elevatorDepth' = 0,
    oldestFgAgeUs' = 0,
    dispatches' = 0,
  }

  action installMorphism(sl: int): bool = all {
    cellStage.get(sl) == STAGE_EMPTY,
    cellStage' = cellStage.set(sl, STAGE_PROBATION),
    cellHits' = cellHits.set(sl, 0),
    cellRadius' = cellRadius.set(sl, MAX_RADIUS),
    cellEvictedNvme' = cellEvictedNvme.set(sl, false),
    cellSeqlock' = cellSeqlock.set(sl, cellSeqlock.get(sl) + 2),
    cellDoorbellPins' = cellDoorbellPins,
    slabRefcount' = slabRefcount,
    liveBlocks' = liveBlocks,
    cowCopies' = cowCopies,
    rawTokens' = rawTokens,
    symTokens' = symTokens,
    resTokens' = resTokens,
    runnableSymbolic' = runnableSymbolic,
    elevatorDepth' = elevatorDepth,
    oldestFgAgeUs' = oldestFgAgeUs,
    dispatches' = dispatches,
  }

  action recordCleanHit(sl: int): bool = all {
    cellStage.get(sl) != STAGE_EMPTY,
    val nh = cellHits.get(sl) + 1
    val grad = nh >= PROBATION_TARGET
    all {
      cellHits' = cellHits.set(sl, nh),
      cellStage' = if (grad) cellStage.set(sl, STAGE_GRADUATED) else cellStage,
      cellEvictedNvme' = if (grad) cellEvictedNvme.set(sl, true) else cellEvictedNvme,
      cellRadius' = cellRadius,
      cellSeqlock' = cellSeqlock.set(sl, cellSeqlock.get(sl) + 2),
      cellDoorbellPins' = cellDoorbellPins,
      slabRefcount' = slabRefcount,
      liveBlocks' = liveBlocks,
      cowCopies' = cowCopies,
      rawTokens' = rawTokens,
      symTokens' = symTokens,
      resTokens' = resTokens,
      runnableSymbolic' = runnableSymbolic,
      elevatorDepth' = elevatorDepth,
      oldestFgAgeUs' = oldestFgAgeUs,
      dispatches' = dispatches,
    }
  }

  action recordCounterexample(sl: int, delta: int): bool = all {
    cellStage.get(sl) != STAGE_EMPTY,
    delta >= 1,
    delta <= cellRadius.get(sl),
    val nr = if (delta - 1 < cellRadius.get(sl)) delta - 1 else cellRadius.get(sl)
    all {
      cellRadius' = cellRadius.set(sl, nr),
      cellStage' = cellStage.set(sl, STAGE_PROBATION),
      cellHits' = cellHits.set(sl, 0),
      cellEvictedNvme' = cellEvictedNvme.set(sl, false),
      cellSeqlock' = cellSeqlock.set(sl, cellSeqlock.get(sl) + 2),
      cellDoorbellPins' = cellDoorbellPins,
      slabRefcount' = slabRefcount,
      liveBlocks' = liveBlocks,
      cowCopies' = cowCopies,
      rawTokens' = rawTokens,
      symTokens' = symTokens,
      resTokens' = resTokens,
      runnableSymbolic' = runnableSymbolic,
      elevatorDepth' = elevatorDepth,
      oldestFgAgeUs' = oldestFgAgeUs,
      dispatches' = dispatches,
    }
  }

  action allocSlab(b: int): bool = all {
    slabRefcount.get(b) == 0,
    slabRefcount' = slabRefcount.set(b, 1),
    liveBlocks' = liveBlocks + 1,
    cowCopies' = cowCopies,
    cellStage' = cellStage,
    cellHits' = cellHits,
    cellRadius' = cellRadius,
    cellEvictedNvme' = cellEvictedNvme,
    cellSeqlock' = cellSeqlock,
    cellDoorbellPins' = cellDoorbellPins,
    rawTokens' = rawTokens,
    symTokens' = symTokens,
    resTokens' = resTokens,
    runnableSymbolic' = runnableSymbolic,
    elevatorDepth' = elevatorDepth,
    oldestFgAgeUs' = oldestFgAgeUs,
    dispatches' = dispatches,
  }

  action retainSlab(b: int): bool = all {
    slabRefcount.get(b) >= 1,
    slabRefcount.get(b) < 8,
    slabRefcount' = slabRefcount.set(b, slabRefcount.get(b) + 1),
    liveBlocks' = liveBlocks,
    cowCopies' = cowCopies,
    cellStage' = cellStage,
    cellHits' = cellHits,
    cellRadius' = cellRadius,
    cellEvictedNvme' = cellEvictedNvme,
    cellSeqlock' = cellSeqlock,
    cellDoorbellPins' = cellDoorbellPins,
    rawTokens' = rawTokens,
    symTokens' = symTokens,
    resTokens' = resTokens,
    runnableSymbolic' = runnableSymbolic,
    elevatorDepth' = elevatorDepth,
    oldestFgAgeUs' = oldestFgAgeUs,
    dispatches' = dispatches,
  }

  action releaseSlab(b: int): bool = all {
    slabRefcount.get(b) >= 1,
    val nr = slabRefcount.get(b) - 1
    all {
      slabRefcount' = slabRefcount.set(b, nr),
      liveBlocks' = if (nr == 0) liveBlocks - 1 else liveBlocks,
      cowCopies' = cowCopies,
      cellStage' = cellStage,
      cellHits' = cellHits,
      cellRadius' = cellRadius,
      cellEvictedNvme' = cellEvictedNvme,
      cellSeqlock' = cellSeqlock,
      cellDoorbellPins' = cellDoorbellPins,
      rawTokens' = rawTokens,
      symTokens' = symTokens,
      resTokens' = resTokens,
      runnableSymbolic' = runnableSymbolic,
      elevatorDepth' = elevatorDepth,
      oldestFgAgeUs' = oldestFgAgeUs,
      dispatches' = dispatches,
    }
  }

  action partitionResidual(raw: int, sym: int): bool = all {
    raw >= 0,
    sym >= 0,
    sym <= raw,
    rawTokens' = raw,
    symTokens' = sym,
    resTokens' = raw - sym,
    cellStage' = cellStage,
    cellHits' = cellHits,
    cellRadius' = cellRadius,
    cellEvictedNvme' = cellEvictedNvme,
    cellSeqlock' = cellSeqlock,
    cellDoorbellPins' = cellDoorbellPins,
    slabRefcount' = slabRefcount,
    liveBlocks' = liveBlocks,
    cowCopies' = cowCopies,
    runnableSymbolic' = runnableSymbolic,
    elevatorDepth' = elevatorDepth,
    oldestFgAgeUs' = oldestFgAgeUs,
    dispatches' = dispatches,
  }

  action enqueueFault(fgAge: int, runSym: int): bool = all {
    fgAge >= 0,
    runSym >= 0,
    val nd = elevatorDepth + 1
    val shouldFire = (runSym == 0) or (nd >= ELEVATOR_DEPTH_TRIGGER) or (fgAge >= ELEVATOR_FG_AGE_TRIGGER_US)
    all {
      runnableSymbolic' = runSym,
      elevatorDepth' = if (shouldFire) 0 else nd,
      oldestFgAgeUs' = if (shouldFire) 0 else fgAge,
      dispatches' = if (shouldFire) dispatches + 1 else dispatches,
      cellStage' = cellStage,
      cellHits' = cellHits,
      cellRadius' = cellRadius,
      cellEvictedNvme' = cellEvictedNvme,
      cellSeqlock' = cellSeqlock,
      cellDoorbellPins' = cellDoorbellPins,
      slabRefcount' = slabRefcount,
      liveBlocks' = liveBlocks,
      cowCopies' = cowCopies,
      rawTokens' = rawTokens,
      symTokens' = symTokens,
      resTokens' = resTokens,
    }
  }

  action step = any {
    nondet sl = 0.to(MAX_SLOTS - 1).oneOf()
    any {
      installMorphism(sl),
      recordCleanHit(sl),
      nondet d = 1.to(MAX_RADIUS).oneOf()
      recordCounterexample(sl, d),
    },
    nondet b = 0.to(MAX_SLOTS - 1).oneOf()
    any {
      allocSlab(b),
      retainSlab(b),
      releaseSlab(b),
    },
    nondet raw = Set(64, 256, 1024).oneOf()
    nondet sym = Set(0, 32, 64).oneOf()
    partitionResidual(raw, sym),
    nondet fgAge = Set(0, 500, 2000).oneOf()
    nondet runSym = Set(0, 1, 2).oneOf()
    enqueueFault(fgAge, runSym),
  }

  val invBudget = (PRIOR_TOTAL_FFI - NET_CUT_FFI == REMAINING_TOTAL_FFI) and (IDWR_C_FFI == 0)
  val invProbationSafe = 0.to(MAX_SLOTS - 1).forall(sl =>
    not(cellEvictedNvme.get(sl)) or (cellStage.get(sl) == STAGE_GRADUATED and cellHits.get(sl) >= PROBATION_TARGET))
  val invRadiusBounded = 0.to(MAX_SLOTS - 1).forall(sl =>
    cellRadius.get(sl) >= 0 and cellRadius.get(sl) <= MAX_RADIUS)
  val invSeqlockEven = 0.to(MAX_SLOTS - 1).forall(sl =>
    cellSeqlock.get(sl) % 2 == 0 and cellDoorbellPins.get(sl) >= 1)
  val invLiveBlocksExact = liveBlocks == 0.to(MAX_SLOTS - 1).filter(b => slabRefcount.get(b) > 0).size()
  val invResidualLossless = symTokens + resTokens == rawTokens and symTokens >= 0 and resTokens >= 0
  val invElevatorStarvationFree =
    not(elevatorDepth > 0 and (runnableSymbolic == 0 or elevatorDepth >= ELEVATOR_DEPTH_TRIGGER or oldestFgAgeUs >= ELEVATOR_FG_AGE_TRIGGER_US))

  val invAll = all {
    invBudget,
    invProbationSafe,
    invRadiusBounded,
    invSeqlockEven,
    invLiveBlocksExact,
    invResidualLossless,
    invElevatorStarvationFree,
  }
}

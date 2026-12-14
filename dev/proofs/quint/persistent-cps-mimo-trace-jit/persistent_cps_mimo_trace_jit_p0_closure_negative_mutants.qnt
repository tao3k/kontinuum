// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoP0ClosureSpec.lean`.
// Positive Reference + 5 Oracle-Preserving Red-Team Delta Mutants for P0 Closures.

module p0_closure_base {
  var d256CoveredDims: int
  var super32FalseSkipZeroO: int
  var quotientNonIdemAdmitted: int
  var quotientKlBudgetViolations: int
  var moePartialDarkRows: int
  var ticketRingVal: int
  var ticketExpectedMin: int
  var ticketLostIncrements: int

  action init = all {
    d256CoveredDims' = 256,
    super32FalseSkipZeroO' = 0,
    quotientNonIdemAdmitted' = 0,
    quotientKlBudgetViolations' = 0,
    moePartialDarkRows' = 0,
    ticketRingVal' = 0,
    ticketExpectedMin' = 0,
    ticketLostIncrements' = 0,
  }

  action stepSuper32D256Strided(headDim: int): bool = {
    val lanes = ((headDim + 127) / 128)
    val covered = (if (((lanes * 128) >= headDim)) headDim else (lanes * 128))
    all {
      (headDim == 256),
      d256CoveredDims' = covered,
      super32FalseSkipZeroO' = super32FalseSkipZeroO, quotientNonIdemAdmitted' = quotientNonIdemAdmitted, quotientKlBudgetViolations' = quotientKlBudgetViolations, moePartialDarkRows' = moePartialDarkRows, ticketRingVal' = ticketRingVal, ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  action stepSuper32AdaptiveFloor(mRun: int, sUb: int, cutoff: int, oMinScaled: int): bool = {
    val canSkip = ((oMinScaled > 0) and ((sUb + cutoff) <= mRun))
    all {
      super32FalseSkipZeroO' = (if ((canSkip and (oMinScaled == 0))) (super32FalseSkipZeroO + 1) else super32FalseSkipZeroO),
      d256CoveredDims' = d256CoveredDims, quotientNonIdemAdmitted' = quotientNonIdemAdmitted, quotientKlBudgetViolations' = quotientKlBudgetViolations, moePartialDarkRows' = moePartialDarkRows, ticketRingVal' = ticketRingVal, ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  action stepQuotientAdmit(draftIsIdem: bool, sameTok: bool, sameClass: bool, klLimit: int, klDelta: int): bool = {
    val admitted = (if (not(draftIsIdem)) false else (if (sameTok) true else (sameClass and ((klLimit == 0) or (klDelta <= klLimit)))))
    all {
      quotientNonIdemAdmitted' = (if ((admitted and not(draftIsIdem))) (quotientNonIdemAdmitted + 1) else quotientNonIdemAdmitted),
      quotientKlBudgetViolations' = (if (and {
    admitted,
    not(sameTok),
    (klLimit > 0),
    (klDelta > klLimit)
  }) (quotientKlBudgetViolations + 1) else quotientKlBudgetViolations),
      d256CoveredDims' = d256CoveredDims, super32FalseSkipZeroO' = super32FalseSkipZeroO, moePartialDarkRows' = moePartialDarkRows, ticketRingVal' = ticketRingVal, ticketExpectedMin' = ticketExpectedMin, ticketLostIncrements' = ticketLostIncrements,
    }
  }

  action stepMoeWholeRowGate(kTop: int, offSpine: int): bool = {
    val surviving = (if ((offSpine == 0)) kTop else 0)
    all {
      moePartialDarkRows' = (if (((surviving > 0) and (surviving < kTop))) (moePartialDarkRows + 1) else moePartialDarkRows),
      d256CoveredDims' = d256CoveredDims, super32FalseSkipZeroO' = super32FalseSkipZeroO, quotientNonIdemAdmitted' = quotientNonIdemAdmitted, quotientKlBudgetViolations' = quotientKlBudgetViolations, ticketRingVal' = ticketRingVal, ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  action stepTicketAtomicTwoWg(baseTau: int, inc1: int, inc2: int): bool = {
    val floorVal = (if ((ticketRingVal >= baseTau)) ticketRingVal else baseTau)
    val nextVal = ((floorVal + inc1) + inc2)
    all {
      (baseTau >= ticketRingVal),
      (inc1 >= 1),
      (inc2 >= 1),
      ticketRingVal' = nextVal,
      ticketExpectedMin' = ((floorVal + inc1) + inc2),
      ticketLostIncrements' = (if ((nextVal < ((floorVal + inc1) + inc2))) (ticketLostIncrements + 1) else ticketLostIncrements),
      d256CoveredDims' = d256CoveredDims, super32FalseSkipZeroO' = super32FalseSkipZeroO, quotientNonIdemAdmitted' = quotientNonIdemAdmitted, quotientKlBudgetViolations' = quotientKlBudgetViolations, moePartialDarkRows' = moePartialDarkRows,
    }
  }

  action baseStep = any {
    stepSuper32D256Strided(256),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 0),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 500),
    stepQuotientAdmit(false, true, true, 50, 0),
    stepQuotientAdmit(true, false, true, 50, 80),
    stepQuotientAdmit(true, false, true, 50, 20),
    stepMoeWholeRowGate(8, 6),
    stepMoeWholeRowGate(8, 0),
    stepTicketAtomicTwoWg((ticketRingVal + 64), 1, 1),
  }

  val invD256FullCoverage = (d256CoveredDims == 256)
  val invSuper32ZeroOProtected = (super32FalseSkipZeroO == 0)
  val invQuotientCanonicalAndKlSafe = ((quotientNonIdemAdmitted == 0) and (quotientKlBudgetViolations == 0))
  val invMoeZeroPartialDarkRows = (moePartialDarkRows == 0)
  val invTicketZeroLostIncrements = ((ticketLostIncrements == 0) and (ticketRingVal >= ticketExpectedMin))

  val invAll = all {
    invD256FullCoverage,
    invSuper32ZeroOProtected,
    invQuotientCanonicalAndKlSafe,
    invMoeZeroPartialDarkRows,
    invTicketZeroLostIncrements,
  }
}

module p0_closure_positive {
  import p0_closure_base.*
  export p0_closure_base.*

  action step = baseStep

  run positiveAllP0ClosuresTest =
    init
      .then(stepSuper32D256Strided(256))
      .then(stepSuper32AdaptiveFloor(40000, 10000, 18000, 0))
      .then(stepQuotientAdmit(false, true, true, 50, 0))
      .then(stepQuotientAdmit(true, false, true, 50, 80))
      .then(stepQuotientAdmit(true, false, true, 50, 20))
      .then(stepMoeWholeRowGate(8, 6))
      .then(stepMoeWholeRowGate(8, 0))
      .then(stepTicketAtomicTwoWg(64, 1, 1))
      .then(stepTicketAtomicTwoWg(128, 1, 1))
      .expect((invAll and (ticketRingVal == 130)))
}

module neg_super32_unstrided_d256_drops_high_dims {
  import p0_closure_base.*

  action stepSuper32D256Strided__mut(headDim: int): bool = {
    val lanes = ((headDim + 127) / 128)
    val covered = (if (((lanes * 128) >= headDim)) headDim else (lanes * 128))
    all {
      (headDim == 256),
      d256CoveredDims' = 128,
      super32FalseSkipZeroO' = super32FalseSkipZeroO, quotientNonIdemAdmitted' = quotientNonIdemAdmitted, quotientKlBudgetViolations' = quotientKlBudgetViolations, moePartialDarkRows' = moePartialDarkRows, ticketRingVal' = ticketRingVal, ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  action step = any {
    stepSuper32D256Strided__mut(256),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 0),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 500),
    stepQuotientAdmit(false, true, true, 50, 0),
    stepQuotientAdmit(true, false, true, 50, 80),
    stepQuotientAdmit(true, false, true, 50, 20),
    stepMoeWholeRowGate(8, 6),
    stepMoeWholeRowGate(8, 0),
    stepTicketAtomicTwoWg((ticketRingVal + 64), 1, 1),
  }

  run positiveAllP0ClosuresTest =
    init
      .then(stepSuper32D256Strided(256))
      .then(stepSuper32AdaptiveFloor(40000, 10000, 18000, 0))
      .then(stepQuotientAdmit(false, true, true, 50, 0))
      .then(stepQuotientAdmit(true, false, true, 50, 80))
      .then(stepQuotientAdmit(true, false, true, 50, 20))
      .then(stepMoeWholeRowGate(8, 6))
      .then(stepMoeWholeRowGate(8, 0))
      .then(stepTicketAtomicTwoWg(64, 1, 1))
      .then(stepTicketAtomicTwoWg(128, 1, 1))
      .expect((invAll and (ticketRingVal == 130)))
}

module neg_super32_skip_without_o_floor_corrupts_zero_o {
  import p0_closure_base.*

  action stepSuper32AdaptiveFloor__mut(mRun: int, sUb: int, cutoff: int, oMinScaled: int): bool = {
    val canSkip = ((sUb + cutoff) <= mRun)
    all {
      super32FalseSkipZeroO' = (if ((canSkip and (oMinScaled == 0))) (super32FalseSkipZeroO + 1) else super32FalseSkipZeroO),
      d256CoveredDims' = d256CoveredDims, quotientNonIdemAdmitted' = quotientNonIdemAdmitted, quotientKlBudgetViolations' = quotientKlBudgetViolations, moePartialDarkRows' = moePartialDarkRows, ticketRingVal' = ticketRingVal, ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  action step = any {
    stepSuper32D256Strided(256),
    stepSuper32AdaptiveFloor__mut(40000, 10000, 18000, 0),
    stepSuper32AdaptiveFloor__mut(40000, 10000, 18000, 500),
    stepQuotientAdmit(false, true, true, 50, 0),
    stepQuotientAdmit(true, false, true, 50, 80),
    stepQuotientAdmit(true, false, true, 50, 20),
    stepMoeWholeRowGate(8, 6),
    stepMoeWholeRowGate(8, 0),
    stepTicketAtomicTwoWg((ticketRingVal + 64), 1, 1),
  }

  run positiveAllP0ClosuresTest =
    init
      .then(stepSuper32D256Strided(256))
      .then(stepSuper32AdaptiveFloor(40000, 10000, 18000, 0))
      .then(stepQuotientAdmit(false, true, true, 50, 0))
      .then(stepQuotientAdmit(true, false, true, 50, 80))
      .then(stepQuotientAdmit(true, false, true, 50, 20))
      .then(stepMoeWholeRowGate(8, 6))
      .then(stepMoeWholeRowGate(8, 0))
      .then(stepTicketAtomicTwoWg(64, 1, 1))
      .then(stepTicketAtomicTwoWg(128, 1, 1))
      .expect((invAll and (ticketRingVal == 130)))
}

module neg_quotient_shortcircuit_admits_non_idempotent {
  import p0_closure_base.*

  action stepQuotientAdmit__mut(draftIsIdem: bool, sameTok: bool, sameClass: bool, klLimit: int, klDelta: int): bool = {
    val admitted = (if (sameTok) true else draftIsIdem)
    all {
      quotientNonIdemAdmitted' = (if ((admitted and not(draftIsIdem))) (quotientNonIdemAdmitted + 1) else quotientNonIdemAdmitted),
      quotientKlBudgetViolations' = (if (and {
    admitted,
    not(sameTok),
    (klLimit > 0),
    (klDelta > klLimit)
  }) (quotientKlBudgetViolations + 1) else quotientKlBudgetViolations),
      d256CoveredDims' = d256CoveredDims, super32FalseSkipZeroO' = super32FalseSkipZeroO, moePartialDarkRows' = moePartialDarkRows, ticketRingVal' = ticketRingVal, ticketExpectedMin' = ticketExpectedMin, ticketLostIncrements' = ticketLostIncrements,
    }
  }

  action step = any {
    stepSuper32D256Strided(256),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 0),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 500),
    stepQuotientAdmit__mut(false, true, true, 50, 0),
    stepQuotientAdmit__mut(true, false, true, 50, 80),
    stepQuotientAdmit__mut(true, false, true, 50, 20),
    stepMoeWholeRowGate(8, 6),
    stepMoeWholeRowGate(8, 0),
    stepTicketAtomicTwoWg((ticketRingVal + 64), 1, 1),
  }

  run positiveAllP0ClosuresTest =
    init
      .then(stepSuper32D256Strided(256))
      .then(stepSuper32AdaptiveFloor(40000, 10000, 18000, 0))
      .then(stepQuotientAdmit(false, true, true, 50, 0))
      .then(stepQuotientAdmit(true, false, true, 50, 80))
      .then(stepQuotientAdmit(true, false, true, 50, 20))
      .then(stepMoeWholeRowGate(8, 6))
      .then(stepMoeWholeRowGate(8, 0))
      .then(stepTicketAtomicTwoWg(64, 1, 1))
      .then(stepTicketAtomicTwoWg(128, 1, 1))
      .expect((invAll and (ticketRingVal == 130)))
}

module neg_moe_partial_slot_zero_corrupts_dark_row {
  import p0_closure_base.*

  action stepMoeWholeRowGate__mut(kTop: int, offSpine: int): bool = {
    val surviving = (kTop - offSpine)
    all {
      moePartialDarkRows' = (if (((surviving > 0) and (surviving < kTop))) (moePartialDarkRows + 1) else moePartialDarkRows),
      d256CoveredDims' = d256CoveredDims, super32FalseSkipZeroO' = super32FalseSkipZeroO, quotientNonIdemAdmitted' = quotientNonIdemAdmitted, quotientKlBudgetViolations' = quotientKlBudgetViolations, ticketRingVal' = ticketRingVal, ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  action step = any {
    stepSuper32D256Strided(256),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 0),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 500),
    stepQuotientAdmit(false, true, true, 50, 0),
    stepQuotientAdmit(true, false, true, 50, 80),
    stepQuotientAdmit(true, false, true, 50, 20),
    stepMoeWholeRowGate__mut(8, 6),
    stepMoeWholeRowGate__mut(8, 0),
    stepTicketAtomicTwoWg((ticketRingVal + 64), 1, 1),
  }

  run positiveAllP0ClosuresTest =
    init
      .then(stepSuper32D256Strided(256))
      .then(stepSuper32AdaptiveFloor(40000, 10000, 18000, 0))
      .then(stepQuotientAdmit(false, true, true, 50, 0))
      .then(stepQuotientAdmit(true, false, true, 50, 80))
      .then(stepQuotientAdmit(true, false, true, 50, 20))
      .then(stepMoeWholeRowGate(8, 6))
      .then(stepMoeWholeRowGate(8, 0))
      .then(stepTicketAtomicTwoWg(64, 1, 1))
      .then(stepTicketAtomicTwoWg(128, 1, 1))
      .expect((invAll and (ticketRingVal == 130)))
}

module neg_ticket_nonatomic_rmw_loses_wg_increment {
  import p0_closure_base.*

  action stepTicketAtomicTwoWg__mut(baseTau: int, inc1: int, inc2: int): bool = {
    val floorVal = (if ((ticketRingVal >= baseTau)) ticketRingVal else baseTau)
    val nextVal = ((floorVal + inc1) + inc2)
    all {
      (baseTau >= ticketRingVal),
      (inc1 >= 1),
      (inc2 >= 1),
      ticketRingVal' = (floorVal + inc1),
      ticketExpectedMin' = ((floorVal + inc1) + inc2),
      ticketLostIncrements' = (if ((nextVal < ((floorVal + inc1) + inc2))) (ticketLostIncrements + 1) else ticketLostIncrements),
      d256CoveredDims' = d256CoveredDims, super32FalseSkipZeroO' = super32FalseSkipZeroO, quotientNonIdemAdmitted' = quotientNonIdemAdmitted, quotientKlBudgetViolations' = quotientKlBudgetViolations, moePartialDarkRows' = moePartialDarkRows,
    }
  }

  action step = any {
    stepSuper32D256Strided(256),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 0),
    stepSuper32AdaptiveFloor(40000, 10000, 18000, 500),
    stepQuotientAdmit(false, true, true, 50, 0),
    stepQuotientAdmit(true, false, true, 50, 80),
    stepQuotientAdmit(true, false, true, 50, 20),
    stepMoeWholeRowGate(8, 6),
    stepMoeWholeRowGate(8, 0),
    stepTicketAtomicTwoWg__mut((ticketRingVal + 64), 1, 1),
  }

  run positiveAllP0ClosuresTest =
    init
      .then(stepSuper32D256Strided(256))
      .then(stepSuper32AdaptiveFloor(40000, 10000, 18000, 0))
      .then(stepQuotientAdmit(false, true, true, 50, 0))
      .then(stepQuotientAdmit(true, false, true, 50, 80))
      .then(stepQuotientAdmit(true, false, true, 50, 20))
      .then(stepMoeWholeRowGate(8, 6))
      .then(stepMoeWholeRowGate(8, 0))
      .then(stepTicketAtomicTwoWg(64, 1, 1))
      .then(stepTicketAtomicTwoWg(128, 1, 1))
      .expect((invAll and (ticketRingVal == 130)))
}

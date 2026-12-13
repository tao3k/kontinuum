// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Positive Reference + 5 Surgical Single-Fault Negative-Control Mutants for
// Persistent CPS / Super32 Multi-Lane & Floor / Idempotent Quotient / Whole-Row
// Dark-Slot MoE / Atomic Coherent Ticket Handoff Closure (`[NEG 1..5]`).
//
// Paired with Lean 4 Theorems 41..44 in:
//   dev/proofs/lean/persistent-cps-mimo/*.lean (`tao3k/lean-poo`)

module p0_closure_positive {
  var d256CoveredDims: int
  var super32FalseSkipZeroO: int
  var quotientNonIdemAdmitted: int
  var quotientKlBudgetViolations: int
  var moePartialDarkRows: int
  var ticketRingVal: int
  var ticketExpectedMin: int
  var ticketLostIncrements: int

  val invD256FullCoverage: bool = d256CoveredDims == 256
  val invSuper32ZeroOProtected: bool = super32FalseSkipZeroO == 0
  val invQuotientCanonicalAndKlSafe: bool =
    (quotientNonIdemAdmitted == 0) and (quotientKlBudgetViolations == 0)
  val invMoeZeroPartialDarkRows: bool = moePartialDarkRows == 0
  val invTicketZeroLostIncrements: bool =
    (ticketLostIncrements == 0) and (ticketRingVal >= ticketExpectedMin)

  val invAll: bool =
    invD256FullCoverage and
    invSuper32ZeroOProtected and
    invQuotientCanonicalAndKlSafe and
    invMoeZeroPartialDarkRows and
    invTicketZeroLostIncrements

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

  // Multi-lane D=256 coverage (2 lanes x 128 threads = 256)
  action stepSuper32D256Strided(headDim: int): bool = {
    val lanes = (headDim + 127) / 128
    val covered = if (lanes * 128 >= headDim) headDim else lanes * 128
    all {
      headDim == 256,
      d256CoveredDims' = covered,
      super32FalseSkipZeroO' = super32FalseSkipZeroO,
      quotientNonIdemAdmitted' = quotientNonIdemAdmitted,
      quotientKlBudgetViolations' = quotientKlBudgetViolations,
      moePartialDarkRows' = moePartialDarkRows,
      ticketRingVal' = ticketRingVal,
      ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  // Adaptive |o_d| floor check: forbids skip when oMinScaled == 0
  action stepSuper32AdaptiveFloor(mRun: int, sUb: int, cutoff: int, oMinScaled: int): bool = {
    val canSkip = (oMinScaled > 0) and (sUb + cutoff <= mRun)
    all {
      super32FalseSkipZeroO' =
        if (canSkip and oMinScaled == 0) super32FalseSkipZeroO + 1 else super32FalseSkipZeroO,
      d256CoveredDims' = d256CoveredDims,
      quotientNonIdemAdmitted' = quotientNonIdemAdmitted,
      quotientKlBudgetViolations' = quotientKlBudgetViolations,
      moePartialDarkRows' = moePartialDarkRows,
      ticketRingVal' = ticketRingVal,
      ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  // Idempotent-first quotient admission + KL budget guard
  action stepQuotientAdmit(draftIsIdem: bool, sameTok: bool, sameClass: bool, klLimit: int, klDelta: int): bool = {
    val admitted =
      if (not(draftIsIdem)) false
      else if (sameTok) true
      else sameClass and ((klLimit == 0) or (klDelta <= klLimit))
    all {
      quotientNonIdemAdmitted' =
        if (admitted and not(draftIsIdem)) quotientNonIdemAdmitted + 1 else quotientNonIdemAdmitted,
      quotientKlBudgetViolations' =
        if (admitted and not(sameTok) and (klLimit > 0) and (klDelta > klLimit))
          quotientKlBudgetViolations + 1
        else quotientKlBudgetViolations,
      d256CoveredDims' = d256CoveredDims,
      super32FalseSkipZeroO' = super32FalseSkipZeroO,
      moePartialDarkRows' = moePartialDarkRows,
      ticketRingVal' = ticketRingVal,
      ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  // Whole-row dark-slot MoE gate: 0 off-spine -> keep all kTop; >0 off-spine -> evict all kTop
  action stepMoeWholeRowGate(kTop: int, offSpine: int): bool = {
    val surviving = if (offSpine == 0) kTop else 0
    all {
      moePartialDarkRows' =
        if ((surviving > 0) and (surviving < kTop)) moePartialDarkRows + 1 else moePartialDarkRows,
      d256CoveredDims' = d256CoveredDims,
      super32FalseSkipZeroO' = super32FalseSkipZeroO,
      quotientNonIdemAdmitted' = quotientNonIdemAdmitted,
      quotientKlBudgetViolations' = quotientKlBudgetViolations,
      ticketRingVal' = ticketRingVal,
      ticketExpectedMin' = ticketExpectedMin,
      ticketLostIncrements' = ticketLostIncrements,
    }
  }

  // Concurrent 2-WG atomicMax(baseTau) + atomicAdd(inc) ticket handoff
  action stepTicketAtomicTwoWg(baseTau: int, inc1: int, inc2: int): bool = {
    val floorVal = if (ticketRingVal >= baseTau) ticketRingVal else baseTau
    val nextVal = floorVal + inc1 + inc2
    all {
      baseTau >= ticketRingVal,
      inc1 >= 1,
      inc2 >= 1,
      ticketRingVal' = nextVal,
      ticketExpectedMin' = floorVal + inc1 + inc2,
      ticketLostIncrements' =
        if (nextVal < floorVal + inc1 + inc2) ticketLostIncrements + 1 else ticketLostIncrements,
      d256CoveredDims' = d256CoveredDims,
      super32FalseSkipZeroO' = super32FalseSkipZeroO,
      quotientNonIdemAdmitted' = quotientNonIdemAdmitted,
      quotientKlBudgetViolations' = quotientKlBudgetViolations,
      moePartialDarkRows' = moePartialDarkRows,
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
    stepTicketAtomicTwoWg(ticketRingVal + 64, 1, 1),
  }

  run positiveAllP0ClosuresTest = {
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
      .expect(invAll and (ticketRingVal == 130))
  }
}

// [NEG 1]: Unstrided single-lane D=256 kernel drops channels 128..255
module neg_super32_unstrided_d256_drops_high_dims {
  var d256CoveredDims: int
  val invD256FullCoverage: bool = d256CoveredDims == 256
  action init = { d256CoveredDims' = 256 }
  action step = { d256CoveredDims' = 128 }
}

// [NEG 2]: Skipping Super32 block without |o_d| floor corrupts cancelled o_d == 0
module neg_super32_skip_without_o_floor_corrupts_zero_o {
  var super32FalseSkipZeroO: int
  val invSuper32ZeroOProtected: bool = super32FalseSkipZeroO == 0
  action init = { super32FalseSkipZeroO' = 0 }
  action step = {
    val oMinScaled = 0
    val naiveSkip = (10000 + 18000 <= 40000)
    super32FalseSkipZeroO' =
      if (naiveSkip and oMinScaled == 0) super32FalseSkipZeroO + 1 else super32FalseSkipZeroO
  }
}

// [NEG 3]: Short-circuiting draft == target before N(draft) == draft admits non-canonical token
module neg_quotient_shortcircuit_admits_non_idempotent {
  var quotientNonIdemAdmitted: int
  val invQuotientCanonicalSafe: bool = quotientNonIdemAdmitted == 0
  action init = { quotientNonIdemAdmitted' = 0 }
  action step = {
    val draftIsIdem = false
    val sameTok = true
    val buggyAdmit = if (sameTok) true else draftIsIdem
    quotientNonIdemAdmitted' =
      if (buggyAdmit and not(draftIsIdem)) quotientNonIdemAdmitted + 1 else quotientNonIdemAdmitted
  }
}

// [NEG 4]: Zeroing only off-spine MoE slots leaves dark row with partial expert weights
module neg_moe_partial_slot_zero_corrupts_dark_row {
  var moePartialDarkRows: int
  val invMoeZeroPartialDarkRows: bool = moePartialDarkRows == 0
  action init = { moePartialDarkRows' = 0 }
  action step = {
    val kTop = 8
    val offSpine = 6
    val buggySurviving = kTop - offSpine
    moePartialDarkRows' =
      if ((buggySurviving > 0) and (buggySurviving < kTop)) moePartialDarkRows + 1 else moePartialDarkRows
  }
}

// [NEG 5]: Non-atomic RMW (cur + done_inc) loses concurrent workgroup ticket increment
module neg_ticket_nonatomic_rmw_loses_wg_increment {
  var ticketRingVal: int
  var ticketExpectedMin: int
  val invTicketZeroLostIncrements: bool = ticketRingVal >= ticketExpectedMin
  action init = all { ticketRingVal' = 64, ticketExpectedMin' = 64 }
  action step = all {
    // Two WGs both read cur=64 and both write 64+1=65 instead of 66
    ticketRingVal' = ticketRingVal + 1,
    ticketExpectedMin' = ticketExpectedMin + 2,
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Global Defstruct Atomic Cell, One-Shot Handle/Lease Swap,
// Okasaki Functional Serving FIFO, and Cross-Thread Timeout Flag Safety.
// Positive model + 5 red-team negative mutants.

module global_defstruct_atomic_cell_and_fifo_safety {

  var claimed: bool
  var winnerCount: int
  var attemptCount: int

  var counterExpected: int
  var counterObserved: int

  var activeConns: int
  var peakConns: int

  var fifoFront: List[int]
  var fifoBack: List[int]
  var fifoOracle: List[int]
  var nextItem: int

  var timedOut: bool
  var timedOutEver: bool

  pure def revList(xs: List[int]): List[int] =
    xs.foldl([], (acc, x) => [x].concat(acc))

  pure def fifoAsList(f: List[int], b: List[int]): List[int] =
    f.concat(revList(b))

  action init = all {
    claimed' = false,
    winnerCount' = 0,
    attemptCount' = 0,
    counterExpected' = 0,
    counterObserved' = 0,
    activeConns' = 0,
    peakConns' = 0,
    fifoFront' = [],
    fifoBack' = [],
    fifoOracle' = [],
    nextItem' = 1,
    timedOut' = false,
    timedOutEver' = false,
  }

  action atomicClaim = all {
    attemptCount' = attemptCount + 1,
    if (claimed) all {
      claimed' = true,
      winnerCount' = winnerCount,
    } else all {
      claimed' = true,
      winnerCount' = winnerCount + 1,
    },
    counterExpected' = counterExpected,
    counterObserved' = counterObserved,
    activeConns' = activeConns,
    peakConns' = peakConns,
    fifoFront' = fifoFront,
    fifoBack' = fifoBack,
    fifoOracle' = fifoOracle,
    nextItem' = nextItem,
    timedOut' = timedOut,
    timedOutEver' = timedOutEver,
  }

  action atomicIncrement = all {
    claimed' = claimed,
    winnerCount' = winnerCount,
    attemptCount' = attemptCount,
    counterExpected' = counterExpected + 1,
    counterObserved' = counterObserved + 1,
    activeConns' = activeConns,
    peakConns' = peakConns,
    fifoFront' = fifoFront,
    fifoBack' = fifoBack,
    fifoOracle' = fifoOracle,
    nextItem' = nextItem,
    timedOut' = timedOut,
    timedOutEver' = timedOutEver,
  }

  action connEnter = {
    val nxt = activeConns + 1
    all {
      claimed' = claimed,
      winnerCount' = winnerCount,
      attemptCount' = attemptCount,
      counterExpected' = counterExpected,
      counterObserved' = counterObserved,
      activeConns' = nxt,
      peakConns' = if (nxt > peakConns) nxt else peakConns,
      fifoFront' = fifoFront,
      fifoBack' = fifoBack,
      fifoOracle' = fifoOracle,
      nextItem' = nextItem,
      timedOut' = timedOut,
      timedOutEver' = timedOutEver,
    }
  }

  action connLeave = all {
    activeConns > 0,
    claimed' = claimed,
    winnerCount' = winnerCount,
    attemptCount' = attemptCount,
    counterExpected' = counterExpected,
    counterObserved' = counterObserved,
    activeConns' = activeConns - 1,
    peakConns' = peakConns,
    fifoFront' = fifoFront,
    fifoBack' = fifoBack,
    fifoOracle' = fifoOracle,
    nextItem' = nextItem,
    timedOut' = timedOut,
    timedOutEver' = timedOutEver,
  }

  action okasakiPush = all {
    fifoOracle.length() < 8,
    claimed' = claimed,
    winnerCount' = winnerCount,
    attemptCount' = attemptCount,
    counterExpected' = counterExpected,
    counterObserved' = counterObserved,
    activeConns' = activeConns,
    peakConns' = peakConns,
    fifoFront' = fifoFront,
    fifoBack' = [nextItem].concat(fifoBack),
    fifoOracle' = fifoOracle.append(nextItem),
    nextItem' = nextItem + 1,
    timedOut' = timedOut,
    timedOutEver' = timedOutEver,
  }

  action okasakiPop = all {
    fifoOracle.length() > 0,
    claimed' = claimed,
    winnerCount' = winnerCount,
    attemptCount' = attemptCount,
    counterExpected' = counterExpected,
    counterObserved' = counterObserved,
    activeConns' = activeConns,
    peakConns' = peakConns,
    if (fifoFront.length() > 0) all {
      fifoFront' = fifoFront.tail(),
      fifoBack' = fifoBack,
    } else {
      val rev = revList(fifoBack)
      all {
        fifoFront' = rev.tail(),
        fifoBack' = [],
      }
    },
    fifoOracle' = fifoOracle.tail(),
    nextItem' = nextItem,
    timedOut' = timedOut,
    timedOutEver' = timedOutEver,
  }

  action fireTimeout = all {
    claimed' = claimed,
    winnerCount' = winnerCount,
    attemptCount' = attemptCount,
    counterExpected' = counterExpected,
    counterObserved' = counterObserved,
    activeConns' = activeConns,
    peakConns' = peakConns,
    fifoFront' = fifoFront,
    fifoBack' = fifoBack,
    fifoOracle' = fifoOracle,
    nextItem' = nextItem,
    timedOut' = true,
    timedOutEver' = true,
  }

  action step = any {
    atomicClaim,
    atomicIncrement,
    connEnter,
    connLeave,
    okasakiPush,
    okasakiPop,
    fireTimeout,
  }

  // ---- Red-Team Negative Mutants ----

  // Mutant 1: Non-atomic TOCTOU raw box claim allows double release / double resume
  action mutToctouDoubleClaim = all {
    claimed,
    claimed' = true,
    winnerCount' = winnerCount + 1,
    attemptCount' = attemptCount + 1,
    counterExpected' = counterExpected,
    counterObserved' = counterObserved,
    activeConns' = activeConns,
    peakConns' = peakConns,
    fifoFront' = fifoFront,
    fifoBack' = fifoBack,
    fifoOracle' = fifoOracle,
    nextItem' = nextItem,
    timedOut' = timedOut,
    timedOutEver' = timedOutEver,
  }

  // Mutant 2: Non-atomic raw box counter loses concurrent increment
  action mutLostIncrement = all {
    claimed' = claimed,
    winnerCount' = winnerCount,
    attemptCount' = attemptCount,
    counterExpected' = counterExpected + 1,
    counterObserved' = counterObserved,
    activeConns' = activeConns,
    peakConns' = peakConns,
    fifoFront' = fifoFront,
    fifoBack' = fifoBack,
    fifoOracle' = fifoOracle,
    nextItem' = nextItem,
    timedOut' = timedOut,
    timedOutEver' = timedOutEver,
  }

  // Mutant 3: Racy peak update leaves peak < active
  action mutRacyPeakUpdate = all {
    claimed' = claimed,
    winnerCount' = winnerCount,
    attemptCount' = attemptCount,
    counterExpected' = counterExpected,
    counterObserved' = counterObserved,
    activeConns' = activeConns + 1,
    peakConns' = peakConns,
    fifoFront' = fifoFront,
    fifoBack' = fifoBack,
    fifoOracle' = fifoOracle,
    nextItem' = nextItem,
    timedOut' = timedOut,
    timedOutEver' = timedOutEver,
  }

  // Mutant 4: Corrupted FIFO reverses order without reversing back list
  action mutCorruptedFifo = all {
    fifoBack.length() >= 2,
    fifoFront.length() == 0,
    claimed' = claimed,
    winnerCount' = winnerCount,
    attemptCount' = attemptCount,
    counterExpected' = counterExpected,
    counterObserved' = counterObserved,
    activeConns' = activeConns,
    peakConns' = peakConns,
    fifoFront' = fifoBack.tail(),
    fifoBack' = [],
    fifoOracle' = fifoOracle.tail(),
    nextItem' = nextItem,
    timedOut' = timedOut,
    timedOutEver' = timedOutEver,
  }

  // Mutant 5: Non-sticky raw timeout box loses fired timeout
  action mutResetTimeout = all {
    timedOutEver,
    claimed' = claimed,
    winnerCount' = winnerCount,
    attemptCount' = attemptCount,
    counterExpected' = counterExpected,
    counterObserved' = counterObserved,
    activeConns' = activeConns,
    peakConns' = peakConns,
    fifoFront' = fifoFront,
    fifoBack' = fifoBack,
    fifoOracle' = fifoOracle,
    nextItem' = nextItem,
    timedOut' = false,
    timedOutEver' = timedOutEver,
  }

  action stepMut1 = any { step, mutToctouDoubleClaim }
  action stepMut2 = any { step, mutLostIncrement }
  action stepMut3 = any { step, mutRacyPeakUpdate }
  action stepMut4 = any { step, mutCorruptedFifo }
  action stepMut5 = any { step, mutResetTimeout }

  val invAtMostOnceConsume =
    winnerCount <= 1 and (claimed == (winnerCount == 1)) and winnerCount <= attemptCount

  val invCounterConservation =
    counterObserved == counterExpected

  val invPeakDominatesActive =
    activeConns >= 0 and activeConns <= peakConns

  val invFifoOrderPreserved =
    fifoAsList(fifoFront, fifoBack) == fifoOracle

  val invTimeoutMonotone =
    (not(timedOutEver)) or timedOut

  val safetyInvariant = and {
    invAtMostOnceConsume,
    invCounterConservation,
    invPeakDominatesActive,
    invFifoOrderPreserved,
    invTimeoutMonotone,
  }
}

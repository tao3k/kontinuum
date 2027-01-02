// Formal Quint State Machine:
// Neural Drafter Dominance, Force-Close Context Parity, Batch-Bounded Subtag
// Normalization, and Causal-Padded Single-Wave Prefill Closure.
module neural_drafter_dominance_force_close_parity_and_prefill_closure_spec {
  pure val MAX_BATCH = 16
  pure val MIN_AUX_LEN = 6
  pure val MIN_CTX_MATCH = 5

  pure def clampInt(x: int, lo: int, hi: int): int =
    if (x < lo) lo else if (x > hi) hi else x

  pure def auxPreemptAdmissible(
      auxN: int, matchLen: int, minLen: int, minCtx: int,
      dfOn: bool, dfReady: bool, dfPfHit: bool, tjPre: bool, baseElig: bool): bool =
    val effCtx = clampInt(minCtx, 3, 12)
    if (not(baseElig) or auxN <= 1) false
    else if (not(dfOn) or not(dfReady)) true
    else if (dfPfHit and not(tjPre)) false
    else if (dfPfHit and tjPre and auxN < minLen) false
    else if (tjPre) true
    else (auxN >= minLen and matchLen >= effCtx)

  pure def effectiveSubtagForBatch(
      ooppCompacted: bool, batch: int, maxBatch: int, wantP: int): int =
    if (ooppCompacted or batch <= 0 or batch > maxBatch) 0
    else if (wantP < 1) 1 else wantP

  pure def causalPaddedWidth(hasRecurrent: bool, inramStrided: bool, n: int): int =
    if (hasRecurrent or not(inramStrided)) n
    else if (n >= 5 and n <= 7) 8
    else if (n >= 9 and n <= 15) 16
    else n

  pure def prewarmedPrefillWidth(w: int): bool =
    w == 1 or w == 2 or w == 4 or w == 8 or w == 16 or w == 32 or w == 64

  // Live stateful protocol variables
  var progPos: int
  var dfAbsPos: int
  var dfOn: bool
  var dfReady: bool
  var dfPfHit: bool
  var hasRecurrent: bool
  var ooppCompacted: bool
  var lastSubtag: int
  var lastPrefillBatch: int
  var lastPrefillRealN: int
  var lastPrefillPaddedW: int
  var shortHijackViolations: int
  var prefetchDiscardViolations: int
  var forceCloseDriftViolations: int
  var staleSubtagPrefillMisses: int
  var recurrentPadViolations: int
  var dummyTapGroundViolations: int

  action init = all {
    progPos' = 0,
    dfAbsPos' = 0,
    dfOn' = true,
    dfReady' = true,
    dfPfHit' = false,
    hasRecurrent' = false,
    ooppCompacted' = false,
    lastSubtag' = 1,
    lastPrefillBatch' = 1,
    lastPrefillRealN' = 0,
    lastPrefillPaddedW' = 0,
    shortHijackViolations' = 0,
    prefetchDiscardViolations' = 0,
    forceCloseDriftViolations' = 0,
    staleSubtagPrefillMisses' = 0,
    recurrentPadViolations' = 0,
    dummyTapGroundViolations' = 0,
  }

  // Step 1: Prefill delta with batch-bounded subtag normalization & causal padding
  action stepPrefill = {
    nondet n = oneOf(Set(1, 2, 4, 6, 7, 10, 14, 16, 32, 64))
    nondet wantP = oneOf(Set(1, 2, 4))
    nondet rec = oneOf(Set(false, true))
    val w = causalPaddedWidth(rec, true, n)
    val sub = effectiveSubtagForBatch(ooppCompacted, w, MAX_BATCH, wantP)
    val tapGround = if (n <= w) n else w
    val staleMiss = (w > MAX_BATCH and sub != 0)
    val recPad = (rec and w != n)
    val dummyTap = (tapGround != n)
    all {
      hasRecurrent' = rec,
      progPos' = progPos + n,
      dfAbsPos' = progPos + n,
      dfPfHit' = false,
      lastSubtag' = sub,
      lastPrefillBatch' = w,
      lastPrefillRealN' = n,
      lastPrefillPaddedW' = w,
      staleSubtagPrefillMisses' = staleSubtagPrefillMisses + (if (staleMiss) 1 else 0),
      recurrentPadViolations' = recurrentPadViolations + (if (recPad) 1 else 0),
      dummyTapGroundViolations' = dummyTapGroundViolations + (if (dummyTap) 1 else 0),
      dfOn' = dfOn,
      dfReady' = dfReady,
      ooppCompacted' = ooppCompacted,
      shortHijackViolations' = shortHijackViolations,
      prefetchDiscardViolations' = prefetchDiscardViolations,
      forceCloseDriftViolations' = forceCloseDriftViolations,
    }
  }

  // Step 2: Speculative decode wave arbitration (DFlash vs Aux suffix/ec/Trace-JIT)
  action stepDecodeWave = {
    nondet auxN = oneOf(Set(1, 2, 4, 6, 8))
    nondet matchLen = oneOf(Set(1, 2, 3, 4, 5, 6))
    nondet tjPre = oneOf(Set(false, true))
    nondet accN = oneOf(Set(1, 2, 3, 4, 5))
    nondet wantP = oneOf(Set(1, 2, 4))
    val preempt = auxPreemptAdmissible(auxN, matchLen, MIN_AUX_LEN, MIN_CTX_MATCH,
                                       dfOn, dfReady, dfPfHit, tjPre, true)
    val shortHijack = (preempt and dfOn and dfReady and not(tjPre) and matchLen < MIN_CTX_MATCH)
    val pfDiscard = (preempt and dfOn and dfReady and dfPfHit and not(tjPre))
    val nextPf = (dfOn and dfReady and not(preempt))
    val sub = effectiveSubtagForBatch(ooppCompacted, 8, MAX_BATCH, wantP)
    all {
      progPos' = progPos + accN,
      dfAbsPos' = progPos + accN,
      dfPfHit' = nextPf,
      lastSubtag' = sub,
      shortHijackViolations' = shortHijackViolations + (if (shortHijack) 1 else 0),
      prefetchDiscardViolations' = prefetchDiscardViolations + (if (pfDiscard) 1 else 0),
      dfOn' = dfOn,
      dfReady' = dfReady,
      hasRecurrent' = hasRecurrent,
      ooppCompacted' = ooppCompacted,
      lastPrefillBatch' = lastPrefillBatch,
      lastPrefillRealN' = lastPrefillRealN,
      lastPrefillPaddedW' = lastPrefillPaddedW,
      forceCloseDriftViolations' = forceCloseDriftViolations,
      staleSubtagPrefillMisses' = staleSubtagPrefillMisses,
      recurrentPadViolations' = recurrentPadViolations,
      dummyTapGroundViolations' = dummyTapGroundViolations,
    }
  }

  // Step 3: Reasoning force-close with possible Stage-1 overshoot before close span
  action stepForceClose = {
    nondet overshoot = oneOf(Set(0, 2, 5, 14))
    nondet forcedLen = oneOf(Set(1, 2))
    val dfBefore = progPos + overshoot
    // Roll back DFlash to progPos, advance target by forcedLen, ground forcedLen into DFlash
    val dfAfterRb = if (dfBefore > progPos) progPos else dfBefore
    val progAfter = progPos + forcedLen
    val groundDelta = if (progAfter > dfAfterRb) progAfter - dfAfterRb else 0
    val dfAfter = dfAfterRb + groundDelta
    val drift = (dfAfter != progAfter)
    all {
      progPos' = progAfter,
      dfAbsPos' = dfAfter,
      dfPfHit' = false,
      forceCloseDriftViolations' = forceCloseDriftViolations + (if (drift) 1 else 0),
      dfOn' = dfOn,
      dfReady' = dfReady,
      hasRecurrent' = hasRecurrent,
      ooppCompacted' = ooppCompacted,
      lastSubtag' = lastSubtag,
      lastPrefillBatch' = lastPrefillBatch,
      lastPrefillRealN' = lastPrefillRealN,
      lastPrefillPaddedW' = lastPrefillPaddedW,
      shortHijackViolations' = shortHijackViolations,
      prefetchDiscardViolations' = prefetchDiscardViolations,
      staleSubtagPrefillMisses' = staleSubtagPrefillMisses,
      recurrentPadViolations' = recurrentPadViolations,
      dummyTapGroundViolations' = dummyTapGroundViolations,
    }
  }

  // Step 4: Toggle drafter cooldown / compaction regime
  action stepToggleRegime = {
    nondet nextReady = oneOf(Set(false, true))
    nondet nextComp = oneOf(Set(false, true))
    all {
      dfReady' = nextReady,
      ooppCompacted' = nextComp,
      dfPfHit' = if (nextReady) dfPfHit else false,
      progPos' = progPos,
      dfAbsPos' = dfAbsPos,
      dfOn' = dfOn,
      hasRecurrent' = hasRecurrent,
      lastSubtag' = lastSubtag,
      lastPrefillBatch' = lastPrefillBatch,
      lastPrefillRealN' = lastPrefillRealN,
      lastPrefillPaddedW' = lastPrefillPaddedW,
      shortHijackViolations' = shortHijackViolations,
      prefetchDiscardViolations' = prefetchDiscardViolations,
      forceCloseDriftViolations' = forceCloseDriftViolations,
      staleSubtagPrefillMisses' = staleSubtagPrefillMisses,
      recurrentPadViolations' = recurrentPadViolations,
      dummyTapGroundViolations' = dummyTapGroundViolations,
    }
  }

  action step = any {
    stepPrefill,
    stepDecodeWave,
    stepForceClose,
    stepToggleRegime,
  }

  val invZeroShortHijack = shortHijackViolations == 0
  val invZeroPrefetchDiscard = prefetchDiscardViolations == 0
  val invZeroForceCloseDrift = forceCloseDriftViolations == 0 and dfAbsPos == progPos
  val invZeroStaleSubtagMiss = staleSubtagPrefillMisses == 0
  val invZeroRecurrentPad = recurrentPadViolations == 0
  val invZeroDummyTapGround = dummyTapGroundViolations == 0
  val invPrefillWidthClosed =
    (lastPrefillPaddedW == 0) or hasRecurrent or prewarmedPrefillWidth(lastPrefillPaddedW)

  val invAll =
    invZeroShortHijack and
    invZeroPrefetchDiscard and
    invZeroForceCloseDrift and
    invZeroStaleSubtagMiss and
    invZeroRecurrentPad and
    invZeroDummyTapGround and
    invPrefillWidthClosed
}

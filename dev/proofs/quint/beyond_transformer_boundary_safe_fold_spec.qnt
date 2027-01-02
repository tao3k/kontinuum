// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Quint state-machine model for Boundary-Safe, Code-Fence-Safe,
// and Innovation-Exhausted `Runtime.BeyondTransformer` `<think>` folding.
// Models realistic 3-stage async wave lag (where `inThink` can remain true
// for an in-flight wave after `foldedClosed` latches), proving exact-once
// folding, code-fence/boundary safety, and innovation-exhausted convergence.
// Verified 1-to-1 with:
//   `dev/proofs/lean/ShannonEntropyBpat/BeyondTransformerRuntimeComponentLaw.lean`

module beyond_transformer_boundary_safe_fold_spec {

  pure val MIN_THINK_TOKENS: int = 48
  pure val MAX_THINK_BUDGET: int = 512
  pure val HARD_BUDGET_GRACE: int = 128
  pure val SPIN_THRESHOLD: int = 3
  pure val SPIN_GRACE: int = 2
  pure val CALM_ENTROPY_MBITS: int = 900
  pure val MIN_MARGIN_MILLI: int = 1500
  pure val TAU_CERT_MILLI: int = 100
  pure val MAX_CAPSULE_BYTES: int = 2048

  var exactLossless: bool
  var jsonConstrained: bool
  var inThink: bool
  var hasCloseTok: bool
  var foldedClosed: bool
  var foldCount: int
  var thinkTokens: int
  var consecSpinWaves: int
  var consecCalmWaves: int
  var inCodeFence: bool
  var fenceToggleCount: int
  var atClauseBoundary: bool
  var lastFoldReason: str
  var lastFoldBoundarySafe: bool
  var lastFoldInfoExhausted: bool
  var lastFoldThinkTokens: int
  var lastFoldSpinWaves: int
  var lastCapsuleBytes: int

  pure def boundarySafe(fence: bool, clause: bool): bool =
    not(fence) and clause

  pure def minConvergeTokens(minTok: int, maxBud: int): int =
    val half = maxBud / 2
    if (minTok >= half) minTok else half

  pure def foldAdmissible(
    exLoss: bool, jsonC: bool, inTh: bool, hasClose: bool, folded: bool,
    bSafe: bool, infoExh: bool,
    thToks: int, spinW: int, calmW: int,
    hMbits: int, mMilli: int, riskM: int
  ): bool =
    if (exLoss or jsonC or not(inTh) or not(hasClose) or folded) false
    else if (thToks < MIN_THINK_TOKENS) false
    else (
      (bSafe and spinW >= SPIN_THRESHOLD) or
      (spinW >= SPIN_THRESHOLD + SPIN_GRACE) or
      (bSafe and thToks >= MAX_THINK_BUDGET) or
      (thToks >= MAX_THINK_BUDGET + HARD_BUDGET_GRACE) or
      (bSafe and infoExh and
       thToks >= minConvergeTokens(MIN_THINK_TOKENS, MAX_THINK_BUDGET) and
       calmW >= 6 and
       hMbits <= CALM_ENTROPY_MBITS and
       mMilli >= MIN_MARGIN_MILLI and
       riskM <= TAU_CERT_MILLI)
    )

  pure def foldReason(bSafe: bool, thToks: int, spinW: int): str =
    if ((bSafe and spinW >= SPIN_THRESHOLD) or (spinW >= SPIN_THRESHOLD + SPIN_GRACE)) "spin-loop"
    else if ((bSafe and thToks >= MAX_THINK_BUDGET) or (thToks >= MAX_THINK_BUDGET + HARD_BUDGET_GRACE)) "budget-bound"
    else "conformal-converged"

  action init = {
    nondet ex = oneOf(Set(false, false, false, true))
    nondet js = oneOf(Set(false, false, false, true))
    nondet hc = oneOf(Set(true, true, true, false))
    all {
      exactLossless' = ex,
      jsonConstrained' = js,
      inThink' = true,
      hasCloseTok' = hc,
      foldedClosed' = false,
      foldCount' = 0,
      thinkTokens' = 0,
      consecSpinWaves' = 0,
      consecCalmWaves' = 0,
      inCodeFence' = false,
      fenceToggleCount' = 0,
      atClauseBoundary' = false,
      lastFoldReason' = "none",
      lastFoldBoundarySafe' = true,
      lastFoldInfoExhausted' = false,
      lastFoldThinkTokens' = 0,
      lastFoldSpinWaves' = 0,
      lastCapsuleBytes' = 0,
    }
  }

  action observePiece = {
    nondet toggleFence = oneOf(Set(false, false, true))
    nondet endsClause = oneOf(Set(false, true))
    val nextFence = if (toggleFence) not(inCodeFence) else inCodeFence
    val nextToggles = if (toggleFence) fenceToggleCount + 1 else fenceToggleCount
    all {
      exactLossless' = exactLossless,
      jsonConstrained' = jsonConstrained,
      inThink' = inThink,
      hasCloseTok' = hasCloseTok,
      foldedClosed' = foldedClosed,
      foldCount' = foldCount,
      thinkTokens' = thinkTokens,
      consecSpinWaves' = consecSpinWaves,
      consecCalmWaves' = consecCalmWaves,
      inCodeFence' = nextFence,
      fenceToggleCount' = nextToggles,
      atClauseBoundary' = endsClause,
      lastFoldReason' = lastFoldReason,
      lastFoldBoundarySafe' = lastFoldBoundarySafe,
      lastFoldInfoExhausted' = lastFoldInfoExhausted,
      lastFoldThinkTokens' = lastFoldThinkTokens,
      lastFoldSpinWaves' = lastFoldSpinWaves,
      lastCapsuleBytes' = lastCapsuleBytes,
    }
  }

  action observeWave = {
    nondet nAcc = oneOf(Set(4, 16, 48, 96, 128))
    nondet spinSig = oneOf(Set(false, true))
    nondet infoExh = oneOf(Set(false, true))
    nondet hMbits = oneOf(Set(20, 40, 200, 1500))
    nondet mMilli = oneOf(Set(500, 2500, 4000))
    nondet riskM = oneOf(Set(0, 40, 150))
    val bypassed = exactLossless or not(inThink)
    val newToks = if (bypassed) thinkTokens else thinkTokens + nAcc
    val calm = (hMbits <= CALM_ENTROPY_MBITS) and (mMilli >= MIN_MARGIN_MILLI)
    val nextSpin = if (bypassed) 0 else if (spinSig) consecSpinWaves + 1 else 0
    val nextCalm = if (bypassed) 0 else if (calm) consecCalmWaves + 1 else 0
    val bSafe = boundarySafe(inCodeFence, atClauseBoundary)
    val doFold = foldAdmissible(
      exactLossless, jsonConstrained, inThink, hasCloseTok, foldedClosed,
      bSafe, infoExh, newToks, nextSpin, nextCalm, hMbits, mMilli, riskM
    )
    val rsn = if (doFold) foldReason(bSafe, newToks, nextSpin) else lastFoldReason
    all {
      exactLossless' = exactLossless,
      jsonConstrained' = jsonConstrained,
      // In-flight waves may still arrive with `inThink = true` before Stage 1 emits `</think>`.
      inThink' = inThink,
      hasCloseTok' = hasCloseTok,
      foldedClosed' = if (doFold) true else foldedClosed,
      foldCount' = if (doFold) foldCount + 1 else foldCount,
      thinkTokens' = newToks,
      consecSpinWaves' = nextSpin,
      consecCalmWaves' = nextCalm,
      inCodeFence' = inCodeFence,
      fenceToggleCount' = fenceToggleCount,
      atClauseBoundary' = atClauseBoundary,
      lastFoldReason' = rsn,
      lastFoldBoundarySafe' = if (doFold) bSafe else lastFoldBoundarySafe,
      lastFoldInfoExhausted' = if (doFold) infoExh else lastFoldInfoExhausted,
      lastFoldThinkTokens' = if (doFold) newToks else lastFoldThinkTokens,
      lastFoldSpinWaves' = if (doFold) nextSpin else lastFoldSpinWaves,
      lastCapsuleBytes' = if (doFold) 128 else lastCapsuleBytes,
    }
  }

  action naturalExitThink = all {
    inThink,
    thinkTokens >= 256,
    exactLossless' = exactLossless,
    jsonConstrained' = jsonConstrained,
    inThink' = false,
    hasCloseTok' = hasCloseTok,
    foldedClosed' = foldedClosed,
    foldCount' = foldCount,
    thinkTokens' = thinkTokens,
    consecSpinWaves' = 0,
    consecCalmWaves' = 0,
    inCodeFence' = inCodeFence,
    fenceToggleCount' = fenceToggleCount,
    atClauseBoundary' = atClauseBoundary,
    lastFoldReason' = lastFoldReason,
    lastFoldBoundarySafe' = lastFoldBoundarySafe,
    lastFoldInfoExhausted' = lastFoldInfoExhausted,
    lastFoldThinkTokens' = lastFoldThinkTokens,
    lastFoldSpinWaves' = lastFoldSpinWaves,
    lastCapsuleBytes' = lastCapsuleBytes,
  }

  action observeCalmWave = {
    nondet nAcc = oneOf(Set(4, 16, 48))
    nondet calmBurst = oneOf(Set(1, 2, 3))
    nondet infoExh = oneOf(Set(false, true))
    nondet hMbits = oneOf(Set(20, 40, 200))
    nondet mMilli = oneOf(Set(2500, 4000))
    nondet riskM = oneOf(Set(0, 40))
    val bypassed = exactLossless or not(inThink)
    val newToks = if (bypassed) thinkTokens else thinkTokens + nAcc
    val nextCalm = if (bypassed) 0 else consecCalmWaves + calmBurst
    val bSafe = boundarySafe(inCodeFence, atClauseBoundary)
    val doFold = foldAdmissible(
      exactLossless, jsonConstrained, inThink, hasCloseTok, foldedClosed,
      bSafe, infoExh, newToks, 0, nextCalm, hMbits, mMilli, riskM
    )
    val rsn = if (doFold) foldReason(bSafe, newToks, 0) else lastFoldReason
    all {
      exactLossless' = exactLossless,
      jsonConstrained' = jsonConstrained,
      inThink' = inThink,
      hasCloseTok' = hasCloseTok,
      foldedClosed' = if (doFold) true else foldedClosed,
      foldCount' = if (doFold) foldCount + 1 else foldCount,
      thinkTokens' = newToks,
      consecSpinWaves' = 0,
      consecCalmWaves' = nextCalm,
      inCodeFence' = inCodeFence,
      fenceToggleCount' = fenceToggleCount,
      atClauseBoundary' = atClauseBoundary,
      lastFoldReason' = rsn,
      lastFoldBoundarySafe' = if (doFold) bSafe else lastFoldBoundarySafe,
      lastFoldInfoExhausted' = if (doFold) infoExh else lastFoldInfoExhausted,
      lastFoldThinkTokens' = if (doFold) newToks else lastFoldThinkTokens,
      lastFoldSpinWaves' = if (doFold) 0 else lastFoldSpinWaves,
      lastCapsuleBytes' = if (doFold) 128 else lastCapsuleBytes,
    }
  }

  action observeSpinWave = {
    nondet nAcc = oneOf(Set(4, 8, 16))
    val bypassed = exactLossless or not(inThink)
    val newToks = if (bypassed) thinkTokens else thinkTokens + nAcc
    val nextSpin = if (bypassed) 0 else consecSpinWaves + 1
    val bSafe = boundarySafe(inCodeFence, atClauseBoundary)
    val doFold = foldAdmissible(
      exactLossless, jsonConstrained, inThink, hasCloseTok, foldedClosed,
      bSafe, false, newToks, nextSpin, 0, 1500, 500, 150
    )
    val rsn = if (doFold) foldReason(bSafe, newToks, nextSpin) else lastFoldReason
    all {
      exactLossless' = exactLossless,
      jsonConstrained' = jsonConstrained,
      inThink' = inThink,
      hasCloseTok' = hasCloseTok,
      foldedClosed' = if (doFold) true else foldedClosed,
      foldCount' = if (doFold) foldCount + 1 else foldCount,
      thinkTokens' = newToks,
      consecSpinWaves' = nextSpin,
      consecCalmWaves' = 0,
      inCodeFence' = inCodeFence,
      fenceToggleCount' = fenceToggleCount,
      atClauseBoundary' = atClauseBoundary,
      lastFoldReason' = rsn,
      lastFoldBoundarySafe' = if (doFold) bSafe else lastFoldBoundarySafe,
      lastFoldInfoExhausted' = if (doFold) false else lastFoldInfoExhausted,
      lastFoldThinkTokens' = if (doFold) newToks else lastFoldThinkTokens,
      lastFoldSpinWaves' = if (doFold) nextSpin else lastFoldSpinWaves,
      lastCapsuleBytes' = if (doFold) 128 else lastCapsuleBytes,
    }
  }

  action step = any {
    observePiece,
    observeWave,
    observeCalmWave,
    observeSpinWave,
    naturalExitThink,
  }

  val inv_exact_once_fold: bool =
    foldCount <= 1 and (foldedClosed == (foldCount == 1))

  val inv_no_fold_on_lossless_or_json: bool =
    (exactLossless or jsonConstrained or not(hasCloseTok)) implies (foldCount == 0)

  val inv_no_mid_boundary_conformal_or_soft_budget: bool =
    (lastFoldReason == "conformal-converged" implies lastFoldBoundarySafe) and
    ((lastFoldReason == "budget-bound" and lastFoldThinkTokens < MAX_THINK_BUDGET + HARD_BUDGET_GRACE)
      implies lastFoldBoundarySafe) and
    ((lastFoldReason == "spin-loop" and lastFoldSpinWaves < SPIN_THRESHOLD + SPIN_GRACE)
      implies lastFoldBoundarySafe)

  val inv_conformal_requires_info_exhausted_and_mature_horizon: bool =
    lastFoldReason == "conformal-converged" implies
      (lastFoldInfoExhausted and
       lastFoldThinkTokens >= minConvergeTokens(MIN_THINK_TOKENS, MAX_THINK_BUDGET))

  val inv_min_think_floor: bool =
    (foldCount > 0) implies (lastFoldThinkTokens >= MIN_THINK_TOKENS)

  val inv_bounded_capsule_and_fence_parity: bool =
    lastCapsuleBytes >= 0 and lastCapsuleBytes <= MAX_CAPSULE_BYTES and
    (inCodeFence == (fenceToggleCount % 2 == 1))

  val all_invariants: bool =
    inv_exact_once_fold and
    inv_no_fold_on_lossless_or_json and
    inv_no_mid_boundary_conformal_or_soft_budget and
    inv_conformal_requires_info_exhausted_and_mature_horizon and
    inv_min_think_floor and
    inv_bounded_capsule_and_fence_parity
}

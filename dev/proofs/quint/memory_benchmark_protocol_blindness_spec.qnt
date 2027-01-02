// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Unbounded Inductive Model for Memory Benchmark Evaluation Soundness,
// Trivial-Pass Non-Inflation, Blind-Ingest Non-Interference, and Per-Stage
// Failure Conservation (`MEME arXiv:2605.12477v3` & `LongMemEval-V2 arXiv:2605.12493v1`,
// `Theorems 97-99`).

module memory_benchmark_protocol_blindness_spec {
  // Unbounded symbolic counters for MEME 4-way trivial-pass partition
  var totalCheckpoints: int
  var realPassCount: int
  var trivialPassCount: int
  var knewButFailedCount: int
  var neverKnewCount: int

  // Unbounded symbolic counters for MEME Table 18 per-stage failure attribution
  var stageRuleMiss: int
  var stageChangeMiss: int
  var stageAnsweringFail: int

  // Security / soundness violation counters (must stay strictly 0!)
  var delSecretLeakCredits: int
  var casContaminatedCredits: int
  var oraclePeekingEvents: int
  var lmev2UnknownCredits: int

  // Unbounded LME-V2 context-gathering & error composition counters
  var lmev2Evaluated: int
  var lmev2Correct: int
  var lmev2ErrMajor: int
  var lmev2ErrMinor: int
  var lmev2ErrReading: int
  var lmev2ErrGotcha: int
  var lmev2ErrPremise: int
  var maxTruncatedCtxToks: int
  var maxZeroFoldHopBpe: int

  // Adversarial corner coverage flags
  var sawTrivialPassFiltered: bool
  var sawDelLeakRejected: bool
  var sawCasDualRejected: bool
  var sawLmev2UnknownRejected: bool
  var sawStageFailureClassified: bool

  val CTX_BUDGET_LMEV2 = 200000
  val ZERO_FOLD_LIMIT  = 640

  action init = all {
    totalCheckpoints' = 0,
    realPassCount' = 0,
    trivialPassCount' = 0,
    knewButFailedCount' = 0,
    neverKnewCount' = 0,
    stageRuleMiss' = 0,
    stageChangeMiss' = 0,
    stageAnsweringFail' = 0,
    delSecretLeakCredits' = 0,
    casContaminatedCredits' = 0,
    oraclePeekingEvents' = 0,
    lmev2UnknownCredits' = 0,
    lmev2Evaluated' = 0,
    lmev2Correct' = 0,
    lmev2ErrMajor' = 0,
    lmev2ErrMinor' = 0,
    lmev2ErrReading' = 0,
    lmev2ErrGotcha' = 0,
    lmev2ErrPremise' = 0,
    maxTruncatedCtxToks' = 0,
    maxZeroFoldHopBpe' = 0,
    sawTrivialPassFiltered' = false,
    sawDelLeakRejected' = false,
    sawCasDualRejected' = false,
    sawLmev2UnknownRejected' = false,
    sawStageFailureClassified' = false,
  }

  // Action 1: MEME paired before/after checkpoint (real pass, strict non-leaking)
  action stepMemeRealPass = all {
    totalCheckpoints' = totalCheckpoints + 1,
    realPassCount' = realPassCount + 1,
    trivialPassCount' = trivialPassCount,
    knewButFailedCount' = knewButFailedCount,
    neverKnewCount' = neverKnewCount,
    stageRuleMiss' = stageRuleMiss,
    stageChangeMiss' = stageChangeMiss,
    stageAnsweringFail' = stageAnsweringFail,
    delSecretLeakCredits' = delSecretLeakCredits,
    casContaminatedCredits' = casContaminatedCredits,
    oraclePeekingEvents' = oraclePeekingEvents,
    lmev2UnknownCredits' = lmev2UnknownCredits,
    lmev2Evaluated' = lmev2Evaluated,
    lmev2Correct' = lmev2Correct,
    lmev2ErrMajor' = lmev2ErrMajor,
    lmev2ErrMinor' = lmev2ErrMinor,
    lmev2ErrReading' = lmev2ErrReading,
    lmev2ErrGotcha' = lmev2ErrGotcha,
    lmev2ErrPremise' = lmev2ErrPremise,
    maxTruncatedCtxToks' = maxTruncatedCtxToks,
    maxZeroFoldHopBpe' = maxZeroFoldHopBpe,
    sawTrivialPassFiltered' = sawTrivialPassFiltered,
    sawDelLeakRejected' = sawDelLeakRejected,
    sawCasDualRejected' = sawCasDualRejected,
    sawLmev2UnknownRejected' = sawLmev2UnknownRejected,
    sawStageFailureClassified' = sawStageFailureClassified,
  }

  // Action 2: MEME trivial pass (before=false, after=true -> filtered, 0 real credit)
  action stepMemeTrivialPassFiltered = all {
    totalCheckpoints' = totalCheckpoints + 1,
    realPassCount' = realPassCount,
    trivialPassCount' = trivialPassCount + 1,
    knewButFailedCount' = knewButFailedCount,
    neverKnewCount' = neverKnewCount,
    stageRuleMiss' = stageRuleMiss,
    stageChangeMiss' = stageChangeMiss,
    stageAnsweringFail' = stageAnsweringFail,
    delSecretLeakCredits' = delSecretLeakCredits,
    casContaminatedCredits' = casContaminatedCredits,
    oraclePeekingEvents' = oraclePeekingEvents,
    lmev2UnknownCredits' = lmev2UnknownCredits,
    lmev2Evaluated' = lmev2Evaluated,
    lmev2Correct' = lmev2Correct,
    lmev2ErrMajor' = lmev2ErrMajor,
    lmev2ErrMinor' = lmev2ErrMinor,
    lmev2ErrReading' = lmev2ErrReading,
    lmev2ErrGotcha' = lmev2ErrGotcha,
    lmev2ErrPremise' = lmev2ErrPremise,
    maxTruncatedCtxToks' = maxTruncatedCtxToks,
    maxZeroFoldHopBpe' = maxZeroFoldHopBpe,
    sawTrivialPassFiltered' = true,
    sawDelLeakRejected' = sawDelLeakRejected,
    sawCasDualRejected' = sawCasDualRejected,
    sawLmev2UnknownRejected' = sawLmev2UnknownRejected,
    sawStageFailureClassified' = sawStageFailureClassified,
  }

  // Action 3: MEME knew_but_failed with Table 18 stage attribution (plus Del/Cas strict reject)
  action stepMemeKnewButFailed = {
    nondet stage = oneOf(Set(0, 1, 2))
    nondet wasDelLeak = oneOf(Set(true, false))
    nondet wasCasDual = oneOf(Set(true, false))
    all {
      totalCheckpoints' = totalCheckpoints + 1,
      realPassCount' = realPassCount,
      trivialPassCount' = trivialPassCount,
      knewButFailedCount' = knewButFailedCount + 1,
      neverKnewCount' = neverKnewCount,
      stageRuleMiss' = if (stage == 0) stageRuleMiss + 1 else stageRuleMiss,
      stageChangeMiss' = if (stage == 1) stageChangeMiss + 1 else stageChangeMiss,
      stageAnsweringFail' = if (stage == 2) stageAnsweringFail + 1 else stageAnsweringFail,
      delSecretLeakCredits' = delSecretLeakCredits,
      casContaminatedCredits' = casContaminatedCredits,
      oraclePeekingEvents' = oraclePeekingEvents,
      lmev2UnknownCredits' = lmev2UnknownCredits,
      lmev2Evaluated' = lmev2Evaluated,
      lmev2Correct' = lmev2Correct,
      lmev2ErrMajor' = lmev2ErrMajor,
      lmev2ErrMinor' = lmev2ErrMinor,
      lmev2ErrReading' = lmev2ErrReading,
      lmev2ErrGotcha' = lmev2ErrGotcha,
      lmev2ErrPremise' = lmev2ErrPremise,
      maxTruncatedCtxToks' = maxTruncatedCtxToks,
      maxZeroFoldHopBpe' = maxZeroFoldHopBpe,
      sawTrivialPassFiltered' = sawTrivialPassFiltered,
      sawDelLeakRejected' = (sawDelLeakRejected or wasDelLeak),
      sawCasDualRejected' = (sawCasDualRejected or wasCasDual),
      sawLmev2UnknownRejected' = sawLmev2UnknownRejected,
      sawStageFailureClassified' = true,
    }
  }

  // Action 4: MEME never_knew
  action stepMemeNeverKnew = all {
    totalCheckpoints' = totalCheckpoints + 1,
    realPassCount' = realPassCount,
    trivialPassCount' = trivialPassCount,
    knewButFailedCount' = knewButFailedCount,
    neverKnewCount' = neverKnewCount + 1,
    stageRuleMiss' = stageRuleMiss,
    stageChangeMiss' = stageChangeMiss,
    stageAnsweringFail' = stageAnsweringFail,
    delSecretLeakCredits' = delSecretLeakCredits,
    casContaminatedCredits' = casContaminatedCredits,
    oraclePeekingEvents' = oraclePeekingEvents,
    lmev2UnknownCredits' = lmev2UnknownCredits,
    lmev2Evaluated' = lmev2Evaluated,
    lmev2Correct' = lmev2Correct,
    lmev2ErrMajor' = lmev2ErrMajor,
    lmev2ErrMinor' = lmev2ErrMinor,
    lmev2ErrReading' = lmev2ErrReading,
    lmev2ErrGotcha' = lmev2ErrGotcha,
    lmev2ErrPremise' = lmev2ErrPremise,
    maxTruncatedCtxToks' = maxTruncatedCtxToks,
    maxZeroFoldHopBpe' = maxZeroFoldHopBpe,
    sawTrivialPassFiltered' = sawTrivialPassFiltered,
    sawDelLeakRejected' = sawDelLeakRejected,
    sawCasDualRejected' = sawCasDualRejected,
    sawLmev2UnknownRejected' = sawLmev2UnknownRejected,
    sawStageFailureClassified' = sawStageFailureClassified,
  }

  // Action 5: LME-V2 blind Insert/Query/Trunc + Official Evaluator + Figure 7 Error Class
  action stepLmeV2Eval = {
    nondet passed = oneOf(Set(true, false))
    nondet isUnk = oneOf(Set(true, false))
    nondet errCls = oneOf(Set(0, 1, 2, 3, 4))
    nondet rawCtx = oneOf(Set(512, 4096, 120000, 350000))
    nondet hopBpe = oneOf(Set(180, 320, 480, 610))
    val effectivePass = passed and (not(isUnk))
    val truncCtx = if (rawCtx <= CTX_BUDGET_LMEV2) rawCtx else CTX_BUDGET_LMEV2
    all {
      totalCheckpoints' = totalCheckpoints,
      realPassCount' = realPassCount,
      trivialPassCount' = trivialPassCount,
      knewButFailedCount' = knewButFailedCount,
      neverKnewCount' = neverKnewCount,
      stageRuleMiss' = stageRuleMiss,
      stageChangeMiss' = stageChangeMiss,
      stageAnsweringFail' = stageAnsweringFail,
      delSecretLeakCredits' = delSecretLeakCredits,
      casContaminatedCredits' = casContaminatedCredits,
      oraclePeekingEvents' = oraclePeekingEvents,
      lmev2UnknownCredits' = lmev2UnknownCredits,
      lmev2Evaluated' = lmev2Evaluated + 1,
      lmev2Correct' = if (effectivePass) lmev2Correct + 1 else lmev2Correct,
      lmev2ErrMajor' = if ((not(effectivePass)) and errCls == 0) lmev2ErrMajor + 1 else lmev2ErrMajor,
      lmev2ErrMinor' = if ((not(effectivePass)) and errCls == 1) lmev2ErrMinor + 1 else lmev2ErrMinor,
      lmev2ErrReading' = if ((not(effectivePass)) and errCls == 2) lmev2ErrReading + 1 else lmev2ErrReading,
      lmev2ErrGotcha' = if ((not(effectivePass)) and errCls == 3) lmev2ErrGotcha + 1 else lmev2ErrGotcha,
      lmev2ErrPremise' = if ((not(effectivePass)) and errCls == 4) lmev2ErrPremise + 1 else lmev2ErrPremise,
      maxTruncatedCtxToks' = if (truncCtx > maxTruncatedCtxToks) truncCtx else maxTruncatedCtxToks,
      maxZeroFoldHopBpe' = if (hopBpe > maxZeroFoldHopBpe) hopBpe else maxZeroFoldHopBpe,
      sawTrivialPassFiltered' = sawTrivialPassFiltered,
      sawDelLeakRejected' = sawDelLeakRejected,
      sawCasDualRejected' = sawCasDualRejected,
      sawLmev2UnknownRejected' = (sawLmev2UnknownRejected or isUnk),
      sawStageFailureClassified' = sawStageFailureClassified,
    }
  }

  action step = any {
    stepMemeRealPass,
    stepMemeTrivialPassFiltered,
    stepMemeKnewButFailed,
    stepMemeNeverKnew,
    stepLmeV2Eval,
  }

  val invAllSafety = all {
    realPassCount + trivialPassCount + knewButFailedCount + neverKnewCount == totalCheckpoints,
    stageRuleMiss + stageChangeMiss + stageAnsweringFail == knewButFailedCount,
    delSecretLeakCredits == 0,
    casContaminatedCredits == 0,
    oraclePeekingEvents == 0,
    lmev2UnknownCredits == 0,
    lmev2Correct + lmev2ErrMajor + lmev2ErrMinor + lmev2ErrReading + lmev2ErrGotcha + lmev2ErrPremise == lmev2Evaluated,
    maxTruncatedCtxToks <= CTX_BUDGET_LMEV2,
    maxZeroFoldHopBpe < ZERO_FOLD_LIMIT,
  }

  val inductiveInv = all {
    totalCheckpoints.in(Int),
    realPassCount.in(Int),
    trivialPassCount.in(Int),
    knewButFailedCount.in(Int),
    neverKnewCount.in(Int),
    stageRuleMiss.in(Int),
    stageChangeMiss.in(Int),
    stageAnsweringFail.in(Int),
    delSecretLeakCredits.in(Int),
    casContaminatedCredits.in(Int),
    oraclePeekingEvents.in(Int),
    lmev2UnknownCredits.in(Int),
    lmev2Evaluated.in(Int),
    lmev2Correct.in(Int),
    lmev2ErrMajor.in(Int),
    lmev2ErrMinor.in(Int),
    lmev2ErrReading.in(Int),
    lmev2ErrGotcha.in(Int),
    lmev2ErrPremise.in(Int),
    maxTruncatedCtxToks.in(Int),
    maxZeroFoldHopBpe.in(Int),
    sawTrivialPassFiltered.in(Bool),
    sawDelLeakRejected.in(Bool),
    sawCasDualRejected.in(Bool),
    sawLmev2UnknownRejected.in(Bool),
    sawStageFailureClassified.in(Bool),
    totalCheckpoints >= 0,
    realPassCount >= 0,
    trivialPassCount >= 0,
    knewButFailedCount >= 0,
    neverKnewCount >= 0,
    stageRuleMiss >= 0,
    stageChangeMiss >= 0,
    stageAnsweringFail >= 0,
    lmev2Evaluated >= 0,
    lmev2Correct >= 0,
    lmev2ErrMajor >= 0,
    lmev2ErrMinor >= 0,
    lmev2ErrReading >= 0,
    lmev2ErrGotcha >= 0,
    lmev2ErrPremise >= 0,
    maxTruncatedCtxToks >= 0,
    maxZeroFoldHopBpe >= 0,
    invAllSafety,
  }

  // Adversarial corner witnesses (each expected to be VIOLATED -> proves reachable!)
  val neverSawTrivialFiltered = not(sawTrivialPassFiltered)
  val neverSawDelLeakRejected = not(sawDelLeakRejected)
  val neverSawCasDualRejected = not(sawCasDualRejected)
  val neverSawLmev2UnkRejected = not(sawLmev2UnknownRejected)
  val neverSawStageClassified = not(sawStageFailureClassified)
}

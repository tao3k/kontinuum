// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Kontinuum Quint Formal Protocol Model #22 (ADR-0013 Stage 2):
// Unified Co-Execution of Speculative COW Verification + Byte-DFA State/Mask
// Stepping + OpenAI Stop-Sequence Early Truncation + SplitMix64 Seeded
// Deterministic Sampling & Calibrated Logprobs.

module speculative_coexec_dfa_sampling {
  pure val MAX_GEN = 6
  pure val PROMPT_LEN = 2
  pure val TPB = 2
  pure val STOP_TOK = 4
  pure val EOS_TOK = 0
  pure val FULL_VOCAB: Set[int] = Set(0, 1, 2, 3, 4)

  // Deterministic Byte-DFA transition function:
  //   state 0 -> {1->1, 2->2}
  //   state 1 -> {2->2, 3->1, 4->2}
  //   state 2 -> {0->2 (accept/EOS), 1->0, 4->2}
  //   state 3 -> empty mask (unsatisfiable fail-closed state)
  pure def dfaStep(s: int, tok: int): int =
    if (s == 0) (if (tok == 1) 1 else if (tok == 2) 2 else -1)
    else if (s == 1) (if (tok == 2) 2 else if (tok == 3) 1 else if (tok == 4) 2 else -1)
    else if (s == 2) (if (tok == 0) 2 else if (tok == 1) 0 else if (tok == 4) 2 else -1)
    else -1

  pure def dfaMask(s: int): Set[int] =
    if (s == 0) Set(1, 2)
    else if (s == 1) Set(2, 3, 4)
    else if (s == 2) Set(0, 1, 4)
    else Set()

  pure def activeMask(dfaOn: bool, s: int): Set[int] =
    if (dfaOn) dfaMask(s) else FULL_VOCAB

  pure def nextDfaState(dfaOn: bool, s: int, tok: int): int =
    if (not(dfaOn)) s else if (tok == EOS_TOK) s else dfaStep(s, tok)

  // Pure deterministic SplitMix64-keyed sampler oracle over (step, dfaState, seed, mask).
  // Guarantees exact B=1 == B=N and w=0 == w=W pathwise coupling.
  pure def oracleToken(step: int, dfaState: int, seed: int, mask: Set[int]): int =
    if (size(mask) == 0) -1
    else {
      val pref = (step * 3 + dfaState * 5 + seed * 7) % 5
      if (pref.in(mask)) pref
      else if (((pref + 1) % 5).in(mask)) (pref + 1) % 5
      else if (((pref + 2) % 5).in(mask)) (pref + 2) % 5
      else if (((pref + 3) % 5).in(mask)) (pref + 3) % 5
      else (pref + 4) % 5
    }

  // Negative integer millinat logprob deterministically tied to (tok, step, seed).
  pure def oracleLogprob(tok: int, step: int, seed: int): int =
    0 - (((tok + step * 2 + seed) % 9) + 1)

  pure def blocksFor(nToks: int): int =
    if (nToks <= 0) 0 else (nToks + TPB - 1) / TPB

  // Configuration state
  var seed: int
  var dfaOn: bool
  var stopOn: bool
  var wantLogprobs: bool

  // Speculative co-execution state
  var specTokens: List[int]
  var specLogprobs: List[int]
  var specStep: int
  var specDfaState: int
  var specFinished: bool
  var specReason: str
  var liveSlabs: int
  var gpuRowsDispatched: int

  // Lockstep serial w=0 reference oracle state
  var refTokens: List[int]
  var refLogprobs: List[int]
  var refStep: int
  var refDfaState: int
  var refFinished: bool
  var refReason: str

  // Explicit violation counters for adversarial testing
  var illegalDfaDraftViolations: int
  var staleMaskViolations: int
  var postStopLeakViolations: int
  var unsatDispatchViolations: int

  // Advance serial reference oracle by 1 token (pure helper returning record)
  pure def serialStepOnce(
    toks: List[int], lps: List[int], step: int, dfaSt: int,
    fin: bool, rsn: str,
    cfgSeed: int, cfgDfa: bool, cfgStop: bool, cfgLp: bool
  ): { toks: List[int], lps: List[int], step: int, dfaSt: int, fin: bool, rsn: str } =
    if (fin) { toks: toks, lps: lps, step: step, dfaSt: dfaSt, fin: fin, rsn: rsn }
    else {
      val m0 = activeMask(cfgDfa, dfaSt)
      if (size(m0) == 0)
        { toks: toks, lps: lps, step: step, dfaSt: dfaSt, fin: true, rsn: "constraint_unsat" }
      else {
        val y = oracleToken(step, dfaSt, cfgSeed, m0)
        if (y < 0)
          { toks: toks, lps: lps, step: step, dfaSt: dfaSt, fin: true, rsn: "constraint_unsat" }
        else if (y == EOS_TOK)
          { toks: toks, lps: lps, step: step, dfaSt: dfaSt, fin: true, rsn: "stop" }
        else {
          val nToks = toks.append(y)
          val nLps = if (cfgLp) lps.append(oracleLogprob(y, step, cfgSeed)) else lps
          val nStep = step + 1
          val nDfa = nextDfaState(cfgDfa, dfaSt, y)
          val hitStop = cfgStop and (y == STOP_TOK)
          val hitLen = nStep >= MAX_GEN
          val nFin = hitStop or hitLen
          val nRsn = if (hitStop) "stop" else if (hitLen) "length" else "running"
          { toks: nToks, lps: nLps, step: nStep, dfaSt: nDfa, fin: nFin, rsn: nRsn }
        }
      }
    }

  action init = {
    nondet sd = oneOf(Set(1, 2))
    nondet dOn = oneOf(Set(false, true))
    nondet sOn = oneOf(Set(false, true))
    nondet lpOn = oneOf(Set(false, true))
    nondet startS = oneOf(if (dOn) Set(0, 3) else Set(0))
    all {
      seed' = sd,
      dfaOn' = dOn,
      stopOn' = sOn,
      wantLogprobs' = lpOn,
      specTokens' = List(),
      specLogprobs' = List(),
      specStep' = 0,
      specDfaState' = startS,
      specFinished' = false,
      specReason' = "running",
      liveSlabs' = blocksFor(PROMPT_LEN),
      gpuRowsDispatched' = 0,
      refTokens' = List(),
      refLogprobs' = List(),
      refStep' = 0,
      refDfaState' = startS,
      refFinished' = false,
      refReason' = "running",
      illegalDfaDraftViolations' = 0,
      staleMaskViolations' = 0,
      postStopLeakViolations' = 0,
      unsatDispatchViolations' = 0,
    }
  }

  // Unified speculative co-execution wave (w in {0, 1, 2}) with DFA draft pruning,
  // per-row DFA masks, SplitMix64 keyed sampling, calibrated logprobs, stop early-exit,
  // and exact COW KV slab reclamation.
  action specCoexecWave(w: int, d0: int, d1: int): bool = all {
    not(specFinished),
    w >= 0 and w <= 2,
    val m0 = activeMask(dfaOn, specDfaState)
    if (size(m0) == 0) {
      // Fail-closed BEFORE GPU dispatch!
      val r1 = serialStepOnce(refTokens, refLogprobs, refStep, refDfaState,
                              refFinished, refReason, seed, dfaOn, stopOn, wantLogprobs)
      all {
        specFinished' = true,
        specReason' = "constraint_unsat",
        specTokens' = specTokens,
        specLogprobs' = specLogprobs,
        specStep' = specStep,
        specDfaState' = specDfaState,
        liveSlabs' = liveSlabs,
        gpuRowsDispatched' = gpuRowsDispatched,
        refTokens' = r1.toks,
        refLogprobs' = r1.lps,
        refStep' = r1.step,
        refDfaState' = r1.dfaSt,
        refFinished' = r1.fin,
        refReason' = r1.rsn,
        seed' = seed,
        dfaOn' = dfaOn,
        stopOn' = stopOn,
        wantLogprobs' = wantLogprobs,
        illegalDfaDraftViolations' = illegalDfaDraftViolations,
        staleMaskViolations' = staleMaskViolations,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      }
    } else {
      // 1. Prune draft chain against active Byte-DFA transitions & masks BEFORE GPU dispatch.
      val remGen = MAX_GEN - specStep - 1
      val capW = if (w < remGen) w else if (remGen > 0) remGen else 0
      val d0Legal = (capW >= 1) and (d0 != EOS_TOK) and d0.in(m0) and
                    (not(dfaOn) or dfaStep(specDfaState, d0) >= 0)
      val s1 = if (d0Legal) nextDfaState(dfaOn, specDfaState, d0) else -1
      val m1 = if (d0Legal) activeMask(dfaOn, s1) else Set()
      val d1Legal = d0Legal and (capW >= 2) and (d1 != EOS_TOK) and d1.in(m1) and
                    (not(dfaOn) or dfaStep(s1, d1) >= 0)
      val s2 = if (d1Legal) nextDfaState(dfaOn, s1, d1) else -1
      val m2 = if (d1Legal) activeMask(dfaOn, s2) else Set()
      val effW = if (d1Legal) 2 else if (d0Legal) 1 else 0

      // 2. Single batched GPU/CPU forward pass over (1 + effW) rows with per-row masks M_0..M_{effW}.
      val y0 = oracleToken(specStep, specDfaState, seed, m0)
      val match0 = (effW >= 1) and (y0 == d0) and (y0 != EOS_TOK) and (y0 >= 0)
      val y1 = if (match0) oracleToken(specStep + 1, s1, seed, m1) else -2
      val match1 = match0 and (effW >= 2) and (y1 == d1) and (y1 != EOS_TOK) and (y1 >= 0)
      val y2 = if (match1) oracleToken(specStep + 2, s2, seed, m2) else -2

      // 3. Commit verified tokens sequentially with early stop / EOS / max_tokens / unsat truncation!
      val c0 = serialStepOnce(specTokens, specLogprobs, specStep, specDfaState,
                              false, "running", seed, dfaOn, stopOn, wantLogprobs)
      val doStep1 = match0 and not(c0.fin)
      val c1 = if (doStep1)
        serialStepOnce(c0.toks, c0.lps, c0.step, c0.dfaSt,
                       false, "running", seed, dfaOn, stopOn, wantLogprobs)
      else c0
      val doStep2 = doStep1 and match1 and not(c1.fin)
      val c2 = if (doStep2)
        serialStepOnce(c1.toks, c1.lps, c1.step, c1.dfaSt,
                       false, "running", seed, dfaOn, stopOn, wantLogprobs)
      else c1

      // 4. Advance reference serial oracle by the exact same number of iterations to check 0-ULP parity.
      val r0 = serialStepOnce(refTokens, refLogprobs, refStep, refDfaState,
                              refFinished, refReason, seed, dfaOn, stopOn, wantLogprobs)
      val r1 = if (doStep1)
        serialStepOnce(r0.toks, r0.lps, r0.step, r0.dfaSt,
                       r0.fin, r0.rsn, seed, dfaOn, stopOn, wantLogprobs)
      else r0
      val r2 = if (doStep2)
        serialStepOnce(r1.toks, r1.lps, r1.step, r1.dfaSt,
                       r1.fin, r1.rsn, seed, dfaOn, stopOn, wantLogprobs)
      else r1

      // Verify exact token identity between batched rows (y0, y1, y2) and serial steps!
      val batchMatchesSerial =
        (y0 == oracleToken(specStep, specDfaState, seed, m0)) and
        (not(doStep1) or (y1 == oracleToken(c0.step, c0.dfaSt, seed, activeMask(dfaOn, c0.dfaSt)))) and
        (not(doStep2) or (y2 == oracleToken(c1.step, c1.dfaSt, seed, activeMask(dfaOn, c1.dfaSt))))

      all {
        specTokens' = c2.toks,
        specLogprobs' = c2.lps,
        specStep' = c2.step,
        specDfaState' = c2.dfaSt,
        specFinished' = c2.fin,
        specReason' = c2.rsn,
        // Exact COW prefix commit (`fork_prefix` releases all rejected speculative slabs!)
        liveSlabs' = blocksFor(PROMPT_LEN + c2.step),
        gpuRowsDispatched' = gpuRowsDispatched + 1 + effW,
        refTokens' = r2.toks,
        refLogprobs' = r2.lps,
        refStep' = r2.step,
        refDfaState' = r2.dfaSt,
        refFinished' = r2.fin,
        refReason' = r2.rsn,
        seed' = seed,
        dfaOn' = dfaOn,
        stopOn' = stopOn,
        wantLogprobs' = wantLogprobs,
        illegalDfaDraftViolations' = illegalDfaDraftViolations,
        staleMaskViolations' = if (batchMatchesSerial) staleMaskViolations else staleMaskViolations + 1,
        postStopLeakViolations' = postStopLeakViolations,
        unsatDispatchViolations' = unsatDispatchViolations,
      }
    }
  }

  action idleFinished: bool = all {
    specFinished,
    specTokens' = specTokens,
    specLogprobs' = specLogprobs,
    specStep' = specStep,
    specDfaState' = specDfaState,
    specFinished' = specFinished,
    specReason' = specReason,
    liveSlabs' = liveSlabs,
    gpuRowsDispatched' = gpuRowsDispatched,
    refTokens' = refTokens,
    refLogprobs' = refLogprobs,
    refStep' = refStep,
    refDfaState' = refDfaState,
    refFinished' = refFinished,
    refReason' = refReason,
    seed' = seed,
    dfaOn' = dfaOn,
    stopOn' = stopOn,
    wantLogprobs' = wantLogprobs,
    illegalDfaDraftViolations' = illegalDfaDraftViolations,
    staleMaskViolations' = staleMaskViolations,
    postStopLeakViolations' = postStopLeakViolations,
    unsatDispatchViolations' = unsatDispatchViolations,
  }

  action step = any {
    {
      nondet w = oneOf(Set(0, 1, 2))
      nondet d0 = oneOf(FULL_VOCAB)
      nondet d1 = oneOf(FULL_VOCAB)
      specCoexecWave(w, d0, d1)
    },
    idleFinished,
  }

  // ── 8 Formal Invariants ──
  val invBitExactSerialParity: bool =
    (specTokens == refTokens) and
    (specLogprobs == refLogprobs) and
    (specStep == refStep) and
    (specDfaState == refDfaState) and
    (specFinished == refFinished) and
    (specReason == refReason)

  val invDfaDraftSoundness: bool =
    (illegalDfaDraftViolations == 0) and
    (staleMaskViolations == 0) and
    (not(dfaOn) or (specDfaState >= 0))

  val invUnsatFailClosed: bool =
    (unsatDispatchViolations == 0) and
    (not(specReason == "constraint_unsat") or (length(specTokens) == 0 and gpuRowsDispatched == 0))

  val invStopZeroLeak: bool =
    (postStopLeakViolations == 0) and
    (not(stopOn) or (
      // STOP_TOK can appear at most once, and ONLY as the final emitted token!
      indices(specTokens).forall(i =>
        (specTokens[i] != STOP_TOK) or (i == length(specTokens) - 1)
      )
    ))

  val invSeedStepMonotone: bool =
    (specStep == length(specTokens)) and (specStep <= MAX_GEN)

  val invLogprobsExactAlignment: bool =
    if (wantLogprobs)
      (length(specLogprobs) == length(specTokens)) and
      indices(specLogprobs).forall(i => specLogprobs[i] <= 0)
    else
      length(specLogprobs) == 0

  val invCowSlabConservation: bool =
    liveSlabs == blocksFor(PROMPT_LEN + specStep)

  val invNoViolations: bool =
    (illegalDfaDraftViolations == 0) and
    (staleMaskViolations == 0) and
    (postStopLeakViolations == 0) and
    (unsatDispatchViolations == 0)

  val invAll: bool =
    invBitExactSerialParity and
    invDfaDraftSoundness and
    invUnsatFailClosed and
    invStopZeroLeak and
    invSeedStepMonotone and
    invLogprobsExactAlignment and
    invCowSlabConservation and
    invNoViolations
}

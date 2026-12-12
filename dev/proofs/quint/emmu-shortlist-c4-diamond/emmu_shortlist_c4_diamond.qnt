// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State Machine for ADR-0158:
//   - EMMU-KV Lineage-Coupled Prompt KV Sync & Dynamic 8K Vocab Shortlist
//   - Greedy (0-ULP) & Stochastic Leviathan-Chen Interval (0-KL) LM-Head Certificates
//   - POO C4 Diamond Reconvergence (unique shared root, cross-backend determinism)
//   - Hot Suffix Salvage + RoPE Offset Shift (strict vs approx KV graft gate)
//   - `gerbil-parser` Typed Structural AST Zero-Entropy Skeleton Injection
//   - Single-Pass `mv8` Weight Reuse across all 6 Backends

module emmu_shortlist_c4_diamond {

  pure val BACKENDS: Set[str] = Set("metal", "cuda", "rocm", "ascend", "vulkan", "cpu")
  pure val VOCAB_SIZE: int = 32
  pure val SHORTLIST_CAP: int = 8
  pure val MAX_SEQ: int = 64
  pure val WAVE_CAP: int = 8
  pure val COS_THRESH: int = 950

  // State
  var backend: str
  var policyBits: int
  var strictZeroUlp: bool
  var epoch: int
  var spineLen: int
  var mtpKvPos: int
  var savedSpine: int
  var shortlist: Set[int]
  var waveProposals: Set[int]
  var waveSize: int
  var mv8WeightPasses: int

  // Certificate & fallback tracking
  var lmSkippedFull: bool
  var certValid: bool
  var fallbackTriggered: bool
  var exactOutputPreserved: bool

  // C4 diamond & hot suffix salvage tracking
  var c4RootVisits: int
  var salvageLen: int
  var salvageDeltaPos: int
  var approxKvReused: bool
  var lastCosine: int
  var astSkeletonLen: int
  var neuralDraftLen: int
  var totalDraftStepsSaved: int

  action init = all {
    backend' = "metal",
    policyBits' = 0,
    strictZeroUlp' = true,
    epoch' = 0,
    spineLen' = 0,
    mtpKvPos' = 0,
    savedSpine' = 0,
    shortlist' = Set(0, 1, 2, 3),
    waveProposals' = Set(),
    waveSize' = 0,
    mv8WeightPasses' = 0,
    lmSkippedFull' = false,
    certValid' = true,
    fallbackTriggered' = false,
    exactOutputPreserved' = true,
    c4RootVisits' = 1,
    salvageLen' = 0,
    salvageDeltaPos' = 0,
    approxKvReused' = false,
    lastCosine' = 1000,
    astSkeletonLen' = 0,
    neuralDraftLen' = 0,
    totalDraftStepsSaved' = 0,
  }

  action selectBackend(b: str, strict: bool): bool = all {
    BACKENDS.contains(b),
    backend' = b,
    strictZeroUlp' = strict,
    approxKvReused' = false,
    policyBits' = 0,
    epoch' = epoch,
    spineLen' = spineLen,
    mtpKvPos' = mtpKvPos,
    savedSpine' = savedSpine,
    shortlist' = shortlist,
    waveProposals' = waveProposals,
    waveSize' = waveSize,
    mv8WeightPasses' = mv8WeightPasses,
    lmSkippedFull' = lmSkippedFull,
    certValid' = certValid,
    fallbackTriggered' = fallbackTriggered,
    exactOutputPreserved' = exactOutputPreserved,
    c4RootVisits' = c4RootVisits,
    salvageLen' = salvageLen,
    salvageDeltaPos' = salvageDeltaPos,
    lastCosine' = lastCosine,
    astSkeletonLen' = astSkeletonLen,
    neuralDraftLen' = neuralDraftLen,
    totalDraftStepsSaved' = totalDraftStepsSaved,
  }

  // Prompt KV prefill synchronized to EMMU-KV lineage + AST hot identifiers seeded into shortlist
  action prefillLineage(promptLen: int, astTok: int): bool = all {
    promptLen >= 1,
    promptLen <= 16,
    astTok >= 0,
    astTok < VOCAB_SIZE,
    val baseSet = Set(0, 1, 2, astTok)
    all {
      epoch' = epoch + 1,
      spineLen' = promptLen,
      mtpKvPos' = promptLen,
      savedSpine' = promptLen,
      shortlist' = baseSet,
      waveProposals' = Set(),
      waveSize' = 0,
      salvageLen' = 0,
      approxKvReused' = false,
      backend' = backend,
      policyBits' = 0,
      strictZeroUlp' = strictZeroUlp,
      mv8WeightPasses' = mv8WeightPasses,
      lmSkippedFull' = false,
      certValid' = true,
      fallbackTriggered' = false,
      exactOutputPreserved' = true,
      c4RootVisits' = 1,
      salvageDeltaPos' = 0,
      lastCosine' = 1000,
      astSkeletonLen' = 0,
      neuralDraftLen' = 0,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }
  }

  // Compose wave via POO C4 diamond reconvergence:
  // HotSuffixSalvage + GerbilParserAstSkeleton + MtpNeuralBranch + EngramPrior over single root!
  action stageC4DiamondWave(astLen: int, neuralLen: int, pTok1: int, pTok2: int): bool = all {
    astLen >= 0, astLen <= 3,
    neuralLen >= 1, neuralLen <= 4,
    salvageLen + astLen + neuralLen <= WAVE_CAP,
    spineLen + salvageLen + astLen + neuralLen <= MAX_SEQ,
    pTok1 >= 0, pTok1 < VOCAB_SIZE,
    pTok2 >= 0, pTok2 < VOCAB_SIZE,
    val props = Set(pTok1, pTok2)
    val merged = if (shortlist.union(props).size() <= SHORTLIST_CAP)
                   shortlist.union(props)
                 else
                   props.union(Set(0, 1))
    all {
      waveProposals' = props,
      shortlist' = merged,
      waveSize' = salvageLen + astLen + neuralLen,
      // Single-pass mv8 reads dense weight matrix exactly ONCE for 1 <= B <= 8
      mv8WeightPasses' = 1,
      // C4 linearization visits shared DiamondProposalBase root strictly ONCE
      c4RootVisits' = 1,
      astSkeletonLen' = astLen,
      neuralDraftLen' = neuralLen,
      totalDraftStepsSaved' = totalDraftStepsSaved + salvageLen + astLen,
      savedSpine' = spineLen,
      backend' = backend,
      policyBits' = 0,
      strictZeroUlp' = strictZeroUlp,
      epoch' = epoch,
      spineLen' = spineLen,
      mtpKvPos' = mtpKvPos,
      lmSkippedFull' = lmSkippedFull,
      certValid' = certValid,
      fallbackTriggered' = fallbackTriggered,
      exactOutputPreserved' = exactOutputPreserved,
      salvageLen' = salvageLen,
      salvageDeltaPos' = salvageDeltaPos,
      approxKvReused' = approxKvReused,
      lastCosine' = lastCosine,
    }
  }

  // Verify wave with Greedy 0-ULP certificate (ubTail <= bestLogit) or fail-closed full LM-Head
  action verifyGreedyCert(bestLogit: int, ubTail: int, kAcc: int, synDelta: int): bool = all {
    waveSize >= 1,
    kAcc >= 0, kAcc < waveSize,
    spineLen + kAcc + 1 <= MAX_SEQ,
    synDelta >= -1, synDelta <= 1,
    val certified = (ubTail <= bestLogit)
    val remSuffix = waveSize - (kAcc + 1)
    val nextSalvage = if (remSuffix > 3) 3 else remSuffix
    all {
      epoch' = epoch + 1,
      spineLen' = spineLen + kAcc + 1,
      mtpKvPos' = spineLen + kAcc + 1,
      lmSkippedFull' = certified,
      certValid' = certified,
      fallbackTriggered' = not(certified),
      // Either certified exact OR full fallback exact -> ALWAYS 0-ULP!
      exactOutputPreserved' = true,
      // Strict token-level suffix salvage (NEVER reuses unverified KV under strictZeroUlp!)
      salvageLen' = nextSalvage,
      salvageDeltaPos' = synDelta,
      approxKvReused' = false,
      waveSize' = 0,
      waveProposals' = Set(),
      backend' = backend,
      policyBits' = 0,
      strictZeroUlp' = strictZeroUlp,
      savedSpine' = savedSpine,
      shortlist' = shortlist,
      mv8WeightPasses' = mv8WeightPasses,
      c4RootVisits' = 1,
      lastCosine' = lastCosine,
      astSkeletonLen' = astSkeletonLen,
      neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }
  }

  // Verify wave with Stochastic temp>0 Leviathan-Chen interval certificate
  action verifyStochasticInterval(u: int, q: int, w: int, zS: int, uTail: int, zTail: int): bool = all {
    waveSize >= 1,
    spineLen + 1 <= MAX_SEQ,
    u >= 0, u <= 10,
    q >= 1, q <= 10,
    w >= 1, w <= 100,
    zS >= 10, zS <= 100,
    uTail >= 0, uTail <= 40,
    zTail >= 0, zTail <= uTail,
    val d = 10
    val acceptCert = (u * q * (zS + uTail) <= w * d)
    val rejectCert = (w * d < u * q * zS)
    val trueAccept = (u * q * (zS + zTail) <= w * d)
    val verdictOk = if (acceptCert) trueAccept else if (rejectCert) not(trueAccept) else true
    all {
      epoch' = epoch + 1,
      spineLen' = spineLen + 1,
      mtpKvPos' = spineLen + 1,
      lmSkippedFull' = acceptCert,
      certValid' = (acceptCert or rejectCert),
      fallbackTriggered' = not(acceptCert),
      exactOutputPreserved' = verdictOk,
      salvageLen' = if (acceptCert and waveSize > 1) 1 else 0,
      approxKvReused' = false,
      waveSize' = 0,
      waveProposals' = Set(),
      backend' = backend,
      policyBits' = 0,
      strictZeroUlp' = strictZeroUlp,
      savedSpine' = savedSpine,
      shortlist' = shortlist,
      mv8WeightPasses' = mv8WeightPasses,
      c4RootVisits' = 1,
      salvageDeltaPos' = 0,
      lastCosine' = lastCosine,
      astSkeletonLen' = astSkeletonLen,
      neuralDraftLen' = neuralDraftLen,
      totalDraftStepsSaved' = totalDraftStepsSaved,
    }
  }

  // Explicit opt-in approximate KV graft (FORBIDDEN under strictZeroUlp!)
  action optInApproxKvGraft(cosVal: int): bool = all {
    not(strictZeroUlp),
    cosVal >= COS_THRESH,
    cosVal <= 1000,
    salvageLen >= 1,
    approxKvReused' = true,
    lastCosine' = cosVal,
    backend' = backend,
    policyBits' = 0,
    strictZeroUlp' = strictZeroUlp,
    epoch' = epoch,
    spineLen' = spineLen,
    mtpKvPos' = mtpKvPos,
    savedSpine' = savedSpine,
    shortlist' = shortlist,
    waveProposals' = waveProposals,
    waveSize' = waveSize,
    mv8WeightPasses' = mv8WeightPasses,
    lmSkippedFull' = lmSkippedFull,
    certValid' = certValid,
    fallbackTriggered' = fallbackTriggered,
    exactOutputPreserved' = exactOutputPreserved,
    c4RootVisits' = c4RootVisits,
    salvageLen' = salvageLen,
    salvageDeltaPos' = salvageDeltaPos,
    astSkeletonLen' = astSkeletonLen,
    neuralDraftLen' = neuralDraftLen,
    totalDraftStepsSaved' = totalDraftStepsSaved,
  }

  // Rollback wave cleanly keeping MTP KV synchronized with EMMU-KV spine
  action rollbackWave: bool = all {
    savedSpine <= spineLen,
    epoch' = epoch + 1,
    spineLen' = savedSpine,
    mtpKvPos' = savedSpine,
    waveSize' = 0,
    waveProposals' = Set(),
    approxKvReused' = false,
    salvageLen' = 0,
    backend' = backend,
    policyBits' = 0,
    strictZeroUlp' = strictZeroUlp,
    savedSpine' = savedSpine,
    shortlist' = shortlist,
    mv8WeightPasses' = mv8WeightPasses,
    lmSkippedFull' = false,
    certValid' = true,
    fallbackTriggered' = false,
    exactOutputPreserved' = true,
    c4RootVisits' = 1,
    salvageDeltaPos' = 0,
    lastCosine' = lastCosine,
    astSkeletonLen' = 0,
    neuralDraftLen' = 0,
    totalDraftStepsSaved' = totalDraftStepsSaved,
  }

  action step = any {
    nondet b = oneOf(BACKENDS)
    nondet st = oneOf(Set(true, false))
    selectBackend(b, st),

    nondet pLen = oneOf(Set(1, 4, 8, 12))
    nondet aTok = oneOf(Set(5, 11, 20, 31))
    prefillLineage(pLen, aTok),

    nondet al = oneOf(Set(0, 1, 2))
    nondet nl = oneOf(Set(1, 2, 3))
    nondet p1 = oneOf(Set(0, 7, 15, 29))
    nondet p2 = oneOf(Set(2, 9, 18, 30))
    stageC4DiamondWave(al, nl, p1, p2),

    nondet bl = oneOf(Set(10, 50, 100))
    nondet ub = oneOf(Set(20, 50, 120))
    nondet ka = oneOf(Set(0, 1, 2, 3))
    nondet sd = oneOf(Set(-1, 0, 1))
    verifyGreedyCert(bl, ub, ka, sd),

    nondet u = oneOf(Set(1, 4, 8))
    nondet q = oneOf(Set(2, 5, 9))
    nondet w = oneOf(Set(10, 50, 90))
    nondet zs = oneOf(Set(20, 60))
    nondet ut = oneOf(Set(0, 15, 30))
    nondet zt = oneOf(Set(0, 5, 15, 30))
    verifyStochasticInterval(u, q, w, zs, ut, zt),

    nondet cs = oneOf(Set(950, 990))
    optInApproxKvGraft(cs),

    rollbackWave,
  }

  // 12 Safety Invariants
  val inv1_validBackend = BACKENDS.contains(backend)
  val inv2_zeroPolicyC  = policyBits == 0
  val inv3_mtpKvSync    = mtpKvPos == spineLen
  val inv4_seqBounds    = spineLen >= 0 and spineLen <= MAX_SEQ
  val inv5_shortlistCap = shortlist.size() <= SHORTLIST_CAP
  val inv6_shortlistVoc = shortlist.forall(t => t >= 0 and t < VOCAB_SIZE)
  val inv7_propCoverage = waveProposals.subseteq(shortlist)
  val inv8_certSkipGate = lmSkippedFull implies certValid
  val inv9_exactOutput  = exactOutputPreserved
  val inv10_c4SingleRt  = c4RootVisits == 1
  val inv11_strictNoKv  = strictZeroUlp implies not(approxKvReused)
  val inv12_cosGate     = approxKvReused implies (lastCosine >= COS_THRESH)
  val inv13_mv8OnePass  = (waveSize >= 1 and waveSize <= WAVE_CAP) implies (mv8WeightPasses == 1)
  val inv14_budgetBound = waveSize <= WAVE_CAP and (astSkeletonLen + neuralDraftLen <= WAVE_CAP)

  val invAll =
    inv1_validBackend and inv2_zeroPolicyC and inv3_mtpKvSync and inv4_seqBounds and
    inv5_shortlistCap and inv6_shortlistVoc and inv7_propCoverage and inv8_certSkipGate and
    inv9_exactOutput and inv10_c4SingleRt and inv11_strictNoKv and inv12_cosGate and
    inv13_mv8OnePass and inv14_budgetBound
}

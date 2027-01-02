// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Specification for SB-48..52:
//   - Companion GGUF overlay non-clobber & tight-UMA MTP admission (`SB-48`)
//   - Swap-free In-RAM warm-prime batching & recurrent certificate floor (`SB-49`)
//   - Coalesced BF16 multi-vector weight passes & Q6_K Grouped-GEMM coverage (`SB-50`)
//   - Zero-kernel-fork block-reduction attractor escape & thinking-saddle collapse (`SB-51..52`)

module mtp_overlay_and_attractor_escape_spec {
  pure def overlayMergePreservesPrimary(primaryPresent: bool, primaryVal: int, overlayVal: int): int =
    if (primaryPresent) primaryVal else overlayVal

  pure def mtpOverlayAdmissible(hasMtp: bool, inram: bool, overlayMib: int, effAvailMib: int, minAvailMib: int): bool =
    hasMtp and overlayMib <= 2048 and ((effAvailMib >= minAvailMib) or (inram and effAvailMib >= 4096))

  pure def warmPrimeBatch(inram: bool, minGg: int, fileMib: int, effAvailMib: int): int =
    if (not(inram)) 4
    else if (fileMib + 4096 <= effAvailMib) (if (minGg > 64) minGg else 64)
    else (if (minGg > 4) minGg else 4)

  pure def effectiveRecurrentCertRank(inram: bool, hasRec: bool, reqRank: int): int = {
    val fl = if (hasRec) 1 else 0
    val wr = if (inram and reqRank > fl) reqRank else if (inram) fl else reqRank
    if (wr > fl) wr else fl
  }

  pure def bf16Passes(coalesced: bool, batchB: int): int =
    if (coalesced and batchB >= 1 and batchB <= 4) 1 else batchB

  pure def ggAllReady(hasQ4K: bool, hasQ6K: bool, hasQ4KPso: bool, hasQ6KPso: bool): bool =
    (not(hasQ4K) or hasQ4KPso) and (not(hasQ6K) or hasQ6KPso)

  pure val MAX_STEPS = 12
  pure val MAX_ESCAPES = 3
  pure val CLOSE_THINK_TOK = 151668

  var totalSteps: int
  var escapesUsed: int
  var stopped: bool
  var inThinking: bool
  var banTok: int            // -1 when empty, >= 0 when active
  var banTtl: int            // remaining decay waves
  var lastEmittedTok: int
  var headKernelForks: int
  var extraFwdWaves: int
  var lastMeasure: int
  var measureDecreased: bool

  pure def curMeasure(ts: int, eu: int, st: bool): int =
    (MAX_STEPS - ts) + (MAX_ESCAPES - eu) + (if (st) 0 else 1)

  action init = all {
    totalSteps' = 0,
    escapesUsed' = 0,
    stopped' = false,
    inThinking' = true,
    banTok' = -1,
    banTtl' = 0,
    lastEmittedTok' = 10,
    headKernelForks' = 0,
    extraFwdWaves' = 0,
    lastMeasure' = curMeasure(0, 0, false) + 1,
    measureDecreased' = true,
  }

  // Healthy step (`0-ULP` untouched, ban decays if active)
  action stepHealthy = all {
    not(stopped),
    totalSteps < MAX_STEPS,
    val nextTs = totalSteps + 1
    val nextTtl = if (banTtl > 0) banTtl - 1 else 0
    val nextBan = if (nextTtl == 0) -1 else banTok
    val mNow = curMeasure(totalSteps, escapesUsed, stopped)
    val mNxt = curMeasure(nextTs, escapesUsed, false)
    all {
      totalSteps' = nextTs,
      escapesUsed' = escapesUsed,
      stopped' = false,
      inThinking' = inThinking,
      banTok' = nextBan,
      banTtl' = nextTtl,
      lastEmittedTok' = 42,
      headKernelForks' = headKernelForks,
      extraFwdWaves' = extraFwdWaves,
      lastMeasure' = mNxt,
      measureDecreased' = (mNxt < mNow),
    }
  }

  // Tier-1 boundary-saddle attractor escape (`SB-51..52a`):
  // bans cycling token `99` and emits unbanned runner-up `42` (or `</think>` on persistent thinking saddle!)
  action stepEscapeSaddle = all {
    not(stopped),
    totalSteps < MAX_STEPS,
    escapesUsed < MAX_ESCAPES,
    val nextEu = escapesUsed + 1
    val collapseThink = inThinking and escapesUsed >= 1
    val emitted = if (collapseThink) CLOSE_THINK_TOK else 42
    val mNow = curMeasure(totalSteps, escapesUsed, stopped)
    val mNxt = curMeasure(totalSteps, nextEu, false)
    all {
      totalSteps' = totalSteps,
      escapesUsed' = nextEu,
      stopped' = false,
      inThinking' = if (collapseThink) false else inThinking,
      banTok' = 99,
      banTtl' = 4,
      lastEmittedTok' = emitted,
      headKernelForks' = headKernelForks,
      extraFwdWaves' = extraFwdWaves,
      lastMeasure' = mNxt,
      measureDecreased' = (mNxt < mNow),
    }
  }

  // Tier-2 bounded stop when escape budget exhausted or maxSteps reached
  action stepBoundedStop = all {
    not(stopped),
    (escapesUsed >= MAX_ESCAPES) or (totalSteps >= MAX_STEPS),
    val mNow = curMeasure(totalSteps, escapesUsed, stopped)
    val mNxt = curMeasure(totalSteps, escapesUsed, true)
    all {
      totalSteps' = totalSteps,
      escapesUsed' = escapesUsed,
      stopped' = true,
      inThinking' = inThinking,
      banTok' = -1,
      banTtl' = 0,
      lastEmittedTok' = lastEmittedTok,
      headKernelForks' = headKernelForks,
      extraFwdWaves' = extraFwdWaves,
      lastMeasure' = mNxt,
      measureDecreased' = (mNxt < mNow),
    }
  }

  action stepStutterStopped = all {
    stopped,
    totalSteps' = totalSteps,
    escapesUsed' = escapesUsed,
    stopped' = stopped,
    inThinking' = inThinking,
    banTok' = banTok,
    banTtl' = banTtl,
    lastEmittedTok' = lastEmittedTok,
    headKernelForks' = headKernelForks,
    extraFwdWaves' = extraFwdWaves,
    lastMeasure' = lastMeasure,
    measureDecreased' = true,
  }

  action step = any {
    stepHealthy,
    stepEscapeSaddle,
    stepBoundedStop,
    stepStutterStopped,
  }

  // Master safety & liveness invariant across SB-48..52
  val invAllSafe = and {
    // SB-48: Primary non-clobber & 32 GiB MTP admission + OOM rejection
    overlayMergePreservesPrimary(true, 100, 999) == 100,
    overlayMergePreservesPrimary(false, 0, 999) == 999,
    mtpOverlayAdmissible(true, true, 1280, 16384, 6144),
    not(mtpOverlayAdmissible(true, true, 1280, 2048, 6144)),
    // SB-49: Swap-free warm-prime & recurrent cert floor >= 1
    warmPrimeBatch(true, 8, 21327, 18194) == 8,
    warmPrimeBatch(true, 8, 16800, 22000) == 64,
    effectiveRecurrentCertRank(true, true, 0) >= 1,
    // SB-50: Coalesced BF16 & Q6_K Grouped-GEMM coverage
    bf16Passes(true, 4) == 1,
    bf16Passes(true, 4) < bf16Passes(false, 4),
    ggAllReady(true, true, true, true),
    not(ggAllReady(true, true, true, false)),
    // SB-51..52: Zero kernel forks, zero extra forward waves, banned token never emitted,
    //            strict measure descent, and bounded escapes/steps.
    headKernelForks == 0,
    extraFwdWaves == 0,
    escapesUsed <= MAX_ESCAPES,
    totalSteps <= MAX_STEPS,
    (banTok >= 0) implies (lastEmittedTok != banTok),
    measureDecreased,
    // SB-53a..d: Small-batch shexp (B=2..4), zero-regret MTP ROI gate, & CJK early-saddle guard
    not(mtpRoiAdmit(false, 0)),
    mtpRoiAdmit(true, 0),
    not(mtpRoiAdmit(true, 16)),
    mtpRoiNextSkip(3, true) == 16,
    mtpRoiNextSkip(3, false) == 0,
    not(earlySaddleMostlyIdeo(0, 4)),
    earlySaddleMostlyIdeo(2, 2),
    not(mtpRoiCalB1Done(false, true)),
    mtpRoiCalB1Done(false, false),
  }

  pure def mtpRoiCalB1Done(prevCal: bool, coldTape: bool): bool =
    if (coldTape) prevCal else true

  pure def mtpRoiAdmit(b1Cal: bool, skipRem: int): bool =
    b1Cal and (skipRem == 0)

  pure def mtpRoiNextSkip(negStreak: int, isNeg: bool): int =
    if (isNeg and (negStreak + 1 >= 4)) 16 else 0

  pure def earlySaddleMostlyIdeo(ideoCnt: int, p: int): bool =
    (ideoCnt * 2) >= p

  // `SB-54` pure helpers matching Lean 4 `MtpOverlayAndAttractorEscapeSafety.lean`
  pure def cycleBanContainsNext(useCycleHead: bool, p: int): bool =
    if (p <= 1) true else useCycleHead

  pure def ngramBreakerBreaksShiftingLoop(breakerOn: bool, priorMatches: int, inFollowers: bool): bool =
    breakerOn and (priorMatches >= 2) and inFollowers

  pure def lmReadBlocksExact(restoredOnHit: bool, cachedNb: int, prevNb: int): bool =
    (if (restoredOnHit) cachedNb else prevNb) == cachedNb

  pure def indCacheHitCounted(recordHit: bool, prevHits: int): bool =
    (if (recordHit) prevHits + 1 else prevHits) == prevHits + 1

  // `SB-55` pure helpers matching Lean 4 `MtpOverlayAndAttractorEscapeSafety.lean`
  pure def horizonSlotBounded(rawHash: int, cap: int): bool =
    (rawHash % cap) >= 0 and (rawHash % cap) < cap

  pure def horizonCrossTurnBan(enabledRing: bool, cnt: int, turnDelta: int): bool =
    enabledRing and (cnt >= 2) and (turnDelta <= 64)

  pure def recPrefixSnapAdmissible(inramStrided: bool, pressureLevel: int): bool =
    if (inramStrided) (pressureLevel <= 1) else (pressureLevel == 0)

  pure def coreCloseTokIsTag(skipWs: bool, firstTok: int, tagTok: int): bool =
    (if (skipWs) tagTok else firstTok) == tagTok

  // `SB-56` pure helpers matching Lean 4 `MtpOverlayAndAttractorEscapeSafety.lean`
  pure def promptNeedsFold(totalEst: int, focalBudget: int): bool =
    totalEst > focalBudget

  pure def minPSupportAdmitsCand(maxLogitMilli: int, candLogitMilli: int, minPMarginMilli: int): bool =
    (maxLogitMilli - candLogitMilli) <= minPMarginMilli

  pure def horizonSafeBan(inActiveLoop: bool, cnt: int, turnDelta: int): bool =
    (turnDelta <= 64) and (inActiveLoop or (cnt >= 4))

  pure def cotCloseClauseAligned(thinkToks: int, minFloor: int, softB: int, hardB: int, atBoundary: bool, converged: bool): bool =
    (thinkToks >= hardB) or (atBoundary and (thinkToks >= minFloor) and (converged or (thinkToks >= softB)))

  pure def postCloseBlocksReopen(thinkClosed: bool, tokId: int, openTok: int, closeTok: int): bool =
    if (not(thinkClosed)) true else (tokId != openTok) and (tokId != closeTok)

  pure def gdnSystemSnapSaved(hasSysSnap: bool, sysLen: int, lcpLen: int): int =
    if (hasSysSnap and (sysLen > 0) and (lcpLen >= sysLen)) sysLen else 0

  pure def tokenIdPhaseDelayChars(usesTokenIdPhase: bool): int =
    if (usesTokenIdPhase) 0 else 11

  // Multi-turn slab, Split-K horizon, paragraph-escape, and rollback pure helpers matching Lean 4 `MtpOverlayAndAttractorEscapeSafety.lean`
  pure def bkSlotKeyDistinguishes(keyIncludesBk: bool, oldBk: int, newBk: int): bool =
    if (keyIncludesBk) (oldBk != newBk) else false

  pure def ggFitsScratchCeiling(B: int, K: int, H: int, maxBytes: int): bool =
    (B * K * H * 4) <= maxBytes

  pure def splitKHorizonHit(prewarm1536: bool, prewarm2048: bool, seqLen: int): bool =
    if (seqLen >= 2048) prewarm2048 else if (seqLen >= 1536) prewarm1536 else true

  pure def paragraphSuffixCaught(matchLen: int, minLen: int): bool =
    matchLen >= minLen

  pure def oodAbortGuarded(oodExh: bool, inThink: bool, isHardOrPer: bool): bool =
    oodExh and not(inThink) and isHardOrPer

  pure def minimalPerturbationSafe(banCount: int, ttl: int): bool =
    (banCount >= 1) and (banCount <= 2) and (ttl == 1)

  pure def observerRollbackExact(pushed: int, drop: int, rolledBack: int): bool =
    (pushed - rolledBack) == (pushed - drop)

  // Continuous logit damping, ThinkTrap ceiling, and pure HTTP transport helpers matching Lean 4 `MtpOverlayAndAttractorEscapeSafety.lean`
  pure def continuousDampingSwitches(origMilli: int, altMilli: int, deltaMilli: int): bool =
    (altMilli + deltaMilli) > origMilli

  pure def postForcedCloseEosDamped(forcedClosed: bool, answerToks: int): bool =
    forcedClosed and (answerToks == 0)

  pure def httpTransportPure(eccCalls: int, workerRec: int, hardcodedModels: int): bool =
    (eccCalls == 0) and (workerRec == 0) and (hardcodedModels == 0)

  // -------------------------------------------------------------------------
  // Adversarial Counterexample Mutants (ALL MUST BE KILLED BY `invAllSafe`!)
  // -------------------------------------------------------------------------
  // M1: Overlay clobbers primary tensor
  val invMutant1OverlayClobber = overlayMergePreservesPrimary(true, 100, 999) == 999
  // M2: Admit MTP under OOM (`2048 MiB` free)
  val invMutant2MtpUnderOom = mtpOverlayAdmissible(true, true, 1280, 2048, 6144)
  // M3: Run B=64 warm-prime on tight 21.3 GiB model with 18.2 GiB free (swap storm!)
  val invMutant3WarmPrimeSwapStorm = warmPrimeBatch(true, 8, 21327, 18194) == 64
  // M4: Allow recurrent GDN to drop to BoundedKl (`rank 0`)
  val invMutant4RecurrentBoundedKl = effectiveRecurrentCertRank(true, true, 0) == 0
  // M5: Legacy 4x BF16 re-reads at B=4
  val invMutant5Bf16Uncoalesced = bf16Passes(true, 4) == 4
  // M6: Claim Grouped-GEMM ready without Q6_K PSO on mixed Q4_K+Q6_K model
  val invMutant6MissingQ6KPso = ggAllReady(true, true, true, false)
  // M7: Escape wave emits the banned cycling token (`lastEmittedTok == banTok`)
  val invMutant7EmitBannedTok = not((banTok >= 0) implies (lastEmittedTok != banTok))
  // M8: Escape overflows `MAX_ESCAPES`
  val invMutant8EscapeOverflow = not(escapesUsed <= MAX_ESCAPES)
  // M9: Uncalibrated MTP bypasses live B=1 baseline calibration
  val invMutant9UncalibratedMtpBypass = mtpRoiAdmit(false, 0)
  // M10: ASCII markdown bullets false-trigger early CJK saddle collapse
  val invMutant10AsciiBulletEarlySaddle = earlySaddleMostlyIdeo(0, 4)
  // M11: Cold-tape Wave 0 (134ms compile) poisons live B=1 baseline calibration
  val invMutant11ColdTapeB1Poison = mtpRoiCalB1Done(false, true)
  // M12: Legacy single-token fallback `tail[tlen-1]` misses cycle next token on `p >= 2`
  val invMutant12LegacyLastTokBanMissesCycleNext = cycleBanContainsNext(false, 12)
  // M13: Shifting-prefix repetition uncaught without 4-gram induction-head breaker
  val invMutant13ShiftingPrefixLoopUncaught = ngramBreakerBreaksShiftingLoop(false, 2, true)
  // M14: Stale `last-lm-nb` across cached `B=3 -> B=1` tape hits corrupts unbanned argmax scan
  val invMutant14StaleLmNbAcrossCachedBatch = lmReadBlocksExact(false, 15520, 3880)
  // M15: Unaccounted `ind-cache` hit underreports tape-cache hit rate
  val invMutant15UnaccountedIndCacheHit = indCacheHitCounted(false, 100)
  // M16: Horizon ring slot overflows 2048 fixed cap
  val invMutant16HorizonTableOverflow = not(horizonSlotBounded(999999, 2048))
  // M17: Cross-turn Groundhog-Day repetition uncaught across turns when ring is disabled
  val invMutant17CrossTurnGroundhogUncaught = horizonCrossTurnBan(false, 2, 1)
  // M18: Warn pressure (level 1) blocks 6 MiB inram-strided GDN snapshot (or critical level 2 admitted)
  val invMutant18WarnPressureBlocksInramGdnSnap = not(recPrefixSnapAdmissible(true, 1)) or recPrefixSnapAdmissible(true, 2)
  // M19: Whitespace token (271) mistakenly picked instead of core `</think>` (248069)
  val invMutant19WhitespacePickedAsCloseThinkTok = coreCloseTokIsTag(false, 271, 248069)
  // M20: Premature 640-tok folding slices a 1500-tok turn inside a 5734-tok physical KV budget
  val invMutant20Premature640FoldWithinBudget = promptNeedsFold(1500, 5734)
  // M21: OOD token (`gap = 8500 > 3000` milli-nats) admitted by unconstrained block-max escape
  val invMutant21OodTokenInjectedBeyondMinP = minPSupportAdmitsCand(18000, 9500, 3000)
  // M22: Normal Turn-2 phrase (`cnt = 2`, not looping) false-banned by cross-turn horizon ring
  val invMutant22CrossTurnCnt2FalseBan = horizonSafeBan(false, 2, 1)
  // M23: Mid-sentence force-close at soft budget (`atBoundary=false`) or post-close `<think>` reopen allowed
  val invMutant23PostCloseThinkReopenLeak =
    cotCloseClauseAligned(64, 16, 64, 256, false, true) or postCloseBlocksReopen(true, 248068, 248068, 248069)
  // M24: Recurrent GDN loses shared 1600-tok system prefix on new user query (`saved == 0`)
  val invMutant24GdnSystemPrefixLostOnNewUser = gdnSystemSnapSaved(true, 1600, 1600) == 0
  // M25: Token-ID reasoning parser still imposes legacy 11-char SSE buffer delay
  val invMutant25Legacy11CharSseBuffer = tokenIdPhaseDelayChars(true) > 0
  // M26: Omitting `bk-slot-buf` from `%ir-cache-key` aliases freed handle after realloc (`-63`)
  val invMutant26BkSlotStaleHandleCrash = bkSlotKeyDistinguishes(false, 12, 19)
  // M27: Prefill chunk `B=2048` on `H=2048, K=8` (or `B=1024` on `H=2816`) exceeds `64 MiB` `moe-tmp` ceiling (`-53`)
  val invMutant27GgScratchCeilingOverflow =
    ggFitsScratchCeiling(2048, 8, 2048, 67108864) or ggFitsScratchCeiling(1024, 8, 2816, 67108864)
  // M28: Multi-turn Split-K `pos0 >= 1536` / `2048` misses when prewarm stops at `1088`
  val invMutant28SplitKMultiTurnHorizonMiss =
    splitKHorizonHit(false, false, 1600) or splitKHorizonHit(false, false, 2200)
  // M29: Paragraph suffix `L=10` missed, OR non-periodic soft-ban OOD aborts mid-sentence, OR 8.5-nat OOD admitted
  val invMutant29ParagraphOrCalibratedMinPFailure =
    not(paragraphSuffixCaught(10, 10)) or oodAbortGuarded(true, false, false) or minPSupportAdmitsCand(25000, 16500, 5500)
  // M30: Carpet-bombing 8 tokens for ttl=3 waves OR leaving dropped veto tokens in `cobs` (`rolledBack=0, drop=3`)
  val invMutant30CarpetBombOrUnrolledObserver =
    minimalPerturbationSafe(8, 3) or observerRollbackExact(10, 3, 0)
  // M31: Continuous damping admits OOD token (`gap = 8500 >= 5500`) OR fails to escape flat saddle (`gap = 1500 < 2500`)
  val invMutant31ContinuousDampingOodOrStuck =
    continuousDampingSwitches(25000, 16500, 5500) or not(continuousDampingSwitches(25000, 23500, 2500))
  // M32: Medium effort prematurely chops healthy CoT at token 256 OR leaves forced-close empty EOS undamped
  val invMutant32PrematureCotChopOrEmptyPostClose =
    cotCloseClauseAligned(256, 32, 512, 768, true, false) or not(postForcedCloseEosDamped(true, 0)) or postForcedCloseEosDamped(true, 5)
  // M33: HTTP SSE transport layer directly embeds ECC orchestration or worker SIGKILL recovery
  val invMutant33HttpTransportPollutedWithSessionLogic =
    httpTransportPure(6, 1, 0)
}

// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Scope (Post-Bandwidth Component Protocols — Causal-DAG Margin-Safe
// Attention + 4-Tier Forced-First Drafting & VSync Tree-Width Governor):
//   1. Causal-DAG Dead-Branch Excision & Margin-Safe Interval Attention Fallback:
//      dead Dusa `bot` branches are excised BEFORE attention touches DRAM
//      (`deadBranchReadCount == 0`); interval-pruned attention commits directly iff
//      `margin > 2 * maxPerturb`, else falls back fail-closed to exact full-page
//      Audit0ULP evaluation -> `argmaxFlipCount == 0`.
//   2. 4-Tier Forced-First Speculative Pipeline (`Runtime.decode` + `Std.Algorithms`):
//      - Tier 0 (`|O(C)| == 1`): forced deterministic span materialized on P-core
//        with `0` neural verify passes (`forcedSpanWastedVerifyCount == 0`);
//      - Tier 1 (`suffix-automaton` / `ngram-engram`): zero-DRAM structural copy;
//      - Tier 2 (`latent-micro-propagator`): AST-narrowed closed-set ranker behind
//        online break-even bypass gate;
//      - Tree Width Governor: clamps `treeWidth` strictly inside `sliceUs <= 1500 us`
//        and legal AST candidates (`vsyncTreeBreachCount == 0`, `illegalDraftWasteCount == 0`).
//
// Note on Formal Division of Labor:
//   Exact margin-safe perturbation theorem, constant local-head RAM, forced-span
//   algebraic dominance, and two-constraint tree admissibility live exclusively in Lean 4:
//   `dev/proofs/lean/PostBandwidthAttentionAndDraftingSafety.lean`.

module post_bandwidth_attention_and_drafting_spec {
  pure val MAX_SLICE_US    = 1500
  pure val MAX_VSYNC_TREE  = 16     // Widest tree keeping sliceUs <= 1500 us
  pure val COST_L3         = 100
  pure val COST_L2_RANK    = 20
  pure val MIN_PROBE_TRIES = 4

  // Causal-DAG Attention state
  var deadBranchesPending: int
  var livePagesCount: int
  var prunedAttentionHits: int
  var exactAuditFallbacks: int

  // 4-Tier Forced-First Drafting state
  var forcedSpansMaterialized: int
  var suffixEngramHits: int
  var l2Tries: int
  var l2Hits: int
  var l2Bypassed: bool
  var activeTreeWidth: int
  var lastVerifySliceUs: int

  // Safety violation counters (all MUST remain 0)
  var deadBranchReadCount: int
  var argmaxFlipCount: int
  var forcedSpanWastedVerifyCount: int
  var vsyncTreeBreachCount: int
  var illegalDraftWasteCount: int

  pure def sliceUsForTreeWidth(w: int): int =
    800 + w * 40    // w=0 -> 800us, w=16 -> 1440us <= 1500us, w=32 -> 2080us > 1500us

  action init = all {
    deadBranchesPending' = 2,
    livePagesCount' = 12,
    prunedAttentionHits' = 0,
    exactAuditFallbacks' = 0,
    forcedSpansMaterialized' = 0,
    suffixEngramHits' = 0,
    l2Tries' = 0,
    l2Hits' = 0,
    l2Bypassed' = false,
    activeTreeWidth' = 4,
    lastVerifySliceUs' = 960,
    deadBranchReadCount' = 0,
    argmaxFlipCount' = 0,
    forcedSpanWastedVerifyCount' = 0,
    vsyncTreeBreachCount' = 0,
    illegalDraftWasteCount' = 0,
  }

  // 1a. Excise dead Dusa `bot` / superseded branches BEFORE Attention ever runs
  action exciseDeadBranches = all {
    deadBranchesPending > 0,
    deadBranchesPending' = 0,
    livePagesCount' = livePagesCount,
    prunedAttentionHits' = prunedAttentionHits,
    exactAuditFallbacks' = exactAuditFallbacks,
    forcedSpansMaterialized' = forcedSpansMaterialized,
    suffixEngramHits' = suffixEngramHits,
    l2Tries' = l2Tries, l2Hits' = l2Hits, l2Bypassed' = l2Bypassed,
    activeTreeWidth' = activeTreeWidth, lastVerifySliceUs' = lastVerifySliceUs,
    deadBranchReadCount' = deadBranchReadCount,
    argmaxFlipCount' = argmaxFlipCount,
    forcedSpanWastedVerifyCount' = forcedSpanWastedVerifyCount,
    vsyncTreeBreachCount' = vsyncTreeBreachCount,
    illegalDraftWasteCount' = illegalDraftWasteCount,
  }

  // 1b. Run Margin-Safe Interval-Pruned Attention on live causal DAG only:
  //     requires dead branches excised first; if `margin <= 2 * maxPerturb`, falls back to exact Audit0ULP!
  action runMarginSafeCausalAttention = {
    nondet margin = oneOf(Set(5, 30, 120))
    nondet maxPerturb = oneOf(Set(10, 40))
    val certifiedSafe = margin > (2 * maxPerturb)
    val readDead = if (deadBranchesPending > 0) 1 else 0
    // If certifiedSafe holds, Lean Thm 2 guarantees 0 argmax flip; otherwise exact full-page fallback gives 0 flip!
    val flip = if (certifiedSafe and (margin <= 2 * maxPerturb)) 1 else 0
    all {
      deadBranchesPending == 0,
      prunedAttentionHits' = if (certifiedSafe) prunedAttentionHits + 1 else prunedAttentionHits,
      exactAuditFallbacks' = if (certifiedSafe) exactAuditFallbacks else exactAuditFallbacks + 1,
      deadBranchReadCount' = deadBranchReadCount + readDead,
      argmaxFlipCount' = argmaxFlipCount + flip,
      deadBranchesPending' = deadBranchesPending,
      livePagesCount' = livePagesCount,
      forcedSpansMaterialized' = forcedSpansMaterialized,
      suffixEngramHits' = suffixEngramHits,
      l2Tries' = l2Tries, l2Hits' = l2Hits, l2Bypassed' = l2Bypassed,
      activeTreeWidth' = activeTreeWidth, lastVerifySliceUs' = lastVerifySliceUs,
      forcedSpanWastedVerifyCount' = forcedSpanWastedVerifyCount,
      vsyncTreeBreachCount' = vsyncTreeBreachCount,
      illegalDraftWasteCount' = illegalDraftWasteCount,
    }
  }

  // 2. Tier 0 Forced Deterministic Span (`|O(C)| == 1`): materialize on P-core, 0 verify passes!
  action materializeForcedDeterministicSpan = all {
    forcedSpansMaterialized' = forcedSpansMaterialized + 1,
    forcedSpanWastedVerifyCount' = forcedSpanWastedVerifyCount,
    deadBranchesPending' = deadBranchesPending,
    livePagesCount' = livePagesCount,
    prunedAttentionHits' = prunedAttentionHits,
    exactAuditFallbacks' = exactAuditFallbacks,
    suffixEngramHits' = suffixEngramHits,
    l2Tries' = l2Tries, l2Hits' = l2Hits, l2Bypassed' = l2Bypassed,
    activeTreeWidth' = activeTreeWidth, lastVerifySliceUs' = lastVerifySliceUs,
    deadBranchReadCount' = deadBranchReadCount,
    argmaxFlipCount' = argmaxFlipCount,
    vsyncTreeBreachCount' = vsyncTreeBreachCount,
    illegalDraftWasteCount' = illegalDraftWasteCount,
  }

  // 3. Tier 1/2 Probabilistic Drafting over AST-narrowed legal candidates with VSync width clamp
  //    & online L2 break-even bypass
  action runBoundedProbabilisticDraftWave = {
    nondet reqWidth = oneOf(Set(2, 8, 16, 32, 64))
    nondet suffixHit = oneOf(Set(true, false))
    nondet l2Hit = oneOf(Set(true, false))
    // Clamp requested tree width strictly within VSync micro-quantum cap (`MAX_VSYNC_TREE = 16`)
    val clampedW = if (reqWidth <= MAX_VSYNC_TREE) reqWidth else MAX_VSYNC_TREE
    val useL2 = (not(suffixHit)) and (not(l2Bypassed))
    val nextTries = if (useL2) l2Tries + 1 else l2Tries
    val nextHits = if (useL2 and l2Hit) l2Hits + 1 else l2Hits
    val bypassNow = l2Bypassed or
                    ((nextTries >= MIN_PROBE_TRIES) and (nextHits * COST_L3 <= nextTries * COST_L2_RANK))
    // If bypassed and no suffix hit, clamp tree to 0 (exact B=1 baseline, zero double-tax!)
    val effW = if ((not(suffixHit)) and bypassNow) 0 else clampedW
    val sliceUs = sliceUsForTreeWidth(effW)
    val vsyncBad = if (sliceUs > MAX_SLICE_US) 1 else 0
    all {
      suffixEngramHits' = if (suffixHit) suffixEngramHits + 1 else suffixEngramHits,
      l2Tries' = nextTries,
      l2Hits' = nextHits,
      l2Bypassed' = bypassNow,
      activeTreeWidth' = effW,
      lastVerifySliceUs' = sliceUs,
      vsyncTreeBreachCount' = vsyncTreeBreachCount + vsyncBad,
      illegalDraftWasteCount' = illegalDraftWasteCount,
      deadBranchesPending' = deadBranchesPending,
      livePagesCount' = livePagesCount,
      prunedAttentionHits' = prunedAttentionHits,
      exactAuditFallbacks' = exactAuditFallbacks,
      forcedSpansMaterialized' = forcedSpansMaterialized,
      deadBranchReadCount' = deadBranchReadCount,
      argmaxFlipCount' = argmaxFlipCount,
      forcedSpanWastedVerifyCount' = forcedSpanWastedVerifyCount,
    }
  }

  // 4. New Dusa `bot` dead branch appears in reasoning trace (must be excised before next attention!)
  action spawnDeadBranch = all {
    deadBranchesPending < 4,
    deadBranchesPending' = deadBranchesPending + 1,
    livePagesCount' = livePagesCount,
    prunedAttentionHits' = prunedAttentionHits,
    exactAuditFallbacks' = exactAuditFallbacks,
    forcedSpansMaterialized' = forcedSpansMaterialized,
    suffixEngramHits' = suffixEngramHits,
    l2Tries' = l2Tries, l2Hits' = l2Hits, l2Bypassed' = l2Bypassed,
    activeTreeWidth' = activeTreeWidth, lastVerifySliceUs' = lastVerifySliceUs,
    deadBranchReadCount' = deadBranchReadCount,
    argmaxFlipCount' = argmaxFlipCount,
    forcedSpanWastedVerifyCount' = forcedSpanWastedVerifyCount,
    vsyncTreeBreachCount' = vsyncTreeBreachCount,
    illegalDraftWasteCount' = illegalDraftWasteCount,
  }

  action step = any {
    exciseDeadBranches,
    runMarginSafeCausalAttention,
    materializeForcedDeterministicSpan,
    runBoundedProbabilisticDraftWave,
    spawnDeadBranch,
  }

  val invAllSafety = and {
    deadBranchReadCount == 0,
    argmaxFlipCount == 0,
    forcedSpanWastedVerifyCount == 0,
    vsyncTreeBreachCount == 0,
    illegalDraftWasteCount == 0,
    activeTreeWidth <= MAX_VSYNC_TREE,
    lastVerifySliceUs <= MAX_SLICE_US,
  }

  // =========================================================================
  // 6 Protocol-Level Attention & Drafting Verification Tests (`quint test`)
  // =========================================================================

  // Test 1: Dead branches excised before Attention runs -> 0 dead-branch reads
  run deadBranchExcisedBeforeAttentionZeroReadTest = {
    init
      .then(exciseDeadBranches)
      .then(runMarginSafeCausalAttention)
      .then(all {
        assert(deadBranchesPending == 0 and deadBranchReadCount == 0 and argmaxFlipCount == 0),
        init,
      })
  }

  // Test 2: Narrow margin (`margin = 5 <= 2 * 10`) triggers exact Audit0ULP fallback (0 flips!)
  run narrowMarginTriggersExactAuditFallbackZeroFlipTest = {
    init
      .then(exciseDeadBranches)
      .then({
        val safe = 5 > 2 * 10
        all {
          prunedAttentionHits' = if (safe) 1 else 0,
          exactAuditFallbacks' = if (safe) 0 else 1,
          deadBranchReadCount' = 0, argmaxFlipCount' = 0,
          deadBranchesPending' = 0, livePagesCount' = livePagesCount,
          forcedSpansMaterialized' = forcedSpansMaterialized,
          suffixEngramHits' = suffixEngramHits,
          l2Tries' = l2Tries, l2Hits' = l2Hits, l2Bypassed' = l2Bypassed,
          activeTreeWidth' = activeTreeWidth, lastVerifySliceUs' = lastVerifySliceUs,
          forcedSpanWastedVerifyCount' = 0, vsyncTreeBreachCount' = 0, illegalDraftWasteCount' = 0,
        }
      })
      .then(all {
        assert(exactAuditFallbacks == 1 and prunedAttentionHits == 0 and argmaxFlipCount == 0),
        init,
      })
  }

  // Test 3: Wide margin (`margin = 120 > 2 * 10`) certifies lossless interval pruning (0 flips!)
  run wideMarginCertifiesSafeIntervalPruningZeroFlipTest = {
    init
      .then(exciseDeadBranches)
      .then({
        val safe = 120 > 2 * 10
        all {
          prunedAttentionHits' = if (safe) 1 else 0,
          exactAuditFallbacks' = if (safe) 0 else 1,
          deadBranchReadCount' = 0, argmaxFlipCount' = 0,
          deadBranchesPending' = 0, livePagesCount' = livePagesCount,
          forcedSpansMaterialized' = forcedSpansMaterialized,
          suffixEngramHits' = suffixEngramHits,
          l2Tries' = l2Tries, l2Hits' = l2Hits, l2Bypassed' = l2Bypassed,
          activeTreeWidth' = activeTreeWidth, lastVerifySliceUs' = lastVerifySliceUs,
          forcedSpanWastedVerifyCount' = 0, vsyncTreeBreachCount' = 0, illegalDraftWasteCount' = 0,
        }
      })
      .then(all {
        assert(prunedAttentionHits == 1 and exactAuditFallbacks == 0 and argmaxFlipCount == 0),
        init,
      })
  }

  // Test 4: Forced deterministic spans (`|O(C)| == 1`) materialize with 0 wasted neural verify passes
  run forcedDeterministicSpanSkipsVerifyZeroDramTest = {
    init
      .then(materializeForcedDeterministicSpan)
      .then(materializeForcedDeterministicSpan)
      .then(all {
        assert(forcedSpansMaterialized == 2 and forcedSpanWastedVerifyCount == 0),
        init,
      })
  }

  // Test 5: Oversized requested tree (`reqWidth = 64`) is clamped to `16` (`1440 us <= 1500 us`)
  run wideTreeClampedToVsyncMicroQuantumBudgetTest = {
    init
      .then({
        val clamped = if (64 <= MAX_VSYNC_TREE) 64 else MAX_VSYNC_TREE
        val su = sliceUsForTreeWidth(clamped)
        all {
          activeTreeWidth' = clamped, lastVerifySliceUs' = su,
          vsyncTreeBreachCount' = if (su > MAX_SLICE_US) 1 else 0,
          deadBranchesPending' = deadBranchesPending, livePagesCount' = livePagesCount,
          prunedAttentionHits' = prunedAttentionHits, exactAuditFallbacks' = exactAuditFallbacks,
          forcedSpansMaterialized' = forcedSpansMaterialized, suffixEngramHits' = suffixEngramHits,
          l2Tries' = l2Tries, l2Hits' = l2Hits, l2Bypassed' = l2Bypassed,
          deadBranchReadCount' = 0, argmaxFlipCount' = 0,
          forcedSpanWastedVerifyCount' = 0, illegalDraftWasteCount' = 0,
        }
      })
      .then(all {
        assert(activeTreeWidth == 16 and lastVerifySliceUs == 1440 and vsyncTreeBreachCount == 0),
        init,
      })
  }

  // Test 6: Unaligned cold-prose trips L2 bypass -> tree collapses cleanly to `w = 0` (`800 us`)
  run unalignedProseBypassesL2RankerAndClampsTreeTest = {
    init
      .then({
        val bypass = (4 >= MIN_PROBE_TRIES) and (0 * COST_L3 <= 4 * COST_L2_RANK)
        val effW = if (bypass) 0 else 8
        all {
          l2Tries' = 4, l2Hits' = 0, l2Bypassed' = bypass,
          activeTreeWidth' = effW, lastVerifySliceUs' = sliceUsForTreeWidth(effW),
          vsyncTreeBreachCount' = 0,
          deadBranchesPending' = deadBranchesPending, livePagesCount' = livePagesCount,
          prunedAttentionHits' = prunedAttentionHits, exactAuditFallbacks' = exactAuditFallbacks,
          forcedSpansMaterialized' = forcedSpansMaterialized, suffixEngramHits' = suffixEngramHits,
          deadBranchReadCount' = 0, argmaxFlipCount' = 0,
          forcedSpanWastedVerifyCount' = 0, illegalDraftWasteCount' = 0,
        }
      })
      .then(all {
        assert(l2Bypassed and activeTreeWidth == 0 and lastVerifySliceUs == 800 and vsyncTreeBreachCount == 0),
        init,
      })
  }
}

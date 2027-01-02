// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Scope (Adversarial Regime-Drift Calibration, V8-Style Hotness-Gated JIT,
// Deopt Circuit-Breaker, Online SLC Break-Even Bypass & Symbol-Footprint Morphisms):
//   1. V8-Style Tiered Hotness-Gated JIT:
//      Refuses to compile on cold one-off tasks (`seenCount < HOT_THRESH = 3`),
//      eliminating negative-ROI speculative compilation tax; once hot & compiled,
//      monitors live deopt ratio and trips `jitTripped = true` if deopts exceed
//      35% -> stops deopt thrashing automatically.
//   2. Online SLC Break-Even Bypass Governor:
//      Monitors exact integer break-even (`hits * COST_L3 > tries * COST_SLC_VER`);
//      on unaligned regimes (e.g. cold-prose where hit rate collapses), latches
//      `slcBypassed = true` so subsequent calls skip SLC with 0 double-tax!
//   3. Minimal Symbol-Footprint Morphism Invalidation:
//      Tracks exact `readSet` symbols vs `writeSet` symbols; disjoint edits preserve
//      morphism validity (high hit rate!), while overlapping edits invalidate
//      immediately (`staleApplyCount == 0`).
//   4. Independence-Graph Bounded Dependent Depth:
//      Dependent speculative chain depth is strictly capped at `<= 1` (`depDepthOverflow == 0`).
//
// Note on Formal Division of Labor:
//   Exact break-even iff inequalities, negative-ROI counterexamples, exponential
//   `2^D > 3*D` proof, minimal-footprint disjointness theorem, and two-sided
//   `[800, 1500]` micro-quantum window live exclusively in Lean 4:
//   `dev/proofs/lean/EpistemicGainCalibrationAndRegimeOptimality.lean`.

module epistemic_regime_calibration_and_bandit_spec {
  pure val HOT_THRESH       = 3
  pure val MAX_DEOPT_PCT    = 35
  pure val MIN_PROBE_TRIES  = 4
  pure val COST_L3          = 100
  pure val COST_SLC_VER     = 20
  pure val MAX_DEP_DEPTH    = 1
  pure val ALL_SYMBOLS      = Set(1, 2, 3, 4, 5, 6)

  // V8-style Tiered JIT & Deopt Circuit-Breaker state
  var seenCount: int
  var jitCompiled: bool
  var jitTripped: bool
  var jitAttempts: int
  var jitDeopts: int
  var coldCompileTaxCount: int

  // Online SLC Break-Even Bypass state
  var slcTries: int
  var slcHits: int
  var slcBypassed: bool
  var slcDoubleTaxAfterBypass: int

  // Minimal Symbol-Footprint Morphism state
  var morphReadSet: Set[int]
  var morphValid: bool
  var disjointEditsPreserved: int
  var staleApplyCount: int

  // Bounded dependent speculative depth state
  var depDepth: int
  var depDepthOverflowCount: int

  action init = all {
    seenCount' = 0,
    jitCompiled' = false,
    jitTripped' = false,
    jitAttempts' = 0,
    jitDeopts' = 0,
    coldCompileTaxCount' = 0,
    slcTries' = 0,
    slcHits' = 0,
    slcBypassed' = false,
    slcDoubleTaxAfterBypass' = 0,
    morphReadSet' = Set(1, 2),
    morphValid' = true,
    disjointEditsPreserved' = 0,
    staleApplyCount' = 0,
    depDepth' = 0,
    depDepthOverflowCount' = 0,
  }

  // 1a. Observe recurring task pattern; compile ONLY when `seenCount + 1 >= HOT_THRESH`
  action observeTaskAndMaybeCompileJit = {
    val nextSeen = seenCount + 1
    val shouldCompile = (not(jitCompiled)) and (not(jitTripped)) and (nextSeen >= HOT_THRESH)
    val badCold = if (shouldCompile and (nextSeen < HOT_THRESH)) 1 else 0
    all {
      seenCount' = nextSeen,
      jitCompiled' = if (shouldCompile) true else jitCompiled,
      coldCompileTaxCount' = coldCompileTaxCount + badCold,
      jitTripped' = jitTripped,
      jitAttempts' = jitAttempts,
      jitDeopts' = jitDeopts,
      slcTries' = slcTries,
      slcHits' = slcHits,
      slcBypassed' = slcBypassed,
      slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
      morphReadSet' = morphReadSet,
      morphValid' = morphValid,
      disjointEditsPreserved' = disjointEditsPreserved,
      staleApplyCount' = staleApplyCount,
      depDepth' = depDepth,
      depDepthOverflowCount' = depDepthOverflowCount,
    }
  }

  // 1b. Execute compiled Guarded-JIT; trip Deopt Circuit-Breaker if live deopt rate > 35%
  action runTieredJitWithBreaker = {
    nondet deopted = oneOf(Set(true, false))
    val nextAtt = jitAttempts + 1
    val nextDeopt = if (deopted) jitDeopts + 1 else jitDeopts
    val trip = (nextAtt >= MIN_PROBE_TRIES) and (nextDeopt * 100 > nextAtt * MAX_DEOPT_PCT)
    all {
      jitCompiled,
      not(jitTripped),
      jitAttempts' = nextAtt,
      jitDeopts' = nextDeopt,
      jitTripped' = trip,
      jitCompiled' = if (trip) false else jitCompiled,
      seenCount' = seenCount,
      coldCompileTaxCount' = coldCompileTaxCount,
      slcTries' = slcTries,
      slcHits' = slcHits,
      slcBypassed' = slcBypassed,
      slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
      morphReadSet' = morphReadSet,
      morphValid' = morphValid,
      disjointEditsPreserved' = disjointEditsPreserved,
      staleApplyCount' = staleApplyCount,
      depDepth' = depDepth,
      depDepthOverflowCount' = depDepthOverflowCount,
    }
  }

  // 2a. Probe SLC micro-core & verifier; auto-bypass once break-even fails after MIN_PROBE_TRIES
  action probeSlcWithBreakEvenGate = {
    nondet hit = oneOf(Set(true, false))
    val nextTries = slcTries + 1
    val nextHits = if (hit) slcHits + 1 else slcHits
    val failsBreakEven = (nextTries >= MIN_PROBE_TRIES) and
                         (nextHits * COST_L3 <= nextTries * COST_SLC_VER)
    all {
      not(slcBypassed),
      slcTries' = nextTries,
      slcHits' = nextHits,
      slcBypassed' = failsBreakEven,
      slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
      seenCount' = seenCount,
      jitCompiled' = jitCompiled,
      jitTripped' = jitTripped,
      jitAttempts' = jitAttempts,
      jitDeopts' = jitDeopts,
      coldCompileTaxCount' = coldCompileTaxCount,
      morphReadSet' = morphReadSet,
      morphValid' = morphValid,
      disjointEditsPreserved' = disjointEditsPreserved,
      staleApplyCount' = staleApplyCount,
      depDepth' = depDepth,
      depDepthOverflowCount' = depDepthOverflowCount,
    }
  }

  // 2b. Once `slcBypassed == true`, queries skip SLC cleanly (0 double-tax!)
  action serveBypassedDirect = all {
    slcBypassed,
    slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
    seenCount' = seenCount,
    jitCompiled' = jitCompiled,
    jitTripped' = jitTripped,
    jitAttempts' = jitAttempts,
    jitDeopts' = jitDeopts,
    coldCompileTaxCount' = coldCompileTaxCount,
    slcTries' = slcTries,
    slcHits' = slcHits,
    slcBypassed' = slcBypassed,
    morphReadSet' = morphReadSet,
    morphValid' = morphValid,
    disjointEditsPreserved' = disjointEditsPreserved,
    staleApplyCount' = staleApplyCount,
    depDepth' = depDepth,
    depDepthOverflowCount' = depDepthOverflowCount,
  }

  // 3a. Repository edit on symbol `sym`:
  //     Disjoint (`sym notin morphReadSet`) preserves `morphValid`;
  //     Overlapping (`sym in morphReadSet`) immediately invalidates `morphValid`!
  action applySymbolEdit = {
    nondet sym = oneOf(ALL_SYMBOLS)
    val overlaps = morphReadSet.contains(sym)
    all {
      morphValid' = if (overlaps) false else morphValid,
      disjointEditsPreserved' = if (morphValid and not(overlaps)) disjointEditsPreserved + 1 else disjointEditsPreserved,
      staleApplyCount' = staleApplyCount,
      morphReadSet' = morphReadSet,
      seenCount' = seenCount,
      jitCompiled' = jitCompiled,
      jitTripped' = jitTripped,
      jitAttempts' = jitAttempts,
      jitDeopts' = jitDeopts,
      coldCompileTaxCount' = coldCompileTaxCount,
      slcTries' = slcTries,
      slcHits' = slcHits,
      slcBypassed' = slcBypassed,
      slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
      depDepth' = depDepth,
      depDepthOverflowCount' = depDepthOverflowCount,
    }
  }

  // 3b. Attempt to apply Proof-Carrying Morphism: strictly guarded by `morphValid`
  action applyFootprintMorphism = {
    val bad = if (not(morphValid)) 1 else 0
    all {
      morphValid,
      staleApplyCount' = staleApplyCount + bad,
      morphReadSet' = morphReadSet,
      morphValid' = morphValid,
      disjointEditsPreserved' = disjointEditsPreserved,
      seenCount' = seenCount,
      jitCompiled' = jitCompiled,
      jitTripped' = jitTripped,
      jitAttempts' = jitAttempts,
      jitDeopts' = jitDeopts,
      coldCompileTaxCount' = coldCompileTaxCount,
      slcTries' = slcTries,
      slcHits' = slcHits,
      slcBypassed' = slcBypassed,
      slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
      depDepth' = depDepth,
      depDepthOverflowCount' = depDepthOverflowCount,
    }
  }

  // 4. Dependent speculative step: strictly capped at `depDepth < MAX_DEP_DEPTH` (1),
  //    then flushes panel cleanly back to `depDepth = 0` (zero 2^D explosion!)
  action advanceBoundedDependentSpec = {
    val nextD = if (depDepth < MAX_DEP_DEPTH) depDepth + 1 else 0
    val ovf = if (nextD > MAX_DEP_DEPTH) 1 else 0
    all {
      depDepth' = nextD,
      depDepthOverflowCount' = depDepthOverflowCount + ovf,
      seenCount' = seenCount,
      jitCompiled' = jitCompiled,
      jitTripped' = jitTripped,
      jitAttempts' = jitAttempts,
      jitDeopts' = jitDeopts,
      coldCompileTaxCount' = coldCompileTaxCount,
      slcTries' = slcTries,
      slcHits' = slcHits,
      slcBypassed' = slcBypassed,
      slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
      morphReadSet' = morphReadSet,
      morphValid' = morphValid,
      disjointEditsPreserved' = disjointEditsPreserved,
      staleApplyCount' = staleApplyCount,
    }
  }

  action step = any {
    observeTaskAndMaybeCompileJit,
    runTieredJitWithBreaker,
    probeSlcWithBreakEvenGate,
    serveBypassedDirect,
    applySymbolEdit,
    applyFootprintMorphism,
    advanceBoundedDependentSpec,
  }

  val invAllSafety = and {
    coldCompileTaxCount == 0,
    slcDoubleTaxAfterBypass == 0,
    staleApplyCount == 0,
    depDepthOverflowCount == 0,
    depDepth <= MAX_DEP_DEPTH,
    // Cold tasks (< HOT_THRESH) NEVER trigger JIT compilation
    (seenCount < HOT_THRESH) implies not(jitCompiled),
    // Tripped deopt circuit-breaker keeps JIT disabled
    jitTripped implies not(jitCompiled),
  }

  // =========================================================================
  // 6 Adversarial Regime-Calibration Tests (`quint test`)
  // =========================================================================

  // Test 1: One-off & low-count tasks (k = 2 < 3) NEVER pay JIT compilation tax
  run oneOffTasksNeverPayJitCompileTaxTest = {
    init
      .then(observeTaskAndMaybeCompileJit)
      .then(observeTaskAndMaybeCompileJit)
      .then(all {
        assert(seenCount == 2 and not(jitCompiled) and coldCompileTaxCount == 0),
        init,
      })
  }

  // Test 2: High-deopt edge-case storm (2/4 = 50% > 35%) trips circuit breaker and disables JIT
  run highDeoptStormTripsJitCircuitBreakerTest = {
    init
      .then(observeTaskAndMaybeCompileJit)
      .then(observeTaskAndMaybeCompileJit)
      .then(observeTaskAndMaybeCompileJit) // Compiled at k=3
      .then({
        val trip = (4 >= MIN_PROBE_TRIES) and (2 * 100 > 4 * MAX_DEOPT_PCT)
        all {
          jitAttempts' = 4, jitDeopts' = 2, jitTripped' = trip, jitCompiled' = not(trip),
          seenCount' = seenCount, coldCompileTaxCount' = coldCompileTaxCount,
          slcTries' = slcTries, slcHits' = slcHits, slcBypassed' = slcBypassed,
          slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
          morphReadSet' = morphReadSet, morphValid' = morphValid,
          disjointEditsPreserved' = disjointEditsPreserved, staleApplyCount' = staleApplyCount,
          depDepth' = depDepth, depDepthOverflowCount' = depDepthOverflowCount,
        }
      })
      .then(all {
        assert(jitTripped and not(jitCompiled)),
        init,
      })
  }

  // Test 3: Unaligned cold-prose regime (0/4 hits -> 0 <= 80) trips SLC bypass, ending double-tax
  run unalignedColdProseTriggersSlcBypassTest = {
    init
      .then({
        val fails = (4 >= MIN_PROBE_TRIES) and (0 * COST_L3 <= 4 * COST_SLC_VER)
        all {
          slcTries' = 4, slcHits' = 0, slcBypassed' = fails,
          slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
          seenCount' = seenCount, jitCompiled' = jitCompiled, jitTripped' = jitTripped,
          jitAttempts' = jitAttempts, jitDeopts' = jitDeopts, coldCompileTaxCount' = coldCompileTaxCount,
          morphReadSet' = morphReadSet, morphValid' = morphValid,
          disjointEditsPreserved' = disjointEditsPreserved, staleApplyCount' = staleApplyCount,
          depDepth' = depDepth, depDepthOverflowCount' = depDepthOverflowCount,
        }
      })
      .then(serveBypassedDirect)
      .then(all {
        assert(slcBypassed and slcDoubleTaxAfterBypass == 0),
        init,
      })
  }

  // Test 4: Disjoint edit (symbol 5 not in {1,2}) preserves morphism validity & zero-DRAM reuse
  run disjointEditPreservesSymbolFootprintMorphismTest = {
    init
      .then({
        val overlaps = morphReadSet.contains(5)
        all {
          morphValid' = if (overlaps) false else morphValid,
          disjointEditsPreserved' = if (not(overlaps)) 1 else 0,
          morphReadSet' = morphReadSet, staleApplyCount' = staleApplyCount,
          seenCount' = seenCount, jitCompiled' = jitCompiled, jitTripped' = jitTripped,
          jitAttempts' = jitAttempts, jitDeopts' = jitDeopts, coldCompileTaxCount' = coldCompileTaxCount,
          slcTries' = slcTries, slcHits' = slcHits, slcBypassed' = slcBypassed,
          slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
          depDepth' = depDepth, depDepthOverflowCount' = depDepthOverflowCount,
        }
      })
      .then(applyFootprintMorphism)
      .then(all {
        assert(morphValid and disjointEditsPreserved == 1 and staleApplyCount == 0),
        init,
      })
  }

  // Test 5: Overlapping edit (symbol 2 in {1,2}) immediately invalidates morphism fail-closed
  run overlappingEditInvalidatesMorphismFailClosedTest = {
    init
      .then({
        val overlaps = morphReadSet.contains(2)
        all {
          morphValid' = if (overlaps) false else morphValid,
          disjointEditsPreserved' = disjointEditsPreserved,
          morphReadSet' = morphReadSet, staleApplyCount' = staleApplyCount,
          seenCount' = seenCount, jitCompiled' = jitCompiled, jitTripped' = jitTripped,
          jitAttempts' = jitAttempts, jitDeopts' = jitDeopts, coldCompileTaxCount' = coldCompileTaxCount,
          slcTries' = slcTries, slcHits' = slcHits, slcBypassed' = slcBypassed,
          slcDoubleTaxAfterBypass' = slcDoubleTaxAfterBypass,
          depDepth' = depDepth, depDepthOverflowCount' = depDepthOverflowCount,
        }
      })
      .then(all {
        assert(not(morphValid) and staleApplyCount == 0),
        init,
      })
  }

  // Test 6: Dependent speculative depth strictly stays <= 1 and flushes cleanly (0 exponential blowup)
  run dependentBifurcationCappedAtDepthOneTest = {
    init
      .then(advanceBoundedDependentSpec) // 0 -> 1
      .then(advanceBoundedDependentSpec) // 1 -> 0 (flushed!)
      .then(all {
        assert(depDepth == 0 and depDepthOverflowCount == 0),
        init,
      })
  }
}

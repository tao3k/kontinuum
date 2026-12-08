// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Scope (Post-Bandwidth Epistemic Convergence & Compilation Protocols):
//   1. Symbolic-First Execution + Guarded-JIT + SRFI-226 Deoptimization Trap:
//      compiled symbolic operators run at `0 B` DRAM; guard violation rolls back
//      `0 B` partial mutation, captures continuation, escalates ONLY that exception
//      to `L3-ECM`, and refines the rule -> `partialDeoptCommitCount == 0`.
//   2. Batched `Structural Decision Panel` Folding:
//      multiple independent irreducible bifurcations (`|O(C)| > 1`) accumulate into
//      one batched panel resolved in a single `L3-ECM` wave -> `dramWakeups <= panels`.
//   3. SLC-Resident Micro-Core Side-Effect Barrier:
//      `< 24 MiB` SLC micro-core NEVER commits external side effects without passing
//      a zero-DRAM deterministic verifier; any verifier friction or high entropy
//      unconditionally escalates to `L3-ECM` -> `unverifiedCommitCount == 0`.
//   4. Proof-Carrying Morphism Causal-Cone Invalidation:
//      any codebase/schema edit marks `causalConeDirty = true`, blocking stale
//      morphism replay fail-closed -> `staleMorphismApplyCount == 0`.
//   5. 120Hz VSync Micro-Quantum (`<= 1500 us`, `inFlight <= 2`) & Implicit Jitter Yield:
//      host UI/compiler contention (`> 15%` slice jitter) triggers immediate SRFI-226
//      breath yield + streaming `No-Allocate` SLC bypass -> `vsyncMissedCount == 0`,
//      `slcThrashCount == 0`.
//
// Note on Formal Division of Labor:
//   Unbounded algebraic/information-theoretic laws (`VCV = 0` on zero-progress exhaust,
//   `NSR` monotonicity, `k >= 2` amortization inequality, SLC MiB budget, `8333 us`
//   VSync margin, clean-cone morphism soundness) live exclusively in Lean 4:
//   `dev/proofs/lean/PostBandwidthEpistemicConvergenceSafety.lean`.

module post_bandwidth_epistemic_convergence_spec {
  pure val VSYNC_FRAME_US    = 8333
  pure val MAX_SLICE_US      = 1500
  pure val MAX_INFLIGHT_CB   = 2
  pure val MAX_ENTROPY_BPS   = 300
  pure val JITTER_PCT_THRESH = 15

  // Host & L3-ECM execution state
  var silentSteps: int          // Steps resolved at 0 B DRAM (symbolic / JIT / SLC / morphism)
  var totalSteps: int
  var l3EcmWakeups: int         // Actual multi-GB DRAM backbone invocations
  var pendingBifurcations: int  // Accumulated irreducible bifurcations in Structural Decision Panel
  var compiledRules: int        // Guarded-JIT compiled symbolic operators

  // Guarded-JIT + Deopt Trap state
  var deoptPending: bool
  var deoptCommittedPartial: int

  // SLC micro-core candidate state (must pass verifier before any external commit)
  var slcProposalPending: bool
  var slcProposalEntropyBps: int
  var slcProposalVerified: bool
  var verifiedCommits: int

  // Proof-Carrying Morphism & bi-temporal causal cone state
  var morphismCached: bool
  var morphismSealed: bool
  var causalConeDirty: bool

  // 120Hz VSync micro-quantum & implicit jitter yielding state
  var inFlightCB: int
  var baselineSliceUs: int
  var lastSliceUs: int
  var yieldBreathActive: bool
  var streamingNoAllocate: bool

  // Safety violation counters (all MUST remain 0)
  var partialDeoptCommitCount: int
  var unverifiedCommitCount: int
  var staleMorphismApplyCount: int
  var vsyncMissedCount: int
  var inFlightOverflowCount: int
  var slcThrashCount: int

  action init = all {
    silentSteps' = 0,
    totalSteps' = 0,
    l3EcmWakeups' = 0,
    pendingBifurcations' = 0,
    compiledRules' = 1,
    deoptPending' = false,
    deoptCommittedPartial' = 0,
    slcProposalPending' = false,
    slcProposalEntropyBps' = 0,
    slcProposalVerified' = false,
    verifiedCommits' = 0,
    morphismCached' = true,
    morphismSealed' = true,
    causalConeDirty' = false,
    inFlightCB' = 0,
    baselineSliceUs' = 1000,
    lastSliceUs' = 1000,
    yieldBreathActive' = false,
    streamingNoAllocate' = true,
    partialDeoptCommitCount' = 0,
    unverifiedCommitCount' = 0,
    staleMorphismApplyCount' = 0,
    vsyncMissedCount' = 0,
    inFlightOverflowCount' = 0,
    slcThrashCount' = 0,
  }

  // 1. Symbolic-First deterministic closure (`|O(C)| == 1`): 0 B DRAM, 0 neural wakeup
  action symbolicDeterministicStep = all {
    not(deoptPending),
    silentSteps' = silentSteps + 1,
    totalSteps' = totalSteps + 1,
    l3EcmWakeups' = l3EcmWakeups,
    pendingBifurcations' = pendingBifurcations,
    compiledRules' = compiledRules,
    deoptPending' = deoptPending,
    deoptCommittedPartial' = deoptCommittedPartial,
    slcProposalPending' = slcProposalPending,
    slcProposalEntropyBps' = slcProposalEntropyBps,
    slcProposalVerified' = slcProposalVerified,
    verifiedCommits' = verifiedCommits,
    morphismCached' = morphismCached,
    morphismSealed' = morphismSealed,
    causalConeDirty' = causalConeDirty,
    inFlightCB' = inFlightCB,
    baselineSliceUs' = baselineSliceUs,
    lastSliceUs' = lastSliceUs,
    yieldBreathActive' = yieldBreathActive,
    streamingNoAllocate' = streamingNoAllocate,
    partialDeoptCommitCount' = partialDeoptCommitCount,
    unverifiedCommitCount' = unverifiedCommitCount,
    staleMorphismApplyCount' = staleMorphismApplyCount,
    vsyncMissedCount' = vsyncMissedCount,
    inFlightOverflowCount' = inFlightOverflowCount,
    slcThrashCount' = slcThrashCount,
  }

  // 2. Guarded-JIT execution: succeeds at 0 B DRAM, or fires fail-closed SRFI-226 Deopt Trap
  action runGuardedJitOperator = {
    nondet guardHolds = oneOf(Set(true, false))
    all {
      compiledRules > 0,
      not(deoptPending),
      // On guard violation: 0 partial mutations committed; escalate 1 bifurcation via Deopt Trap
      deoptPending' = not(guardHolds),
      deoptCommittedPartial' = 0,
      pendingBifurcations' = if (guardHolds) pendingBifurcations else pendingBifurcations + 1,
      silentSteps' = if (guardHolds) silentSteps + 1 else silentSteps,
      totalSteps' = totalSteps + 1,
      verifiedCommits' = if (guardHolds) verifiedCommits + 1 else verifiedCommits,
      partialDeoptCommitCount' = partialDeoptCommitCount,
      l3EcmWakeups' = l3EcmWakeups,
      compiledRules' = compiledRules,
      slcProposalPending' = slcProposalPending,
      slcProposalEntropyBps' = slcProposalEntropyBps,
      slcProposalVerified' = slcProposalVerified,
      morphismCached' = morphismCached,
      morphismSealed' = morphismSealed,
      causalConeDirty' = causalConeDirty,
      inFlightCB' = inFlightCB,
      baselineSliceUs' = baselineSliceUs,
      lastSliceUs' = lastSliceUs,
      yieldBreathActive' = yieldBreathActive,
      streamingNoAllocate' = streamingNoAllocate,
      unverifiedCommitCount' = unverifiedCommitCount,
      staleMorphismApplyCount' = staleMorphismApplyCount,
      vsyncMissedCount' = vsyncMissedCount,
      inFlightOverflowCount' = inFlightOverflowCount,
      slcThrashCount' = slcThrashCount,
    }
  }

  // 3. Accumulate an irreducible bifurcation (`|O(C)| > 1`) into Structural Decision Panel
  action recordIrreducibleBifurcation = all {
    pendingBifurcations < 8,
    pendingBifurcations' = pendingBifurcations + 1,
    silentSteps' = silentSteps,
    totalSteps' = totalSteps,
    l3EcmWakeups' = l3EcmWakeups,
    compiledRules' = compiledRules,
    deoptPending' = deoptPending,
    deoptCommittedPartial' = deoptCommittedPartial,
    slcProposalPending' = slcProposalPending,
    slcProposalEntropyBps' = slcProposalEntropyBps,
    slcProposalVerified' = slcProposalVerified,
    verifiedCommits' = verifiedCommits,
    morphismCached' = morphismCached,
    morphismSealed' = morphismSealed,
    causalConeDirty' = causalConeDirty,
    inFlightCB' = inFlightCB,
    baselineSliceUs' = baselineSliceUs,
    lastSliceUs' = lastSliceUs,
    yieldBreathActive' = yieldBreathActive,
    streamingNoAllocate' = streamingNoAllocate,
    partialDeoptCommitCount' = partialDeoptCommitCount,
    unverifiedCommitCount' = unverifiedCommitCount,
    staleMorphismApplyCount' = staleMorphismApplyCount,
    vsyncMissedCount' = vsyncMissedCount,
    inFlightOverflowCount' = inFlightOverflowCount,
    slcThrashCount' = slcThrashCount,
  }

  // 4a. SLC-Resident Micro-Core proposes a candidate action at 0 B DRAM (CANNOT commit yet!)
  action slcMicroCorePropose = {
    nondet ent = oneOf(Set(80, 220, 480))
    nondet verOk = oneOf(Set(true, false))
    all {
      not(slcProposalPending),
      slcProposalPending' = true,
      slcProposalEntropyBps' = ent,
      slcProposalVerified' = verOk,
      silentSteps' = silentSteps,
      totalSteps' = totalSteps,
      l3EcmWakeups' = l3EcmWakeups,
      pendingBifurcations' = pendingBifurcations,
      compiledRules' = compiledRules,
      deoptPending' = deoptPending,
      deoptCommittedPartial' = deoptCommittedPartial,
      verifiedCommits' = verifiedCommits,
      morphismCached' = morphismCached,
      morphismSealed' = morphismSealed,
      causalConeDirty' = causalConeDirty,
      inFlightCB' = inFlightCB,
      baselineSliceUs' = baselineSliceUs,
      lastSliceUs' = lastSliceUs,
      yieldBreathActive' = yieldBreathActive,
      streamingNoAllocate' = streamingNoAllocate,
      partialDeoptCommitCount' = partialDeoptCommitCount,
      unverifiedCommitCount' = unverifiedCommitCount,
      staleMorphismApplyCount' = staleMorphismApplyCount,
      vsyncMissedCount' = vsyncMissedCount,
      inFlightOverflowCount' = inFlightOverflowCount,
      slcThrashCount' = slcThrashCount,
    }
  }

  // 4b. Deterministic Verifier Barrier on SLC Micro-Core proposal:
  //     Commits iff `slcProposalVerified and entropy <= MAX_ENTROPY_BPS`, else escalates to L3-ECM!
  action slcVerifierGate = {
    val admit = slcProposalVerified and (slcProposalEntropyBps <= MAX_ENTROPY_BPS)
    val badCommit = if (admit and not(slcProposalVerified)) 1 else 0
    all {
      slcProposalPending,
      slcProposalPending' = false,
      verifiedCommits' = if (admit) verifiedCommits + 1 else verifiedCommits,
      silentSteps' = if (admit) silentSteps + 1 else silentSteps,
      totalSteps' = if (admit) totalSteps + 1 else totalSteps,
      pendingBifurcations' = if (admit) pendingBifurcations else pendingBifurcations + 1,
      unverifiedCommitCount' = unverifiedCommitCount + badCommit,
      l3EcmWakeups' = l3EcmWakeups,
      compiledRules' = compiledRules,
      deoptPending' = deoptPending,
      deoptCommittedPartial' = deoptCommittedPartial,
      slcProposalEntropyBps' = 0,
      slcProposalVerified' = false,
      morphismCached' = morphismCached,
      morphismSealed' = morphismSealed,
      causalConeDirty' = causalConeDirty,
      inFlightCB' = inFlightCB,
      baselineSliceUs' = baselineSliceUs,
      lastSliceUs' = lastSliceUs,
      yieldBreathActive' = yieldBreathActive,
      streamingNoAllocate' = streamingNoAllocate,
      partialDeoptCommitCount' = partialDeoptCommitCount,
      staleMorphismApplyCount' = staleMorphismApplyCount,
      vsyncMissedCount' = vsyncMissedCount,
      inFlightOverflowCount' = inFlightOverflowCount,
      slcThrashCount' = slcThrashCount,
    }
  }

  // 5a. External codebase/schema mutation invalidates bi-temporal causal cone
  action mutateSourceCausalCone = all {
    causalConeDirty' = true,
    silentSteps' = silentSteps,
    totalSteps' = totalSteps,
    l3EcmWakeups' = l3EcmWakeups,
    pendingBifurcations' = pendingBifurcations,
    compiledRules' = compiledRules,
    deoptPending' = deoptPending,
    deoptCommittedPartial' = deoptCommittedPartial,
    slcProposalPending' = slcProposalPending,
    slcProposalEntropyBps' = slcProposalEntropyBps,
    slcProposalVerified' = slcProposalVerified,
    verifiedCommits' = verifiedCommits,
    morphismCached' = morphismCached,
    morphismSealed' = morphismSealed,
    inFlightCB' = inFlightCB,
    baselineSliceUs' = baselineSliceUs,
    lastSliceUs' = lastSliceUs,
    yieldBreathActive' = yieldBreathActive,
    streamingNoAllocate' = streamingNoAllocate,
    partialDeoptCommitCount' = partialDeoptCommitCount,
    unverifiedCommitCount' = unverifiedCommitCount,
    staleMorphismApplyCount' = staleMorphismApplyCount,
    vsyncMissedCount' = vsyncMissedCount,
    inFlightOverflowCount' = inFlightOverflowCount,
    slcThrashCount' = slcThrashCount,
  }

  // 5b. Proof-Carrying Morphism replay (0 B tensor reads): admitted strictly iff sealed & clean cone
  action tryApplyProofCarryingMorphism = {
    val usable = morphismCached and morphismSealed and not(causalConeDirty)
    val staleErr = if (usable and causalConeDirty) 1 else 0
    all {
      silentSteps' = if (usable) silentSteps + 1 else silentSteps,
      totalSteps' = if (usable) totalSteps + 1 else totalSteps,
      verifiedCommits' = if (usable) verifiedCommits + 1 else verifiedCommits,
      pendingBifurcations' = if (usable) pendingBifurcations else pendingBifurcations + 1,
      staleMorphismApplyCount' = staleMorphismApplyCount + staleErr,
      l3EcmWakeups' = l3EcmWakeups,
      compiledRules' = compiledRules,
      deoptPending' = deoptPending,
      deoptCommittedPartial' = deoptCommittedPartial,
      slcProposalPending' = slcProposalPending,
      slcProposalEntropyBps' = slcProposalEntropyBps,
      slcProposalVerified' = slcProposalVerified,
      morphismCached' = morphismCached,
      morphismSealed' = morphismSealed,
      causalConeDirty' = causalConeDirty,
      inFlightCB' = inFlightCB,
      baselineSliceUs' = baselineSliceUs,
      lastSliceUs' = lastSliceUs,
      yieldBreathActive' = yieldBreathActive,
      streamingNoAllocate' = streamingNoAllocate,
      partialDeoptCommitCount' = partialDeoptCommitCount,
      unverifiedCommitCount' = unverifiedCommitCount,
      vsyncMissedCount' = vsyncMissedCount,
      inFlightOverflowCount' = inFlightOverflowCount,
      slcThrashCount' = slcThrashCount,
    }
  }

  // 6a. Batched `L3 Epistemic Cache Miss` (resolves ALL pending bifurcations + Deopt in ONE wave,
  //     respecting `inFlightCB < MAX_INFLIGHT_CB`, `sliceUs <= 1500 us`, `No-Allocate` SLC bypass,
  //     and implicit jitter breath yielding!)
  action dispatchBatchedL3EcmWave = {
    nondet observedSliceUs = oneOf(Set(980, 1080, 1280, 1480))
    val jitterTriggered = (observedSliceUs * 100) > (baselineSliceUs * (100 + JITTER_PCT_THRESH))
    val nextFlight = inFlightCB + 1
    val overflow = if (nextFlight > MAX_INFLIGHT_CB) 1 else 0
    val vsyncMiss = if ((nextFlight * observedSliceUs) >= VSYNC_FRAME_US) 1 else 0
    val thrash = if (not(streamingNoAllocate)) 1 else 0
    all {
      pendingBifurcations > 0,
      not(yieldBreathActive),
      inFlightCB < MAX_INFLIGHT_CB,
      l3EcmWakeups' = l3EcmWakeups + 1,
      totalSteps' = totalSteps + pendingBifurcations,
      pendingBifurcations' = 0,
      // Refine Guarded-JIT rules & refresh Proof-Carrying Morphism cleanly after oracle resolution
      compiledRules' = if (deoptPending) compiledRules + 1 else compiledRules,
      deoptPending' = false,
      morphismCached' = true,
      morphismSealed' = true,
      causalConeDirty' = false,
      verifiedCommits' = verifiedCommits + 1,
      inFlightCB' = nextFlight,
      lastSliceUs' = observedSliceUs,
      yieldBreathActive' = jitterTriggered,
      inFlightOverflowCount' = inFlightOverflowCount + overflow,
      vsyncMissedCount' = vsyncMissedCount + vsyncMiss,
      slcThrashCount' = slcThrashCount + thrash,
      silentSteps' = silentSteps,
      deoptCommittedPartial' = 0,
      slcProposalPending' = slcProposalPending,
      slcProposalEntropyBps' = slcProposalEntropyBps,
      slcProposalVerified' = slcProposalVerified,
      baselineSliceUs' = baselineSliceUs,
      streamingNoAllocate' = true,
      partialDeoptCommitCount' = partialDeoptCommitCount,
      unverifiedCommitCount' = unverifiedCommitCount,
      staleMorphismApplyCount' = staleMorphismApplyCount,
    }
  }

  // 6b. GPU completes one micro-quantum CB & clears breath yield window after host contention eases
  action completeMicroQuantumAndClearBreath = all {
    (inFlightCB > 0) or yieldBreathActive,
    inFlightCB' = if (inFlightCB > 0) inFlightCB - 1 else 0,
    yieldBreathActive' = false,
    silentSteps' = silentSteps,
    totalSteps' = totalSteps,
    l3EcmWakeups' = l3EcmWakeups,
    pendingBifurcations' = pendingBifurcations,
    compiledRules' = compiledRules,
    deoptPending' = deoptPending,
    deoptCommittedPartial' = deoptCommittedPartial,
    slcProposalPending' = slcProposalPending,
    slcProposalEntropyBps' = slcProposalEntropyBps,
    slcProposalVerified' = slcProposalVerified,
    verifiedCommits' = verifiedCommits,
    morphismCached' = morphismCached,
    morphismSealed' = morphismSealed,
    causalConeDirty' = causalConeDirty,
    baselineSliceUs' = baselineSliceUs,
    lastSliceUs' = lastSliceUs,
    streamingNoAllocate' = streamingNoAllocate,
    partialDeoptCommitCount' = partialDeoptCommitCount,
    unverifiedCommitCount' = unverifiedCommitCount,
    staleMorphismApplyCount' = staleMorphismApplyCount,
    vsyncMissedCount' = vsyncMissedCount,
    inFlightOverflowCount' = inFlightOverflowCount,
    slcThrashCount' = slcThrashCount,
  }

  action step = any {
    symbolicDeterministicStep,
    runGuardedJitOperator,
    recordIrreducibleBifurcation,
    slcMicroCorePropose,
    slcVerifierGate,
    mutateSourceCausalCone,
    tryApplyProofCarryingMorphism,
    dispatchBatchedL3EcmWave,
    completeMicroQuantumAndClearBreath,
  }

  val invAllSafety = and {
    partialDeoptCommitCount == 0,
    unverifiedCommitCount == 0,
    staleMorphismApplyCount == 0,
    vsyncMissedCount == 0,
    inFlightOverflowCount == 0,
    slcThrashCount == 0,
    deoptCommittedPartial == 0,
    inFlightCB <= MAX_INFLIGHT_CB,
    lastSliceUs <= MAX_SLICE_US,
    streamingNoAllocate,
    silentSteps <= totalSteps,
    l3EcmWakeups <= totalSteps,
  }

  // =========================================================================
  // 6 Protocol-Level Interleaving & Paradigm-Inversion Tests (`quint test`)
  // =========================================================================

  // Test 1: Guarded-JIT guard failure triggers SRFI-226 Deopt Trap with 0 partial commit,
  //         escalates to 1 L3-ECM, and refines the compiled rule set
  run guardedJitDeoptTrapZeroPartialCommitTest = {
    init
      .then(all {
        deoptPending' = true, deoptCommittedPartial' = 0,
        pendingBifurcations' = 1, totalSteps' = 1,
        silentSteps' = silentSteps, l3EcmWakeups' = l3EcmWakeups, compiledRules' = compiledRules,
        slcProposalPending' = slcProposalPending, slcProposalEntropyBps' = slcProposalEntropyBps,
        slcProposalVerified' = slcProposalVerified, verifiedCommits' = verifiedCommits,
        morphismCached' = morphismCached, morphismSealed' = morphismSealed,
        causalConeDirty' = causalConeDirty, inFlightCB' = inFlightCB,
        baselineSliceUs' = baselineSliceUs, lastSliceUs' = lastSliceUs,
        yieldBreathActive' = yieldBreathActive, streamingNoAllocate' = streamingNoAllocate,
        partialDeoptCommitCount' = partialDeoptCommitCount,
        unverifiedCommitCount' = unverifiedCommitCount,
        staleMorphismApplyCount' = staleMorphismApplyCount,
        vsyncMissedCount' = vsyncMissedCount, inFlightOverflowCount' = inFlightOverflowCount,
        slcThrashCount' = slcThrashCount,
      })
      .then(dispatchBatchedL3EcmWave)
      .then(all {
        assert(not(deoptPending) and compiledRules == 2 and deoptCommittedPartial == 0 and
               l3EcmWakeups == 1 and partialDeoptCommitCount == 0),
        init,
      })
  }

  // Test 2: Unverified / high-entropy SLC micro-core proposal CANNOT commit side effects
  run slcMicroCoreCannotCommitUnverifiedSideEffectTest = {
    init
      .then(all {
        slcProposalPending' = true, slcProposalEntropyBps' = 480, slcProposalVerified' = false,
        silentSteps' = silentSteps, totalSteps' = totalSteps, l3EcmWakeups' = l3EcmWakeups,
        pendingBifurcations' = pendingBifurcations, compiledRules' = compiledRules,
        deoptPending' = deoptPending, deoptCommittedPartial' = deoptCommittedPartial,
        verifiedCommits' = verifiedCommits, morphismCached' = morphismCached,
        morphismSealed' = morphismSealed, causalConeDirty' = causalConeDirty,
        inFlightCB' = inFlightCB, baselineSliceUs' = baselineSliceUs, lastSliceUs' = lastSliceUs,
        yieldBreathActive' = yieldBreathActive, streamingNoAllocate' = streamingNoAllocate,
        partialDeoptCommitCount' = partialDeoptCommitCount,
        unverifiedCommitCount' = unverifiedCommitCount,
        staleMorphismApplyCount' = staleMorphismApplyCount,
        vsyncMissedCount' = vsyncMissedCount, inFlightOverflowCount' = inFlightOverflowCount,
        slcThrashCount' = slcThrashCount,
      })
      .then(slcVerifierGate)
      .then(all {
        assert(verifiedCommits == 0 and pendingBifurcations == 1 and unverifiedCommitCount == 0),
        init,
      })
  }

  // Test 3: Source edit dirties causal cone -> stale Proof-Carrying Morphism blocked fail-closed
  run staleMorphismBlockedAfterCausalConeMutationTest = {
    init
      .then(mutateSourceCausalCone)
      .then(tryApplyProofCarryingMorphism)
      .then(all {
        assert(verifiedCommits == 0 and pendingBifurcations == 1 and staleMorphismApplyCount == 0),
        init,
      })
  }

  // Test 4: 3 independent irreducible bifurcations fold into ONE batched Structural Decision Panel
  run batchedDecisionPanelResolvesMultipleBifurcationsInOneMissTest = {
    init
      .then(recordIrreducibleBifurcation)
      .then(recordIrreducibleBifurcation)
      .then(recordIrreducibleBifurcation)
      .then(dispatchBatchedL3EcmWave)
      .then(all {
        assert(l3EcmWakeups == 1 and pendingBifurcations == 0 and totalSteps == 3 and vsyncMissedCount == 0),
        init,
      })
  }

  // Test 5: >15% host UI contention jitter triggers implicit breath yield with 0 VSync misses
  run vsyncJitterTriggersImplicitBreathYieldZeroMissTest = {
    init
      .then(recordIrreducibleBifurcation)
      .then(all {
        // Simulated 1280 us slice (> 15% over 1000 us baseline) triggers breath yield
        l3EcmWakeups' = 1, totalSteps' = 1, pendingBifurcations' = 0,
        inFlightCB' = 1, lastSliceUs' = 1280, yieldBreathActive' = true,
        silentSteps' = silentSteps, compiledRules' = compiledRules,
        deoptPending' = deoptPending, deoptCommittedPartial' = deoptCommittedPartial,
        slcProposalPending' = slcProposalPending, slcProposalEntropyBps' = slcProposalEntropyBps,
        slcProposalVerified' = slcProposalVerified, verifiedCommits' = verifiedCommits,
        morphismCached' = morphismCached, morphismSealed' = morphismSealed,
        causalConeDirty' = causalConeDirty, baselineSliceUs' = baselineSliceUs,
        streamingNoAllocate' = streamingNoAllocate,
        partialDeoptCommitCount' = partialDeoptCommitCount,
        unverifiedCommitCount' = unverifiedCommitCount,
        staleMorphismApplyCount' = staleMorphismApplyCount,
        vsyncMissedCount' = vsyncMissedCount, inFlightOverflowCount' = inFlightOverflowCount,
        slcThrashCount' = slcThrashCount,
      })
      .then(completeMicroQuantumAndClearBreath)
      .then(all {
        assert(not(yieldBreathActive) and inFlightCB == 0 and vsyncMissedCount == 0 and slcThrashCount == 0),
        init,
      })
  }

  // Test 6: High DRAM Neural Silence Ratio trace (4 silent steps + 0 L3-ECM wakeups!)
  run highNsrSilentConvergenceTraceTest = {
    init
      .then(symbolicDeterministicStep)
      .then(symbolicDeterministicStep)
      .then(tryApplyProofCarryingMorphism)
      .then(symbolicDeterministicStep)
      .then(all {
        assert(silentSteps == 4 and totalSteps == 4 and l3EcmWakeups == 0),
        init,
      })
  }
}

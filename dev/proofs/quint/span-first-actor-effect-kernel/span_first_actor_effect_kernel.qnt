// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal State-Machine Specification for the Entropy-Driven Span-First
// Pure-Scheme Actor-Effect Continuation Serving Kernel.
//
// Models:
//   - Plane-1 CLOS-MOP Regime Classification (coding_edit, tool_call,
//     open_reasoning, cold_novelty)
//   - Blue-R1 Cold-Novelty Zero-Cascade-Tax Bypass (0 R0/R1/R2 probes)
//   - Compile-Time Certified Algebraic Effects (0-capture tail-resumptive
//     emit/resolve/entropy/lease, 0-capture abort-only, linear one-shot
//     await-gpu-wave, multi-shot COW fork-actor with nursery zero-orphan join)
//   - 4D Conserved Std.Lease Ledger (umaMib, vsyncUs, thermalMw, slots)
//   - Exact-Once Terminal SSE DONE Closure under normal stop, R0 hit,
//     pressure abort, and client cancellation.

module span_first_actor_effect_kernel {
  pure val TOTAL_UMA: int = 16384
  pure val TOTAL_VSYNC: int = 8333
  pure val TOTAL_THERMAL: int = 35000
  pure val TOTAL_SLOTS: int = 16
  pure val MAX_TOKENS: int = 32

  var phase: str            // "idle" | "active" | "suspended_wave" | "forked" | "closed"
  var regime: str           // "coding_edit" | "tool_call" | "open_reasoning" | "cold_novelty"
  var recurrentModel: bool
  var syncCap: int
  var syncPending: int
  var totalTokens: int
  var rZeroTokens: int
  var rOneTokens: int
  var rTwoAccepted: int
  var rThreeTokens: int
  var gpuWaves: int
  var rZeroProbes: int
  var rOneProbes: int
  var rTwoDrafts: int
  var tailEffectCalls: int
  var tailEffectCaptures: int
  var contState: str        // "none" | "pending" | "resumed" | "aborted"
  var activeChildren: int
  var doneCount: int
  var finishReason: str

  // 4D Conserved Std.Lease Ledger
  var freeUma: int
  var freeVsync: int
  var freeThermal: int
  var freeSlots: int
  var leasedUma: int
  var leasedVsync: int
  var leasedThermal: int
  var leasedSlots: int

  // Active held wave lease
  var heldUma: int
  var heldVsync: int
  var heldThermal: int
  var heldSlots: int

  pure def isCold(reg: str): bool = reg == "cold_novelty"

  action init = all {
    phase' = "idle",
    regime' = "coding_edit",
    recurrentModel' = false,
    syncCap' = 32,
    syncPending' = 0,
    totalTokens' = 0,
    rZeroTokens' = 0,
    rOneTokens' = 0,
    rTwoAccepted' = 0,
    rThreeTokens' = 0,
    gpuWaves' = 0,
    rZeroProbes' = 0,
    rOneProbes' = 0,
    rTwoDrafts' = 0,
    tailEffectCalls' = 0,
    tailEffectCaptures' = 0,
    contState' = "none",
    activeChildren' = 0,
    doneCount' = 0,
    finishReason' = "none",
    freeUma' = TOTAL_UMA,
    freeVsync' = TOTAL_VSYNC,
    freeThermal' = TOTAL_THERMAL,
    freeSlots' = TOTAL_SLOTS,
    leasedUma' = 0,
    leasedVsync' = 0,
    leasedThermal' = 0,
    leasedSlots' = 0,
    heldUma' = 0,
    heldVsync' = 0,
    heldThermal' = 0,
    heldSlots' = 0,
  }

  action spawnTurn(reg: str, rec: bool): bool = all {
    phase == "idle",
    Set("coding_edit", "tool_call", "open_reasoning", "cold_novelty").contains(reg),
    phase' = "active",
    regime' = reg,
    recurrentModel' = rec,
    syncCap' = if (rec) 4 else 16,
    syncPending' = 0,
    totalTokens' = 0,
    rZeroTokens' = 0,
    rOneTokens' = 0,
    rTwoAccepted' = 0,
    rThreeTokens' = 0,
    gpuWaves' = 0,
    rZeroProbes' = 0,
    rOneProbes' = 0,
    rTwoDrafts' = 0,
    tailEffectCalls' = 0,
    tailEffectCaptures' = 0,
    contState' = "none",
    activeChildren' = 0,
    doneCount' = 0,
    finishReason' = "none",
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
    heldUma' = 0,
    heldVsync' = 0,
    heldThermal' = 0,
    heldSlots' = 0,
  }

  // R0 Sub-Turn Causal Cone Short-Circuit (0 GPU waves, forbidden on cold_novelty)
  action rZeroShortCircuit(estToks: int): bool = all {
    phase == "active",
    not(isCold(regime)),
    totalTokens == 0,
    estToks >= 1,
    estToks <= MAX_TOKENS,
    phase' = "closed",
    regime' = regime,
    recurrentModel' = recurrentModel,
    syncCap' = syncCap,
    syncPending' = 0,
    totalTokens' = estToks,
    rZeroTokens' = estToks,
    rOneTokens' = rOneTokens,
    rTwoAccepted' = rTwoAccepted,
    rThreeTokens' = rThreeTokens,
    gpuWaves' = gpuWaves,
    rZeroProbes' = rZeroProbes + 1,
    rOneProbes' = rOneProbes,
    rTwoDrafts' = rTwoDrafts,
    tailEffectCalls' = tailEffectCalls + 2,
    tailEffectCaptures' = tailEffectCaptures,
    contState' = "none",
    activeChildren' = 0,
    doneCount' = 1,
    finishReason' = "stop",
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
    heldUma' = 0,
    heldVsync' = 0,
    heldThermal' = 0,
    heldSlots' = 0,
  }

  // R1 Deterministic Forced Span (|O(C)| = 1, 0 GPU, 0 capture tail-resumptive)
  action rOneForcedSpan(k: int): bool = all {
    phase == "active",
    not(isCold(regime)),
    k >= 1,
    totalTokens + k <= MAX_TOKENS,
    syncPending + k <= syncCap,
    phase' = "active",
    regime' = regime,
    recurrentModel' = recurrentModel,
    syncCap' = syncCap,
    syncPending' = syncPending + k,
    totalTokens' = totalTokens + k,
    rZeroTokens' = rZeroTokens,
    rOneTokens' = rOneTokens + k,
    rTwoAccepted' = rTwoAccepted,
    rThreeTokens' = rThreeTokens,
    gpuWaves' = gpuWaves,
    rZeroProbes' = rZeroProbes,
    rOneProbes' = rOneProbes + 1,
    rTwoDrafts' = rTwoDrafts,
    tailEffectCalls' = tailEffectCalls + 2,
    tailEffectCaptures' = tailEffectCaptures,
    contState' = contState,
    activeChildren' = activeChildren,
    doneCount' = doneCount,
    finishReason' = finishReason,
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
    heldUma' = heldUma,
    heldVsync' = heldVsync,
    heldThermal' = heldThermal,
    heldSlots' = heldSlots,
  }

  // Acquire 4D conserved lease and suspend one-shot continuation onto GPU wave
  action suspendForGpuWave(reqUma: int, reqVsync: int, reqTherm: int, reqSlots: int): bool = all {
    phase == "active",
    totalTokens < MAX_TOKENS,
    reqUma >= 1, reqUma <= freeUma,
    reqVsync >= 1, reqVsync <= 1500, reqVsync <= freeVsync,
    reqTherm >= 1, reqTherm <= freeThermal,
    reqSlots >= 1, reqSlots <= freeSlots,
    phase' = "suspended_wave",
    regime' = regime,
    recurrentModel' = recurrentModel,
    syncCap' = syncCap,
    syncPending' = syncPending,
    totalTokens' = totalTokens,
    rZeroTokens' = rZeroTokens,
    rOneTokens' = rOneTokens,
    rTwoAccepted' = rTwoAccepted,
    rThreeTokens' = rThreeTokens,
    gpuWaves' = gpuWaves,
    rZeroProbes' = rZeroProbes,
    rOneProbes' = rOneProbes,
    rTwoDrafts' = if (isCold(regime)) rTwoDrafts else rTwoDrafts + 1,
    tailEffectCalls' = tailEffectCalls + 2,
    tailEffectCaptures' = tailEffectCaptures,
    contState' = "pending",
    activeChildren' = activeChildren,
    doneCount' = doneCount,
    finishReason' = finishReason,
    freeUma' = freeUma - reqUma,
    freeVsync' = freeVsync - reqVsync,
    freeThermal' = freeThermal - reqTherm,
    freeSlots' = freeSlots - reqSlots,
    leasedUma' = leasedUma + reqUma,
    leasedVsync' = leasedVsync + reqVsync,
    leasedThermal' = leasedThermal + reqTherm,
    leasedSlots' = leasedSlots + reqSlots,
    heldUma' = reqUma,
    heldVsync' = reqVsync,
    heldThermal' = reqTherm,
    heldSlots' = reqSlots,
  }

  // Resume one-shot continuation exact-once after GPU wave & release 4D lease
  action resumeFromGpuWave(accDraft: int, hitEos: bool): bool = {
    val effAcc = if (isCold(regime)) 0 else accDraft
    val neuralEmit = if (hitEos) 0 else 1
    val stepToks = effAcc + neuralEmit
    all {
      phase == "suspended_wave",
      contState == "pending",
      effAcc >= 0,
      stepToks >= 0,
      totalTokens + stepToks <= MAX_TOKENS,
      // Either at least 1 token emitted, or hit EOS
      (stepToks >= 1 or hitEos),
      phase' = if (hitEos or totalTokens + stepToks >= MAX_TOKENS) "closed" else "active",
      regime' = regime,
      recurrentModel' = recurrentModel,
      syncCap' = syncCap,
      syncPending' = 0,
      totalTokens' = totalTokens + stepToks,
      rZeroTokens' = rZeroTokens,
      rOneTokens' = rOneTokens,
      rTwoAccepted' = rTwoAccepted + effAcc,
      rThreeTokens' = rThreeTokens + neuralEmit,
      gpuWaves' = gpuWaves + 1,
      rZeroProbes' = rZeroProbes,
      rOneProbes' = rOneProbes,
      rTwoDrafts' = rTwoDrafts,
      tailEffectCalls' = tailEffectCalls + 1,
      tailEffectCaptures' = tailEffectCaptures,
      contState' = "resumed",
      activeChildren' = 0,
      doneCount' = if (hitEos or totalTokens + stepToks >= MAX_TOKENS) 1 else 0,
      finishReason' = if (hitEos) "stop" else if (totalTokens + stepToks >= MAX_TOKENS) "length" else "none",
      freeUma' = freeUma + heldUma,
      freeVsync' = freeVsync + heldVsync,
      freeThermal' = freeThermal + heldThermal,
      freeSlots' = freeSlots + heldSlots,
      leasedUma' = leasedUma - heldUma,
      leasedVsync' = leasedVsync - heldVsync,
      leasedThermal' = leasedThermal - heldThermal,
      leasedSlots' = leasedSlots - heldSlots,
      heldUma' = 0,
      heldVsync' = 0,
      heldThermal' = 0,
      heldSlots' = 0,
    }
  }

  // Supervised :std/actor nursery fork & CAS winner join (0 orphan children)
  action forkActorBranches(k: int): bool = all {
    phase == "active",
    k >= 2, k <= 4,
    activeChildren == 0,
    phase' = "forked",
    regime' = regime,
    recurrentModel' = recurrentModel,
    syncCap' = syncCap,
    syncPending' = syncPending,
    totalTokens' = totalTokens,
    rZeroTokens' = rZeroTokens,
    rOneTokens' = rOneTokens,
    rTwoAccepted' = rTwoAccepted,
    rThreeTokens' = rThreeTokens,
    gpuWaves' = gpuWaves,
    rZeroProbes' = rZeroProbes,
    rOneProbes' = rOneProbes,
    rTwoDrafts' = rTwoDrafts,
    tailEffectCalls' = tailEffectCalls,
    tailEffectCaptures' = tailEffectCaptures,
    contState' = "pending",
    activeChildren' = k,
    doneCount' = doneCount,
    finishReason' = finishReason,
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
    heldUma' = heldUma,
    heldVsync' = heldVsync,
    heldThermal' = heldThermal,
    heldSlots' = heldSlots,
  }

  action joinForkedActors: bool = all {
    phase == "forked",
    activeChildren >= 2,
    phase' = "active",
    regime' = regime,
    recurrentModel' = recurrentModel,
    syncCap' = syncCap,
    syncPending' = syncPending,
    totalTokens' = totalTokens,
    rZeroTokens' = rZeroTokens,
    rOneTokens' = rOneTokens,
    rTwoAccepted' = rTwoAccepted,
    rThreeTokens' = rThreeTokens,
    gpuWaves' = gpuWaves,
    rZeroProbes' = rZeroProbes,
    rOneProbes' = rOneProbes,
    rTwoDrafts' = rTwoDrafts,
    tailEffectCalls' = tailEffectCalls,
    tailEffectCaptures' = tailEffectCaptures,
    contState' = "resumed",
    activeChildren' = 0,
    doneCount' = doneCount,
    finishReason' = finishReason,
    freeUma' = freeUma,
    freeVsync' = freeVsync,
    freeThermal' = freeThermal,
    freeSlots' = freeSlots,
    leasedUma' = leasedUma,
    leasedVsync' = leasedVsync,
    leasedThermal' = leasedThermal,
    leasedSlots' = leasedSlots,
    heldUma' = heldUma,
    heldVsync' = heldVsync,
    heldThermal' = heldThermal,
    heldSlots' = heldSlots,
  }

  // Fail-closed abort (pressure / client cancel): releases held 4D lease, prunes children, emits DONE once
  action abortTurn(abortReason: str): bool = all {
    Set("active", "suspended_wave", "forked").contains(phase),
    Set("pressure_abort", "client_disconnect").contains(abortReason),
    phase' = "closed",
    regime' = regime,
    recurrentModel' = recurrentModel,
    syncCap' = syncCap,
    syncPending' = 0,
    totalTokens' = totalTokens,
    rZeroTokens' = rZeroTokens,
    rOneTokens' = rOneTokens,
    rTwoAccepted' = rTwoAccepted,
    rThreeTokens' = rThreeTokens,
    gpuWaves' = gpuWaves,
    rZeroProbes' = rZeroProbes,
    rOneProbes' = rOneProbes,
    rTwoDrafts' = rTwoDrafts,
    tailEffectCalls' = tailEffectCalls,
    tailEffectCaptures' = tailEffectCaptures,
    contState' = if (contState == "pending") "aborted" else contState,
    activeChildren' = 0,
    doneCount' = 1,
    finishReason' = abortReason,
    freeUma' = freeUma + heldUma,
    freeVsync' = freeVsync + heldVsync,
    freeThermal' = freeThermal + heldThermal,
    freeSlots' = freeSlots + heldSlots,
    leasedUma' = leasedUma - heldUma,
    leasedVsync' = leasedVsync - heldVsync,
    leasedThermal' = leasedThermal - heldThermal,
    leasedSlots' = leasedSlots - heldSlots,
    heldUma' = 0,
    heldVsync' = 0,
    heldThermal' = 0,
    heldSlots' = 0,
  }

  action step = any {
    nondet reg = oneOf(Set("coding_edit", "tool_call", "open_reasoning", "cold_novelty"))
    nondet rec = oneOf(Set(true, false))
    spawnTurn(reg, rec),
    nondet est = oneOf(Set(4, 8, 16))
    rZeroShortCircuit(est),
    nondet k = oneOf(Set(1, 2, 4))
    rOneForcedSpan(k),
    suspendForGpuWave(64, 1200, 2500, 1),
    nondet acc = oneOf(Set(0, 2, 4))
    nondet eos = oneOf(Set(true, false))
    resumeFromGpuWave(acc, eos),
    nondet br = oneOf(Set(2, 3))
    forkActorBranches(br),
    joinForkedActors,
    nondet ar = oneOf(Set("pressure_abort", "client_disconnect"))
    abortTurn(ar),
    // Stutter once closed so finite traces stay valid
    all {
      phase == "closed",
      phase' = phase, regime' = regime, recurrentModel' = recurrentModel,
      syncCap' = syncCap, syncPending' = syncPending, totalTokens' = totalTokens,
      rZeroTokens' = rZeroTokens, rOneTokens' = rOneTokens,
      rTwoAccepted' = rTwoAccepted, rThreeTokens' = rThreeTokens,
      gpuWaves' = gpuWaves, rZeroProbes' = rZeroProbes,
      rOneProbes' = rOneProbes, rTwoDrafts' = rTwoDrafts,
      tailEffectCalls' = tailEffectCalls, tailEffectCaptures' = tailEffectCaptures,
      contState' = contState, activeChildren' = activeChildren,
      doneCount' = doneCount, finishReason' = finishReason,
      freeUma' = freeUma, freeVsync' = freeVsync,
      freeThermal' = freeThermal, freeSlots' = freeSlots,
      leasedUma' = leasedUma, leasedVsync' = leasedVsync,
      leasedThermal' = leasedThermal, leasedSlots' = leasedSlots,
      heldUma' = heldUma, heldVsync' = heldVsync,
      heldThermal' = heldThermal, heldSlots' = heldSlots,
    },
  }

  // ---- Safety & Post-Bandwidth Invariants ----
  val invSpanAccounting =
    totalTokens == rZeroTokens + rOneTokens + rTwoAccepted + rThreeTokens and
    totalTokens <= MAX_TOKENS

  val invLeaseConserved4D =
    freeUma + leasedUma == TOTAL_UMA and
    freeVsync + leasedVsync == TOTAL_VSYNC and
    freeThermal + leasedThermal == TOTAL_THERMAL and
    freeSlots + leasedSlots == TOTAL_SLOTS and
    freeUma >= 0 and freeVsync >= 0 and freeThermal >= 0 and freeSlots >= 0 and
    leasedUma == heldUma and leasedVsync == heldVsync and
    leasedThermal == heldThermal and leasedSlots == heldSlots

  val invExactOnceDone =
    (phase == "closed" implies (doneCount == 1 and activeChildren == 0 and heldSlots == 0)) and
    (phase != "closed" implies doneCount == 0)

  val invTailEffectsZeroCapture =
    tailEffectCaptures == 0

  val invColdNoveltyZeroCascadeTax =
    isCold(regime) implies (rZeroProbes == 0 and rOneProbes == 0 and rTwoDrafts == 0)

  val invRecurrentSyncCap =
    (recurrentModel implies syncCap <= 4) and syncPending <= syncCap

  val invAll =
    invSpanAccounting and
    invLeaseConserved4D and
    invExactOnceDone and
    invTailEffectsZeroCapture and
    invColdNoveltyZeroCascadeTax and
    invRecurrentSyncCap

  val invMaster = invAll

  // ---- Deterministic Verification Runs ----
  run codingEditSpanCollapseTest = {
    init
      .then(spawnTurn("coding_edit", true))
      .then(rOneForcedSpan(4))
      .then(suspendForGpuWave(64, 1200, 2500, 1))
      .then(resumeFromGpuWave(4, true))
      .expect(invAll and totalTokens == 8 and gpuWaves == 1 and doneCount == 1)
  }

  run coldNoveltyZeroTaxBypassTest = {
    init
      .then(spawnTurn("cold_novelty", false))
      .then(suspendForGpuWave(64, 1200, 2500, 1))
      .then(resumeFromGpuWave(0, true))
      .expect(invAll and rZeroProbes == 0 and rOneProbes == 0 and rTwoDrafts == 0 and doneCount == 1)
  }

  run highEntropyActorForkZeroOrphanTest = {
    init
      .then(spawnTurn("open_reasoning", false))
      .then(forkActorBranches(3))
      .then(joinForkedActors)
      .then(suspendForGpuWave(64, 1200, 2500, 1))
      .then(resumeFromGpuWave(2, true))
      .expect(invAll and activeChildren == 0 and doneCount == 1 and leasedSlots == 0)
  }

  run pressureAbortExactOnceDoneTest = {
    init
      .then(spawnTurn("tool_call", true))
      .then(rOneForcedSpan(2))
      .then(suspendForGpuWave(64, 1000, 2500, 1))
      .then(abortTurn("pressure_abort"))
      .expect(invAll and phase == "closed" and doneCount == 1 and leasedUma == 0 and activeChildren == 0)
  }
}

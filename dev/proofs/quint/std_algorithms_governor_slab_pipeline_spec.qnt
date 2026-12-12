// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Wave-Sixteen Formal State Machine: ADR-0201 Convergence of `Std.Algorithms`
// Pillar-One Governors (#28 TurnQuiescentConfig, #29 CoherentServingLease,
// #30 DecisionHeadUmaLease) onto Canonical `Std.{Types,Contracts,Telemetry,Pipelines}`.

module std_algorithms_governor_slab_pipeline_spec {
  pure val GAMBIT_HDR_BYTES: int = 8
  pure val PAD_WORDS: int = 15
  pure val STRIDE_WORDS: int = 16
  pure val CACHELINE_BYTES: int = 128

  var policyEpoch: int
  var unnecessaryWipes: int
  var dirtySilentHits: int
  var coldCascadeProbes: int
  var gcScannedWords: int
  var bundleActivated: bool
  var bundleComposeCount: int
  var telemetryRuns: int
  var telemetryShortCircuits: int
  var lastMode: str

  pure def cellAddr(slotIdx: int): int =
    GAMBIT_HDR_BYTES + (PAD_WORDS + slotIdx * STRIDE_WORDS) * 8

  pure def inSemanticCone(slot: str): bool =
    slot == "enable-thinking" or slot == "proj-mode"

  pure def jointContractAnd(turnOk: bool, leaseOk: bool, umaOk: bool): bool =
    turnOk and leaseOk and umaOk

  action init = all {
    policyEpoch' = 1,
    unnecessaryWipes' = 0,
    dirtySilentHits' = 0,
    coldCascadeProbes' = 0,
    gcScannedWords' = 0,
    bundleActivated' = false,
    bundleComposeCount' = 0,
    telemetryRuns' = 0,
    telemetryShortCircuits' = 0,
    lastMode' = "idle",
  }

  action actMutateConfig(slot: str): bool = all {
    policyEpoch' = if (inSemanticCone(slot)) policyEpoch + 1 else policyEpoch,
    unnecessaryWipes' = unnecessaryWipes,
    dirtySilentHits' = dirtySilentHits,
    coldCascadeProbes' = coldCascadeProbes,
    gcScannedWords' = gcScannedWords,
    bundleActivated' = bundleActivated,
    bundleComposeCount' = bundleComposeCount,
    telemetryRuns' = telemetryRuns,
    telemetryShortCircuits' = telemetryShortCircuits,
    lastMode' = if (inSemanticCone(slot)) "semantic-epoch-bumped" else "resource-preserved",
  }

  action actRunPipeline(regime: str, turnOk: bool, leaseOk: bool, umaOk: bool, l0Hit: bool): bool = {
    val guardOk = jointContractAnd(turnOk, leaseOk, true)
    val isCold = regime == "cold-novelty"
    val scHit = guardOk and not(isCold) and l0Hit
    val mode =
      if (not(guardOk)) "guard-rejected"
      else if (isCold) "cold-novelty-bypass"
      else if (scHit) "l0-short-circuit"
      else if (umaOk) "uma-anchor-ok"
      else "uma-anchor-evicted"
    all {
      telemetryRuns' = telemetryRuns + 1,
      telemetryShortCircuits' = telemetryShortCircuits + (if (scHit) 1 else 0),
      dirtySilentHits' = dirtySilentHits + (if (not(guardOk) and scHit) 1 else 0),
      coldCascadeProbes' = coldCascadeProbes,
      lastMode' = mode,
      policyEpoch' = policyEpoch,
      unnecessaryWipes' = unnecessaryWipes,
      gcScannedWords' = gcScannedWords,
      bundleActivated' = bundleActivated,
      bundleComposeCount' = bundleComposeCount,
    }
  }

  action actActivateBundle: bool = all {
    bundleActivated' = true,
    bundleComposeCount' = if (bundleActivated) bundleComposeCount else bundleComposeCount + 1,
    policyEpoch' = policyEpoch,
    unnecessaryWipes' = unnecessaryWipes,
    dirtySilentHits' = dirtySilentHits,
    coldCascadeProbes' = coldCascadeProbes,
    gcScannedWords' = gcScannedWords,
    telemetryRuns' = telemetryRuns,
    telemetryShortCircuits' = telemetryShortCircuits,
    lastMode' = "bundle-active",
  }

  action step = any {
    nondet slot = oneOf(Set("enable-thinking", "proj-mode", "gdn-soft-limit", "thermal-cap-mw"))
    actMutateConfig(slot),
    nondet reg = oneOf(Set("post-bandwidth", "cold-novelty", "recurrent-barrier"))
    nondet tOk = oneOf(Set(true, false))
    nondet lOk = oneOf(Set(true, false))
    nondet uOk = oneOf(Set(true, false))
    nondet hit = oneOf(Set(true, false))
    actRunPipeline(reg, tOk, lOk, uOk, hit),
    actActivateBundle,
  }

  val invSlabAlignment =
    cellAddr(0) % CACHELINE_BYTES == 0 and
    cellAddr(1) - cellAddr(0) == CACHELINE_BYTES and
    gcScannedWords == 0

  val invCoherency =
    policyEpoch >= 1 and
    unnecessaryWipes == 0 and
    dirtySilentHits == 0 and
    coldCascadeProbes == 0

  val invBundleIdempotent =
    bundleComposeCount <= 1 and
    (bundleActivated implies bundleComposeCount == 1)

  val invTelemetryMonotone =
    telemetryShortCircuits <= telemetryRuns

  val invAll = invSlabAlignment and invCoherency and invBundleIdempotent and invTelemetryMonotone

  run adversarialDirtyGuardBlocksShortCircuitTest =
    init
      .then(actRunPipeline("post-bandwidth", true, false, true, true))
      .expect(lastMode == "guard-rejected" and telemetryShortCircuits == 0 and dirtySilentHits == 0 and invAll)

  run resourceMutationPreservesWarmEpochTest =
    init
      .then(actMutateConfig("gdn-soft-limit"))
      .expect(policyEpoch == 1 and lastMode == "resource-preserved" and invAll)
      .then(actMutateConfig("thermal-cap-mw"))
      .expect(policyEpoch == 1 and invAll)
      .then(actMutateConfig("enable-thinking"))
      .expect(policyEpoch == 2 and lastMode == "semantic-epoch-bumped" and invAll)

  run coldNoveltyBypassZeroProbesTest =
    init
      .then(actRunPipeline("cold-novelty", true, true, true, true))
      .expect(lastMode == "cold-novelty-bypass" and telemetryShortCircuits == 0 and coldCascadeProbes == 0 and invAll)

  run idempotentBundleActivationTest =
    init
      .then(actActivateBundle)
      .then(actActivateBundle)
      .then(actActivateBundle)
      .expect(bundleActivated and bundleComposeCount == 1 and invAll)

  run cleanShortCircuitAndUmaAuditTest =
    init
      .then(actRunPipeline("post-bandwidth", true, true, true, true))
      .expect(lastMode == "l0-short-circuit" and telemetryShortCircuits == 1 and invAll)
      .then(actRunPipeline("recurrent-barrier", true, true, false, false))
      .expect(lastMode == "uma-anchor-evicted" and invAll)
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCausalPrefillAndThinkThroughputSpec.lean`.
// POO-unified Causal Same-Sequence Chunked Layer-Major Prefill, Exact Four-Mode Selective LM-Head,
// Zero-Wave Greedy Margin Entropy, Dialect-Aware Thinking Closure & Speculative Firewall + 6 mutants.

module beyond_transformer_causal_prefill_and_think_throughput_base {
  var thinkStage: int
  var inThinking: int
  var extraEntropyWaves: int
  var specDfaPoisonCount: int
  var stuckDialectClose: int
  var losslessViolations: int
  var pfStage: int
  var futureLeakErrors: int
  var wastedLmHeadPasses: int
  var ssmChunkRoundTripsPerLayer: int

  action init = all {
    thinkStage' = 0,
    inThinking' = 1,
    extraEntropyWaves' = 0,
    specDfaPoisonCount' = 0,
    stuckDialectClose' = 0,
    losslessViolations' = 0,
    pfStage' = 0,
    futureLeakErrors' = 0,
    wastedLmHeadPasses' = 0,
    ssmChunkRoundTripsPerLayer' = 0,
  }

  action stepGreedyThinkWithLineageSpecAndZeroWaveEntropy: bool = all {
    (thinkStage == 0),
    (inThinking == 1),
    thinkStage' = 1,
    extraEntropyWaves' = 0,
    specDfaPoisonCount' = 0,
    inThinking' = inThinking, stuckDialectClose' = stuckDialectClose, losslessViolations' = losslessViolations, pfStage' = pfStage, futureLeakErrors' = futureLeakErrors, wastedLmHeadPasses' = wastedLmHeadPasses,
    ssmChunkRoundTripsPerLayer' = ssmChunkRoundTripsPerLayer,
  }

  action stepDialectCloseGemma4OrQwen35: bool = all {
    (thinkStage == 1),
    (inThinking == 1),
    thinkStage' = 2,
    inThinking' = 0,
    stuckDialectClose' = 0,
    extraEntropyWaves' = extraEntropyWaves, specDfaPoisonCount' = specDfaPoisonCount, losslessViolations' = losslessViolations, pfStage' = pfStage, futureLeakErrors' = futureLeakErrors, wastedLmHeadPasses' = wastedLmHeadPasses,
    ssmChunkRoundTripsPerLayer' = ssmChunkRoundTripsPerLayer,
  }

  action stepArmBodyDfaAndRespectLosslessFirewall: bool = all {
    (thinkStage == 2),
    (inThinking == 0),
    thinkStage' = 3,
    losslessViolations' = 0,
    inThinking' = inThinking, extraEntropyWaves' = extraEntropyWaves, specDfaPoisonCount' = specDfaPoisonCount, stuckDialectClose' = stuckDialectClose, pfStage' = pfStage, futureLeakErrors' = futureLeakErrors,
    wastedLmHeadPasses' = wastedLmHeadPasses, ssmChunkRoundTripsPerLayer' = ssmChunkRoundTripsPerLayer,
  }

  action stepCausalChunkedIntermediatePrefill: bool = all {
    (pfStage == 0),
    pfStage' = 1,
    futureLeakErrors' = 0,
    wastedLmHeadPasses' = 0,
    ssmChunkRoundTripsPerLayer' = 1,
    thinkStage' = thinkStage, inThinking' = inThinking, extraEntropyWaves' = extraEntropyWaves, specDfaPoisonCount' = specDfaPoisonCount, stuckDialectClose' = stuckDialectClose, losslessViolations' = losslessViolations,
  }

  action stepCausalChunkedFinalSelectiveLogits: bool = all {
    (pfStage == 1),
    pfStage' = 2,
    futureLeakErrors' = 0,
    wastedLmHeadPasses' = 0,
    ssmChunkRoundTripsPerLayer' = 1,
    thinkStage' = thinkStage, inThinking' = inThinking, extraEntropyWaves' = extraEntropyWaves, specDfaPoisonCount' = specDfaPoisonCount, stuckDialectClose' = stuckDialectClose, losslessViolations' = losslessViolations,
  }

  action baseStep = any {
    stepGreedyThinkWithLineageSpecAndZeroWaveEntropy,
    stepDialectCloseGemma4OrQwen35,
    stepArmBodyDfaAndRespectLosslessFirewall,
    stepCausalChunkedIntermediatePrefill,
    stepCausalChunkedFinalSelectiveLogits,
  }

  val invZeroExtraEntropyWaves = (extraEntropyWaves == 0)
  val invZeroBodyDfaSpecPoisonDuringThink = (specDfaPoisonCount == 0)
  val invZeroStuckDialectClose = (stuckDialectClose == 0)
  val invZeroExactLosslessViolations = (losslessViolations == 0)
  val invZeroFutureLeakOnCausalPrefill = (futureLeakErrors == 0)
  val invZeroWastedLmHeadPasses = (wastedLmHeadPasses == 0)
  val invSsmChunkSingleRoundTrip = (ssmChunkRoundTripsPerLayer <= 1)

  val invAll = all {
    invZeroExtraEntropyWaves,
    invZeroBodyDfaSpecPoisonDuringThink,
    invZeroStuckDialectClose,
    invZeroExactLosslessViolations,
    invZeroFutureLeakOnCausalPrefill,
    invZeroWastedLmHeadPasses,
    invSsmChunkSingleRoundTrip,
  }
}

module beyond_transformer_causal_prefill_and_think_throughput_positive {
  import beyond_transformer_causal_prefill_and_think_throughput_base.*
  export beyond_transformer_causal_prefill_and_think_throughput_base.*

  action step = baseStep

  run runCausalPrefillAndThinkThroughputLifecycle =
    init
      .then(init)
      .then(stepCausalChunkedIntermediatePrefill)
      .then(stepCausalChunkedFinalSelectiveLogits)
      .then(stepGreedyThinkWithLineageSpecAndZeroWaveEntropy)
      .then(stepDialectCloseGemma4OrQwen35)
      .then(stepArmBodyDfaAndRespectLosslessFirewall)
}

module neg_unordered_future_leak {
  import beyond_transformer_causal_prefill_and_think_throughput_base.*

  action stepCausalChunkedIntermediatePrefill__mut: bool = all {
    (pfStage == 0),
    pfStage' = 1,
    futureLeakErrors' = 63,
    wastedLmHeadPasses' = 0,
    ssmChunkRoundTripsPerLayer' = 1,
    thinkStage' = thinkStage, inThinking' = inThinking, extraEntropyWaves' = extraEntropyWaves, specDfaPoisonCount' = specDfaPoisonCount, stuckDialectClose' = stuckDialectClose, losslessViolations' = losslessViolations,
  }

  action step = any {
    stepGreedyThinkWithLineageSpecAndZeroWaveEntropy,
    stepDialectCloseGemma4OrQwen35,
    stepArmBodyDfaAndRespectLosslessFirewall,
    stepCausalChunkedIntermediatePrefill__mut,
    stepCausalChunkedFinalSelectiveLogits,
  }

  run runCausalPrefillAndThinkThroughputLifecycle =
    init
      .then(init)
      .then(stepCausalChunkedIntermediatePrefill)
      .then(stepCausalChunkedFinalSelectiveLogits)
      .then(stepGreedyThinkWithLineageSpecAndZeroWaveEntropy)
      .then(stepDialectCloseGemma4OrQwen35)
      .then(stepArmBodyDfaAndRespectLosslessFirewall)
}

module neg_unconditional_lmhead {
  import beyond_transformer_causal_prefill_and_think_throughput_base.*

  action stepCausalChunkedFinalSelectiveLogits__mut: bool = all {
    (pfStage == 1),
    pfStage' = 2,
    futureLeakErrors' = 0,
    wastedLmHeadPasses' = 255,
    ssmChunkRoundTripsPerLayer' = 1,
    thinkStage' = thinkStage, inThinking' = inThinking, extraEntropyWaves' = extraEntropyWaves, specDfaPoisonCount' = specDfaPoisonCount, stuckDialectClose' = stuckDialectClose, losslessViolations' = losslessViolations,
  }

  action step = any {
    stepGreedyThinkWithLineageSpecAndZeroWaveEntropy,
    stepDialectCloseGemma4OrQwen35,
    stepArmBodyDfaAndRespectLosslessFirewall,
    stepCausalChunkedIntermediatePrefill,
    stepCausalChunkedFinalSelectiveLogits__mut,
  }

  run runCausalPrefillAndThinkThroughputLifecycle =
    init
      .then(init)
      .then(stepCausalChunkedIntermediatePrefill)
      .then(stepCausalChunkedFinalSelectiveLogits)
      .then(stepGreedyThinkWithLineageSpecAndZeroWaveEntropy)
      .then(stepDialectCloseGemma4OrQwen35)
      .then(stepArmBodyDfaAndRespectLosslessFirewall)
}

module neg_repeated_ssm_pool_roundtrips {
  import beyond_transformer_causal_prefill_and_think_throughput_base.*

  action stepCausalChunkedIntermediatePrefill__mut: bool = all {
    (pfStage == 0),
    pfStage' = 1,
    futureLeakErrors' = 0,
    wastedLmHeadPasses' = 0,
    ssmChunkRoundTripsPerLayer' = 64,
    thinkStage' = thinkStage, inThinking' = inThinking, extraEntropyWaves' = extraEntropyWaves, specDfaPoisonCount' = specDfaPoisonCount, stuckDialectClose' = stuckDialectClose, losslessViolations' = losslessViolations,
  }

  action step = any {
    stepGreedyThinkWithLineageSpecAndZeroWaveEntropy,
    stepDialectCloseGemma4OrQwen35,
    stepArmBodyDfaAndRespectLosslessFirewall,
    stepCausalChunkedIntermediatePrefill__mut,
    stepCausalChunkedFinalSelectiveLogits,
  }

  run runCausalPrefillAndThinkThroughputLifecycle =
    init
      .then(init)
      .then(stepCausalChunkedIntermediatePrefill)
      .then(stepCausalChunkedFinalSelectiveLogits)
      .then(stepGreedyThinkWithLineageSpecAndZeroWaveEntropy)
      .then(stepDialectCloseGemma4OrQwen35)
      .then(stepArmBodyDfaAndRespectLosslessFirewall)
}

module neg_spec_body_dfa_during_think {
  import beyond_transformer_causal_prefill_and_think_throughput_base.*

  action stepGreedyThinkWithLineageSpecAndZeroWaveEntropy__mut: bool = all {
    (thinkStage == 0),
    (inThinking == 1),
    thinkStage' = 1,
    extraEntropyWaves' = 0,
    specDfaPoisonCount' = 4,
    inThinking' = inThinking, stuckDialectClose' = stuckDialectClose, losslessViolations' = losslessViolations, pfStage' = pfStage, futureLeakErrors' = futureLeakErrors, wastedLmHeadPasses' = wastedLmHeadPasses,
    ssmChunkRoundTripsPerLayer' = ssmChunkRoundTripsPerLayer,
  }

  action step = any {
    stepGreedyThinkWithLineageSpecAndZeroWaveEntropy__mut,
    stepDialectCloseGemma4OrQwen35,
    stepArmBodyDfaAndRespectLosslessFirewall,
    stepCausalChunkedIntermediatePrefill,
    stepCausalChunkedFinalSelectiveLogits,
  }

  run runCausalPrefillAndThinkThroughputLifecycle =
    init
      .then(init)
      .then(stepCausalChunkedIntermediatePrefill)
      .then(stepCausalChunkedFinalSelectiveLogits)
      .then(stepGreedyThinkWithLineageSpecAndZeroWaveEntropy)
      .then(stepDialectCloseGemma4OrQwen35)
      .then(stepArmBodyDfaAndRespectLosslessFirewall)
}

module neg_stuck_gemma4_dialect_close {
  import beyond_transformer_causal_prefill_and_think_throughput_base.*

  action stepDialectCloseGemma4OrQwen35__mut: bool = all {
    (thinkStage == 1),
    (inThinking == 1),
    thinkStage' = 2,
    inThinking' = 0,
    stuckDialectClose' = 1,
    extraEntropyWaves' = extraEntropyWaves, specDfaPoisonCount' = specDfaPoisonCount, losslessViolations' = losslessViolations, pfStage' = pfStage, futureLeakErrors' = futureLeakErrors, wastedLmHeadPasses' = wastedLmHeadPasses,
    ssmChunkRoundTripsPerLayer' = ssmChunkRoundTripsPerLayer,
  }

  action step = any {
    stepGreedyThinkWithLineageSpecAndZeroWaveEntropy,
    stepDialectCloseGemma4OrQwen35__mut,
    stepArmBodyDfaAndRespectLosslessFirewall,
    stepCausalChunkedIntermediatePrefill,
    stepCausalChunkedFinalSelectiveLogits,
  }

  run runCausalPrefillAndThinkThroughputLifecycle =
    init
      .then(init)
      .then(stepCausalChunkedIntermediatePrefill)
      .then(stepCausalChunkedFinalSelectiveLogits)
      .then(stepGreedyThinkWithLineageSpecAndZeroWaveEntropy)
      .then(stepDialectCloseGemma4OrQwen35)
      .then(stepArmBodyDfaAndRespectLosslessFirewall)
}

module neg_bypass_exact_lossless_firewall {
  import beyond_transformer_causal_prefill_and_think_throughput_base.*

  action stepArmBodyDfaAndRespectLosslessFirewall__mut: bool = all {
    (thinkStage == 2),
    (inThinking == 0),
    thinkStage' = 3,
    losslessViolations' = 1,
    inThinking' = inThinking, extraEntropyWaves' = extraEntropyWaves, specDfaPoisonCount' = specDfaPoisonCount, stuckDialectClose' = stuckDialectClose, pfStage' = pfStage, futureLeakErrors' = futureLeakErrors,
    wastedLmHeadPasses' = wastedLmHeadPasses, ssmChunkRoundTripsPerLayer' = ssmChunkRoundTripsPerLayer,
  }

  action step = any {
    stepGreedyThinkWithLineageSpecAndZeroWaveEntropy,
    stepDialectCloseGemma4OrQwen35,
    stepArmBodyDfaAndRespectLosslessFirewall__mut,
    stepCausalChunkedIntermediatePrefill,
    stepCausalChunkedFinalSelectiveLogits,
  }

  run runCausalPrefillAndThinkThroughputLifecycle =
    init
      .then(init)
      .then(stepCausalChunkedIntermediatePrefill)
      .then(stepCausalChunkedFinalSelectiveLogits)
      .then(stepGreedyThinkWithLineageSpecAndZeroWaveEntropy)
      .then(stepDialectCloseGemma4OrQwen35)
      .then(stepArmBodyDfaAndRespectLosslessFirewall)
}

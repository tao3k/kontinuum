import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Causal Same-Sequence
Chunked Layer-Major Prefill, Exact Four-Mode Selective LM-Head Elision, and
Zero-Wave Greedy Entropy / Dialect-Aware Thinking Channel & Speculative Firewall
(`BeyondTransformerCausalPrefillAndThinkThroughputSpec.lean`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCausalPrefillAndThinkThroughput

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Causal Chunked Prefill & Selective LM-Head Elision -/

def causalPrefillAndSelectiveLmHeadMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "pfStage", ty := .int, init := .int 0 },
          { name := "futureLeakErrors", ty := .int, init := .int 0 },
          { name := "wastedLmHeadPasses", ty := .int, init := .int 0 },
          { name := "ssmChunkRoundTripsPerLayer", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepCausalChunkedIntermediatePrefill",
            params := [],
            guards := [ QntExpr.eq (v "pfStage") (.int 0) ],
            updates :=
              [ ("pfStage", .int 1),
                ("futureLeakErrors", .int 0),
                ("wastedLmHeadPasses", .int 0),
                ("ssmChunkRoundTripsPerLayer", .int 1) ] },
          { name := "stepCausalChunkedFinalSelectiveLogits",
            params := [],
            guards := [ QntExpr.eq (v "pfStage") (.int 1) ],
            updates :=
              [ ("pfStage", .int 2),
                ("futureLeakErrors", .int 0),
                ("wastedLmHeadPasses", .int 0),
                ("ssmChunkRoundTripsPerLayer", .int 1) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroFutureLeakOnCausalPrefill",
            expr := QntExpr.eq (v "futureLeakErrors") (.int 0) },
          { name := "invZeroWastedLmHeadPasses",
            expr := QntExpr.eq (v "wastedLmHeadPasses") (.int 0) },
          { name := "invSsmChunkSingleRoundTrip",
            expr := QntExpr.le (v "ssmChunkRoundTripsPerLayer") (.int 1) } ] ]

/-! ## 2. Mixin B: Zero-Wave Greedy Entropy, Dialect Closure & Spec Firewall -/

def zeroWaveEntropyDialectAndSpecFirewallMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "thinkStage", ty := .int, init := .int 0 },
          { name := "inThinking", ty := .int, init := .int 1 },
          { name := "extraEntropyWaves", ty := .int, init := .int 0 },
          { name := "specDfaPoisonCount", ty := .int, init := .int 0 },
          { name := "stuckDialectClose", ty := .int, init := .int 0 },
          { name := "losslessViolations", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepGreedyThinkWithLineageSpecAndZeroWaveEntropy",
            params := [],
            guards := [ QntExpr.eq (v "thinkStage") (.int 0),
                        QntExpr.eq (v "inThinking") (.int 1) ],
            updates :=
              [ ("thinkStage", .int 1),
                ("extraEntropyWaves", .int 0),
                ("specDfaPoisonCount", .int 0) ] },
          { name := "stepDialectCloseGemma4OrQwen35",
            params := [],
            guards := [ QntExpr.eq (v "thinkStage") (.int 1),
                        QntExpr.eq (v "inThinking") (.int 1) ],
            updates :=
              [ ("thinkStage", .int 2),
                ("inThinking", .int 0),
                ("stuckDialectClose", .int 0) ] },
          { name := "stepArmBodyDfaAndRespectLosslessFirewall",
            params := [],
            guards := [ QntExpr.eq (v "thinkStage") (.int 2),
                        QntExpr.eq (v "inThinking") (.int 0) ],
            updates :=
              [ ("thinkStage", .int 3),
                ("losslessViolations", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroExtraEntropyWaves",
            expr := QntExpr.eq (v "extraEntropyWaves") (.int 0) },
          { name := "invZeroBodyDfaSpecPoisonDuringThink",
            expr := QntExpr.eq (v "specDfaPoisonCount") (.int 0) },
          { name := "invZeroStuckDialectClose",
            expr := QntExpr.eq (v "stuckDialectClose") (.int 0) },
          { name := "invZeroExactLosslessViolations",
            expr := QntExpr.eq (v "losslessViolations") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runCausalPrefillAndThinkThroughputLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepCausalChunkedIntermediatePrefill" [],
          .call "stepCausalChunkedFinalSelectiveLogits" [],
          .call "stepGreedyThinkWithLineageSpecAndZeroWaveEntropy" [],
          .call "stepDialectCloseGemma4OrQwen35" [],
          .call "stepArmBodyDfaAndRespectLosslessFirewall" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ causalPrefillAndSelectiveLmHeadMixin,
      zeroWaveEntropyDialectAndSpecFirewallMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_causal_prefill_and_think_throughput_positive")

def mut1UnorderedFutureLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_unordered_future_leak"
    (QntSpec.replaceActionUpdate "stepCausalChunkedIntermediatePrefill"
      "futureLeakErrors" (.int 63))

def mut2UnconditionalLmHead : QntSpec :=
  mkOracleMutant positiveSpec "neg_unconditional_lmhead"
    (QntSpec.replaceActionUpdate "stepCausalChunkedFinalSelectiveLogits"
      "wastedLmHeadPasses" (.int 255))

def mut3RepeatedSsmPoolRoundTrips : QntSpec :=
  mkOracleMutant positiveSpec "neg_repeated_ssm_pool_roundtrips"
    (QntSpec.replaceActionUpdate "stepCausalChunkedIntermediatePrefill"
      "ssmChunkRoundTripsPerLayer" (.int 64))

def mut4SpecBodyDfaDuringThink : QntSpec :=
  mkOracleMutant positiveSpec "neg_spec_body_dfa_during_think"
    (QntSpec.replaceActionUpdate "stepGreedyThinkWithLineageSpecAndZeroWaveEntropy"
      "specDfaPoisonCount" (.int 4))

def mut5StuckGemma4DialectClose : QntSpec :=
  mkOracleMutant positiveSpec "neg_stuck_gemma4_dialect_close"
    (QntSpec.replaceActionUpdate "stepDialectCloseGemma4OrQwen35"
      "stuckDialectClose" (.int 1))

def mut6BypassExactLosslessFirewall : QntSpec :=
  mkOracleMutant positiveSpec "neg_bypass_exact_lossless_firewall"
    (QntSpec.replaceActionUpdate "stepArmBodyDfaAndRespectLosslessFirewall"
      "losslessViolations" (.int 1))

theorem mut1UnorderedFutureLeak_preserves_oracle :
    mut1UnorderedFutureLeak.vars = positiveSpec.vars ∧
    mut1UnorderedFutureLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2UnconditionalLmHead_preserves_oracle :
    mut2UnconditionalLmHead.vars = positiveSpec.vars ∧
    mut2UnconditionalLmHead.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3RepeatedSsmPoolRoundTrips_preserves_oracle :
    mut3RepeatedSsmPoolRoundTrips.vars = positiveSpec.vars ∧
    mut3RepeatedSsmPoolRoundTrips.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4SpecBodyDfaDuringThink_preserves_oracle :
    mut4SpecBodyDfaDuringThink.vars = positiveSpec.vars ∧
    mut4SpecBodyDfaDuringThink.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5StuckGemma4DialectClose_preserves_oracle :
    mut5StuckGemma4DialectClose.vars = positiveSpec.vars ∧
    mut5StuckGemma4DialectClose.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6BypassExactLosslessFirewall_preserves_oracle :
    mut6BypassExactLosslessFirewall.vars = positiveSpec.vars ∧
    mut6BypassExactLosslessFirewall.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_causal_prefill_and_think_throughput_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCausalPrefillAndThinkThroughputSpec.lean`.\n" ++
    "// POO-unified Causal Same-Sequence Chunked Layer-Major Prefill, Exact Four-Mode Selective LM-Head,\n" ++
    "// Zero-Wave Greedy Margin Entropy, Dialect-Aware Thinking Closure & Speculative Firewall + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1UnorderedFutureLeak,
      mut2UnconditionalLmHead,
      mut3RepeatedSsmPoolRoundTrips,
      mut4SpecBodyDfaDuringThink,
      mut5StuckGemma4DialectClose,
      mut6BypassExactLosslessFirewall ]
  deltaBase := some "beyond_transformer_causal_prefill_and_think_throughput_base"

end Kontinuum.QuintProjection.BeyondTransformerCausalPrefillAndThinkThroughput

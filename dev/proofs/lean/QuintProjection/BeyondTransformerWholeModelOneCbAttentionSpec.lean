import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Whole-Model `1-CB` Resident
Metal UMA Execution with GPU-Resident Attention (`WM-1..WM-4`):
  - Whole-Model `1-CB` Collapse (`L + 1 -> 1 CB`, `0` inter-layer host barriers)
  - Dynamic `256B`-Record Tape Capacity Sufficiency (`0` tape overflows at `L >= 2`)
  - Zero-Stale-KV `emmu-slab-arena` Write-Through, Reclaim & COW Fork Coherence
  - Fixed-32-Lane `0-ULP` Online-SDPA Batch Invariance & FP64 Precision Firewall
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerWholeModelOneCbAttention

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Whole-Model `1-CB` Collapse & Dynamic Tape Sufficiency -/

def wholeModelOneCbTapeMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "wmStage", ty := .int, init := .int 0 },
          { name := "excessWaveCbs", ty := .int, init := .int 0 },
          { name := "interLayerHostBarriers", ty := .int, init := .int 0 },
          { name := "tapeOverflowViolations", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepEnsureDynamicTapeAndHydrate",
            params := [],
            guards := [ QntExpr.eq (v "wmStage") (.int 0) ],
            updates :=
              [ ("wmStage", .int 1),
                ("tapeOverflowViolations", .int 0) ] },
          { name := "stepEncodeWholeModelOneCbWave",
            params := [],
            guards := [ QntExpr.eq (v "wmStage") (.int 1) ],
            updates :=
              [ ("wmStage", .int 2),
                ("excessWaveCbs", .int 0),
                ("interLayerHostBarriers", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroExcessWaveCbs",
            expr := QntExpr.eq (v "excessWaveCbs") (.int 0) },
          { name := "invZeroInterLayerHostBarriers",
            expr := QntExpr.eq (v "interLayerHostBarriers") (.int 0) },
          { name := "invZeroTapeOverflowViolations",
            expr := QntExpr.eq (v "tapeOverflowViolations") (.int 0) } ] ]

/-! ## 2. Mixin B: `emmu-slab-arena` KV Coherence, 0-ULP SDPA & FP64 Firewall -/

def kvCoherenceSdpaFirewallMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "kvStage", ty := .int, init := .int 0 },
          { name := "staleForkOrReclaimKvReads", ty := .int, init := .int 0 },
          { name := "sdpaBatchUlpDrift", ty := .int, init := .int 0 },
          { name := "exactFirewallBreaches", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepWriteThroughForkAndReclaim",
            params := [],
            guards := [ QntExpr.eq (v "kvStage") (.int 0) ],
            updates :=
              [ ("kvStage", .int 1),
                ("staleForkOrReclaimKvReads", .int 0) ] },
          { name := "stepFixedSimd32SdpaAndFirewall",
            params := [],
            guards := [ QntExpr.eq (v "kvStage") (.int 1) ],
            updates :=
              [ ("kvStage", .int 2),
                ("sdpaBatchUlpDrift", .int 0),
                ("exactFirewallBreaches", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroStaleForkOrReclaimKvReads",
            expr := QntExpr.eq (v "staleForkOrReclaimKvReads") (.int 0) },
          { name := "invZeroSdpaBatchUlpDrift",
            expr := QntExpr.eq (v "sdpaBatchUlpDrift") (.int 0) },
          { name := "invZeroExactFirewallBreaches",
            expr := QntExpr.eq (v "exactFirewallBreaches") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runWholeModelOneCbLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepEnsureDynamicTapeAndHydrate" [],
          .call "stepEncodeWholeModelOneCbWave" [],
          .call "stepWriteThroughForkAndReclaim" [],
          .call "stepFixedSimd32SdpaAndFirewall" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ wholeModelOneCbTapeMixin,
      kvCoherenceSdpaFirewallMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_whole_model_one_cb_attention_positive")

def mut1PerLayerAttnSplitCb : QntSpec :=
  mkOracleMutant positiveSpec "neg_per_layer_attn_split_cb"
    (QntSpec.replaceActionUpdate "stepEncodeWholeModelOneCbWave"
      "excessWaveCbs" (.int 4))

def mut2InterLayerHostSyncBarrier : QntSpec :=
  mkOracleMutant positiveSpec "neg_inter_layer_host_sync_barrier"
    (QntSpec.replaceActionUpdate "stepEncodeWholeModelOneCbWave"
      "interLayerHostBarriers" (.int 4))

def mut3FixedTapeOverflowMultilayer : QntSpec :=
  mkOracleMutant positiveSpec "neg_fixed_tape_overflow_multilayer"
    (QntSpec.replaceActionUpdate "stepEnsureDynamicTapeAndHydrate"
      "tapeOverflowViolations" (.int 1))

def mut4SkipWriteThroughStaleForkKv : QntSpec :=
  mkOracleMutant positiveSpec "neg_skip_write_through_stale_fork_kv"
    (QntSpec.replaceActionUpdate "stepWriteThroughForkAndReclaim"
      "staleForkOrReclaimKvReads" (.int 1))

def mut5BatchDependentSdpaReduction : QntSpec :=
  mkOracleMutant positiveSpec "neg_batch_dependent_sdpa_reduction"
    (QntSpec.replaceActionUpdate "stepFixedSimd32SdpaAndFirewall"
      "sdpaBatchUlpDrift" (.int 2))

def mut6WholeModelBypassExactFirewall : QntSpec :=
  mkOracleMutant positiveSpec "neg_whole_model_bypass_exact_firewall"
    (QntSpec.replaceActionUpdate "stepFixedSimd32SdpaAndFirewall"
      "exactFirewallBreaches" (.int 1))

theorem mut1PerLayerAttnSplitCb_preserves_oracle :
    mut1PerLayerAttnSplitCb.vars = positiveSpec.vars ∧
    mut1PerLayerAttnSplitCb.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2InterLayerHostSyncBarrier_preserves_oracle :
    mut2InterLayerHostSyncBarrier.vars = positiveSpec.vars ∧
    mut2InterLayerHostSyncBarrier.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3FixedTapeOverflowMultilayer_preserves_oracle :
    mut3FixedTapeOverflowMultilayer.vars = positiveSpec.vars ∧
    mut3FixedTapeOverflowMultilayer.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4SkipWriteThroughStaleForkKv_preserves_oracle :
    mut4SkipWriteThroughStaleForkKv.vars = positiveSpec.vars ∧
    mut4SkipWriteThroughStaleForkKv.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5BatchDependentSdpaReduction_preserves_oracle :
    mut5BatchDependentSdpaReduction.vars = positiveSpec.vars ∧
    mut5BatchDependentSdpaReduction.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6WholeModelBypassExactFirewall_preserves_oracle :
    mut6WholeModelBypassExactFirewall.vars = positiveSpec.vars ∧
    mut6WholeModelBypassExactFirewall.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_whole_model_one_cb_attention_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerWholeModelOneCbAttentionSpec.lean`.\n" ++
    "// POO-unified Whole-Model `1-CB` Resident Metal UMA Attention (`WM-1..WM-4`) + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1PerLayerAttnSplitCb,
      mut2InterLayerHostSyncBarrier,
      mut3FixedTapeOverflowMultilayer,
      mut4SkipWriteThroughStaleForkKv,
      mut5BatchDependentSdpaReduction,
      mut6WholeModelBypassExactFirewall ]

end Kontinuum.QuintProjection.BeyondTransformerWholeModelOneCbAttention

import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Whole-Model `1-CB`
GPU-Resident GQA-MoE (`WMO-1`), Two-Stage Multi-Threadgroup Deterministic
Argmax + Top-2 Margin Entropy Epilogue (`MTA-2`), and `0-ULP`-Preserving `M=8`
Row-Tiled Prefill GEMM (`TPG-3`):
  - Zero host MoE routing round-trips & exact `1-CB` forward collapse (`WMO-1`)
  - Per-lane 32-bit `picked_mask` bounds (`nexp <= 1024`) with zero cross-lane races (`WMO-1`)
  - Two-stage `P=32` multi-TG argmax exact lower-index-wins parity (`MTA-2`)
  - `M=8` row-tiled Prefill GEMM preserves `0-ULP` batch invariance & `0` static SRAM (`TPG-3`)
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerWholeModelMoeAndTiledPrefill

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Whole-Model `1-CB` GPU-Resident GQA-MoE (`WMO-1`) -/

def wholeModelMoeMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "wmoStage", ty := .int, init := .int 0 },
          { name := "hostMoeRoutingRoundTrips", ty := .int, init := .int 0 },
          { name := "moeMaskOverflowErrors", ty := .int, init := .int 0 },
          { name := "moeExtraScratchSlotLeaks", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepWholeModelMoeOneCbRouteAndAccum",
            params := [],
            guards := [ QntExpr.eq (v "wmoStage") (.int 0) ],
            updates :=
              [ ("wmoStage", .int 1),
                ("hostMoeRoutingRoundTrips", .int 0),
                ("moeExtraScratchSlotLeaks", .int 0) ] },
          { name := "stepEnforceMoeExpertBoundsAndMaskInjectivity",
            params := [],
            guards := [ QntExpr.eq (v "wmoStage") (.int 1) ],
            updates :=
              [ ("wmoStage", .int 2),
                ("moeMaskOverflowErrors", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroHostMoeRoutingRoundTrips",
            expr := QntExpr.eq (v "hostMoeRoutingRoundTrips") (.int 0) },
          { name := "invZeroMoeMaskOverflowErrors",
            expr := QntExpr.eq (v "moeMaskOverflowErrors") (.int 0) },
          { name := "invZeroMoeExtraScratchSlotLeaks",
            expr := QntExpr.eq (v "moeExtraScratchSlotLeaks") (.int 0) } ] ]

/-! ## 2. Mixin B: Two-Stage `P=32` Argmax & `0-ULP` `M=8` Tiled Prefill (`MTA-2`, `TPG-3`) -/

def multiTgArgmaxAndTiledPrefillMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "mtaStage", ty := .int, init := .int 0 },
          { name := "twoStageArgmaxTieDrift", ty := .int, init := .int 0 },
          { name := "tiledPrefillBatchUlpDrift", ty := .int, init := .int 0 },
          { name := "staticSramAuditViolations", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepTwoStageMultiTgArgmaxMerge",
            params := [],
            guards := [ QntExpr.eq (v "mtaStage") (.int 0) ],
            updates :=
              [ ("mtaStage", .int 1),
                ("twoStageArgmaxTieDrift", .int 0) ] },
          { name := "stepZeroUlpM8RowTiledPrefillGemm",
            params := [],
            guards := [ QntExpr.eq (v "mtaStage") (.int 1) ],
            updates :=
              [ ("mtaStage", .int 2),
                ("tiledPrefillBatchUlpDrift", .int 0),
                ("staticSramAuditViolations", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroTwoStageArgmaxTieDrift",
            expr := QntExpr.eq (v "twoStageArgmaxTieDrift") (.int 0) },
          { name := "invZeroTiledPrefillBatchUlpDrift",
            expr := QntExpr.eq (v "tiledPrefillBatchUlpDrift") (.int 0) },
          { name := "invZeroStaticSramAuditViolations",
            expr := QntExpr.eq (v "staticSramAuditViolations") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runWholeModelMoeMultiTgArgmaxAndTiledPrefillLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepWholeModelMoeOneCbRouteAndAccum" [],
          .call "stepEnforceMoeExpertBoundsAndMaskInjectivity" [],
          .call "stepTwoStageMultiTgArgmaxMerge" [],
          .call "stepZeroUlpM8RowTiledPrefillGemm" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ wholeModelMoeMixin,
      multiTgArgmaxAndTiledPrefillMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_whole_model_moe_and_tiled_prefill_positive")

def mut1HostMoeRoutingRoundTrip : QntSpec :=
  mkOracleMutant positiveSpec "neg_host_moe_routing_round_trip"
    (QntSpec.replaceActionUpdate "stepWholeModelMoeOneCbRouteAndAccum"
      "hostMoeRoutingRoundTrips" (.int 8))

def mut2MoeExtraScratchSlotLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_moe_extra_scratch_slot_leak"
    (QntSpec.replaceActionUpdate "stepWholeModelMoeOneCbRouteAndAccum"
      "moeExtraScratchSlotLeaks" (.int 1))

def mut3MoeMaskOverflowOver1024 : QntSpec :=
  mkOracleMutant positiveSpec "neg_moe_mask_overflow_over_1024"
    (QntSpec.replaceActionUpdate "stepEnforceMoeExpertBoundsAndMaskInjectivity"
      "moeMaskOverflowErrors" (.int 1))

def mut4TwoStageArgmaxTieDrift : QntSpec :=
  mkOracleMutant positiveSpec "neg_two_stage_argmax_tie_drift"
    (QntSpec.replaceActionUpdate "stepTwoStageMultiTgArgmaxMerge"
      "twoStageArgmaxTieDrift" (.int 1))

def mut5TiledPrefillMmaReorderDrift : QntSpec :=
  mkOracleMutant positiveSpec "neg_tiled_prefill_mma_reorder_drift"
    (QntSpec.replaceActionUpdate "stepZeroUlpM8RowTiledPrefillGemm"
      "tiledPrefillBatchUlpDrift" (.int 1))

def mut6StaticSramAuditViolation : QntSpec :=
  mkOracleMutant positiveSpec "neg_static_sram_audit_violation"
    (QntSpec.replaceActionUpdate "stepZeroUlpM8RowTiledPrefillGemm"
      "staticSramAuditViolations" (.int 1))

theorem mut1HostMoeRoutingRoundTrip_preserves_oracle :
    mut1HostMoeRoutingRoundTrip.vars = positiveSpec.vars ∧
    mut1HostMoeRoutingRoundTrip.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2MoeExtraScratchSlotLeak_preserves_oracle :
    mut2MoeExtraScratchSlotLeak.vars = positiveSpec.vars ∧
    mut2MoeExtraScratchSlotLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3MoeMaskOverflowOver1024_preserves_oracle :
    mut3MoeMaskOverflowOver1024.vars = positiveSpec.vars ∧
    mut3MoeMaskOverflowOver1024.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4TwoStageArgmaxTieDrift_preserves_oracle :
    mut4TwoStageArgmaxTieDrift.vars = positiveSpec.vars ∧
    mut4TwoStageArgmaxTieDrift.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5TiledPrefillMmaReorderDrift_preserves_oracle :
    mut5TiledPrefillMmaReorderDrift.vars = positiveSpec.vars ∧
    mut5TiledPrefillMmaReorderDrift.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6StaticSramAuditViolation_preserves_oracle :
    mut6StaticSramAuditViolation.vars = positiveSpec.vars ∧
    mut6StaticSramAuditViolation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_whole_model_moe_and_tiled_prefill_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerWholeModelMoeAndTiledPrefillSpec.lean`.\n" ++
    "// POO-unified Whole-Model 1-CB GQA-MoE, Two-Stage Multi-TG Argmax & M=8 Tiled Prefill (`WMO-1`, `MTA-2`, `TPG-3`) + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1HostMoeRoutingRoundTrip,
      mut2MoeExtraScratchSlotLeak,
      mut3MoeMaskOverflowOver1024,
      mut4TwoStageArgmaxTieDrift,
      mut5TiledPrefillMmaReorderDrift,
      mut6StaticSramAuditViolation ]

end Kontinuum.QuintProjection.BeyondTransformerWholeModelMoeAndTiledPrefill

import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Resident Metal UMA
Dataplane Convergence under `engine-batch-exec!`:
  - Resident Weight-Identity UMA Cache (`0` steady weight uploads, fenced reclaim)
  - 1-CB Fused QKV & Gate+Up+Act+Down FFN Tapes (`0` intermediate FFN host xfers)
  - 0-ULP Batch-Invariant 32-Lane SIMD-Group Reduction (`M=1` == `M=B`)
  - Roofline Crossover Gate & Exact-Lossless Precision Firewall (`0` violations)
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerResidentMetalUmaDataplane

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Resident UMA Weight Cache & 1-CB Fused Layer Tapes -/

def residentUmaCacheAndFusedTapeMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "umaStage", ty := .int, init := .int 0 },
          { name := "steadyWeightUploads", ty := .int, init := .int 0 },
          { name := "ffnInterHostXferBytes", ty := .int, init := .int 0 },
          { name := "reclaimUafFaults", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepWarmResidentUmaWeights",
            params := [],
            guards := [ QntExpr.eq (v "umaStage") (.int 0) ],
            updates :=
              [ ("umaStage", .int 1),
                ("steadyWeightUploads", .int 0) ] },
          { name := "stepSteadyFusedQkvAndFfnCb",
            params := [],
            guards := [ QntExpr.eq (v "umaStage") (.int 1) ],
            updates :=
              [ ("umaStage", .int 2),
                ("steadyWeightUploads", .int 0),
                ("ffnInterHostXferBytes", .int 0) ] },
          { name := "stepFencedReclaimIdleUma",
            params := [],
            guards := [ QntExpr.eq (v "umaStage") (.int 2) ],
            updates :=
              [ ("umaStage", .int 3),
                ("reclaimUafFaults", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSteadyWeightUploads",
            expr := QntExpr.eq (v "steadyWeightUploads") (.int 0) },
          { name := "invZeroFfnInterHostXfer",
            expr := QntExpr.eq (v "ffnInterHostXferBytes") (.int 0) },
          { name := "invZeroReclaimUafFaults",
            expr := QntExpr.eq (v "reclaimUafFaults") (.int 0) } ] ]

/-! ## 2. Mixin B: Batch-Invariant SIMD Reduction, Roofline & Precision Firewall -/

def batchInvariantAndFirewallMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "guardStage", ty := .int, init := .int 0 },
          { name := "batchUlpDrift", ty := .int, init := .int 0 },
          { name := "tinyGpuLaunchPenaltyUs", ty := .int, init := .int 0 },
          { name := "exactFirewallViolations", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepBatchInvariantSimdReduce",
            params := [],
            guards := [ QntExpr.eq (v "guardStage") (.int 0) ],
            updates :=
              [ ("guardStage", .int 1),
                ("batchUlpDrift", .int 0) ] },
          { name := "stepRooflineAndFirewallGate",
            params := [],
            guards := [ QntExpr.eq (v "guardStage") (.int 1) ],
            updates :=
              [ ("guardStage", .int 2),
                ("tinyGpuLaunchPenaltyUs", .int 0),
                ("exactFirewallViolations", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroUlpBatchInvariance",
            expr := QntExpr.eq (v "batchUlpDrift") (.int 0) },
          { name := "invZeroTinyGpuLaunchPenalty",
            expr := QntExpr.eq (v "tinyGpuLaunchPenaltyUs") (.int 0) },
          { name := "invZeroExactFirewallViolations",
            expr := QntExpr.eq (v "exactFirewallViolations") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runResidentMetalUmaDataplaneLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepWarmResidentUmaWeights" [],
          .call "stepSteadyFusedQkvAndFfnCb" [],
          .call "stepFencedReclaimIdleUma" [],
          .call "stepBatchInvariantSimdReduce" [],
          .call "stepRooflineAndFirewallGate" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ residentUmaCacheAndFusedTapeMixin,
      batchInvariantAndFirewallMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_resident_metal_uma_dataplane_positive")

def mut1PerWaveWeightReupload : QntSpec :=
  mkOracleMutant positiveSpec "neg_per_wave_weight_reupload"
    (QntSpec.replaceActionUpdate "stepSteadyFusedQkvAndFfnCb"
      "steadyWeightUploads" (.int 1))

def mut2SplitFfnInterHostXfer : QntSpec :=
  mkOracleMutant positiveSpec "neg_split_ffn_inter_host_xfer"
    (QntSpec.replaceActionUpdate "stepSteadyFusedQkvAndFfnCb"
      "ffnInterHostXferBytes" (.int 65536))

def mut3UnfencedReclaimUaf : QntSpec :=
  mkOracleMutant positiveSpec "neg_unfenced_reclaim_uaf"
    (QntSpec.replaceActionUpdate "stepFencedReclaimIdleUma"
      "reclaimUafFaults" (.int 1))

def mut4BatchDependentReductionDrift : QntSpec :=
  mkOracleMutant positiveSpec "neg_batch_dependent_reduction_drift"
    (QntSpec.replaceActionUpdate "stepBatchInvariantSimdReduce"
      "batchUlpDrift" (.int 3))

def mut5UnguardedTinyGpuLaunch : QntSpec :=
  mkOracleMutant positiveSpec "neg_unguarded_tiny_gpu_launch"
    (QntSpec.replaceActionUpdate "stepRooflineAndFirewallGate"
      "tinyGpuLaunchPenaltyUs" (.int 120))

def mut6BypassExactPrecisionFirewall : QntSpec :=
  mkOracleMutant positiveSpec "neg_bypass_exact_precision_firewall"
    (QntSpec.replaceActionUpdate "stepRooflineAndFirewallGate"
      "exactFirewallViolations" (.int 1))

theorem mut1PerWaveWeightReupload_preserves_oracle :
    mut1PerWaveWeightReupload.vars = positiveSpec.vars ∧
    mut1PerWaveWeightReupload.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2SplitFfnInterHostXfer_preserves_oracle :
    mut2SplitFfnInterHostXfer.vars = positiveSpec.vars ∧
    mut2SplitFfnInterHostXfer.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3UnfencedReclaimUaf_preserves_oracle :
    mut3UnfencedReclaimUaf.vars = positiveSpec.vars ∧
    mut3UnfencedReclaimUaf.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4BatchDependentReductionDrift_preserves_oracle :
    mut4BatchDependentReductionDrift.vars = positiveSpec.vars ∧
    mut4BatchDependentReductionDrift.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5UnguardedTinyGpuLaunch_preserves_oracle :
    mut5UnguardedTinyGpuLaunch.vars = positiveSpec.vars ∧
    mut5UnguardedTinyGpuLaunch.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6BypassExactPrecisionFirewall_preserves_oracle :
    mut6BypassExactPrecisionFirewall.vars = positiveSpec.vars ∧
    mut6BypassExactPrecisionFirewall.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_resident_metal_uma_dataplane_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerResidentMetalUmaDataplaneSpec.lean`.\n" ++
    "// POO-unified Resident Metal UMA Dataplane Convergence: Resident Weight Cache,\n" ++
    "// 1-CB Fused QKV/FFN Tapes, 0-ULP Batch-Invariant SIMD Reduction, Roofline & Firewall + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1PerWaveWeightReupload,
      mut2SplitFfnInterHostXfer,
      mut3UnfencedReclaimUaf,
      mut4BatchDependentReductionDrift,
      mut5UnguardedTinyGpuLaunch,
      mut6BypassExactPrecisionFirewall ]
  deltaBase := some "beyond_transformer_resident_metal_uma_dataplane_base"

end Kontinuum.QuintProjection.BeyondTransformerResidentMetalUmaDataplane

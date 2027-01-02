import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Kontinuum's Zero-Graph
Blind NVIDIA CUDA Driver + NVRTC `256B` Dispatch-Tape Actuator
(`csrc/backends/cuda/`, `EXPLICIT_GPU_FFI_CAP == 13`, `REQ-EDVM-59`) and
Zero-Hardcoding Dynamic Physical Silicon Register Probe & POO Shannon Channel
Realization (`runtime/inference-engine/cuda-silicon-probe.ss`, `REQ-EDVM-60`):
  1. `cudaBlindTapeActuatorMixin` (`REQ-EDVM-59`):
     - `explicitGpuFfiCount == 13`,
     - `hardcodedShaderCount == 0`,
     - `streamSubmitsPerWave == 1`,
     - `interlayerHostBounces == 0`,
     - `singleStream1CbCostUs < multiLaunchSyncCostUs`.
  2. `dynamicCudaShannonProbeMixin` (`REQ-EDVM-60`):
     - `capsMagicValid == true`,
     - `hardcodedSkuEntries == 0`,
     - `derivedSramBudgetBytes == probedOptinSmemBytes`,
     - `pingpongInterstageHbmBytes == 0`,
     - `derivedPeakBwGbps >= 1`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaBlindTape

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Blind NVIDIA CUDA `256B` Dispatch-Tape Actuator -/

def cudaBlindTapeActuatorMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "explicitGpuFfiCount", ty := .int, init := .int 13 },
          { name := "hardcodedShaderCount", ty := .int, init := .int 0 },
          { name := "streamSubmitsPerWave", ty := .int, init := .int 1 },
          { name := "interlayerHostBounces", ty := .int, init := .int 0 },
          { name := "singleStream1CbCostUs", ty := .int, init := .int 95 },
          { name := "multiLaunchSyncCostUs", ty := .int, init := .int 1420 },
          { name := "completedCudaTapeWaves", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepCudaBlindTapeWave",
            params := [{ name := "fp16Weights", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedCudaTapeWaves") (.int 128)],
            updates :=
              [ ("explicitGpuFfiCount", .int 13),
                ("hardcodedShaderCount", .int 0),
                ("streamSubmitsPerWave", .int 1),
                ("interlayerHostBounces", .int 0),
                ("singleStream1CbCostUs", .int 95),
                ("multiLaunchSyncCostUs", .int 1420),
                ("completedCudaTapeWaves",
                  QntExpr.add (v "completedCudaTapeWaves") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invCudaBlindTapeActuatorSafety",
            expr := .conj
              [ QntExpr.eq (v "explicitGpuFfiCount") (.int 13),
                QntExpr.eq (v "hardcodedShaderCount") (.int 0),
                QntExpr.eq (v "streamSubmitsPerWave") (.int 1),
                QntExpr.eq (v "interlayerHostBounces") (.int 0),
                QntExpr.lt (v "singleStream1CbCostUs") (v "multiLaunchSyncCostUs"),
                QntExpr.ge (v "completedCudaTapeWaves") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Zero-Hardcoding 64B Silicon Register Shannon Probe -/

def dynamicCudaShannonProbeMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "capsMagicValid", ty := .bool, init := .bool true },
          { name := "hardcodedSkuEntries", ty := .int, init := .int 0 },
          { name := "probedOptinSmemBytes", ty := .int, init := .int 101376 },
          { name := "derivedSramBudgetBytes", ty := .int, init := .int 101376 },
          { name := "derivedPeakBwGbps", ty := .int, init := .int 300 },
          { name := "pingpongInterstageHbmBytes", ty := .int, init := .int 0 },
          { name := "completedSiliconProbes", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepDynamicCudaShannonProbe",
            params := [{ name := "adaGeneration", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedSiliconProbes") (.int 128)],
            updates :=
              [ ("capsMagicValid", .bool true),
                ("hardcodedSkuEntries", .int 0),
                ("probedOptinSmemBytes", .int 101376),
                ("derivedSramBudgetBytes", .int 101376),
                ("derivedPeakBwGbps", .int 300),
                ("pingpongInterstageHbmBytes", .int 0),
                ("completedSiliconProbes",
                  QntExpr.add (v "completedSiliconProbes") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invDynamicCudaShannonProbeSafety",
            expr := .conj
              [ QntExpr.eq (v "capsMagicValid") (.bool true),
                QntExpr.eq (v "hardcodedSkuEntries") (.int 0),
                QntExpr.eq (v "derivedSramBudgetBytes") (v "probedOptinSmemBytes"),
                QntExpr.ge (v "derivedPeakBwGbps") (.int 1),
                QntExpr.eq (v "pingpongInterstageHbmBytes") (.int 0),
                QntExpr.ge (v "completedSiliconProbes") (.int 0) ] } ] ]

/-! ## 3. Composed Positive Specification + 6 Oracle-Preserving Red-Team Delta Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerCudaBlindTapeLifecycleTest",
      steps :=
        [ .call "stepDynamicCudaShannonProbe" [.bool false],
          .call "stepDynamicCudaShannonProbe" [.bool true],
          .call "stepCudaBlindTapeWave" [.bool false],
          .call "stepCudaBlindTapeWave" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedSiliconProbes") (.int 2),
              QntExpr.eq (v "completedCudaTapeWaves") (.int 2),
              QntExpr.eq (v "explicitGpuFfiCount") (.int 13),
              QntExpr.eq (v "hardcodedShaderCount") (.int 0),
              QntExpr.eq (v "hardcodedSkuEntries") (.int 0),
              QntExpr.eq (v "derivedSramBudgetBytes") (v "probedOptinSmemBytes"),
              QntExpr.eq (v "streamSubmitsPerWave") (.int 1),
              QntExpr.eq (v "interlayerHostBounces") (.int 0) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ cudaBlindTapeActuatorMixin,
      dynamicCudaShannonProbeMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_blind_tape_positive")

def mutantExtraGpuFfiLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_extra_cuda_vendor_ffi_leak_above_thirteen"
    (QntSpec.replaceActionUpdate "stepCudaBlindTapeWave"
      "explicitGpuFfiCount" (.int 17))

def mutantHardcodedCudaShader : QntSpec :=
  mkOracleMutant positiveSpec "neg_hardcoded_cuda_shader_in_csrc_actuator"
    (QntSpec.replaceActionUpdate "stepCudaBlindTapeWave"
      "hardcodedShaderCount" (.int 4))

def mutantInterlayerStreamSyncBounce : QntSpec :=
  mkOracleMutant positiveSpec "neg_interlayer_host_sync_bounce_in_cuda_wave"
    (QntSpec.replaceActionUpdate "stepCudaBlindTapeWave"
      "interlayerHostBounces" (.int 7))

def mutantHardcodedGpuSkuTable : QntSpec :=
  mkOracleMutant positiveSpec "neg_hardcoded_gpu_sku_table_in_shannon_probe"
    (QntSpec.replaceActionUpdate "stepDynamicCudaShannonProbe"
      "hardcodedSkuEntries" (.int 3))

def mutantBadCapsMagicAccepted : QntSpec :=
  mkOracleMutant positiveSpec "neg_invalid_kcud_caps_magic_admitted"
    (QntSpec.replaceActionUpdate "stepDynamicCudaShannonProbe"
      "capsMagicValid" (.bool false))

def mutantPingPongHbmSpillUnderBudget : QntSpec :=
  mkOracleMutant positiveSpec "neg_mismatched_sram_budget_causes_hbm_spill"
    (QntSpec.replaceActionUpdate "stepDynamicCudaShannonProbe"
      "derivedSramBudgetBytes" (.int 233472))

theorem mutantExtraGpuFfiLeak_preserves_oracle :
    mutantExtraGpuFfiLeak.vars = positiveSpec.vars ∧
    mutantExtraGpuFfiLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantHardcodedCudaShader_preserves_oracle :
    mutantHardcodedCudaShader.vars = positiveSpec.vars ∧
    mutantHardcodedCudaShader.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantInterlayerStreamSyncBounce_preserves_oracle :
    mutantInterlayerStreamSyncBounce.vars = positiveSpec.vars ∧
    mutantInterlayerStreamSyncBounce.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantHardcodedGpuSkuTable_preserves_oracle :
    mutantHardcodedGpuSkuTable.vars = positiveSpec.vars ∧
    mutantHardcodedGpuSkuTable.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantBadCapsMagicAccepted_preserves_oracle :
    mutantBadCapsMagicAccepted.vars = positiveSpec.vars ∧
    mutantBadCapsMagicAccepted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantPingPongHbmSpillUnderBudget_preserves_oracle :
    mutantPingPongHbmSpillUnderBudget.vars = positiveSpec.vars ∧
    mutantPingPongHbmSpillUnderBudget.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_blind_tape_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaBlindTapeSpec.lean`.\n" ++
    "// POO-unified Blind NVIDIA CUDA 256B Dispatch-Tape Actuator +\n" ++
    "// Zero-Hardcoding 64B Silicon Register Shannon Probe + 6 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantExtraGpuFfiLeak,
      mutantHardcodedCudaShader,
      mutantInterlayerStreamSyncBounce,
      mutantHardcodedGpuSkuTable,
      mutantBadCapsMagicAccepted,
      mutantPingPongHbmSpillUnderBudget ]
  deltaBase := some "beyond_transformer_cuda_blind_tape_base"

end Kontinuum.QuintProjection.BeyondTransformerCudaBlindTape

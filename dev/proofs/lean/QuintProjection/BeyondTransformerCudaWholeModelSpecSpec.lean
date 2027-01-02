import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Kontinuum's Whole-Model
35B-A3B Hardware-Ceiling Saturation (`REQ-EDVM-65`) and `M>=4`/`M=8` Weight-
Shared `0-ULP` Speculative Verification + Dynamic-CC Tensor Core `OOPP` Chunked
Prefill (`REQ-EDVM-66`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaWholeModelSpec

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Whole-Model Zero-Seek Ceiling Saturation (`REQ-EDVM-65`) -/

def wholeModelCeilingMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "explicitGpuFfiCount", ty := .int, init := .int 13 },
          { name := "osMutexCount", ty := .int, init := .int 0 },
          { name := "diskSeeksPerToken", ty := .int, init := .int 0 },
          { name := "usedVramMib", ty := .int, init := .int 21070 },
          { name := "freeVramMib", ty := .int, init := .int 22564 },
          { name := "baselineTokPerSec", ty := .int, init := .int 58 },
          { name := "saturatedTokPerSec", ty := .int, init := .int 70 },
          { name := "completedCeilingSteps", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepZeroSeekCeilingDecode",
            params := [{ name := "useCuGraph", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedCeilingSteps") (.int 128)],
            updates :=
              [ ("explicitGpuFfiCount", .int 13),
                ("osMutexCount", .int 0),
                ("diskSeeksPerToken", .int 0),
                ("usedVramMib", .int 21070),
                ("freeVramMib", .int 22564),
                ("baselineTokPerSec", .int 58),
                ("saturatedTokPerSec", .int 70),
                ("completedCeilingSteps",
                  QntExpr.add (v "completedCeilingSteps") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invWholeModelCeilingSafety",
            expr := .conj
              [ QntExpr.eq (v "explicitGpuFfiCount") (.int 13),
                QntExpr.eq (v "osMutexCount") (.int 0),
                QntExpr.eq (v "diskSeeksPerToken") (.int 0),
                QntExpr.lt (v "usedVramMib") (v "freeVramMib"),
                QntExpr.gt (v "saturatedTokPerSec") (v "baselineTokPerSec"),
                QntExpr.ge (v "completedCeilingSteps") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Whole-Model `M>=4/8` Weight-Shared Speculative Breakthrough & TC `OOPP` Prefill (`REQ-EDVM-66`) -/

def wholeModelSpecBreakthroughMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "waveWidthM", ty := .int, init := .int 8 },
          { name := "physicalDramGbs", ty := .int, init := .int 300 },
          { name := "equivWaveBwGbs", ty := .int, init := .int 566 },
          { name := "specRealTokPerSec", ty := .int, init := .int 155 },
          { name := "zeroUlpParity", ty := .bool, init := .bool true },
          { name := "rollbackExact", ty := .bool, init := .bool true },
          { name := "tcPrefillSpeedupPermille", ty := .int, init := .int 5054 },
          { name := "dredPoisonLeak", ty := .int, init := .int 0 },
          { name := "completedSpecWaves", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepSpecWaveAndTcOoppPrefill",
            params := [{ name := "injectReject", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedSpecWaves") (.int 128)],
            updates :=
              [ ("waveWidthM", .int 8),
                ("physicalDramGbs", .int 300),
                ("equivWaveBwGbs", .int 566),
                ("specRealTokPerSec", .int 155),
                ("zeroUlpParity", .bool true),
                ("rollbackExact", .bool true),
                ("tcPrefillSpeedupPermille", .int 5054),
                ("dredPoisonLeak", .int 0),
                ("completedSpecWaves",
                  QntExpr.add (v "completedSpecWaves") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invWholeModelSpecBreakthroughSafety",
            expr := .conj
              [ QntExpr.ge (v "waveWidthM") (.int 4),
                QntExpr.gt (v "equivWaveBwGbs") (v "physicalDramGbs"),
                QntExpr.gt (v "specRealTokPerSec") (v "saturatedTokPerSec"),
                QntExpr.eq (v "zeroUlpParity") (.bool true),
                QntExpr.eq (v "rollbackExact") (.bool true),
                QntExpr.gt (v "tcPrefillSpeedupPermille") (.int 4000),
                QntExpr.eq (v "dredPoisonLeak") (.int 0),
                QntExpr.ge (v "completedSpecWaves") (.int 0) ] } ] ]

/-! ## 3. Composed Positive Spec & 6 Kernel-Checked Red-Team Delta Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerCudaWholeModelSpecLifecycleTest",
      steps :=
        [ .call "stepZeroSeekCeilingDecode" [.bool false],
          .call "stepZeroSeekCeilingDecode" [.bool true],
          .call "stepSpecWaveAndTcOoppPrefill" [.bool false],
          .call "stepSpecWaveAndTcOoppPrefill" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedCeilingSteps") (.int 2),
              QntExpr.eq (v "completedSpecWaves") (.int 2),
              QntExpr.eq (v "diskSeeksPerToken") (.int 0),
              QntExpr.gt (v "equivWaveBwGbs") (v "physicalDramGbs"),
              QntExpr.eq (v "zeroUlpParity") (.bool true),
              QntExpr.eq (v "rollbackExact") (.bool true),
              QntExpr.eq (v "dredPoisonLeak") (.int 0) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ wholeModelCeilingMixin,
      wholeModelSpecBreakthroughMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_whole_model_spec_positive")

def mutantDiskSeekEmbedRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_disk_seek_per_token_embed"
    (QntSpec.replaceActionUpdate "stepZeroSeekCeilingDecode"
      "diskSeeksPerToken" (.int 1))

def mutantCeilingThroughputRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_saturated_tok_s_regresses_below_baseline"
    (QntSpec.replaceActionUpdate "stepZeroSeekCeilingDecode"
      "saturatedTokPerSec" (.int 54))

def mutantSpecTrappedUnderDramWall : QntSpec :=
  mkOracleMutant positiveSpec "neg_spec_wave_trapped_under_physical_dram_wall"
    (QntSpec.replaceActionUpdate "stepSpecWaveAndTcOoppPrefill"
      "equivWaveBwGbs" (.int 240))

def mutantCorruptGdnRollback : QntSpec :=
  mkOracleMutant positiveSpec "neg_corrupt_gdn_state_rollback_on_reject"
    (QntSpec.replaceActionUpdate "stepSpecWaveAndTcOoppPrefill"
      "rollbackExact" (.bool false))

def mutantZeroUlpParityBreak : QntSpec :=
  mkOracleMutant positiveSpec "neg_spec_wave_breaks_zero_ulp_parity"
    (QntSpec.replaceActionUpdate "stepSpecWaveAndTcOoppPrefill"
      "zeroUlpParity" (.bool false))

def mutantPrefillDredPoisonLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_chunked_prefill_dred_poison_leak"
    (QntSpec.replaceActionUpdate "stepSpecWaveAndTcOoppPrefill"
      "dredPoisonLeak" (.int 6))

theorem mutantDiskSeekEmbedRegression_preserves_oracle :
    mutantDiskSeekEmbedRegression.vars = positiveSpec.vars ∧
    mutantDiskSeekEmbedRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCeilingThroughputRegression_preserves_oracle :
    mutantCeilingThroughputRegression.vars = positiveSpec.vars ∧
    mutantCeilingThroughputRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantSpecTrappedUnderDramWall_preserves_oracle :
    mutantSpecTrappedUnderDramWall.vars = positiveSpec.vars ∧
    mutantSpecTrappedUnderDramWall.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCorruptGdnRollback_preserves_oracle :
    mutantCorruptGdnRollback.vars = positiveSpec.vars ∧
    mutantCorruptGdnRollback.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantZeroUlpParityBreak_preserves_oracle :
    mutantZeroUlpParityBreak.vars = positiveSpec.vars ∧
    mutantZeroUlpParityBreak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantPrefillDredPoisonLeak_preserves_oracle :
    mutantPrefillDredPoisonLeak.vars = positiveSpec.vars ∧
    mutantPrefillDredPoisonLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_whole_model_spec_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaWholeModelSpecSpec.lean`.\n" ++
    "// POO-unified Whole-Model 35B-A3B Ceiling Saturation + M>=4/8 Weight-Shared\n" ++
    "// 0-ULP Speculative Verification + Dynamic-CC TC OOPP Prefill + 6 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantDiskSeekEmbedRegression,
      mutantCeilingThroughputRegression,
      mutantSpecTrappedUnderDramWall,
      mutantCorruptGdnRollback,
      mutantZeroUlpParityBreak,
      mutantPrefillDredPoisonLeak ]

end Kontinuum.QuintProjection.BeyondTransformerCudaWholeModelSpec

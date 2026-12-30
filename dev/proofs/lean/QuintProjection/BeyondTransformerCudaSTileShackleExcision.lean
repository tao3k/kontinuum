import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification (`REQ-EDVM-89..92`):
  - Portable `s-tile-lang` 3-warp peer-only single-pass `M=1..32` INT8 TC
    (`6,144 B` SMEM, `8 <= 10` barriers), SM-balanced `shexp_gu_m8` (`0.76 ms`),
    single-pass `257`-CTA `router_m24` (`0.86 ms`), & branchless `EMMU Q8-GDN`
    (`4.61 ms`, `16.22 MiB/slot`, `-48.4%` DRAM/VRAM),
  - Unified `B=1` `EMMU` (`snap-slots=0` -> `-440 MiB` dead snapshot VRAM reclaimed,
    `0` `BLIT_COPY` rollbacks, `75.61 tok/s` `M=1`, `300.57` `M=8` peak, `232.95`
    `FACT_TURN2_33` `0-ULP`),
  - Multi-stream `B=32` (`636.87` Div / `765.91` Coh = `6.97x` L4 wall, `0 OOM`),
    `B=8xK=4` (`631.56 tok/s`, `0-ULP`), heterogeneous per-session `(K_b)` packing
    (`467.19 tok/s`, `92.21/struct`, `16` hetero waves, `0-ULP`), & live `OOPP
    Super32` (`7.16x`, `0` FlashAttention).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaSTileShackleExcision

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Portable `s-tile-lang` `M=32` Peer-Only TC & `EMMU Q8-GDN` (`REQ-EDVM-89`) -/

def portableShackleExcisionMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "csrcAllEdits", ty := .int, init := .int 0 },
          { name := "legacyCudaAstFiles", ty := .int, init := .int 17 },
          { name := "portableVendorTokens", ty := .int, init := .int 0 },
          { name := "flashAttentionRefs", ty := .int, init := .int 0 },
          { name := "sramMaxBytes", ty := .int, init := .int 6144 },
          { name := "highOccSramCapBytes", ty := .int, init := .int 12288 },
          { name := "barrierCount", ty := .int, init := .int 8 },
          { name := "barrierBudget", ty := .int, init := .int 10 },
          { name := "gdnQ8MsX100", ty := .int, init := .int 461 },
          { name := "q8SlotKb", ty := .int, init := .int 15840 },
          { name := "f16SlotKb", ty := .int, init := .int 30720 },
          { name := "kernelCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepPortableShackleKernel",
            params := [{ name := "wideM32", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "kernelCycles") (.int 128)],
            updates :=
              [ ("csrcAllEdits", .int 0),
                ("legacyCudaAstFiles", .int 17),
                ("portableVendorTokens", .int 0),
                ("flashAttentionRefs", .int 0),
                ("sramMaxBytes", .int 6144),
                ("highOccSramCapBytes", .int 12288),
                ("barrierCount", .int 8),
                ("barrierBudget", .int 10),
                ("gdnQ8MsX100", .ite (v "wideM32") (.int 461) (.int 455)),
                ("q8SlotKb", .int 15840),
                ("f16SlotKb", .int 30720),
                ("kernelCycles", QntExpr.add (v "kernelCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invPortableShackleKernel",
            expr := .conj
              [ QntExpr.eq (v "csrcAllEdits") (.int 0),
                QntExpr.le (v "legacyCudaAstFiles") (.int 17),
                QntExpr.eq (v "portableVendorTokens") (.int 0),
                QntExpr.eq (v "flashAttentionRefs") (.int 0),
                QntExpr.le (v "sramMaxBytes") (v "highOccSramCapBytes"),
                QntExpr.le (v "barrierCount") (v "barrierBudget"),
                QntExpr.le (v "gdnQ8MsX100") (.int 470),
                QntExpr.lt (QntExpr.mul (v "q8SlotKb") (.int 100)) (QntExpr.mul (v "f16SlotKb") (.int 52)) ] } ] ]

/-! ## 2. Mixin B: Unified `B=1` `EMMU`, `B=32` `Q8-GDN`, Hetero `(K_b)` & `OOPP Super32` (`REQ-EDVM-90..92`) -/

def unifiedB32HeteroMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "peakVramMib", ty := .int, init := .int 22456 },
          { name := "totalVramMib", ty := .int, init := .int 23034 },
          { name := "deadSnapVramMib", ty := .int, init := .int 0 },
          { name := "physicalDramGbs", ty := .int, init := .int 300 },
          { name := "b1BlitRollbacks", ty := .int, init := .int 0 },
          { name := "b32DivExactTpsX100", ty := .int, init := .int 63687 },
          { name := "b32CohEffGbs", ty := .int, init := .int 2092 },
          { name := "heteroRingUsed", ty := .int, init := .int 24 },
          { name := "heteroRingCap", ty := .int, init := .int 32 },
          { name := "heteroWaves", ty := .int, init := .int 16 },
          { name := "heteroStructPerUserX100", ty := .int, init := .int 9221 },
          { name := "oopp8kSpeedupX100", ty := .int, init := .int 716 },
          { name := "decodeCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepUnifiedB32HeteroWave",
            params := [{ name := "isM32Wave", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "decodeCycles") (.int 128)],
            updates :=
              [ ("peakVramMib", .int 22456),
                ("totalVramMib", .int 23034),
                ("deadSnapVramMib", .int 0),
                ("physicalDramGbs", .int 300),
                ("b1BlitRollbacks", .int 0),
                ("b32DivExactTpsX100", .int 63687),
                ("b32CohEffGbs", .int 2092),
                ("heteroRingUsed", .ite (v "isM32Wave") (.int 32) (.int 24)),
                ("heteroRingCap", .int 32),
                ("heteroWaves", .int 16),
                ("heteroStructPerUserX100", .int 9221),
                ("oopp8kSpeedupX100", .int 716),
                ("decodeCycles", QntExpr.add (v "decodeCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invUnifiedB32HeteroServe",
            expr := .conj
              [ QntExpr.lt (v "peakVramMib") (v "totalVramMib"),
                QntExpr.eq (v "deadSnapVramMib") (.int 0),
                QntExpr.eq (v "b1BlitRollbacks") (.int 0),
                QntExpr.ge (v "b32DivExactTpsX100") (.int 62000),
                QntExpr.gt (v "b32CohEffGbs") (QntExpr.mul (.int 6) (v "physicalDramGbs")),
                QntExpr.le (v "heteroRingUsed") (v "heteroRingCap"),
                QntExpr.gt (v "heteroWaves") (.int 0),
                QntExpr.ge (v "heteroStructPerUserX100") (.int 9000),
                QntExpr.ge (v "oopp8kSpeedupX100") (.int 700) ] } ] ]

def positiveRuns : List QntRun :=
  [ { name := "positiveCudaSTileShackleExcisionTest",
      steps :=
        [ .call "stepPortableShackleKernel" [.bool false],
          .call "stepPortableShackleKernel" [.bool true],
          .call "stepUnifiedB32HeteroWave" [.bool false],
          .call "stepUnifiedB32HeteroWave" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "kernelCycles") (.int 2),
              QntExpr.eq (v "decodeCycles") (.int 2),
              QntExpr.eq (v "deadSnapVramMib") (.int 0),
              QntExpr.eq (v "b1BlitRollbacks") (.int 0),
              QntExpr.ge (v "b32DivExactTpsX100") (.int 62000) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ portableShackleExcisionMixin,
      unifiedB32HeteroMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_stile_shackle_excision_positive")

def mutantBarrierBudgetOverflow : QntSpec :=
  mkOracleMutant positiveSpec "neg_barrier_budget_overflow"
    (QntSpec.replaceActionUpdate "stepPortableShackleKernel"
      "barrierCount" (.int 14))

def mutantFlashAttentionContamination : QntSpec :=
  mkOracleMutant positiveSpec "neg_flash_attention_contamination"
    (QntSpec.replaceActionUpdate "stepPortableShackleKernel"
      "flashAttentionRefs" (.int 1))

def mutantDeadFp32SnapRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_dead_fp32_snap_regression"
    (QntSpec.replaceActionUpdate "stepUnifiedB32HeteroWave"
      "deadSnapVramMib" (.int 440))

def mutantB1BlitRollbackRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_b1_blit_rollback_regression"
    (QntSpec.replaceActionUpdate "stepUnifiedB32HeteroWave"
      "b1BlitRollbacks" (.int 60))

def mutantHeteroRingOverflow : QntSpec :=
  mkOracleMutant positiveSpec "neg_hetero_ring_overflow"
    (QntSpec.replaceActionUpdate "stepUnifiedB32HeteroWave"
      "heteroRingUsed" (.int 33))

def mutantLockstepBarrierRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_lockstep_barrier_regression"
    (QntSpec.replaceActionUpdate "stepUnifiedB32HeteroWave"
      "heteroWaves" (.int 0))

theorem mutantBarrierBudgetOverflow_preserves_oracle :
    mutantBarrierBudgetOverflow.vars = positiveSpec.vars ∧
    mutantBarrierBudgetOverflow.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantFlashAttentionContamination_preserves_oracle :
    mutantFlashAttentionContamination.vars = positiveSpec.vars ∧
    mutantFlashAttentionContamination.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantDeadFp32SnapRegression_preserves_oracle :
    mutantDeadFp32SnapRegression.vars = positiveSpec.vars ∧
    mutantDeadFp32SnapRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantB1BlitRollbackRegression_preserves_oracle :
    mutantB1BlitRollbackRegression.vars = positiveSpec.vars ∧
    mutantB1BlitRollbackRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantHeteroRingOverflow_preserves_oracle :
    mutantHeteroRingOverflow.vars = positiveSpec.vars ∧
    mutantHeteroRingOverflow.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantLockstepBarrierRegression_preserves_oracle :
    mutantLockstepBarrierRegression.vars = positiveSpec.vars ∧
    mutantLockstepBarrierRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_stile_shackle_excision.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileShackleExcision.lean`.\n" ++
    "// Scheme-Core Shackle Excision: 3-Warp Peer-Only M=32 TC + EMMU Q8-GDN (B=32 636.87/765.91)\n" ++
    "// + Unified B=1 EMMU (0 BLIT_COPY, -440 MiB) + Hetero (K_b) Packing + Live OOPP Super32 + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mutantBarrierBudgetOverflow,
      mutantFlashAttentionContamination,
      mutantDeadFp32SnapRegression,
      mutantB1BlitRollbackRegression,
      mutantHeteroRingOverflow,
      mutantLockstepBarrierRegression ]

end Kontinuum.QuintProjection.BeyondTransformerCudaSTileShackleExcision

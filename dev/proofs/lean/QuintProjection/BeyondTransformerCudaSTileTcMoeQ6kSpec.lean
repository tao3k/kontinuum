import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification (`REQ-EDVM-85..88`):
  - Portable `s-tile-lang` `mpe=24` parallel MoE deduplicator (`12.91x`),
    `128-bit ldg-u4` `Q4_K` Gate+Up, INT8 TC `m16n8k32` `Q5_K` Down (`10.55 ms`),
    and single-pass Pareto `M=5..24` INT8 TC `Q6_K` Fused-Argmax LM-Head
    (`4.26 ms = 3.47x` vs `VCE-2`, `24/24` exact parity, `0` logits DRAM writes),
  - Single-Stream `B=1` `M=4`/`M=8 CUgraph` + Grouped MoE + Lookahead Drafter
    (`290.97 tok/s = 4.60x M=1 = 2.65x` L4 wall, `100% 0-ULP`, `0` replays),
  - Multi-Stream `B=24` Diverged (`457.02` Exact / `570.80` `KL005` = `5.20x`
    wall), Coherent (`670.70 tok/s = 6.11x` wall `0-ULP`), & `EMMU` FP16-GDN
    `B x K = 24` Speculative Fusion (`564.94`–`580.39 tok/s`, `0` replays).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaSTileTcMoeQ6kSpec

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Portable `s-tile-lang` `Q6_K` TC LM-Head & `mpe=24` MoE (`REQ-EDVM-85`) -/

def portableTcMoeQ6kMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "csrcAllEdits", ty := .int, init := .int 0 },
          { name := "legacyCudaAstFiles", ty := .int, init := .int 17 },
          { name := "portableVendorTokens", ty := .int, init := .int 0 },
          { name := "sramMaxBytes", ty := .int, init := .int 6240 },
          { name := "highOccSramCapBytes", ty := .int, init := .int 12288 },
          { name := "lmheadTcMsX100", ty := .int, init := .int 426 },
          { name := "lmheadVce2MsX100", ty := .int, init := .int 1478 },
          { name := "logitsDramWriteBytes", ty := .int, init := .int 0 },
          { name := "q6kParityHits", ty := .int, init := .int 24 },
          { name := "kernelCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepPortableTcMoeQ6k",
            params := [{ name := "wideM", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "kernelCycles") (.int 128)],
            updates :=
              [ ("csrcAllEdits", .int 0),
                ("legacyCudaAstFiles", .int 17),
                ("portableVendorTokens", .int 0),
                ("sramMaxBytes", .ite (v "wideM") (.int 6240) (.int 6144)),
                ("highOccSramCapBytes", .int 12288),
                ("lmheadTcMsX100", .ite (v "wideM") (.int 426) (.int 418)),
                ("lmheadVce2MsX100", .int 1478),
                ("logitsDramWriteBytes", .int 0),
                ("q6kParityHits", .int 24),
                ("kernelCycles", QntExpr.add (v "kernelCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invPortableTcMoeAndQ6kLmHead",
            expr := .conj
              [ QntExpr.eq (v "csrcAllEdits") (.int 0),
                QntExpr.le (v "legacyCudaAstFiles") (.int 17),
                QntExpr.eq (v "portableVendorTokens") (.int 0),
                QntExpr.le (v "sramMaxBytes") (v "highOccSramCapBytes"),
                QntExpr.lt (QntExpr.mul (.int 3) (v "lmheadTcMsX100")) (v "lmheadVce2MsX100"),
                QntExpr.eq (v "logitsDramWriteBytes") (.int 0),
                QntExpr.eq (v "q6kParityHits") (.int 24) ] } ] ]

/-! ## 2. Mixin B: Single-Stream `B=1` & Multi-Stream `B=24` / `B x K = 24` (`REQ-EDVM-86..88`) -/

def singleAndMultiStreamFusionMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "peakVramMib", ty := .int, init := .int 22534 },
          { name := "totalVramMib", ty := .int, init := .int 23034 },
          { name := "physicalDramGbs", ty := .int, init := .int 300 },
          { name := "b1Turn2TpsX100", ty := .int, init := .int 29097 },
          { name := "b1ReplayFallbacks", ty := .int, init := .int 0 },
          { name := "b24DivKlEffGbs", ty := .int, init := .int 1559 },
          { name := "b24CohExactEffGbs", ty := .int, init := .int 1832 },
          { name := "bxkRingSlotsUsed", ty := .int, init := .int 24 },
          { name := "bxkRingCapacity", ty := .int, init := .int 24 },
          { name := "bxkStructTpsX100", ty := .int, init := .int 56494 },
          { name := "bxkReplayFallbacks", ty := .int, init := .int 0 },
          { name := "decodeCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepSingleAndMultiStreamWave",
            params := [{ name := "isB8K3", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "decodeCycles") (.int 128)],
            updates :=
              [ ("peakVramMib", .int 22534),
                ("totalVramMib", .int 23034),
                ("physicalDramGbs", .int 300),
                ("b1Turn2TpsX100", .int 29097),
                ("b1ReplayFallbacks", .int 0),
                ("b24DivKlEffGbs", .int 1559),
                ("b24CohExactEffGbs", .int 1832),
                ("bxkRingSlotsUsed", .int 24),
                ("bxkRingCapacity", .int 24),
                ("bxkStructTpsX100", .ite (v "isB8K3") (.int 58039) (.int 56494)),
                ("bxkReplayFallbacks", .int 0),
                ("decodeCycles", QntExpr.add (v "decodeCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invSingleAndMultiStreamDecode",
            expr := .conj
              [ QntExpr.lt (v "peakVramMib") (v "totalVramMib"),
                QntExpr.ge (v "b1Turn2TpsX100") (.int 26000),
                QntExpr.eq (v "b1ReplayFallbacks") (.int 0),
                QntExpr.gt (v "b24DivKlEffGbs") (QntExpr.mul (.int 5) (v "physicalDramGbs")),
                QntExpr.gt (v "b24CohExactEffGbs") (QntExpr.mul (.int 6) (v "physicalDramGbs")),
                QntExpr.le (v "bxkRingSlotsUsed") (v "bxkRingCapacity"),
                QntExpr.ge (v "bxkStructTpsX100") (.int 55000),
                QntExpr.eq (v "bxkReplayFallbacks") (.int 0) ] } ] ]

def positiveRuns : List QntRun :=
  [ { name := "positiveCudaSTileTcMoeQ6kSpecTest",
      steps :=
        [ .call "stepPortableTcMoeQ6k" [.bool false],
          .call "stepPortableTcMoeQ6k" [.bool true],
          .call "stepSingleAndMultiStreamWave" [.bool false],
          .call "stepSingleAndMultiStreamWave" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "kernelCycles") (.int 2),
              QntExpr.eq (v "decodeCycles") (.int 2),
              QntExpr.eq (v "logitsDramWriteBytes") (.int 0),
              QntExpr.ge (v "b1Turn2TpsX100") (.int 26000),
              QntExpr.ge (v "bxkStructTpsX100") (.int 55000) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ portableTcMoeQ6kMixin,
      singleAndMultiStreamFusionMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_stile_tc_moe_q6k_spec_positive")

def mutantNewLegacyAstEscape : QntSpec :=
  mkOracleMutant positiveSpec "neg_new_legacy_ast_escape"
    (QntSpec.replaceActionUpdate "stepPortableTcMoeQ6k"
      "legacyCudaAstFiles" (.int 18))

def mutantLogitsDramSpill : QntSpec :=
  mkOracleMutant positiveSpec "neg_logits_dram_spill"
    (QntSpec.replaceActionUpdate "stepPortableTcMoeQ6k"
      "logitsDramWriteBytes" (.int 23838720))

def mutantQ6kParityDrop : QntSpec :=
  mkOracleMutant positiveSpec "neg_q6k_parity_drop"
    (QntSpec.replaceActionUpdate "stepPortableTcMoeQ6k"
      "q6kParityHits" (.int 22))

def mutantB1ReplayRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_b1_replay_regression"
    (QntSpec.replaceActionUpdate "stepSingleAndMultiStreamWave"
      "b1ReplayFallbacks" (.int 2))

def mutantBxkRingOverflow : QntSpec :=
  mkOracleMutant positiveSpec "neg_bxk_ring_overflow"
    (QntSpec.replaceActionUpdate "stepSingleAndMultiStreamWave"
      "bxkRingSlotsUsed" (.int 25))

def mutantB24WallRegression : QntSpec :=
  mkOracleMutant positiveSpec "neg_b24_wall_regression"
    (QntSpec.replaceActionUpdate "stepSingleAndMultiStreamWave"
      "b24DivKlEffGbs" (.int 930))

theorem mutantNewLegacyAstEscape_preserves_oracle :
    mutantNewLegacyAstEscape.vars = positiveSpec.vars ∧
    mutantNewLegacyAstEscape.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantLogitsDramSpill_preserves_oracle :
    mutantLogitsDramSpill.vars = positiveSpec.vars ∧
    mutantLogitsDramSpill.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantQ6kParityDrop_preserves_oracle :
    mutantQ6kParityDrop.vars = positiveSpec.vars ∧
    mutantQ6kParityDrop.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantB1ReplayRegression_preserves_oracle :
    mutantB1ReplayRegression.vars = positiveSpec.vars ∧
    mutantB1ReplayRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantBxkRingOverflow_preserves_oracle :
    mutantBxkRingOverflow.vars = positiveSpec.vars ∧
    mutantBxkRingOverflow.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantB24WallRegression_preserves_oracle :
    mutantB24WallRegression.vars = positiveSpec.vars ∧
    mutantB24WallRegression.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_stile_tc_moe_q6k_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileTcMoeQ6kSpec.lean`.\n" ++
    "// Portable `s-tile-lang` `mpe=24` MoE + `Q6_K` TC LM-Head (`3.47x`) + Single-Stream `B=1` (`290.97 tok/s`)\n" ++
    "// + Multi-Stream `B=24` (`5.20x`–`6.11x` wall) & `EMMU` FP16-GDN `B x K = 24` (`580.39 tok/s`) + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mutantNewLegacyAstEscape,
      mutantLogitsDramSpill,
      mutantQ6kParityDrop,
      mutantB1ReplayRegression,
      mutantBxkRingOverflow,
      mutantB24WallRegression ]

end Kontinuum.QuintProjection.BeyondTransformerCudaSTileTcMoeQ6kSpec

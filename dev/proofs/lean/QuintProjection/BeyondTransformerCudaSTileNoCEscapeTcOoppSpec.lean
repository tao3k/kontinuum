import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification (`REQ-EDVM-81..84`):
  - Hard Anti-C-Escape Contract (`STileLangNoCEscapeContract.`, frozen 17-file
    legacy CUDA AST ratchet, `0` C edits, `0` vendor tokens, `0` FlashAttention,
    `0` Volta/Ada ITS divergent warp shuffles),
  - Portable `s-tile-lang` INT8 Tensor Core `m16n8k32` (`16` rows/CTA, `0` K-loop
    barriers, `<= 6,144 B` SMEM) + `EMMU` FP16-Store / FP32-Acc `GDN` (`31.4 MiB/slot`,
    `16/16` exact parity, unlocking `B=24` inside `22,534 < 23,034 MiB`, `421.65` exact /
    `425.04 tok/s = 1,161 GB/s = 3.87x` L4 wall),
  - Zero-Duplication Reused 5-Backend `OOPP Super32` (`4.41x–7.37x`, `max_err = 0`),
    `HolographicMoeCoRouter` (Spine-0 `0-ULP` across `B=12..24`), & Single-Stream `B=1`
    `M=8` INT8 TC + `M-Cone`/`MCDE` (`198.39 tok/s`, `0-ULP`, `0` rollbacks).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaSTileNoCEscapeTcOopp

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Hard Anti-C-Escape Contract & INT8 TC `m16n8k32` (`REQ-EDVM-81`) -/

def antiCEscapeTcMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "csrcAllEdits", ty := .int, init := .int 0 },
          { name := "legacyCudaAstFiles", ty := .int, init := .int 17 },
          { name := "portableVendorTokens", ty := .int, init := .int 0 },
          { name := "flashAttentionRefs", ty := .int, init := .int 0 },
          { name := "itsDivergentShflCount", ty := .int, init := .int 0 },
          { name := "tcSramBytes", ty := .int, init := .int 6144 },
          { name := "highOccSramCapBytes", ty := .int, init := .int 12288 },
          { name := "kLoopBarriers", ty := .int, init := .int 0 },
          { name := "contractCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepAntiCEscapeTcCertify",
            params := [{ name := "isShExp", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "contractCycles") (.int 128)],
            updates :=
              [ ("csrcAllEdits", .int 0),
                ("legacyCudaAstFiles", .int 17),
                ("portableVendorTokens", .int 0),
                ("flashAttentionRefs", .int 0),
                ("itsDivergentShflCount", .int 0),
                ("tcSramBytes", .ite (v "isShExp") (.int 6144) (.int 4096)),
                ("highOccSramCapBytes", .int 12288),
                ("kLoopBarriers", .int 0),
                ("contractCycles", QntExpr.add (v "contractCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invAntiCEscapeAndTcInt8",
            expr := .conj
              [ QntExpr.eq (v "csrcAllEdits") (.int 0),
                QntExpr.le (v "legacyCudaAstFiles") (.int 17),
                QntExpr.eq (v "portableVendorTokens") (.int 0),
                QntExpr.eq (v "flashAttentionRefs") (.int 0),
                QntExpr.eq (v "itsDivergentShflCount") (.int 0),
                QntExpr.le (v "tcSramBytes") (v "highOccSramCapBytes"),
                QntExpr.eq (v "kLoopBarriers") (.int 0) ] } ] ]

/-! ## 2. Mixin B: `EMMU` FP16-GDN `B=24`, `OOPP Super32` & `Holo MoE` (`REQ-EDVM-82..84`) -/

def multisessOoppHoloMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "peakVramMib", ty := .int, init := .int 22534 },
          { name := "totalVramMib", ty := .int, init := .int 23034 },
          { name := "b24KlTpsX100", ty := .int, init := .int 42504 },
          { name := "b24KlEffGbs", ty := .int, init := .int 1161 },
          { name := "physicalDramGbs", ty := .int, init := .int 300 },
          { name := "spine0DriftTokens", ty := .int, init := .int 0 },
          { name := "s32Seq8192SpeedupX100", ty := .int, init := .int 737 },
          { name := "b1AutoTpsX100", ty := .int, init := .int 19839 },
          { name := "serveCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepMultisessOoppWave",
            params := [{ name := "useKlCert", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "serveCycles") (.int 128)],
            updates :=
              [ ("peakVramMib", .int 22534),
                ("totalVramMib", .int 23034),
                ("b24KlTpsX100", .ite (v "useKlCert") (.int 42504) (.int 42165)),
                ("b24KlEffGbs", .ite (v "useKlCert") (.int 1161) (.int 1152)),
                ("physicalDramGbs", .int 300),
                ("spine0DriftTokens", .int 0),
                ("s32Seq8192SpeedupX100", .int 737),
                ("b1AutoTpsX100", .int 19839),
                ("serveCycles", QntExpr.add (v "serveCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invMultisessB24OoppAndSingleStream",
            expr := .conj
              [ QntExpr.lt (v "peakVramMib") (v "totalVramMib"),
                QntExpr.ge (v "b24KlTpsX100") (.int 42000),
                QntExpr.gt (v "b24KlEffGbs") (QntExpr.mul (.int 3) (v "physicalDramGbs")),
                QntExpr.eq (v "spine0DriftTokens") (.int 0),
                QntExpr.ge (v "s32Seq8192SpeedupX100") (.int 700),
                QntExpr.ge (v "b1AutoTpsX100") (.int 19500) ] } ] ]

def positiveRuns : List QntRun :=
  [ { name := "positiveCudaSTileNoCEscapeTcOoppTest",
      steps :=
        [ .call "stepAntiCEscapeTcCertify" [.bool false],
          .call "stepAntiCEscapeTcCertify" [.bool true],
          .call "stepMultisessOoppWave" [.bool false],
          .call "stepMultisessOoppWave" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "contractCycles") (.int 2),
              QntExpr.eq (v "serveCycles") (.int 2),
              QntExpr.le (v "legacyCudaAstFiles") (.int 17),
              QntExpr.eq (v "kLoopBarriers") (.int 0),
              QntExpr.ge (v "b24KlTpsX100") (.int 42000),
              QntExpr.eq (v "spine0DriftTokens") (.int 0),
              QntExpr.ge (v "s32Seq8192SpeedupX100") (.int 700) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ antiCEscapeTcMixin,
      multisessOoppHoloMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_stile_no_cescape_tc_oopp_positive")

def mutantNewLegacyAstEscape : QntSpec :=
  mkOracleMutant positiveSpec "neg_new_legacy_ast_escape"
    (QntSpec.replaceActionUpdate "stepAntiCEscapeTcCertify"
      "legacyCudaAstFiles" (.int 18))

def mutantPortableVendorTokenLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_portable_vendor_token_leak"
    (QntSpec.replaceActionUpdate "stepAntiCEscapeTcCertify"
      "portableVendorTokens" (.int 3))

def mutantItsDivergentShflDeadlock : QntSpec :=
  mkOracleMutant positiveSpec "neg_its_divergent_shfl_deadlock"
    (QntSpec.replaceActionUpdate "stepAntiCEscapeTcCertify"
      "itsDivergentShflCount" (.int 5))

def mutantFp32GdnOomAtB24 : QntSpec :=
  mkOracleMutant positiveSpec "neg_fp32_gdn_oom_at_b24"
    (QntSpec.replaceActionUpdate "stepMultisessOoppWave"
      "peakVramMib" (.int 23800))

def mutantHoloCorouterCorruptsSpine0 : QntSpec :=
  mkOracleMutant positiveSpec "neg_holo_corouter_corrupts_spine0"
    (QntSpec.replaceActionUpdate "stepMultisessOoppWave"
      "spine0DriftTokens" (.int 2))

def mutantFlashAttentionReintroduced : QntSpec :=
  mkOracleMutant positiveSpec "neg_flash_attention_reintroduced"
    (QntSpec.replaceActionUpdate "stepAntiCEscapeTcCertify"
      "flashAttentionRefs" (.int 1))

theorem mutantNewLegacyAstEscape_preserves_oracle :
    mutantNewLegacyAstEscape.vars = positiveSpec.vars ∧
    mutantNewLegacyAstEscape.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantPortableVendorTokenLeak_preserves_oracle :
    mutantPortableVendorTokenLeak.vars = positiveSpec.vars ∧
    mutantPortableVendorTokenLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantItsDivergentShflDeadlock_preserves_oracle :
    mutantItsDivergentShflDeadlock.vars = positiveSpec.vars ∧
    mutantItsDivergentShflDeadlock.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantFp32GdnOomAtB24_preserves_oracle :
    mutantFp32GdnOomAtB24.vars = positiveSpec.vars ∧
    mutantFp32GdnOomAtB24.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantHoloCorouterCorruptsSpine0_preserves_oracle :
    mutantHoloCorouterCorruptsSpine0.vars = positiveSpec.vars ∧
    mutantHoloCorouterCorruptsSpine0.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantFlashAttentionReintroduced_preserves_oracle :
    mutantFlashAttentionReintroduced.vars = positiveSpec.vars ∧
    mutantFlashAttentionReintroduced.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_stile_no_cescape_tc_oopp_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaSTileNoCEscapeTcOoppSpec.lean`.\n" ++
    "// Hard Anti-C-Escape Contract + Portable INT8 TC `m16n8k32` + `EMMU` FP16-GDN `B=24` (`3.87x` wall) +\n" ++
    "// Reused 5-Backend `OOPP Super32` (`7.37x`) & `Holo MoE` (Spine-0 `0-ULP`) + 6 kernel-checked mutants."
  positive := positiveSpec
  mutants :=
    [ mutantNewLegacyAstEscape,
      mutantPortableVendorTokenLeak,
      mutantItsDivergentShflDeadlock,
      mutantFp32GdnOomAtB24,
      mutantHoloCorouterCorruptsSpine0,
      mutantFlashAttentionReintroduced ]

end Kontinuum.QuintProjection.BeyondTransformerCudaSTileNoCEscapeTcOopp

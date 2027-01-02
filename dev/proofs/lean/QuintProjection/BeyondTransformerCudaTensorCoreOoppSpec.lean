import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Kontinuum's Dynamic-CC
Tensor Core (`mma.sync.aligned.m16n8k16`) Prefill + Native `OOPP x EMMU-KV`
Block-Sparse Tensor Core Attention (`REQ-EDVM-63`) and Zero-PyTorch-Tax
Whole-Model `1-CB`/`CUgraph` In-VRAM Serving + Async `bit 29`/`bit 55`
Double-Buffered Over-VRAM Streaming (`REQ-EDVM-64`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaTensorCoreOopp

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Dynamic-CC Tensor Core MMA Prefill & Native OOPP Block-Sparse Attention -/

def dynamicTensorCoreOoppMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "probedCcMajor", ty := .int, init := .int 8 },
          { name := "fp32AccumAuditClean", ty := .bool, init := .bool true },
          { name := "simtPrefillGflops", ty := .int, init := .int 2019 },
          { name := "tcPrefillGflops", ty := .int, init := .int 37869 },
          { name := "totalKvBlocks", ty := .int, init := .int 128 },
          { name := "activeOoppBlocks", ty := .int, init := .int 20 },
          { name := "dredPoisonLeak", ty := .int, init := .int 0 },
          { name := "completedOoppTcWaves", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepDynamicTcOoppPrefillWave",
            params := [{ name := "causalMask", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedOoppTcWaves") (.int 128)],
            updates :=
              [ ("probedCcMajor", .int 8),
                ("fp32AccumAuditClean", .bool true),
                ("simtPrefillGflops", .int 2019),
                ("tcPrefillGflops", .int 37869),
                ("totalKvBlocks", .int 128),
                ("activeOoppBlocks", .int 20),
                ("dredPoisonLeak", .int 0),
                ("completedOoppTcWaves",
                  QntExpr.add (v "completedOoppTcWaves") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invDynamicTensorCoreOoppSafety",
            expr := .conj
              [ QntExpr.ge (v "probedCcMajor") (.int 8),
                QntExpr.eq (v "fp32AccumAuditClean") (.bool true),
                QntExpr.gt (v "tcPrefillGflops") (v "simtPrefillGflops"),
                QntExpr.lt (v "activeOoppBlocks") (v "totalKvBlocks"),
                QntExpr.eq (v "dredPoisonLeak") (.int 0),
                QntExpr.ge (v "completedOoppTcWaves") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Whole-Model `1-CB`/`CUgraph` In-VRAM Fit & Async `bit 29`/`bit 55` Overlap -/

def wholeModelCuGraphAsyncMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "explicitGpuFfiCount", ty := .int, init := .int 13 },
          { name := "osMutexCount", ty := .int, init := .int 0 },
          { name := "pytorchTaxMib", ty := .int, init := .int 0 },
          { name := "usedVramMib", ty := .int, init := .int 20555 },
          { name := "freeVramMib", ty := .int, init := .int 22564 },
          { name := "syncSerialMs", ty := .int, init := .int 358 },
          { name := "asyncOverlapMs", ty := .int, init := .int 294 },
          { name := "allSmCoalescedRouter", ty := .bool, init := .bool true },
          { name := "completedWholeModelSteps", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepWholeModelCuGraphAndAsyncStream",
            params := [{ name := "useCuGraph", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedWholeModelSteps") (.int 128)],
            updates :=
              [ ("explicitGpuFfiCount", .int 13),
                ("osMutexCount", .int 0),
                ("pytorchTaxMib", .int 0),
                ("usedVramMib", .int 20555),
                ("freeVramMib", .int 22564),
                ("syncSerialMs", .int 358),
                ("asyncOverlapMs", .int 294),
                ("allSmCoalescedRouter", .bool true),
                ("completedWholeModelSteps",
                  QntExpr.add (v "completedWholeModelSteps") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invWholeModelCuGraphAndAsyncSafety",
            expr := .conj
              [ QntExpr.eq (v "explicitGpuFfiCount") (.int 13),
                QntExpr.eq (v "osMutexCount") (.int 0),
                QntExpr.eq (v "pytorchTaxMib") (.int 0),
                QntExpr.lt (v "usedVramMib") (v "freeVramMib"),
                QntExpr.lt (v "asyncOverlapMs") (v "syncSerialMs"),
                QntExpr.eq (v "allSmCoalescedRouter") (.bool true),
                QntExpr.ge (v "completedWholeModelSteps") (.int 0) ] } ] ]

/-! ## 3. Composed Positive Spec & 6 Kernel-Checked Red-Team Delta Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerCudaTensorCoreOoppLifecycleTest",
      steps :=
        [ .call "stepDynamicTcOoppPrefillWave" [.bool true],
          .call "stepDynamicTcOoppPrefillWave" [.bool false],
          .call "stepWholeModelCuGraphAndAsyncStream" [.bool false],
          .call "stepWholeModelCuGraphAndAsyncStream" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedOoppTcWaves") (.int 2),
              QntExpr.eq (v "completedWholeModelSteps") (.int 2),
              QntExpr.ge (v "probedCcMajor") (.int 8),
              QntExpr.lt (v "activeOoppBlocks") (v "totalKvBlocks"),
              QntExpr.eq (v "dredPoisonLeak") (.int 0),
              QntExpr.eq (v "pytorchTaxMib") (.int 0),
              QntExpr.lt (v "usedVramMib") (v "freeVramMib"),
              QntExpr.lt (v "asyncOverlapMs") (v "syncSerialMs") ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ dynamicTensorCoreOoppMixin,
      wholeModelCuGraphAsyncMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_tensorcore_oopp_positive")

def mutantFp16AccumViolation : QntSpec :=
  mkOracleMutant positiveSpec "neg_fp16_accum_in_tensorcore_mma"
    (QntSpec.replaceActionUpdate "stepDynamicTcOoppPrefillWave"
      "fp32AccumAuditClean" (.bool false))

def mutantDenseFlashAttnFallback : QntSpec :=
  mkOracleMutant positiveSpec "neg_dense_flash_attention_o_l2_trap"
    (QntSpec.replaceActionUpdate "stepDynamicTcOoppPrefillWave"
      "activeOoppBlocks" (.int 128))

def mutantDredPoisonLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_dred_retracted_block_poison_leak"
    (QntSpec.replaceActionUpdate "stepDynamicTcOoppPrefillWave"
      "dredPoisonLeak" (.int 4))

def mutantPytorchVramOomTax : QntSpec :=
  mkOracleMutant positiveSpec "neg_pytorch_vram_tax_overflows_l4"
    (QntSpec.replaceActionUpdate "stepWholeModelCuGraphAndAsyncStream"
      "usedVramMib" (.int 23755))

def mutantUnoverlappedSerialCopy : QntSpec :=
  mkOracleMutant positiveSpec "neg_unoverlapped_serial_pcie_dma"
    (QntSpec.replaceActionUpdate "stepWholeModelCuGraphAndAsyncStream"
      "asyncOverlapMs" (.int 390))

def mutantSingleBlockUncoalescedRouter : QntSpec :=
  mkOracleMutant positiveSpec "neg_single_block_uncoalesced_moe_router"
    (QntSpec.replaceActionUpdate "stepWholeModelCuGraphAndAsyncStream"
      "allSmCoalescedRouter" (.bool false))

theorem mutantFp16AccumViolation_preserves_oracle :
    mutantFp16AccumViolation.vars = positiveSpec.vars ∧
    mutantFp16AccumViolation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantDenseFlashAttnFallback_preserves_oracle :
    mutantDenseFlashAttnFallback.vars = positiveSpec.vars ∧
    mutantDenseFlashAttnFallback.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantDredPoisonLeak_preserves_oracle :
    mutantDredPoisonLeak.vars = positiveSpec.vars ∧
    mutantDredPoisonLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantPytorchVramOomTax_preserves_oracle :
    mutantPytorchVramOomTax.vars = positiveSpec.vars ∧
    mutantPytorchVramOomTax.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantUnoverlappedSerialCopy_preserves_oracle :
    mutantUnoverlappedSerialCopy.vars = positiveSpec.vars ∧
    mutantUnoverlappedSerialCopy.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantSingleBlockUncoalescedRouter_preserves_oracle :
    mutantSingleBlockUncoalescedRouter.vars = positiveSpec.vars ∧
    mutantSingleBlockUncoalescedRouter.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_tensorcore_oopp_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaTensorCoreOoppSpec.lean`.\n" ++
    "// POO-unified Dynamic-CC Tensor Core MMA + Native OOPP x EMMU-KV Block-Sparse\n" ++
    "// Attention + Whole-Model 1-CB/CUgraph & Async Double-Buffer + 6 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantFp16AccumViolation,
      mutantDenseFlashAttnFallback,
      mutantDredPoisonLeak,
      mutantPytorchVramOomTax,
      mutantUnoverlappedSerialCopy,
      mutantSingleBlockUncoalescedRouter ]
  deltaBase := some "beyond_transformer_cuda_tensorcore_oopp_base"

end Kontinuum.QuintProjection.BeyondTransformerCudaTensorCoreOopp

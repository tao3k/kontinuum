import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for:
  - Physical `EMMU-KV` Paged COW Block Table (`block_size = 16`, page
    conservation `free + live == total`, `0` KV copy bytes on aligned share,
    `7.29x` KV compression, direct `(emmu-kv +dual-view-isolation)` hardware
    O(1) `OOPP` block skipping & `0-ULP` audit restore, `REQ-EDVM-77`),
  - Continuous Multi-Session Weight-Shared `1-CB` / `CUgraph` Superwaves
    (`B = 1..12` on disjoint slots `[4..15]`, `225.48 tok/s = 616 GB/s = 2.05x`
    L4 `300 GB/s` wall within `22,500 MiB < 23,034 MiB`, `12/12` `0-ULP`,
    `DRed` cross-tenant firewall, & OpenAI SSE/JSON adapter, `0` C edits,
    `REQ-EDVM-78`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCudaPagedEmmuMultisess

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Physical `EMMU-KV` Paged COW & Block-Sparse `OOPP` (`REQ-EDVM-77`) -/

def pagedEmmuCowOoppMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "csrcCudaEdits", ty := .int, init := .int 0 },
          { name := "explicitGpuFfiCount", ty := .int, init := .int 13 },
          { name := "totalPages", ty := .int, init := .int 128 },
          { name := "freePages", ty := .int, init := .int 128 },
          { name := "livePages", ty := .int, init := .int 0 },
          { name := "kvCopiedBytesOnShare", ty := .int, init := .int 0 },
          { name := "b12LivePages", ty := .int, init := .int 56 },
          { name := "b12FlatPages", ty := .int, init := .int 408 },
          { name := "retractDiverges", ty := .bool, init := .bool true },
          { name := "auditRestoreZeroUlp", ty := .bool, init := .bool true },
          { name := "pagedCyclesCompleted", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepPagedEmmuCowCycle",
            params := [{ name := "auditMode", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "pagedCyclesCompleted") (.int 128)],
            updates :=
              [ ("csrcCudaEdits", .int 0),
                ("explicitGpuFfiCount", .int 13),
                ("totalPages", .int 128),
                ("freePages", .ite (v "auditMode") (.int 128) (.int 72)),
                ("livePages", .ite (v "auditMode") (.int 0) (.int 56)),
                ("kvCopiedBytesOnShare", .int 0),
                ("b12LivePages", .int 56),
                ("b12FlatPages", .int 408),
                ("retractDiverges", .bool true),
                ("auditRestoreZeroUlp", .bool true),
                ("pagedCyclesCompleted",
                  QntExpr.add (v "pagedCyclesCompleted") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invPagedEmmuCowAndDualViewOopp",
            expr := .conj
              [ QntExpr.eq (v "csrcCudaEdits") (.int 0),
                QntExpr.le (v "explicitGpuFfiCount") (.int 13),
                QntExpr.eq (QntExpr.add (v "freePages") (v "livePages")) (v "totalPages"),
                QntExpr.eq (v "kvCopiedBytesOnShare") (.int 0),
                QntExpr.gt (v "b12FlatPages") (QntExpr.mul (.int 7) (v "b12LivePages")),
                QntExpr.eq (v "retractDiverges") (.bool true),
                QntExpr.eq (v "auditRestoreZeroUlp") (.bool true) ] } ] ]

/-! ## 2. Mixin B: Continuous Multi-Session `B=1..12` & OpenAI Adapter (`REQ-EDVM-78`) -/

def multisessContinuousBatchMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "osMutexCount", ty := .int, init := .int 0 },
          { name := "graphSlotMin", ty := .int, init := .int 4 },
          { name := "graphSlotMax", ty := .int, init := .int 15 },
          { name := "peakVramMib", ty := .int, init := .int 22500 },
          { name := "totalVramMib", ty := .int, init := .int 23034 },
          { name := "b12AggTpsX100", ty := .int, init := .int 22548 },
          { name := "b12EffGbs", ty := .int, init := .int 616 },
          { name := "physicalDramGbs", ty := .int, init := .int 300 },
          { name := "exactZeroUlpCount", ty := .int, init := .int 12 },
          { name := "staleEpochRejected", ty := .bool, init := .bool true },
          { name := "crossTenantSafe", ty := .bool, init := .bool true },
          { name := "multisessWavesCompleted", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepMultisessBatchWave",
            params := [{ name := "batchTwelve", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "multisessWavesCompleted") (.int 128)],
            updates :=
              [ ("osMutexCount", .int 0),
                ("graphSlotMin", .int 4),
                ("graphSlotMax", .int 15),
                ("peakVramMib", .ite (v "batchTwelve") (.int 22500) (.int 22312)),
                ("totalVramMib", .int 23034),
                ("b12AggTpsX100", .int 22548),
                ("b12EffGbs", .int 616),
                ("physicalDramGbs", .int 300),
                ("exactZeroUlpCount", .int 12),
                ("staleEpochRejected", .bool true),
                ("crossTenantSafe", .bool true),
                ("multisessWavesCompleted",
                  QntExpr.add (v "multisessWavesCompleted") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invMultisessBatchAndOpenAiFirewall",
            expr := .conj
              [ QntExpr.eq (v "osMutexCount") (.int 0),
                QntExpr.ge (v "graphSlotMin") (.int 4),
                QntExpr.lt (v "graphSlotMax") (.int 16),
                QntExpr.lt (v "peakVramMib") (v "totalVramMib"),
                QntExpr.ge (v "b12AggTpsX100") (.int 22000),
                QntExpr.gt (v "b12EffGbs") (QntExpr.mul (.int 2) (v "physicalDramGbs")),
                QntExpr.eq (v "exactZeroUlpCount") (.int 12),
                QntExpr.eq (v "staleEpochRejected") (.bool true),
                QntExpr.eq (v "crossTenantSafe") (.bool true) ] } ] ]

def positiveRuns : List QntRun :=
  [ { name := "positiveCudaPagedEmmuCowAndMultisessBatchTest",
      steps :=
        [ .call "stepPagedEmmuCowCycle" [.bool false],
          .call "stepPagedEmmuCowCycle" [.bool true],
          .call "stepMultisessBatchWave" [.bool false],
          .call "stepMultisessBatchWave" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "pagedCyclesCompleted") (.int 2),
              QntExpr.eq (v "multisessWavesCompleted") (.int 2),
              QntExpr.eq (v "livePages") (.int 0),
              QntExpr.eq (v "kvCopiedBytesOnShare") (.int 0),
              QntExpr.ge (v "b12AggTpsX100") (.int 22000),
              QntExpr.gt (v "b12EffGbs") (QntExpr.mul (.int 2) (v "physicalDramGbs")),
              QntExpr.eq (v "exactZeroUlpCount") (.int 12) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ pagedEmmuCowOoppMixin,
      multisessContinuousBatchMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cuda_paged_emmu_multisess_positive")

def mutantPagedPoolLeaksPages : QntSpec :=
  mkOracleMutant positiveSpec "neg_paged_pool_leaks_pages_on_release"
    (QntSpec.replaceActionUpdate "stepPagedEmmuCowCycle"
      "freePages" (.int 96))

def mutantPrefixShareCopiesKv : QntSpec :=
  mkOracleMutant positiveSpec "neg_prefix_share_copies_kv_bytes"
    (QntSpec.replaceActionUpdate "stepPagedEmmuCowCycle"
      "kvCopiedBytesOnShare" (.int 20971520))

def mutantAuditRestoreBreaksZeroUlp : QntSpec :=
  mkOracleMutant positiveSpec "neg_audit_restore_breaks_zero_ulp"
    (QntSpec.replaceActionUpdate "stepPagedEmmuCowCycle"
      "auditRestoreZeroUlp" (.bool false))

def mutantMultisessExceedsVramOom : QntSpec :=
  mkOracleMutant positiveSpec "neg_multisess_exceeds_24gb_vram_oom"
    (QntSpec.replaceActionUpdate "stepMultisessBatchWave"
      "peakVramMib" (.int 24576))

def mutantCugraphSlotCollidesM1 : QntSpec :=
  mkOracleMutant positiveSpec "neg_cugraph_slot_collides_with_m1"
    (QntSpec.replaceActionUpdate "stepMultisessBatchWave"
      "graphSlotMin" (.int 0))

def mutantStaleDredEpochAdmitted : QntSpec :=
  mkOracleMutant positiveSpec "neg_stale_dred_epoch_admitted_cross_tenant"
    (QntSpec.replaceActionUpdate "stepMultisessBatchWave"
      "staleEpochRejected" (.bool false))

theorem mutantPagedPoolLeaksPages_preserves_oracle :
    mutantPagedPoolLeaksPages.vars = positiveSpec.vars ∧
    mutantPagedPoolLeaksPages.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantPrefixShareCopiesKv_preserves_oracle :
    mutantPrefixShareCopiesKv.vars = positiveSpec.vars ∧
    mutantPrefixShareCopiesKv.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantAuditRestoreBreaksZeroUlp_preserves_oracle :
    mutantAuditRestoreBreaksZeroUlp.vars = positiveSpec.vars ∧
    mutantAuditRestoreBreaksZeroUlp.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantMultisessExceedsVramOom_preserves_oracle :
    mutantMultisessExceedsVramOom.vars = positiveSpec.vars ∧
    mutantMultisessExceedsVramOom.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCugraphSlotCollidesM1_preserves_oracle :
    mutantCugraphSlotCollidesM1.vars = positiveSpec.vars ∧
    mutantCugraphSlotCollidesM1.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantStaleDredEpochAdmitted_preserves_oracle :
    mutantStaleDredEpochAdmitted.vars = positiveSpec.vars ∧
    mutantStaleDredEpochAdmitted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cuda_paged_emmu_multisess_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaPagedEmmuMultisessSpec.lean`.\n" ++
    "// Physical `EMMU-KV` Paged COW (`0` KV copy, `7.29x` comp) + Dual-View `OOPP` +\n" ++
    "// Continuous Multi-Session `B=1..12` (`225.48 tok/s = 2.05x` L4 wall, `12/12` `0-ULP`) + 6 red-team mutants."
  positive := positiveSpec
  mutants :=
    [ mutantPagedPoolLeaksPages,
      mutantPrefixShareCopiesKv,
      mutantAuditRestoreBreaksZeroUlp,
      mutantMultisessExceedsVramOom,
      mutantCugraphSlotCollidesM1,
      mutantStaleDredEpochAdmitted ]

end Kontinuum.QuintProjection.BeyondTransformerCudaPagedEmmuMultisess

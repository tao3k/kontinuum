import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Pre-Baked In-Place Patchable
Whole-Model `256B` Dispatch Tape (`PTC-1`), Vector Native `half4 -> float4` FP16
Weight Unpack (`VFP-2`), and GPU-Resident Argmax + Top-2 Margin Entropy Epilogue
(`GEP-3`):
  - Zero steady-decode weight hash lookups & record rebuilds (`PTC-1`)
  - Mandatory invalidation on reclaim / release / scratch slot reallocation (`PTC-1`)
  - Vector `half4 -> float4` unpack with strict FP32 accumulators & `0` SRAM (`VFP-2`)
  - Deterministic lower-index-wins top-2 epilogue strictly guarded against dense,
    grammar-masked, and FP64 firewall paths (`GEP-3`)
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerPrebakedTapeAndGpuArgmax

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Pre-Baked `256B` Tape In-Place Patching & Epoch Invalidation (`PTC-1`) -/

def prebakedTapeMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "ptcStage", ty := .int, init := .int 0 },
          { name := "steadyWeightLookups", ty := .int, init := .int 0 },
          { name := "staleReclaimedTapeHits", ty := .int, init := .int 0 },
          { name := "staleSlotHandleHits", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepPrebakedTapeInPlacePatch",
            params := [],
            guards := [ QntExpr.eq (v "ptcStage") (.int 0) ],
            updates :=
              [ ("ptcStage", .int 1),
                ("steadyWeightLookups", .int 0) ] },
          { name := "stepReclaimAndSlotReallocInvalidation",
            params := [],
            guards := [ QntExpr.eq (v "ptcStage") (.int 1) ],
            updates :=
              [ ("ptcStage", .int 2),
                ("staleReclaimedTapeHits", .int 0),
                ("staleSlotHandleHits", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroSteadyWeightLookups",
            expr := QntExpr.eq (v "steadyWeightLookups") (.int 0) },
          { name := "invZeroStaleReclaimedTapeHits",
            expr := QntExpr.eq (v "staleReclaimedTapeHits") (.int 0) },
          { name := "invZeroStaleSlotHandleHits",
            expr := QntExpr.eq (v "staleSlotHandleHits") (.int 0) } ] ]

/-! ## 2. Mixin B: Vector `half4` Unpack & Compact `16B` GPU Argmax Epilogue (`VFP-2`, `GEP-3`) -/

def vectorFp16AndGpuArgmaxMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "gepStage", ty := .int, init := .int 0 },
          { name := "vectorFp16AuditViolations", ty := .int, init := .int 0 },
          { name := "tieBreakDriftCount", ty := .int, init := .int 0 },
          { name := "maskedOrFirewallEpilogueLeaks", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepVectorHalf4Fp16AndCompactArgmax",
            params := [],
            guards := [ QntExpr.eq (v "gepStage") (.int 0) ],
            updates :=
              [ ("gepStage", .int 1),
                ("vectorFp16AuditViolations", .int 0),
                ("tieBreakDriftCount", .int 0) ] },
          { name := "stepEnforceMaskedDenseAndFp64Guards",
            params := [],
            guards := [ QntExpr.eq (v "gepStage") (.int 1) ],
            updates :=
              [ ("gepStage", .int 2),
                ("maskedOrFirewallEpilogueLeaks", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroVectorFp16AuditViolations",
            expr := QntExpr.eq (v "vectorFp16AuditViolations") (.int 0) },
          { name := "invZeroTieBreakDriftCount",
            expr := QntExpr.eq (v "tieBreakDriftCount") (.int 0) },
          { name := "invZeroMaskedOrFirewallEpilogueLeaks",
            expr := QntExpr.eq (v "maskedOrFirewallEpilogueLeaks") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runPrebakedTapeVectorFp16AndGpuArgmaxLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepPrebakedTapeInPlacePatch" [],
          .call "stepReclaimAndSlotReallocInvalidation" [],
          .call "stepVectorHalf4Fp16AndCompactArgmax" [],
          .call "stepEnforceMaskedDenseAndFp64Guards" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ prebakedTapeMixin,
      vectorFp16AndGpuArgmaxMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_prebaked_tape_and_gpu_argmax_positive")

def mut1RebuildTapeEveryStep : QntSpec :=
  mkOracleMutant positiveSpec "neg_rebuild_tape_every_step"
    (QntSpec.replaceActionUpdate "stepPrebakedTapeInPlacePatch"
      "steadyWeightLookups" (.int 112))

def mut2SkipReclaimTapeInvalidation : QntSpec :=
  mkOracleMutant positiveSpec "neg_skip_reclaim_tape_invalidation"
    (QntSpec.replaceActionUpdate "stepReclaimAndSlotReallocInvalidation"
      "staleReclaimedTapeHits" (.int 1))

def mut3SkipScratchSlotGuard : QntSpec :=
  mkOracleMutant positiveSpec "neg_skip_scratch_slot_guard"
    (QntSpec.replaceActionUpdate "stepReclaimAndSlotReallocInvalidation"
      "staleSlotHandleHits" (.int 1))

def mut4VectorHalf4AccumAuditViolation : QntSpec :=
  mkOracleMutant positiveSpec "neg_vector_half4_accum_audit_violation"
    (QntSpec.replaceActionUpdate "stepVectorHalf4Fp16AndCompactArgmax"
      "vectorFp16AuditViolations" (.int 1))

def mut5HigherIndexTieBreakDrift : QntSpec :=
  mkOracleMutant positiveSpec "neg_higher_index_tie_break_drift"
    (QntSpec.replaceActionUpdate "stepVectorHalf4Fp16AndCompactArgmax"
      "tieBreakDriftCount" (.int 1))

def mut6CompactEpilogueLeaksOnMaskedRow : QntSpec :=
  mkOracleMutant positiveSpec "neg_compact_epilogue_leaks_on_masked_row"
    (QntSpec.replaceActionUpdate "stepEnforceMaskedDenseAndFp64Guards"
      "maskedOrFirewallEpilogueLeaks" (.int 1))

theorem mut1RebuildTapeEveryStep_preserves_oracle :
    mut1RebuildTapeEveryStep.vars = positiveSpec.vars ∧
    mut1RebuildTapeEveryStep.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2SkipReclaimTapeInvalidation_preserves_oracle :
    mut2SkipReclaimTapeInvalidation.vars = positiveSpec.vars ∧
    mut2SkipReclaimTapeInvalidation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3SkipScratchSlotGuard_preserves_oracle :
    mut3SkipScratchSlotGuard.vars = positiveSpec.vars ∧
    mut3SkipScratchSlotGuard.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4VectorHalf4AccumAuditViolation_preserves_oracle :
    mut4VectorHalf4AccumAuditViolation.vars = positiveSpec.vars ∧
    mut4VectorHalf4AccumAuditViolation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5HigherIndexTieBreakDrift_preserves_oracle :
    mut5HigherIndexTieBreakDrift.vars = positiveSpec.vars ∧
    mut5HigherIndexTieBreakDrift.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6CompactEpilogueLeaksOnMaskedRow_preserves_oracle :
    mut6CompactEpilogueLeaksOnMaskedRow.vars = positiveSpec.vars ∧
    mut6CompactEpilogueLeaksOnMaskedRow.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_prebaked_tape_and_gpu_argmax_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerPrebakedTapeAndGpuArgmaxSpec.lean`.\n" ++
    "// POO-unified Pre-Baked Patchable 256B Tape, Vector half4 FP16 & GPU Argmax-Top2 (`PTC-1`, `VFP-2`, `GEP-3`) + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1RebuildTapeEveryStep,
      mut2SkipReclaimTapeInvalidation,
      mut3SkipScratchSlotGuard,
      mut4VectorHalf4AccumAuditViolation,
      mut5HigherIndexTieBreakDrift,
      mut6CompactEpilogueLeaksOnMaskedRow ]

end Kontinuum.QuintProjection.BeyondTransformerPrebakedTapeAndGpuArgmax

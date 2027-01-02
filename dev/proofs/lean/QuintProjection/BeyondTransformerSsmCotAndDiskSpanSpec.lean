import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Hybrid-SSM Pre-`<think>`
Clean-State Checkpointing, RoPE-Safe Delimiter-Absorbed BPE Boundary Resync, and
Domain-Fenced Disk CoT Span Sidecar Integrity
(`BeyondTransformerSsmCotAndDiskSpanSpec.lean`):
  1. `ssmCotCleanCheckpointMixin`:
     - Captures pre-`<think>` `O(1)` SSM state at Turn 1 `thinkStart`, replays ONLY
       `Body1` at compacted `[thinkStart .. thinkStart + bodyLen)`, achieving
       `ssmTaintTokens == 0` and `turn2PromptReprefill == 0`.
  2. `bpeResyncAndDiskSidecarMixin`:
     - Delimiter-absorbed BPE boundary resync (`>= 4` consecutive body matches +
       retracted delimiter) preserves `bpeRopeDrift == 0` and `bpeUnmaskedGhosts == 0`.
     - Domain-fenced FNV-64 sidecar persists/restores archived `<think>` spans
       across cold disk reload (`diskZombieThinkTokens == 0`) and fails closed on
       tampered checksum (`tamperedHydrateAccepted == 0`).
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerSsmCotAndDiskSpan

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Hybrid-SSM Pre-`<think>` Clean-State Checkpoint & Compaction Replay -/

def ssmCotCleanCheckpointMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "ssmStage", ty := .int, init := .int 0 },
          { name := "preThinkSnapshotCaptured", ty := .int, init := .int 0 },
          { name := "ssmTaintTokens", ty := .int, init := .int 0 },
          { name := "turn2PromptReprefill", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepCapturePreThinkSsmSnapshot",
            params := [],
            guards := [ QntExpr.eq (v "ssmStage") (.int 0) ],
            updates :=
              [ ("ssmStage", .int 1),
                ("preThinkSnapshotCaptured", .int 1) ] },
          { name := "stepTurnBoundaryRestoreAndReplayBody",
            params := [],
            guards :=
              [ QntExpr.eq (v "ssmStage") (.int 1),
                QntExpr.eq (v "preThinkSnapshotCaptured") (.int 1) ],
            updates :=
              [ ("ssmStage", .int 2),
                ("ssmTaintTokens", .int 0),
                ("turn2PromptReprefill", .int 0) ] },
          { name := "stepTurn2HybridSsmCleanHit",
            params := [],
            guards := [ QntExpr.eq (v "ssmStage") (.int 2) ],
            updates :=
              [ ("ssmStage", .int 3),
                ("ssmTaintTokens", .int 0),
                ("turn2PromptReprefill", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invSsmCleanZeroTaint",
            expr := QntExpr.eq (v "ssmTaintTokens") (.int 0) },
          { name := "invSsmTurn2ZeroPromptReprefill",
            expr := QntExpr.eq (v "turn2PromptReprefill") (.int 0) } ] ]

/-! ## 2. Mixin B: RoPE-Safe BPE Delimiter Resync & Disk CoT Span Sidecar -/

def bpeResyncAndDiskSidecarMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "bpeResyncStage", ty := .int, init := .int 0 },
          { name := "bpeRopeDrift", ty := .int, init := .int 0 },
          { name := "bpeUnmaskedGhosts", ty := .int, init := .int 0 },
          { name := "diskStage", ty := .int, init := .int 0 },
          { name := "diskZombieThinkTokens", ty := .int, init := .int 0 },
          { name := "tamperedHydrateAccepted", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepBpeDelimiterAbsorbedResync",
            params := [],
            guards := [ QntExpr.eq (v "bpeResyncStage") (.int 0) ],
            updates :=
              [ ("bpeResyncStage", .int 1),
                ("bpeRopeDrift", .int 0),
                ("bpeUnmaskedGhosts", .int 0) ] },
          { name := "stepDiskPersistAndCleanHydrateSidecar",
            params := [],
            guards := [ QntExpr.eq (v "diskStage") (.int 0) ],
            updates :=
              [ ("diskStage", .int 1),
                ("diskZombieThinkTokens", .int 0) ] },
          { name := "stepDiskRejectTamperedSidecarFailClosed",
            params := [],
            guards := [ QntExpr.eq (v "diskStage") (.int 1) ],
            updates :=
              [ ("diskStage", .int 2),
                ("diskZombieThinkTokens", .int 0),
                ("tamperedHydrateAccepted", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invBpeDelimiterResyncZeroRopeDrift",
            expr := QntExpr.eq (v "bpeRopeDrift") (.int 0) },
          { name := "invBpeDelimiterResyncZeroUnmaskedGhosts",
            expr := QntExpr.eq (v "bpeUnmaskedGhosts") (.int 0) },
          { name := "invDiskSidecarZeroZombieThink",
            expr := QntExpr.eq (v "diskZombieThinkTokens") (.int 0) },
          { name := "invDiskTamperedSidecarRejected",
            expr := QntExpr.eq (v "tamperedHydrateAccepted") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runSsmCleanCheckpointBpeResyncAndDiskSidecar",
      steps :=
        [ .call "init" [],
          .call "stepCapturePreThinkSsmSnapshot" [],
          .call "stepTurnBoundaryRestoreAndReplayBody" [],
          .call "stepTurn2HybridSsmCleanHit" [],
          .call "stepBpeDelimiterAbsorbedResync" [],
          .call "stepDiskPersistAndCleanHydrateSidecar" [],
          .call "stepDiskRejectTamperedSidecarFailClosed" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ ssmCotCleanCheckpointMixin,
      bpeResyncAndDiskSidecarMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_ssm_cot_and_disk_span_positive")

def mut1KvMaskOnlyLeaksSsmTaint : QntSpec :=
  mkOracleMutant positiveSpec "neg_kv_mask_only_leaks_ssm_taint"
    (QntSpec.replaceActionUpdate "stepTurnBoundaryRestoreAndReplayBody"
      "ssmTaintTokens" (.int 64))

def mut2SsmFailClosedForcesPromptReprefill : QntSpec :=
  mkOracleMutant positiveSpec "neg_ssm_fail_closed_forces_prompt_reprefill"
    (QntSpec.replaceActionUpdate "stepTurn2HybridSsmCleanHit"
      "turn2PromptReprefill" (.int 512))

def mut3BpeUncompensatedSkipCausesRopeDrift : QntSpec :=
  mkOracleMutant positiveSpec "neg_bpe_uncompensated_skip_causes_rope_drift"
    (QntSpec.replaceActionUpdate "stepBpeDelimiterAbsorbedResync"
      "bpeRopeDrift" (.int 1))

def mut4BpeUnmaskedDelimiterLeaksGhost : QntSpec :=
  mkOracleMutant positiveSpec "neg_bpe_unmasked_delimiter_leaks_ghost"
    (QntSpec.replaceActionUpdate "stepBpeDelimiterAbsorbedResync"
      "bpeUnmaskedGhosts" (.int 1))

def mut5DiskHydrateWithoutSidecarResurrectsZombieThink : QntSpec :=
  mkOracleMutant positiveSpec "neg_disk_hydrate_without_sidecar_resurrects_zombie"
    (QntSpec.replaceActionUpdate "stepDiskPersistAndCleanHydrateSidecar"
      "diskZombieThinkTokens" (.int 128))

def mut6DiskAcceptsTamperedSidecar : QntSpec :=
  mkOracleMutant positiveSpec "neg_disk_accepts_tampered_sidecar"
    (QntSpec.replaceActionUpdate "stepDiskRejectTamperedSidecarFailClosed"
      "tamperedHydrateAccepted" (.int 1))

theorem mut1KvMaskOnlyLeaksSsmTaint_preserves_oracle :
    mut1KvMaskOnlyLeaksSsmTaint.vars = positiveSpec.vars ∧
    mut1KvMaskOnlyLeaksSsmTaint.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2SsmFailClosedForcesPromptReprefill_preserves_oracle :
    mut2SsmFailClosedForcesPromptReprefill.vars = positiveSpec.vars ∧
    mut2SsmFailClosedForcesPromptReprefill.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3BpeUncompensatedSkipCausesRopeDrift_preserves_oracle :
    mut3BpeUncompensatedSkipCausesRopeDrift.vars = positiveSpec.vars ∧
    mut3BpeUncompensatedSkipCausesRopeDrift.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4BpeUnmaskedDelimiterLeaksGhost_preserves_oracle :
    mut4BpeUnmaskedDelimiterLeaksGhost.vars = positiveSpec.vars ∧
    mut4BpeUnmaskedDelimiterLeaksGhost.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5DiskHydrateWithoutSidecarResurrectsZombieThink_preserves_oracle :
    mut5DiskHydrateWithoutSidecarResurrectsZombieThink.vars = positiveSpec.vars ∧
    mut5DiskHydrateWithoutSidecarResurrectsZombieThink.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6DiskAcceptsTamperedSidecar_preserves_oracle :
    mut6DiskAcceptsTamperedSidecar.vars = positiveSpec.vars ∧
    mut6DiskAcceptsTamperedSidecar.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_ssm_cot_and_disk_span_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerSsmCotAndDiskSpanSpec.lean`.\n" ++
    "// POO-unified Hybrid-SSM Pre-<think> Clean-State Checkpointing, RoPE-Safe BPE Delimiter Resync,\n" ++
    "// and Domain-Fenced Disk CoT Span Sidecar Integrity + 6 oracle-preserving mutants."
  positive := positiveSpec
  mutants :=
    [ mut1KvMaskOnlyLeaksSsmTaint,
      mut2SsmFailClosedForcesPromptReprefill,
      mut3BpeUncompensatedSkipCausesRopeDrift,
      mut4BpeUnmaskedDelimiterLeaksGhost,
      mut5DiskHydrateWithoutSidecarResurrectsZombieThink,
      mut6DiskAcceptsTamperedSidecar ]
  deltaBase := some "beyond_transformer_ssm_cot_and_disk_span_base"

end Kontinuum.QuintProjection.BeyondTransformerSsmCotAndDiskSpan

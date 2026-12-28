import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Industry LLM CoT
Pathology Resolution (`BeyondTransformerCotPathologySpec.lean`):
  1. `turnBoundaryPrefixContinuityMixin`:
     - Turn-1 body attends 100% to surviving Turn-1 `<think>`,
     - Turn-Boundary retraction pins Turn-1 KV without shifting positions,
     - Turn-2 achieves `turn2ReprefillTokens == 0` AND `turn2ThinkBleed == 0`,
     - Forensic audit retains `turn2AuditMisses == 0`.
  2. `deadBranchAndStagnationMixin`:
     - Mid-`<think>` dead-branch tombstoning enforces `deadBranchAnchoringBleed == 0`,
     - Paraphrased semantic-stagnation closure uses `stagnationExtraGpuWaves == 0`,
     - `exact-lossless` firewall enforces `losslessStagnationBreach == 0`,
     - Selective `1/5` recertification `recertPendingMask == 1`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCotPathology

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Turn-Boundary Prefix Continuity vs. Strip/Keep Dilemma -/

def turnBoundaryPrefixContinuityMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "turnStage", ty := .int, init := .int 0 },
          { name := "turn1BodySawThink", ty := .bool, init := .bool false },
          { name := "turnBoundaryPinned", ty := .bool, init := .bool false },
          { name := "turn2ReprefillTokens", ty := .int, init := .int 0 },
          { name := "turn2ThinkBleed", ty := .int, init := .int 0 },
          { name := "turn2AuditMisses", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepTurn1BodyAttendsSurvivingThink",
            params := [],
            guards := [ QntExpr.eq (v "turnStage") (.int 1) ],
            updates :=
              [ ("turnStage", .int 2),
                ("turn1BodySawThink", .bool true),
                ("turn2ReprefillTokens", .int 0),
                ("turn2ThinkBleed", .int 0),
                ("turn2AuditMisses", .int 0) ] },
          { name := "stepTurnBoundaryRetractAndPin",
            params := [],
            guards := [ QntExpr.eq (v "turnStage") (.int 2) ],
            updates :=
              [ ("turnStage", .int 3),
                ("turnBoundaryPinned", .bool true),
                ("turn2ReprefillTokens", .int 0),
                ("turn2ThinkBleed", .int 0),
                ("turn2AuditMisses", .int 0) ] },
          { name := "stepTurn2PrefixHitDecode",
            params := [{ name := "auditView", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards :=
              [ QntExpr.eq (v "turnStage") (.int 3),
                v "turnBoundaryPinned" ],
            updates :=
              [ ("turn2ReprefillTokens", .int 0),
                ("turn2ThinkBleed", .int 0),
                ("turn2AuditMisses", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invTurnBoundaryPrefixContinuity",
            expr := .conj
              [ QntExpr.eq (v "turn2ReprefillTokens") (.int 0),
                QntExpr.eq (v "turn2ThinkBleed") (.int 0),
                QntExpr.eq (v "turn2AuditMisses") (.int 0),
                QntExpr.or (QntExpr.lt (v "turnStage") (.int 2)) (v "turn1BodySawThink") ] } ] ]

/-! ## 2. Mixin B: Mid-`<think>` Dead-Branch Tombstoning & Semantic Stagnation -/

def deadBranchAndStagnationMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "deadBranchesTombstoned", ty := .int, init := .int 0 },
          { name := "deadBranchAnchoringBleed", ty := .int, init := .int 0 },
          { name := "stagnationExtraGpuWaves", ty := .int, init := .int 0 },
          { name := "losslessStagnationBreach", ty := .int, init := .int 0 },
          { name := "recertPendingMask", ty := .int, init := .int 1 } ],
      QntSpec.addActions
        [ { name := "stepTombstoneRefutedBranch",
            params := [],
            guards :=
              [ QntExpr.eq (v "turnStage") (.int 0),
                QntExpr.lt (v "deadBranchesTombstoned") (.int 8) ],
            updates :=
              [ ("deadBranchesTombstoned", QntExpr.add (v "deadBranchesTombstoned") (.int 1)),
                ("deadBranchAnchoringBleed", .int 0),
                ("stagnationExtraGpuWaves", .int 0),
                ("losslessStagnationBreach", .int 0),
                ("recertPendingMask", .int 1) ] },
          { name := "stepBreakParaphrasedStagnation",
            params := [{ name := "exactLossless", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [ QntExpr.eq (v "turnStage") (.int 0) ],
            updates :=
              [ ("turnStage", .int 1),
                ("deadBranchAnchoringBleed", .int 0),
                ("stagnationExtraGpuWaves", .int 0),
                ("losslessStagnationBreach", .int 0),
                ("recertPendingMask", .int 1) ] } ],
      QntSpec.addInvariants
        [ { name := "invDeadBranchAndStagnationSafety",
            expr := .conj
              [ QntExpr.eq (v "deadBranchAnchoringBleed") (.int 0),
                QntExpr.eq (v "stagnationExtraGpuWaves") (.int 0),
                QntExpr.eq (v "losslessStagnationBreach") (.int 0),
                QntExpr.eq (v "recertPendingMask") (.int 1) ] } ] ]

/-! ## 3. Composed Positive Specification + 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runCotPathologyFullLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepTombstoneRefutedBranch" [],
          .call "stepBreakParaphrasedStagnation" [.bool false],
          .call "stepTurn1BodyAttendsSurvivingThink" [],
          .call "stepTurnBoundaryRetractAndPin" [],
          .call "stepTurn2PrefixHitDecode" [.bool false],
          .call "stepTurn2PrefixHitDecode" [.bool true],
          .expect (.conj
            [ v "invAll",
              v "turn1BodySawThink",
              v "turnBoundaryPinned",
              QntExpr.eq (v "deadBranchesTombstoned") (.int 1),
              QntExpr.eq (v "turn2ReprefillTokens") (.int 0),
              QntExpr.eq (v "turn2ThinkBleed") (.int 0),
              QntExpr.eq (v "turn2AuditMisses") (.int 0),
              QntExpr.eq (v "deadBranchAnchoringBleed") (.int 0),
              QntExpr.eq (v "stagnationExtraGpuWaves") (.int 0),
              QntExpr.eq (v "losslessStagnationBreach") (.int 0) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ turnBoundaryPrefixContinuityMixin,
      deadBranchAndStagnationMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cot_pathology_positive")

def mut1NaiveStripForcesTurn2Reprefill : QntSpec :=
  mkOracleMutant positiveSpec "neg_naive_strip_forces_turn2_reprefill"
    (QntSpec.replaceActionUpdate "stepTurn2PrefixHitDecode"
      "turn2ReprefillTokens" (.int 128))

def mut2NaiveKeepLeaksTurn2ThinkBleed : QntSpec :=
  mkOracleMutant positiveSpec "neg_naive_keep_leaks_turn2_think_bleed"
    (QntSpec.replaceActionUpdate "stepTurn2PrefixHitDecode"
      "turn2ThinkBleed" (.int 1))

def mut3TurnBoundaryAuditRecallMiss : QntSpec :=
  mkOracleMutant positiveSpec "neg_turn_boundary_audit_recall_miss"
    (QntSpec.replaceActionUpdate "stepTurnBoundaryRetractAndPin"
      "turn2AuditMisses" (.int 1))

def mut4DeadBranchAnchoringGhosting : QntSpec :=
  mkOracleMutant positiveSpec "neg_dead_branch_anchoring_ghosting"
    (QntSpec.replaceActionUpdate "stepTombstoneRefutedBranch"
      "deadBranchAnchoringBleed" (.int 1))

def mut5StagnationSpendsExtraGpuWave : QntSpec :=
  mkOracleMutant positiveSpec "neg_stagnation_spends_extra_gpu_wave"
    (QntSpec.replaceActionUpdate "stepBreakParaphrasedStagnation"
      "stagnationExtraGpuWaves" (.int 1))

def mut6LosslessStagnationFirewallBreach : QntSpec :=
  mkOracleMutant positiveSpec "neg_lossless_stagnation_firewall_breach"
    (QntSpec.replaceActionUpdate "stepBreakParaphrasedStagnation"
      "losslessStagnationBreach" (.int 1))

theorem mut1NaiveStripForcesTurn2Reprefill_preserves_oracle :
    mut1NaiveStripForcesTurn2Reprefill.vars = positiveSpec.vars ∧
    mut1NaiveStripForcesTurn2Reprefill.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2NaiveKeepLeaksTurn2ThinkBleed_preserves_oracle :
    mut2NaiveKeepLeaksTurn2ThinkBleed.vars = positiveSpec.vars ∧
    mut2NaiveKeepLeaksTurn2ThinkBleed.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3TurnBoundaryAuditRecallMiss_preserves_oracle :
    mut3TurnBoundaryAuditRecallMiss.vars = positiveSpec.vars ∧
    mut3TurnBoundaryAuditRecallMiss.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4DeadBranchAnchoringGhosting_preserves_oracle :
    mut4DeadBranchAnchoringGhosting.vars = positiveSpec.vars ∧
    mut4DeadBranchAnchoringGhosting.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5StagnationSpendsExtraGpuWave_preserves_oracle :
    mut5StagnationSpendsExtraGpuWave.vars = positiveSpec.vars ∧
    mut5StagnationSpendsExtraGpuWave.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6LosslessStagnationFirewallBreach_preserves_oracle :
    mut6LosslessStagnationFirewallBreach.vars = positiveSpec.vars ∧
    mut6LosslessStagnationFirewallBreach.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cot_pathology_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCotPathologySpec.lean`.\n" ++
    "// POO-unified Industry CoT Pathology Resolution (Turn-Boundary Prefix Continuity,\n" ++
    "// Mid-<think> Dead-Branch Tombstoning, Zero-Extra-Wave Semantic Stagnation) +\n" ++
    "// 6 oracle-preserving delta mutants."
  positive := positiveSpec
  mutants :=
    [ mut1NaiveStripForcesTurn2Reprefill,
      mut2NaiveKeepLeaksTurn2ThinkBleed,
      mut3TurnBoundaryAuditRecallMiss,
      mut4DeadBranchAnchoringGhosting,
      mut5StagnationSpendsExtraGpuWave,
      mut6LosslessStagnationFirewallBreach ]
  deltaBase := some "beyond_transformer_cot_pathology_base"

end Kontinuum.QuintProjection.BeyondTransformerCotPathology

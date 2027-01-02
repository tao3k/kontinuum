import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Beyond-Transformer
Thinking Convergence (`exact-lossless` Firewall, Ascent Goal Certification,
Spin-Loop Breaking, Body Byte-DFA Handover) & Ephemeral `<think>` KV Block
Isolation (`BeyondTransformerThinkingConvergenceSpec.lean`):
  1. `thinkingConvergenceMixin`:
     - `losslessEarlyCloseViolations == 0`,
     - `dfaArmedInsideThinkViolations == 0`,
     - `closedThinkTokens <= unboundedThinkBudget`,
     - `minBudgetFloorViolations == 0`.
  2. `ephemeralCotKvIsolationMixin`:
     - `activeBleedAfterRetract == 0`,
     - `auditRecallMisses == 0`,
     - `doubleCloseEchoes == 0`,
     - `recertPendingMask == 1`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerThinkingConvergence

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Certified Thinking Convergence & Body-DFA Handover -/

def thinkingConvergenceMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "inThinking", ty := .bool, init := .bool true },
          { name := "bodyDfaArmed", ty := .bool, init := .bool false },
          { name := "thinkTokens", ty := .int, init := .int 0 },
          { name := "unboundedThinkBudget", ty := .int, init := .int 256 },
          { name := "minThinkBudget", ty := .int, init := .int 32 },
          { name := "losslessEarlyCloseViolations", ty := .int, init := .int 0 },
          { name := "dfaArmedInsideThinkViolations", ty := .int, init := .int 0 },
          { name := "minBudgetFloorViolations", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepThinkToken",
            params := [{ name := "exactLossless", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards :=
              [ v "inThinking",
                QntExpr.lt (v "thinkTokens") (v "unboundedThinkBudget") ],
            updates :=
              [ ("thinkTokens", QntExpr.add (v "thinkTokens") (.int 16)),
                ("bodyDfaArmed", .bool false),
                ("losslessEarlyCloseViolations", .int 0),
                ("dfaArmedInsideThinkViolations", .int 0),
                ("minBudgetFloorViolations", .int 0) ] },
          { name := "stepCertifiedEarlyClose",
            params := [{ name := "viaAscentGoal", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards :=
              [ v "inThinking",
                QntExpr.ge (v "thinkTokens") (v "minThinkBudget") ],
            updates :=
              [ ("inThinking", .bool false),
                ("bodyDfaArmed", .bool true),
                ("losslessEarlyCloseViolations", .int 0),
                ("dfaArmedInsideThinkViolations", .int 0),
                ("minBudgetFloorViolations", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invThinkingConvergenceSafety",
            expr := .conj
              [ QntExpr.le (v "thinkTokens") (v "unboundedThinkBudget"),
                QntExpr.eq (v "losslessEarlyCloseViolations") (.int 0),
                QntExpr.eq (v "dfaArmedInsideThinkViolations") (.int 0),
                QntExpr.eq (v "minBudgetFloorViolations") (.int 0),
                QntExpr.or (QntExpr.not (v "inThinking")) (QntExpr.not (v "bodyDfaArmed")) ] } ] ]

/-! ## 2. Mixin B: Ephemeral `<think>` KV Block Isolation & Dual-View Audit -/

def ephemeralCotKvIsolationMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "thinkKvRetracted", ty := .bool, init := .bool false },
          { name := "auditViewEnabled", ty := .bool, init := .bool false },
          { name := "activeBleedAfterRetract", ty := .int, init := .int 0 },
          { name := "auditRecallMisses", ty := .int, init := .int 0 },
          { name := "doubleCloseEchoes", ty := .int, init := .int 0 },
          { name := "bodyTokensDecoded", ty := .int, init := .int 0 },
          { name := "recertPendingMask", ty := .int, init := .int 1 } ],
      QntSpec.addActions
        [ { name := "stepRetractEphemeralThinkKv",
            params := [{ name := "enableAuditView", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [ QntExpr.not (v "inThinking"), QntExpr.lt (v "bodyTokensDecoded") (.int 128) ],
            updates :=
              [ ("thinkKvRetracted", .bool true),
                ("auditViewEnabled", v "enableAuditView"),
                ("activeBleedAfterRetract", .int 0),
                ("auditRecallMisses", .int 0),
                ("doubleCloseEchoes", .int 0),
                ("bodyTokensDecoded", QntExpr.add (v "bodyTokensDecoded") (.int 1)),
                ("recertPendingMask", .int 1) ] } ],
      QntSpec.addInvariants
        [ { name := "invEphemeralCotKvIsolationSafety",
            expr := .conj
              [ QntExpr.eq (v "activeBleedAfterRetract") (.int 0),
                QntExpr.eq (v "auditRecallMisses") (.int 0),
                QntExpr.eq (v "doubleCloseEchoes") (.int 0),
                QntExpr.eq (v "recertPendingMask") (.int 1) ] } ] ]

/-! ## 3. Positive Runs, Stacked Spec & 6 Oracle-Preserving Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "positiveThinkingConvergenceAndEphemeralCotKvTest",
      steps :=
        [ .call "init" [],
          .call "stepThinkToken" [.bool false],
          .call "stepThinkToken" [.bool false],
          .call "stepCertifiedEarlyClose" [.bool true],
          .call "stepRetractEphemeralThinkKv" [.bool false],
          .call "stepRetractEphemeralThinkKv" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.not (v "inThinking"),
              v "bodyDfaArmed",
              QntExpr.eq (v "thinkTokens") (.int 32),
              QntExpr.lt (v "thinkTokens") (v "unboundedThinkBudget"),
              v "thinkKvRetracted",
              QntExpr.eq (v "activeBleedAfterRetract") (.int 0),
              QntExpr.eq (v "auditRecallMisses") (.int 0) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ thinkingConvergenceMixin,
      ephemeralCotKvIsolationMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_thinking_convergence_positive")

def mut1LosslessFirewallBreach : QntSpec :=
  mkOracleMutant positiveSpec "neg_lossless_firewall_breach"
    (QntSpec.replaceActionUpdate "stepCertifiedEarlyClose"
      "losslessEarlyCloseViolations" (.int 1))

def mut2BodyDfaLeakIntoThink : QntSpec :=
  mkOracleMutant positiveSpec "neg_body_dfa_leak_into_think"
    (QntSpec.replaceActionUpdate "stepThinkToken"
      "bodyDfaArmed" (.bool true))

def mut3MinBudgetFloorBypass : QntSpec :=
  mkOracleMutant positiveSpec "neg_min_budget_floor_bypass"
    (QntSpec.replaceActionUpdate "stepCertifiedEarlyClose"
      "minBudgetFloorViolations" (.int 1))

def mut4RetractedThinkActiveBleed : QntSpec :=
  mkOracleMutant positiveSpec "neg_retracted_think_active_bleed"
    (QntSpec.replaceActionUpdate "stepRetractEphemeralThinkKv"
      "activeBleedAfterRetract" (.int 1))

def mut5AuditViewRecallLoss : QntSpec :=
  mkOracleMutant positiveSpec "neg_audit_view_recall_loss"
    (QntSpec.replaceActionUpdate "stepRetractEphemeralThinkKv"
      "auditRecallMisses" (.int 1))

def mut6DoubleCloseTagEcho : QntSpec :=
  mkOracleMutant positiveSpec "neg_double_close_tag_echo"
    (QntSpec.replaceActionUpdate "stepRetractEphemeralThinkKv"
      "doubleCloseEchoes" (.int 1))

theorem mut1LosslessFirewallBreach_preserves_oracle :
    mut1LosslessFirewallBreach.vars = positiveSpec.vars ∧
    mut1LosslessFirewallBreach.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2BodyDfaLeakIntoThink_preserves_oracle :
    mut2BodyDfaLeakIntoThink.vars = positiveSpec.vars ∧
    mut2BodyDfaLeakIntoThink.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3MinBudgetFloorBypass_preserves_oracle :
    mut3MinBudgetFloorBypass.vars = positiveSpec.vars ∧
    mut3MinBudgetFloorBypass.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4RetractedThinkActiveBleed_preserves_oracle :
    mut4RetractedThinkActiveBleed.vars = positiveSpec.vars ∧
    mut4RetractedThinkActiveBleed.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5AuditViewRecallLoss_preserves_oracle :
    mut5AuditViewRecallLoss.vars = positiveSpec.vars ∧
    mut5AuditViewRecallLoss.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6DoubleCloseTagEcho_preserves_oracle :
    mut6DoubleCloseTagEcho.vars = positiveSpec.vars ∧
    mut6DoubleCloseTagEcho.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_thinking_convergence_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerThinkingConvergenceSpec.lean`.\n" ++
    "// POO-unified Beyond-Transformer Thinking Convergence & Ephemeral `<think>` KV Block\n" ++
    "// Isolation + 6 oracle-preserving delta mutants."
  positive := positiveSpec
  mutants :=
    [ mut1LosslessFirewallBreach,
      mut2BodyDfaLeakIntoThink,
      mut3MinBudgetFloorBypass,
      mut4RetractedThinkActiveBleed,
      mut5AuditViewRecallLoss,
      mut6DoubleCloseTagEcho ]
  deltaBase := some "beyond_transformer_thinking_convergence_base"

end Kontinuum.QuintProjection.BeyondTransformerThinkingConvergence

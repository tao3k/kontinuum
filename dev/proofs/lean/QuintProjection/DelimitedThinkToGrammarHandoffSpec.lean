import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Universe-A Bounded Thinking ->
`</think>` -> Deterministic `R1` Grammar FSM Seamless Handoff (`TG-1..TG-4`):
  - Answer-headroom-conserving think budget clamping (`TG-1`)
  - Phase-strict `REASONING -> </think> -> CONTENT` handoff with zero bleed (`TG-2`)
  - Non-recurrent live KV prefix coherence across two-phase turns (`TG-3`)
  - Disjoint effort-tier / explicit `max_thinking_tokens` wire bijection (`TG-4`)
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.DelimitedThinkToGrammarHandoff

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Bounded Thinking Headroom & Effort Wire Disjointness (`TG-1`, `TG-4`) -/

def boundedThinkAndEffortWireMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "budgetStage", ty := .int, init := .int 0 },
          { name := "answerHeadroomViolations", ty := .int, init := .int 0 },
          { name := "effortWireCollisions", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepClampThinkBudgetReserveHeadroom",
            params := [],
            guards := [ QntExpr.eq (v "budgetStage") (.int 0) ],
            updates :=
              [ ("budgetStage", .int 1),
                ("answerHeadroomViolations", .int 0) ] },
          { name := "stepEncodeDisjointEffortWire",
            params := [],
            guards := [ QntExpr.eq (v "budgetStage") (.int 1) ],
            updates :=
              [ ("budgetStage", .int 2),
                ("effortWireCollisions", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroAnswerHeadroomViolations",
            expr := QntExpr.eq (v "answerHeadroomViolations") (.int 0) },
          { name := "invZeroEffortWireCollisions",
            expr := QntExpr.eq (v "effortWireCollisions") (.int 0) } ] ]

/-! ## 2. Mixin B: Phase-Strict Think->Grammar Handoff & Live KV Coherence (`TG-2`, `TG-3`) -/

def phaseStrictHandoffAndKvMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "handoffStage", ty := .int, init := .int 0 },
          { name := "earlyGrammarArmEvents", ty := .int, init := .int 0 },
          { name := "contentBleedBeforeClose", ty := .int, init := .int 0 },
          { name := "unarmedContentHandoffs", ty := .int, init := .int 0 },
          { name := "kvPrefixDriftOnFinish", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepReasoningPhaseGrammarDisarmed",
            params := [],
            guards := [ QntExpr.eq (v "handoffStage") (.int 0) ],
            updates :=
              [ ("handoffStage", .int 1),
                ("earlyGrammarArmEvents", .int 0),
                ("contentBleedBeforeClose", .int 0) ] },
          { name := "stepAtomicThinkCloseArmsR1Grammar",
            params := [],
            guards := [ QntExpr.eq (v "handoffStage") (.int 1) ],
            updates :=
              [ ("handoffStage", .int 2),
                ("unarmedContentHandoffs", .int 0) ] },
          { name := "stepFinishTwoPhaseSyncLiveKv",
            params := [],
            guards := [ QntExpr.eq (v "handoffStage") (.int 2) ],
            updates :=
              [ ("handoffStage", .int 3),
                ("kvPrefixDriftOnFinish", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invZeroEarlyGrammarArmEvents",
            expr := QntExpr.eq (v "earlyGrammarArmEvents") (.int 0) },
          { name := "invZeroContentBleedBeforeClose",
            expr := QntExpr.eq (v "contentBleedBeforeClose") (.int 0) },
          { name := "invZeroUnarmedContentHandoffs",
            expr := QntExpr.eq (v "unarmedContentHandoffs") (.int 0) },
          { name := "invZeroKvPrefixDriftOnFinish",
            expr := QntExpr.eq (v "kvPrefixDriftOnFinish") (.int 0) } ] ]

/-! ## 3. Positive Spec, Lifecycle Run & 6 Oracle-Preserving Red-Team Mutants -/

def positiveRuns : List QntRun :=
  [ { name := "runDelimitedThinkToGrammarHandoffLifecycle",
      steps :=
        [ .call "init" [],
          .call "stepClampThinkBudgetReserveHeadroom" [],
          .call "stepEncodeDisjointEffortWire" [],
          .call "stepReasoningPhaseGrammarDisarmed" [],
          .call "stepAtomicThinkCloseArmsR1Grammar" [],
          .call "stepFinishTwoPhaseSyncLiveKv" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ boundedThinkAndEffortWireMixin,
      phaseStrictHandoffAndKvMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "delimited_think_to_grammar_handoff_positive")

def mut1UnclampedCotExhaustsHeadroom : QntSpec :=
  mkOracleMutant positiveSpec "neg_unclamped_cot_exhausts_headroom"
    (QntSpec.replaceActionUpdate "stepClampThinkBudgetReserveHeadroom"
      "answerHeadroomViolations" (.int 1))

def mut2EffortWireCollidesWithBudget : QntSpec :=
  mkOracleMutant positiveSpec "neg_effort_wire_collides_with_budget"
    (QntSpec.replaceActionUpdate "stepEncodeDisjointEffortWire"
      "effortWireCollisions" (.int 1))

def mut3GrammarArmedInsideReasoning : QntSpec :=
  mkOracleMutant positiveSpec "neg_grammar_armed_inside_reasoning"
    (QntSpec.replaceActionUpdate "stepReasoningPhaseGrammarDisarmed"
      "earlyGrammarArmEvents" (.int 1))

def mut4ContentBleedBeforeThinkClose : QntSpec :=
  mkOracleMutant positiveSpec "neg_content_bleed_before_think_close"
    (QntSpec.replaceActionUpdate "stepReasoningPhaseGrammarDisarmed"
      "contentBleedBeforeClose" (.int 1))

def mut5HandoffForgetsR1GrammarArm : QntSpec :=
  mkOracleMutant positiveSpec "neg_handoff_forgets_r1_grammar_arm"
    (QntSpec.replaceActionUpdate "stepAtomicThinkCloseArmsR1Grammar"
      "unarmedContentHandoffs" (.int 1))

def mut6TwoPhaseFinishDriftsLiveKv : QntSpec :=
  mkOracleMutant positiveSpec "neg_two_phase_finish_drifts_live_kv"
    (QntSpec.replaceActionUpdate "stepFinishTwoPhaseSyncLiveKv"
      "kvPrefixDriftOnFinish" (.int 1))

theorem mut1UnclampedCotExhaustsHeadroom_preserves_oracle :
    mut1UnclampedCotExhaustsHeadroom.vars = positiveSpec.vars ∧
    mut1UnclampedCotExhaustsHeadroom.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2EffortWireCollidesWithBudget_preserves_oracle :
    mut2EffortWireCollidesWithBudget.vars = positiveSpec.vars ∧
    mut2EffortWireCollidesWithBudget.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3GrammarArmedInsideReasoning_preserves_oracle :
    mut3GrammarArmedInsideReasoning.vars = positiveSpec.vars ∧
    mut3GrammarArmedInsideReasoning.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4ContentBleedBeforeThinkClose_preserves_oracle :
    mut4ContentBleedBeforeThinkClose.vars = positiveSpec.vars ∧
    mut4ContentBleedBeforeThinkClose.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5HandoffForgetsR1GrammarArm_preserves_oracle :
    mut5HandoffForgetsR1GrammarArm.vars = positiveSpec.vars ∧
    mut5HandoffForgetsR1GrammarArm.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6TwoPhaseFinishDriftsLiveKv_preserves_oracle :
    mut6TwoPhaseFinishDriftsLiveKv.vars = positiveSpec.vars ∧
    mut6TwoPhaseFinishDriftsLiveKv.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/delimited_think_to_grammar_handoff_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/DelimitedThinkToGrammarHandoffSpec.lean`.\n" ++
    "// POO-unified Universe-A Bounded Thinking -> </think> -> R1 Grammar FSM Handoff (`TG-1..TG-4`) + 6 mutants."
  positive := positiveSpec
  mutants :=
    [ mut1UnclampedCotExhaustsHeadroom,
      mut2EffortWireCollidesWithBudget,
      mut3GrammarArmedInsideReasoning,
      mut4ContentBleedBeforeThinkClose,
      mut5HandoffForgetsR1GrammarArm,
      mut6TwoPhaseFinishDriftsLiveKv ]

end Kontinuum.QuintProjection.DelimitedThinkToGrammarHandoff

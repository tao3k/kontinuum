import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Multi-Turn Client-Stripped
CoT Virtual-to-Physical Prefix Alignment, Multi-Turn `<think>` Archiving, and
Zero-Extra-Wave Logprob Entropy (`BeyondTransformerVirtualPrefixCotSpec.lean`):
  1. `virtualPrefixAlignMixin`:
     - Unmodified client strips Turn 1 & Turn 2 `<think>` spans from `messages`,
     - Span-skipping alignment recovers `bodyReprefillTokens == 0` with exact
       RoPE monotonicity (`ropeDiscontinuity == 0`) and `projectedOverflow == 0`.
  2. `multiTurnArchiveAndEntropyMixin`:
     - Archiving Turn 1 `<think>` before opening Turn 2 `<think>` guarantees
       `archivedThinkBleed == 0` and `archivedAuditMisses == 0` across ALL turns,
     - Logprob-derived step entropy uses `logprobExtraGpuWaves == 0` and enforces
       `losslessFirewallBreach == 0`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerVirtualPrefixCot

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Client-Stripped Virtual-to-Physical Prefix Alignment -/

def virtualPrefixAlignMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "turnIdx", ty := .int, init := .int 0 },
          { name := "archivedSpans", ty := .int, init := .int 0 },
          { name := "bodyReprefillTokens", ty := .int, init := .int 0 },
          { name := "ropeDiscontinuity", ty := .int, init := .int 0 },
          { name := "projectedOverflow", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepTurn1ArchiveThinkAndPin",
            params := [],
            guards := [ QntExpr.eq (v "turnIdx") (.int 0) ],
            updates :=
              [ ("turnIdx", .int 1),
                ("archivedSpans", .int 1),
                ("bodyReprefillTokens", .int 0),
                ("ropeDiscontinuity", .int 0),
                ("projectedOverflow", .int 0) ] },
          { name := "stepTurn2ClientStrippedVirtualHit",
            params := [],
            guards :=
              [ QntExpr.eq (v "turnIdx") (.int 1),
                QntExpr.ge (v "archivedSpans") (.int 1) ],
            updates :=
              [ ("turnIdx", .int 2),
                ("bodyReprefillTokens", .int 0),
                ("ropeDiscontinuity", .int 0),
                ("projectedOverflow", .int 0) ] },
          { name := "stepTurn2ArchiveAndTurn3MultiSpanHit",
            params := [],
            guards := [ QntExpr.eq (v "turnIdx") (.int 2) ],
            updates :=
              [ ("turnIdx", .int 3),
                ("archivedSpans", .int 2),
                ("bodyReprefillTokens", .int 0),
                ("ropeDiscontinuity", .int 0),
                ("projectedOverflow", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invVirtualPrefixAlignment",
            expr := .conj
              [ QntExpr.eq (v "bodyReprefillTokens") (.int 0),
                QntExpr.eq (v "ropeDiscontinuity") (.int 0),
                QntExpr.eq (v "projectedOverflow") (.int 0),
                QntExpr.ge (v "archivedSpans") (.int 0) ] } ] ]

/-! ## 2. Mixin B: Multi-Turn `<think>` Archiving & Zero-Wave Logprob Entropy -/

def multiTurnArchiveAndEntropyMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "archivedThinkBleed", ty := .int, init := .int 0 },
          { name := "archivedAuditMisses", ty := .int, init := .int 0 },
          { name := "logprobExtraGpuWaves", ty := .int, init := .int 0 },
          { name := "losslessFirewallBreach", ty := .int, init := .int 0 },
          { name := "recertPendingMask", ty := .int, init := .int 1 } ],
      QntSpec.addActions
        [ { name := "stepTurn2OpenThinkPreservingTurn1Archive",
            params := [],
            guards := [ QntExpr.eq (v "turnIdx") (.int 2) ],
            updates :=
              [ ("archivedThinkBleed", .int 0),
                ("archivedAuditMisses", .int 0) ] },
          { name := "stepObserveLogprobEntropyZeroWave",
            params := [{ name := "exactLossless", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [ QntExpr.ge (v "turnIdx") (.int 1) ],
            updates :=
              [ ("logprobExtraGpuWaves", .int 0),
                ("losslessFirewallBreach", .int 0),
                ("recertPendingMask", .int 1) ] },
          { name := "stepTurn3AuditRecallAllArchivedSpans",
            params := [],
            guards :=
              [ QntExpr.eq (v "turnIdx") (.int 3),
                QntExpr.ge (v "archivedSpans") (.int 2) ],
            updates :=
              [ ("archivedThinkBleed", .int 0),
                ("archivedAuditMisses", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invMultiTurnArchiveAndEntropy",
            expr := .conj
              [ QntExpr.eq (v "archivedThinkBleed") (.int 0),
                QntExpr.eq (v "archivedAuditMisses") (.int 0),
                QntExpr.eq (v "logprobExtraGpuWaves") (.int 0),
                QntExpr.eq (v "losslessFirewallBreach") (.int 0),
                QntExpr.eq (v "recertPendingMask") (.int 1) ] } ] ]

/-! ## 3. Positive Specification & Runs -/

def positiveRuns : List QntRun :=
  [ { name := "runClientStrippedThreeTurnVirtualPrefixAndAudit",
      steps :=
        [ .call "init" [],
          .call "stepTurn1ArchiveThinkAndPin" [],
          .call "stepTurn2ClientStrippedVirtualHit" [],
          .call "stepTurn2OpenThinkPreservingTurn1Archive" [],
          .call "stepObserveLogprobEntropyZeroWave" [.bool true],
          .call "stepObserveLogprobEntropyZeroWave" [.bool false],
          .call "stepTurn2ArchiveAndTurn3MultiSpanHit" [],
          .call "stepTurn3AuditRecallAllArchivedSpans" [] ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ virtualPrefixAlignMixin,
      multiTurnArchiveAndEntropyMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_virtual_prefix_cot_positive")

/-! ## 4. Six Kernel-Checked Oracle-Preserving Red-Team Mutants -/

def mut1LinearPrefixForcesBodyReprefill : QntSpec :=
  mkOracleMutant positiveSpec "neg_linear_prefix_forces_body_reprefill"
    (QntSpec.replaceActionUpdate "stepTurn2ClientStrippedVirtualHit"
      "bodyReprefillTokens" (.int 32))

def mut2VirtualShiftBreaksRopeMonotonicity : QntSpec :=
  mkOracleMutant positiveSpec "neg_virtual_shift_breaks_rope_monotonicity"
    (QntSpec.replaceActionUpdate "stepTurn2ClientStrippedVirtualHit"
      "ropeDiscontinuity" (.int 1))

def mut3SingleSlotOverwriteLeaksTurn1Think : QntSpec :=
  mkOracleMutant positiveSpec "neg_single_slot_overwrite_leaks_turn1_think"
    (QntSpec.replaceActionUpdate "stepTurn2OpenThinkPreservingTurn1Archive"
      "archivedThinkBleed" (.int 40))

def mut4ArchivedTurnAuditMiss : QntSpec :=
  mkOracleMutant positiveSpec "neg_archived_turn_audit_miss"
    (QntSpec.replaceActionUpdate "stepTurn3AuditRecallAllArchivedSpans"
      "archivedAuditMisses" (.int 1))

def mut5LogprobEntropySpendsExtraGpuWave : QntSpec :=
  mkOracleMutant positiveSpec "neg_logprob_entropy_spends_extra_gpu_wave"
    (QntSpec.replaceActionUpdate "stepObserveLogprobEntropyZeroWave"
      "logprobExtraGpuWaves" (.int 1))

def mut6LogprobEntropyBreachesLossless : QntSpec :=
  mkOracleMutant positiveSpec "neg_logprob_entropy_breaches_lossless"
    (QntSpec.replaceActionUpdate "stepObserveLogprobEntropyZeroWave"
      "losslessFirewallBreach" (.int 1))

theorem mut1LinearPrefixForcesBodyReprefill_preserves_oracle :
    mut1LinearPrefixForcesBodyReprefill.vars = positiveSpec.vars ∧
    mut1LinearPrefixForcesBodyReprefill.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut2VirtualShiftBreaksRopeMonotonicity_preserves_oracle :
    mut2VirtualShiftBreaksRopeMonotonicity.vars = positiveSpec.vars ∧
    mut2VirtualShiftBreaksRopeMonotonicity.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut3SingleSlotOverwriteLeaksTurn1Think_preserves_oracle :
    mut3SingleSlotOverwriteLeaksTurn1Think.vars = positiveSpec.vars ∧
    mut3SingleSlotOverwriteLeaksTurn1Think.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut4ArchivedTurnAuditMiss_preserves_oracle :
    mut4ArchivedTurnAuditMiss.vars = positiveSpec.vars ∧
    mut4ArchivedTurnAuditMiss.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut5LogprobEntropySpendsExtraGpuWave_preserves_oracle :
    mut5LogprobEntropySpendsExtraGpuWave.vars = positiveSpec.vars ∧
    mut5LogprobEntropySpendsExtraGpuWave.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mut6LogprobEntropyBreachesLossless_preserves_oracle :
    mut6LogprobEntropyBreachesLossless.vars = positiveSpec.vars ∧
    mut6LogprobEntropyBreachesLossless.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_virtual_prefix_cot_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerVirtualPrefixCotSpec.lean`.\n" ++
    "// POO-unified Multi-Turn Client-Stripped CoT Virtual-to-Physical Prefix Alignment,\n" ++
    "// Multi-Turn <think> Archiving & Zero-Extra-Wave Logprob Entropy + 6 oracle-preserving mutants."
  positive := positiveSpec
  mutants :=
    [ mut1LinearPrefixForcesBodyReprefill,
      mut2VirtualShiftBreaksRopeMonotonicity,
      mut3SingleSlotOverwriteLeaksTurn1Think,
      mut4ArchivedTurnAuditMiss,
      mut5LogprobEntropySpendsExtraGpuWave,
      mut6LogprobEntropyBreachesLossless ]
  deltaBase := some "beyond_transformer_virtual_prefix_cot_base"

end Kontinuum.QuintProjection.BeyondTransformerVirtualPrefixCot

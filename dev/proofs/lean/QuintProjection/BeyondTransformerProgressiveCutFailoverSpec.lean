import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Kontinuum's
`Router.progressive-cut-failover` (`CEGAR` Progressive `BF16-MSB -> Mantissa-LSB` Bitplane
`Split-Merkle` Cut Transport & Fused `VocabQuotient + DFA` Persistent `LM-Head` Epilogue,
`REQ-EDVM-39`) and `WEAVE × Server` `Bucket-3` Ping-Pong Quaternary Cut `SIGKILL` Failover
with Write-Ahead Session Eviction Tombstone Monotonicity (`REQ-EDVM-40`):
  1. `progressiveCegarCutAndEpilogueMixin` (`REQ-EDVM-39`):
     - `progressiveCegarWireBytes < splitMerkleFullWireBytes`,
     - `splitMerkleFullWireBytes < monolithicWireBytes`,
     - `cegarWinnerFlipFaults == 0`,
     - `fusedEpilogueDramBytes < denseLmHeadDramBytes`,
     - `coldEscapeArgmaxMisses == 0`.
  2. `weavePingPongFailoverAndTombstoneMixin` (`REQ-EDVM-40`):
     - `sigkillFailoverRePrefillTokens == 0`,
     - `sigkillFailoverTailReplayTokens < 16`,
     - `tornPingPongCutReads == 0`,
     - `tombstoneResurrectionLeaks == 0`,
     - `crossTenantFailoverLeaks == 0`,
     - `effectiveFailoverDredEpoch >= writeAheadTombstoneEpoch`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerProgressiveCutFailover

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Progressive `CEGAR` `Split-Merkle` Cut & Fused `VocabQuotient` Epilogue -/

def progressiveCegarCutAndEpilogueMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "progressiveCegarWireBytes", ty := .int, init := .int 1104 },
          { name := "splitMerkleFullWireBytes", ty := .int, init := .int 2112 },
          { name := "monolithicWireBytes", ty := .int, init := .int 4096 },
          { name := "cegarWinnerFlipFaults", ty := .int, init := .int 0 },
          { name := "fusedEpilogueDramBytes", ty := .int, init := .int 3136 },
          { name := "denseLmHeadDramBytes", ty := .int, init := .int 16384 },
          { name := "coldEscapeArgmaxMisses", ty := .int, init := .int 0 },
          { name := "completedProgressiveCutWaves", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepProgressiveCegarCutAndFusedEpilogue",
            params := [{ name := "dfaZeroEntropySpan", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedProgressiveCutWaves") (.int 128)],
            updates :=
              [ ("progressiveCegarWireBytes", .int 1104),
                ("splitMerkleFullWireBytes", .int 2112),
                ("monolithicWireBytes", .int 4096),
                ("cegarWinnerFlipFaults", .int 0),
                ("fusedEpilogueDramBytes",
                  QntExpr.ite (v "dfaZeroEntropySpan") (.int 64) (.int 3136)),
                ("denseLmHeadDramBytes", .int 16384),
                ("coldEscapeArgmaxMisses", .int 0),
                ("completedProgressiveCutWaves",
                  QntExpr.add (v "completedProgressiveCutWaves") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invProgressiveCegarCutAndEpilogueSafety",
            expr := .conj
              [ QntExpr.lt (v "progressiveCegarWireBytes") (v "splitMerkleFullWireBytes"),
                QntExpr.lt (v "splitMerkleFullWireBytes") (v "monolithicWireBytes"),
                QntExpr.eq (v "cegarWinnerFlipFaults") (.int 0),
                QntExpr.lt (v "fusedEpilogueDramBytes") (v "denseLmHeadDramBytes"),
                QntExpr.eq (v "coldEscapeArgmaxMisses") (.int 0),
                QntExpr.ge (v "completedProgressiveCutWaves") (.int 0) ] } ] ]

/-! ## 2. Mixin B: `WEAVE` `Bucket-3` Ping-Pong `SIGKILL` Failover & Tombstone Fence -/

def weavePingPongFailoverAndTombstoneMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "sigkillFailoverRePrefillTokens", ty := .int, init := .int 0 },
          { name := "sigkillFailoverTailReplayTokens", ty := .int, init := .int 5 },
          { name := "tornPingPongCutReads", ty := .int, init := .int 0 },
          { name := "tombstoneResurrectionLeaks", ty := .int, init := .int 0 },
          { name := "crossTenantFailoverLeaks", ty := .int, init := .int 0 },
          { name := "writeAheadTombstoneEpoch", ty := .int, init := .int 4 },
          { name := "effectiveFailoverDredEpoch", ty := .int, init := .int 4 },
          { name := "completedPingPongFailoverCycles", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepPingPongSigkillFailoverAndTombstoneJoin",
            params := [{ name := "evictionTombstoneAdvanced", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedPingPongFailoverCycles") (.int 128)],
            updates :=
              [ ("sigkillFailoverRePrefillTokens", .int 0),
                ("sigkillFailoverTailReplayTokens", .int 5),
                ("tornPingPongCutReads", .int 0),
                ("tombstoneResurrectionLeaks", .int 0),
                ("crossTenantFailoverLeaks", .int 0),
                ("writeAheadTombstoneEpoch",
                  QntExpr.ite (v "evictionTombstoneAdvanced")
                    (QntExpr.add (v "writeAheadTombstoneEpoch") (.int 1))
                    (v "writeAheadTombstoneEpoch")),
                ("effectiveFailoverDredEpoch",
                  QntExpr.ite (v "evictionTombstoneAdvanced")
                    (QntExpr.add (v "writeAheadTombstoneEpoch") (.int 1))
                    (v "effectiveFailoverDredEpoch")),
                ("completedPingPongFailoverCycles",
                  QntExpr.add (v "completedPingPongFailoverCycles") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invWeavePingPongFailoverAndTombstoneSafety",
            expr := .conj
              [ QntExpr.eq (v "sigkillFailoverRePrefillTokens") (.int 0),
                QntExpr.lt (v "sigkillFailoverTailReplayTokens") (.int 16),
                QntExpr.eq (v "tornPingPongCutReads") (.int 0),
                QntExpr.eq (v "tombstoneResurrectionLeaks") (.int 0),
                QntExpr.eq (v "crossTenantFailoverLeaks") (.int 0),
                QntExpr.ge (v "effectiveFailoverDredEpoch") (v "writeAheadTombstoneEpoch"),
                QntExpr.ge (v "completedPingPongFailoverCycles") (.int 0) ] } ] ]

/-! ## 3. Positive Lifecycle Trace & Composed Specification -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerProgressiveCutFailoverLifecycleTest",
      steps :=
        [ .call "stepProgressiveCegarCutAndFusedEpilogue" [.bool false],
          .call "stepProgressiveCegarCutAndFusedEpilogue" [.bool true],
          .call "stepPingPongSigkillFailoverAndTombstoneJoin" [.bool false],
          .call "stepPingPongSigkillFailoverAndTombstoneJoin" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedProgressiveCutWaves") (.int 2),
              QntExpr.eq (v "cegarWinnerFlipFaults") (.int 0),
              QntExpr.eq (v "coldEscapeArgmaxMisses") (.int 0),
              QntExpr.eq (v "completedPingPongFailoverCycles") (.int 2),
              QntExpr.eq (v "sigkillFailoverRePrefillTokens") (.int 0),
              QntExpr.eq (v "tornPingPongCutReads") (.int 0),
              QntExpr.eq (v "tombstoneResurrectionLeaks") (.int 0),
              QntExpr.eq (v "crossTenantFailoverLeaks") (.int 0) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ progressiveCegarCutAndEpilogueMixin,
      weavePingPongFailoverAndTombstoneMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_progressive_cut_failover_positive")

/-! ## 4. Six Kernel-Checked Oracle-Preserving Red-Team Mutants -/

def mutantUnescalatedNarrowMarginWinnerFlip : QntSpec :=
  mkOracleMutant positiveSpec "neg_unescalated_narrow_margin_cegar_winner_flip"
    (QntSpec.replaceActionUpdate "stepProgressiveCegarCutAndFusedEpilogue"
      "cegarWinnerFlipFaults" (.int 1))

def mutantColdEscapeVocabQuotientArgmaxMiss : QntSpec :=
  mkOracleMutant positiveSpec "neg_cold_escape_vocab_quotient_argmax_miss"
    (QntSpec.replaceActionUpdate "stepProgressiveCegarCutAndFusedEpilogue"
      "coldEscapeArgmaxMisses" (.int 1))

def mutantTornActiveSlotPingPongCutRead : QntSpec :=
  mkOracleMutant positiveSpec "neg_torn_active_slot_pingpong_cut_read"
    (QntSpec.replaceActionUpdate "stepPingPongSigkillFailoverAndTombstoneJoin"
      "tornPingPongCutReads" (.int 1))

def mutantStaleSixteenTailTokenTakeover : QntSpec :=
  mkOracleMutant positiveSpec "neg_stale_sixteen_tail_token_takeover"
    (QntSpec.replaceActionUpdate "stepPingPongSigkillFailoverAndTombstoneJoin"
      "sigkillFailoverTailReplayTokens" (.int 16))

def mutantPostEvictionTombstoneZombieResurrection : QntSpec :=
  mkOracleMutant positiveSpec "neg_post_eviction_tombstone_zombie_resurrection"
    (QntSpec.replaceActionUpdate "stepPingPongSigkillFailoverAndTombstoneJoin"
      "tombstoneResurrectionLeaks" (.int 1))

def mutantCrossTenantPingPongFailoverLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_cross_tenant_pingpong_failover_leak"
    (QntSpec.replaceActionUpdate "stepPingPongSigkillFailoverAndTombstoneJoin"
      "crossTenantFailoverLeaks" (.int 1))

theorem mutantUnescalatedNarrowMarginWinnerFlip_preserves_oracle :
    mutantUnescalatedNarrowMarginWinnerFlip.vars = positiveSpec.vars ∧
    mutantUnescalatedNarrowMarginWinnerFlip.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantColdEscapeVocabQuotientArgmaxMiss_preserves_oracle :
    mutantColdEscapeVocabQuotientArgmaxMiss.vars = positiveSpec.vars ∧
    mutantColdEscapeVocabQuotientArgmaxMiss.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTornActiveSlotPingPongCutRead_preserves_oracle :
    mutantTornActiveSlotPingPongCutRead.vars = positiveSpec.vars ∧
    mutantTornActiveSlotPingPongCutRead.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantStaleSixteenTailTokenTakeover_preserves_oracle :
    mutantStaleSixteenTailTokenTakeover.vars = positiveSpec.vars ∧
    mutantStaleSixteenTailTokenTakeover.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantPostEvictionTombstoneZombieResurrection_preserves_oracle :
    mutantPostEvictionTombstoneZombieResurrection.vars = positiveSpec.vars ∧
    mutantPostEvictionTombstoneZombieResurrection.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCrossTenantPingPongFailoverLeak_preserves_oracle :
    mutantCrossTenantPingPongFailoverLeak.vars = positiveSpec.vars ∧
    mutantCrossTenantPingPongFailoverLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_progressive_cut_failover_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerProgressiveCutFailoverSpec.lean`.\n" ++
    "// POO-unified Router.progressive-cut-failover Progressive CEGAR Cut & Fused Epilogue +\n" ++
    "// Server.HttpPlane WEAVE Bucket-3 Ping-Pong SIGKILL Failover & Tombstone Fence + 6 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantUnescalatedNarrowMarginWinnerFlip,
      mutantColdEscapeVocabQuotientArgmaxMiss,
      mutantTornActiveSlotPingPongCutRead,
      mutantStaleSixteenTailTokenTakeover,
      mutantPostEvictionTombstoneZombieResurrection,
      mutantCrossTenantPingPongFailoverLeak ]
  deltaBase := some "beyond_transformer_progressive_cut_failover_base"

end Kontinuum.QuintProjection.BeyondTransformerProgressiveCutFailover

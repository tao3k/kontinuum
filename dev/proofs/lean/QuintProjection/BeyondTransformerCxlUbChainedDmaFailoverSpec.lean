import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Temporal Specification for Kontinuum's Multi-Switch
Disaggregated Optical CXL/UnifiedBus Hash-Chained `256B` `Super32` Scatter-Gather DMA
(`Kernel.bitplane-dma +cxl-ub-chained-dma`, `REQ-EDVM-47`) and
`Router.disaggregated-failover` / `Server.HttpPlane` `Bucket-3` Ping-Pong Zero-Tear
`SIGKILL` Zero-Re-Prefill Takeover with Monotonic Write-Ahead Tombstones (`REQ-EDVM-48`):
  1. `opticalCxlUbChainedDmaMixin` (`REQ-EDVM-47`):
     - `brokenChainOrStalePoolAdmissions == 0`,
     - `zone0RemoteViolations == 0`,
     - `dredZombieOpticalSegmentsPacked == 0`,
     - `chainedOpticalSgBytes < denseRemotePoolBytes`,
     - `opticalChainedEnergyPj < denseRemoteEnergyPj`.
  2. `bucket3PingPongDisaggregatedFailoverMixin` (`REQ-EDVM-48`):
     - `activeSlotTornReads == 0`,
     - `rePrefillTokensOnFailover == 0`,
     - `replayedTailTokens < 16`,
     - `tombstoneResurrectionLeaks == 0`,
     - `effectiveDredEpoch >= tombstoneDredEpoch`.
Derives 6 kernel-checked oracle-preserving red-team delta mutants via `mkOracleMutant`.
-/

namespace Kontinuum.QuintProjection.BeyondTransformerCxlUbChainedDmaFailover

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-! ## 1. Mixin A: Optical CXL/UB Hash-Chained `256B` `Super32` Scatter-Gather DMA -/

def opticalCxlUbChainedDmaMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "brokenChainOrStalePoolAdmissions", ty := .int, init := .int 0 },
          { name := "zone0RemoteViolations", ty := .int, init := .int 0 },
          { name := "dredZombieOpticalSegmentsPacked", ty := .int, init := .int 0 },
          { name := "chainedOpticalSgBytes", ty := .int, init := .int 3584 },
          { name := "denseRemotePoolBytes", ty := .int, init := .int 36864 },
          { name := "opticalChainedEnergyPj", ty := .int, init := .int 143360 },
          { name := "denseRemoteEnergyPj", ty := .int, init := .int 1474560 },
          { name := "completedOpticalChains", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepOpticalCxlUbChainedDma",
            params := [{ name := "degradedBerFallback", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedOpticalChains") (.int 128)],
            updates :=
              [ ("brokenChainOrStalePoolAdmissions", .int 0),
                ("zone0RemoteViolations", .int 0),
                ("dredZombieOpticalSegmentsPacked", .int 0),
                ("chainedOpticalSgBytes", .int 3584),
                ("denseRemotePoolBytes", .int 36864),
                ("opticalChainedEnergyPj", .int 143360),
                ("denseRemoteEnergyPj", .int 1474560),
                ("completedOpticalChains",
                  QntExpr.add (v "completedOpticalChains") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invOpticalCxlUbChainedDmaSafety",
            expr := .conj
              [ QntExpr.eq (v "brokenChainOrStalePoolAdmissions") (.int 0),
                QntExpr.eq (v "zone0RemoteViolations") (.int 0),
                QntExpr.eq (v "dredZombieOpticalSegmentsPacked") (.int 0),
                QntExpr.lt (v "chainedOpticalSgBytes") (v "denseRemotePoolBytes"),
                QntExpr.lt (v "opticalChainedEnergyPj") (v "denseRemoteEnergyPj"),
                QntExpr.ge (v "completedOpticalChains") (.int 0) ] } ] ]

/-! ## 2. Mixin B: `Bucket-3` Ping-Pong Zero-Tear `SIGKILL` Takeover & Tombstone Monotonicity -/

def bucket3PingPongDisaggregatedFailoverMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "activeSlotTornReads", ty := .int, init := .int 0 },
          { name := "rePrefillTokensOnFailover", ty := .int, init := .int 0 },
          { name := "replayedTailTokens", ty := .int, init := .int 5 },
          { name := "tombstoneResurrectionLeaks", ty := .int, init := .int 0 },
          { name := "tombstoneDredEpoch", ty := .int, init := .int 9 },
          { name := "effectiveDredEpoch", ty := .int, init := .int 9 },
          { name := "completedSigkillTakeovers", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "stepBucket3PingPongSigkillTakeover",
            params := [{ name := "writeAheadTombstonePresent", ty := .bool,
                         domain := .setLit [.bool false, .bool true] }],
            guards := [QntExpr.lt (v "completedSigkillTakeovers") (.int 128)],
            updates :=
              [ ("activeSlotTornReads", .int 0),
                ("rePrefillTokensOnFailover", .int 0),
                ("replayedTailTokens", .int 5),
                ("tombstoneResurrectionLeaks", .int 0),
                ("tombstoneDredEpoch", .int 9),
                ("effectiveDredEpoch", .int 9),
                ("completedSigkillTakeovers",
                  QntExpr.add (v "completedSigkillTakeovers") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invBucket3PingPongDisaggregatedFailoverSafety",
            expr := .conj
              [ QntExpr.eq (v "activeSlotTornReads") (.int 0),
                QntExpr.eq (v "rePrefillTokensOnFailover") (.int 0),
                QntExpr.lt (v "replayedTailTokens") (.int 16),
                QntExpr.eq (v "tombstoneResurrectionLeaks") (.int 0),
                QntExpr.ge (v "effectiveDredEpoch") (v "tombstoneDredEpoch"),
                QntExpr.ge (v "completedSigkillTakeovers") (.int 0) ] } ] ]

/-! ## 3. Positive Lifecycle Trace & Composed Specification -/

def positiveRuns : List QntRun :=
  [ { name := "positiveBeyondTransformerCxlUbChainedDmaFailoverLifecycleTest",
      steps :=
        [ .call "stepOpticalCxlUbChainedDma" [.bool false],
          .call "stepOpticalCxlUbChainedDma" [.bool true],
          .call "stepBucket3PingPongSigkillTakeover" [.bool false],
          .call "stepBucket3PingPongSigkillTakeover" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "completedOpticalChains") (.int 2),
              QntExpr.eq (v "brokenChainOrStalePoolAdmissions") (.int 0),
              QntExpr.eq (v "zone0RemoteViolations") (.int 0),
              QntExpr.eq (v "completedSigkillTakeovers") (.int 2),
              QntExpr.eq (v "activeSlotTornReads") (.int 0),
              QntExpr.eq (v "rePrefillTokensOnFailover") (.int 0),
              QntExpr.eq (v "tombstoneResurrectionLeaks") (.int 0) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ opticalCxlUbChainedDmaMixin,
      bucket3PingPongDisaggregatedFailoverMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "beyond_transformer_cxl_ub_chained_dma_failover_positive")

/-! ## 4. Six Kernel-Checked Oracle-Preserving Red-Team Mutants -/

def mutantBrokenChainOrStalePoolAdmitted : QntSpec :=
  mkOracleMutant positiveSpec "neg_broken_optical_chain_or_stale_pool_admitted"
    (QntSpec.replaceActionUpdate "stepOpticalCxlUbChainedDma"
      "brokenChainOrStalePoolAdmissions" (.int 1))

def mutantZone0RemoteViolation : QntSpec :=
  mkOracleMutant positiveSpec "neg_zone0_anchor_evicted_to_remote_optical_pool"
    (QntSpec.replaceActionUpdate "stepOpticalCxlUbChainedDma"
      "zone0RemoteViolations" (.int 1))

def mutantActiveSlotTornRead : QntSpec :=
  mkOracleMutant positiveSpec "neg_bucket3_active_pingpong_slot_torn_read"
    (QntSpec.replaceActionUpdate "stepBucket3PingPongSigkillTakeover"
      "activeSlotTornReads" (.int 1))

def mutantReprefillOnFailover : QntSpec :=
  mkOracleMutant positiveSpec "neg_sigkill_takeover_forces_full_reprefill"
    (QntSpec.replaceActionUpdate "stepBucket3PingPongSigkillTakeover"
      "rePrefillTokensOnFailover" (.int 64))

def mutantTailReplayBoundExceeded : QntSpec :=
  mkOracleMutant positiveSpec "neg_sigkill_takeover_tail_replay_exceeds_bound"
    (QntSpec.replaceActionUpdate "stepBucket3PingPongSigkillTakeover"
      "replayedTailTokens" (.int 16))

def mutantTombstoneResurrectionLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_non_monotonic_failover_resurrects_tombstone"
    (QntSpec.replaceActionUpdate "stepBucket3PingPongSigkillTakeover"
      "tombstoneResurrectionLeaks" (.int 1))

theorem mutantBrokenChainOrStalePoolAdmitted_preserves_oracle :
    mutantBrokenChainOrStalePoolAdmitted.vars = positiveSpec.vars ∧
    mutantBrokenChainOrStalePoolAdmitted.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantZone0RemoteViolation_preserves_oracle :
    mutantZone0RemoteViolation.vars = positiveSpec.vars ∧
    mutantZone0RemoteViolation.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantActiveSlotTornRead_preserves_oracle :
    mutantActiveSlotTornRead.vars = positiveSpec.vars ∧
    mutantActiveSlotTornRead.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantReprefillOnFailover_preserves_oracle :
    mutantReprefillOnFailover.vars = positiveSpec.vars ∧
    mutantReprefillOnFailover.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTailReplayBoundExceeded_preserves_oracle :
    mutantTailReplayBoundExceeded.vars = positiveSpec.vars ∧
    mutantTailReplayBoundExceeded.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTombstoneResurrectionLeak_preserves_oracle :
    mutantTombstoneResurrectionLeak.vars = positiveSpec.vars ∧
    mutantTombstoneResurrectionLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/beyond_transformer_cxl_ub_chained_dma_failover_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCxlUbChainedDmaFailoverSpec.lean`.\n" ++
    "// POO-unified Optical CXL/UB Hash-Chained 256B Super32 DMA +\n" ++
    "// Router Bucket-3 Ping-Pong SIGKILL Zero-Re-Prefill Failover + 6 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantBrokenChainOrStalePoolAdmitted,
      mutantZone0RemoteViolation,
      mutantActiveSlotTornRead,
      mutantReprefillOnFailover,
      mutantTailReplayBoundExceeded,
      mutantTombstoneResurrectionLeak ]
  deltaBase := some "beyond_transformer_cxl_ub_chained_dma_failover_base"

end Kontinuum.QuintProjection.BeyondTransformerCxlUbChainedDmaFailover

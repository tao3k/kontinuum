import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

POO-Unified `LeanPoo.Quint` Specification for Layer-4 Backend Hardware Envelopes
and SRFI-226 One-Shot / SRFI-230 Atomics / Zero-GC Staging (`FabricBackendsAndOneshotSpec.lean`).

Assembles Axes E-H from `FabricMixinBase` via `QntSpec.stack`:
  - Axis E (`48.03`): SRFI-226 One-Shot x SRFI-230 CAS x Zero-GC Immortal Staging
  - Axis F (`48.05`): macOS TB5 `librdma` Single-MR & Raw `rdma_enX` Envelope
  - Axis G (`48.06`): Linux RoCEv2 & InfiniBand Zero-PFC & Doorbell Batching
  - Axis H (`48.07`): Huawei Ascend DaVinci P2P Plane Isolation & 512B Alignment
and derives 4 kernel-checked oracle-preserving red-team delta mutants sharing `deltaBase`.
-/

namespace Kontinuum.QuintProjection.FabricBackendsAndOneshot

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

def positiveRuns : List QntRun :=
  [ { name := "positiveBackendsAndOneshotLifecycleTest",
      steps :=
        [ .call "resumeOneshotTicketCas" [],
          .call "resumeOneshotTicketCas" [],
          .call "rejectLinearDmaClone" [],
          .call "parkAsyncStagingFiber" [],
          .call "parkAsyncStagingFiber" [],
          .call "cancelTreeRaceTicket" [],
          .call "harvestVsyncQuantumResume" [.int 1],
          .call "runTreeRaceSpeculativeQuorum" [.int 4],
          .call "stepClusterTreeraceWithMidflightRevocation" [.int 4],
          .call "tbFiveReloadSessionStaticMr" [],
          .call "postBatchedDoorbell" [.int 16],
          .call "enqueueRoceCoalescedWr" [.int 4],
          .call "flushRoceCoalescedDoorbell" [],
          .call "stepRoceLaw3FailClosed" [],
          .call "quarantineFaultedAscendDie" [],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "ticketResumeWins") (.int 1),
              QntExpr.eq (v "linearCloneBlocked") (.int 1),
              QntExpr.eq (v "parkedFibers") (.int 0),
              QntExpr.eq (v "leasedArenaSlots") (.int 0),
              QntExpr.eq (v "checkedOutSlabs") (.int 0),
              QntExpr.eq (v "unwindReentryFaults") (.int 0),
              QntExpr.eq (v "pinnedCarriers") (.int 0),
              QntExpr.eq (v "treeRaceWins") (.int 2),
              QntExpr.eq (v "cancelledTickets") (.int 7),
              QntExpr.eq (v "treeraceRevokedWinnerFaults") (.int 0),
              QntExpr.eq (v "clusterCreditLeakFaults") (.int 0),
              QntExpr.eq (v "clusterCreditLeased") (.int 0),
              QntExpr.eq (v "tbFiveMrCount") (.int 1),
              QntExpr.eq (v "roceDoorbells") (.int 2),
              QntExpr.eq (v "roceWrsPosted") (.int 20),
              QntExpr.eq (v "rocePendingWrs") (.int 0),
              QntExpr.eq (v "roceLaw3PhantomDoorbells") (.int 0),
              QntExpr.eq (v "ascendQuarantinedDies") (.int 1) ]) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ oneshotSrfiGcMixin,
      tbFiveRdmaMixin,
      roceIbFabricMixin,
      ascendPtpFabricMixin,
      QntSpec.addRuns positiveRuns ]
    (QntSpec.empty "fabric_backends_and_oneshot_positive")

/-! ## 8 Kernel-Checked Oracle-Preserving Red-Team Delta Mutants -/

def mutantOneshotStwGcOrDoubleResume : QntSpec :=
  mkOracleMutant positiveSpec "neg_oneshot_stw_gc_or_double_resume"
    (QntSpec.replaceActionUpdate "resumeOneshotTicketCas"
      "ticketResumeWins" (QntExpr.add (v "ticketResumeWins") (.int 1)))

def mutantTbFiveMrExhaustionLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_tb_five_mr_exhaustion_leak"
    (QntSpec.replaceActionUpdate "tbFiveReloadSessionStaticMr"
      "tbFiveMrCount" (QntExpr.add (v "tbFiveMrCount") (.int 1)))

def mutantRocePfcPauseStormDeadlock : QntSpec :=
  mkOracleMutant positiveSpec "neg_roce_pfc_pause_storm_deadlock"
    (QntSpec.injectAction
      { name := "bugTriggerRocePfcDeadlock",
        updates := [("rocePfcDeadlocks", QntExpr.add (v "rocePfcDeadlocks") (.int 1))] })

def mutantAscendSubFiveTwelveOrUbContention : QntSpec :=
  mkOracleMutant positiveSpec "neg_ascend_sub512_or_ub_contention"
    (QntSpec.injectAction
      { name := "bugAscendSub512AndUbCollision",
        updates :=
          [ ("ascendUbPlaneContention", .int 1),
            ("ascendSub512Fixpipe", .int 1) ] })

def mutantCancelLeaksArenaSlot : QntSpec :=
  mkOracleMutant positiveSpec "neg_cancel_leaks_arena_slot"
    (QntSpec.replaceActionUpdate "cancelTreeRaceTicket"
      "leasedArenaSlots" (v "leasedArenaSlots"))

def mutantBlockingCarrierPinsCore : QntSpec :=
  mkOracleMutant positiveSpec "neg_blocking_carrier_pins_core"
    (QntSpec.injectAction
      { name := "bugPinCarrierDuringAsyncIo",
        updates := [("pinnedCarriers", .int 1)] })

def mutantCancelLeaksScratchSlab : QntSpec :=
  mkOracleMutant positiveSpec "neg_cancel_leaks_scratch_slab"
    (QntSpec.replaceActionUpdate "cancelTreeRaceTicket"
      "checkedOutSlabs" (v "checkedOutSlabs"))

def mutantDynamicWindReentryCrash : QntSpec :=
  mkOracleMutant positiveSpec "neg_dynamic_wind_reentry_crash"
    (QntSpec.injectAction
      { name := "bugTryFinallyAroundSrfi226Resume",
        updates := [("unwindReentryFaults", .int 1)] })

def mutantTakeoverWithoutGenSyncRegresses : QntSpec :=
  mkOracleMutant positiveSpec "neg_takeover_without_gen_sync_regresses"
    (QntSpec.injectAction
      { name := "bugTakeoverResetGenToOne",
        updates :=
          [ ("b3LeaderGen", .int 0),
            ("b3RegressionFaults", .int 1) ] })

def mutantTakeoverWithoutSlotSyncDestroysLatest : QntSpec :=
  mkOracleMutant positiveSpec "neg_takeover_without_slot_sync_destroys_latest"
    (QntSpec.injectAction
      { name := "bugTakeoverOverwriteActiveSlot",
        updates := [("b3RegressionFaults", .int 1)] })

def mutantTreeraceMidflightRevokedWins : QntSpec :=
  mkOracleMutant positiveSpec "neg_treerace_midflight_revoked_wins"
    (QntSpec.injectAction
      { name := "bugTreeraceAdmitsRevokedWinner",
        updates := [("treeraceRevokedWinnerFaults", .int 1)] })

def mutantClusterTreeraceLeaksLoserCredit : QntSpec :=
  mkOracleMutant positiveSpec "neg_cluster_treerace_leaks_loser_credit"
    (QntSpec.replaceActionUpdate "stepClusterTreeraceWithMidflightRevocation"
      "clusterCreditLeakFaults" (QntExpr.add (v "clusterCreditLeakFaults") (.int 1)))

def mutantCongestionTighteningDegradesAudit0Ulp : QntSpec :=
  mkOracleMutant positiveSpec "neg_congestion_tightening_degrades_audit0ulp"
    (QntSpec.replaceActionUpdate "stepCongestionTightenAndPhysicalRoute"
      "audit0UlpCongestionViolations" (.int 1))

def mutantBridge0IgnoresSlotOverrideLeaksUc : QntSpec :=
  mkOracleMutant positiveSpec "neg_bridge0_ignores_slot_override_leaks_uc"
    (QntSpec.replaceActionUpdate "stepCongestionTightenAndPhysicalRoute"
      "physicalUcRouteLeakFaults" (.int 1))

def mutantRoceDoorbellBeforeLaw3PhantomMmio : QntSpec :=
  mkOracleMutant positiveSpec "neg_roce_doorbell_before_law3_phantom_mmio"
    (QntSpec.replaceActionUpdate "stepRoceLaw3FailClosed"
      "roceLaw3PhantomDoorbells" (.int 1))

def mutantRoceCoalesceDropsPendingOnEscape : QntSpec :=
  mkOracleMutant positiveSpec "neg_roce_coalesce_drops_pending_on_escape"
    (QntSpec.replaceActionUpdate "flushRoceCoalescedDoorbell"
      "roceWrsPosted" (v "roceWrsPosted"))

def mutantKvCodecForgedAudit0UlpDowngrade : QntSpec :=
  mkOracleMutant positiveSpec "neg_kv_codec_forged_audit0ulp_downgrade"
    (QntSpec.replaceActionUpdate "stepEmmuKvCodecRoundTrip"
      "kvCodecAudit0UlpDowngrades" (.int 1))

def mutantKvCodecDecodePlaneAOverrun : QntSpec :=
  mkOracleMutant positiveSpec "neg_kv_codec_decode_plane_a_overrun"
    (QntSpec.replaceActionUpdate "stepEmmuKvCodecRoundTrip"
      "kvCodecPlaneAOverruns" (.int 1))

def mutantC11DeferDoorbellPhantomMmio : QntSpec :=
  mkOracleMutant positiveSpec "neg_c11_defer_doorbell_phantom_mmio"
    (QntSpec.replaceActionUpdate "enqueueRoceCoalescedWr"
      "roceDoorbells" (.add (v "roceDoorbells") (.int 2)))

def mutantVerbsQpSkipRtrToRts : QntSpec :=
  mkOracleMutant positiveSpec "neg_verbs_qp_skip_rtr_to_rts"
    (QntSpec.replaceActionUpdate "stepVerbsQpMailboxBringup"
      "verbsQpIllegalJump" (.int 1))

def mutantBatchedPdPartialLaw3Bypass : QntSpec :=
  mkOracleMutant positiveSpec "neg_batched_pd_partial_law3_bypass"
    (QntSpec.replaceActionUpdate "stepBatchedPdStreamPreGate"
      "batchPreGateFaults" (.int 1))

def mutantStripedFourSigmaDropsTailBytes : QntSpec :=
  mkOracleMutant positiveSpec "neg_striped_four_sigma_drops_tail_bytes"
    (QntSpec.replaceActionUpdate "stepStripedFourSigmaPartition"
      "stripedSigmaTailDropFaults" (.int 1))

def mutantFedBatchBypassesHwPreGate : QntSpec :=
  mkOracleMutant positiveSpec "neg_fed_batch_bypasses_hw_pregate"
    (QntSpec.replaceActionUpdate "stepFedAuthBatchHwPreGate"
      "fedBatchHwPreGateFaults" (.int 1))

def mutantRxBatchPrematurePlaneACommit : QntSpec :=
  mkOracleMutant positiveSpec "neg_rx_batch_premature_plane_a_commit"
    (QntSpec.replaceActionUpdate "stepRxBatchTwoPhaseRehydrate"
      "rxBatchPrematureCommitFaults" (.int 1))

def mutantFedRxMidflightRevokeLeaksSlabs : QntSpec :=
  mkOracleMutant positiveSpec "neg_fed_rx_midflight_revoke_leaks_slabs"
    (QntSpec.replaceActionUpdate "stepFedRxMidflightRevokeRollback"
      "fedRxMidflightSlabLeakFaults" (.int 1))

def mutantClusterRxSeqAssemblyFailLeaksSlabsOrCredit : QntSpec :=
  mkOracleMutant positiveSpec "neg_cluster_rx_seq_assembly_fail_leaks_slabs_or_credit"
    (QntSpec.replaceActionUpdate "stepClusterRxSeqAssemblyRollback"
      "clusterRxSeqRollbackFaults" (.int 1))

def mutantPdSeqRelayDanglingReadOrMismatchLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_pd_seq_relay_dangling_read_or_mismatch_leak"
    (QntSpec.replaceActionUpdate "stepPdSeqGatherAndRelay"
      "pdSeqRelayGatherFaults" (.int 1))

def mutantSeqlockTornReadOrNestedOversub : QntSpec :=
  mkOracleMutant positiveSpec "neg_seqlock_torn_read_or_nested_oversub"
    (QntSpec.replaceActionUpdate "stepSeqlockReadAndGatedSmp"
      "seqlockTornOrOversubFaults" (.int 1))

def mutantStripedBorrowMigrationUnpinnedDeadlock : QntSpec :=
  mkOracleMutant positiveSpec "neg_striped_borrow_migration_unpinned_deadlock"
    (QntSpec.replaceActionUpdate "stepStripedBorrowMigrationAndZeroAllocRelay"
      "stripedBorrowMigrationFaults" (.int 1))

def mutantSplitLeaseToctouOrphanFrame : QntSpec :=
  mkOracleMutant positiveSpec "neg_split_lease_toctou_orphan_frame"
    (QntSpec.replaceActionUpdate "stepSingleLeaseEndToEndRelay"
      "splitLeaseOrphanFrames" (.int 1))

def mutantUnfrozenShardOrUnborrowedScatterWrite : QntSpec :=
  mkOracleMutant positiveSpec "neg_unfrozen_shard_or_unborrowed_scatter_write"
    (QntSpec.replaceActionUpdate "stepShardedCreditAndBorrowWrite"
      "shardedCreditOrBorrowWriteFaults" (.int 1))

def mutantDirectDecodeUnvalidatedOrNoRollback : QntSpec :=
  mkOracleMutant positiveSpec "neg_direct_decode_unvalidated_or_no_rollback"
    (QntSpec.replaceActionUpdate "stepDirectIntoArenaDecode"
      "directDecodeOrFreestackFaults" (.int 1))

def mutantShardedSlabForkOrUnverifiedBorrowTx : QntSpec :=
  mkOracleMutant positiveSpec "neg_sharded_slab_fork_or_unverified_borrow_tx"
    (QntSpec.replaceActionUpdate "stepShardedSlabPoolAndBorrowTx"
      "shardedSlabPoolOrBorrowTxFaults" (.int 1))

def mutantDirectRingTxEarlyReleaseOrSlotLeak : QntSpec :=
  mkOracleMutant positiveSpec "neg_direct_ring_tx_early_release_or_slot_leak"
    (QntSpec.replaceActionUpdate "stepDirectIntoRingTxAndEscape"
      "directRingTxOrEscapeFaults" (.int 1))

def mutantFusedMmapTxOversubOrSaturatedDrop : QntSpec :=
  mkOracleMutant positiveSpec "neg_fused_mmap_tx_oversub_or_saturated_drop"
    (QntSpec.replaceActionUpdate "stepFusedMmapTxAndFairShare"
      "fusedMmapTxOrFairShareFaults" (.int 1))

theorem mutantOneshotStwGcOrDoubleResume_preserves_oracle :
    mutantOneshotStwGcOrDoubleResume.vars = positiveSpec.vars ∧
    mutantOneshotStwGcOrDoubleResume.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantTbFiveMrExhaustionLeak_preserves_oracle :
    mutantTbFiveMrExhaustionLeak.vars = positiveSpec.vars ∧
    mutantTbFiveMrExhaustionLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantRocePfcPauseStormDeadlock_preserves_oracle :
    mutantRocePfcPauseStormDeadlock.vars = positiveSpec.vars ∧
    mutantRocePfcPauseStormDeadlock.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.injectAction_oraclePreserving _)

theorem mutantAscendSubFiveTwelveOrUbContention_preserves_oracle :
    mutantAscendSubFiveTwelveOrUbContention.vars = positiveSpec.vars ∧
    mutantAscendSubFiveTwelveOrUbContention.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.injectAction_oraclePreserving _)

theorem mutantCancelLeaksArenaSlot_preserves_oracle :
    mutantCancelLeaksArenaSlot.vars = positiveSpec.vars ∧
    mutantCancelLeaksArenaSlot.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantBlockingCarrierPinsCore_preserves_oracle :
    mutantBlockingCarrierPinsCore.vars = positiveSpec.vars ∧
    mutantBlockingCarrierPinsCore.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.injectAction_oraclePreserving _)

theorem mutantCancelLeaksScratchSlab_preserves_oracle :
    mutantCancelLeaksScratchSlab.vars = positiveSpec.vars ∧
    mutantCancelLeaksScratchSlab.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantDynamicWindReentryCrash_preserves_oracle :
    mutantDynamicWindReentryCrash.vars = positiveSpec.vars ∧
    mutantDynamicWindReentryCrash.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.injectAction_oraclePreserving _)

theorem mutantTakeoverWithoutGenSyncRegresses_preserves_oracle :
    mutantTakeoverWithoutGenSyncRegresses.vars = positiveSpec.vars ∧
    mutantTakeoverWithoutGenSyncRegresses.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.injectAction_oraclePreserving _)

theorem mutantTakeoverWithoutSlotSyncDestroysLatest_preserves_oracle :
    mutantTakeoverWithoutSlotSyncDestroysLatest.vars = positiveSpec.vars ∧
    mutantTakeoverWithoutSlotSyncDestroysLatest.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.injectAction_oraclePreserving _)

theorem mutantTreeraceMidflightRevokedWins_preserves_oracle :
    mutantTreeraceMidflightRevokedWins.vars = positiveSpec.vars ∧
    mutantTreeraceMidflightRevokedWins.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.injectAction_oraclePreserving _)

theorem mutantClusterTreeraceLeaksLoserCredit_preserves_oracle :
    mutantClusterTreeraceLeaksLoserCredit.vars = positiveSpec.vars ∧
    mutantClusterTreeraceLeaksLoserCredit.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantCongestionTighteningDegradesAudit0Ulp_preserves_oracle :
    mutantCongestionTighteningDegradesAudit0Ulp.vars = positiveSpec.vars ∧
    mutantCongestionTighteningDegradesAudit0Ulp.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantBridge0IgnoresSlotOverrideLeaksUc_preserves_oracle :
    mutantBridge0IgnoresSlotOverrideLeaksUc.vars = positiveSpec.vars ∧
    mutantBridge0IgnoresSlotOverrideLeaksUc.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantRoceDoorbellBeforeLaw3PhantomMmio_preserves_oracle :
    mutantRoceDoorbellBeforeLaw3PhantomMmio.vars = positiveSpec.vars ∧
    mutantRoceDoorbellBeforeLaw3PhantomMmio.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantRoceCoalesceDropsPendingOnEscape_preserves_oracle :
    mutantRoceCoalesceDropsPendingOnEscape.vars = positiveSpec.vars ∧
    mutantRoceCoalesceDropsPendingOnEscape.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantKvCodecForgedAudit0UlpDowngrade_preserves_oracle :
    mutantKvCodecForgedAudit0UlpDowngrade.vars = positiveSpec.vars ∧
    mutantKvCodecForgedAudit0UlpDowngrade.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantKvCodecDecodePlaneAOverrun_preserves_oracle :
    mutantKvCodecDecodePlaneAOverrun.vars = positiveSpec.vars ∧
    mutantKvCodecDecodePlaneAOverrun.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantC11DeferDoorbellPhantomMmio_preserves_oracle :
    mutantC11DeferDoorbellPhantomMmio.vars = positiveSpec.vars ∧
    mutantC11DeferDoorbellPhantomMmio.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantVerbsQpSkipRtrToRts_preserves_oracle :
    mutantVerbsQpSkipRtrToRts.vars = positiveSpec.vars ∧
    mutantVerbsQpSkipRtrToRts.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantBatchedPdPartialLaw3Bypass_preserves_oracle :
    mutantBatchedPdPartialLaw3Bypass.vars = positiveSpec.vars ∧
    mutantBatchedPdPartialLaw3Bypass.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantStripedFourSigmaDropsTailBytes_preserves_oracle :
    mutantStripedFourSigmaDropsTailBytes.vars = positiveSpec.vars ∧
    mutantStripedFourSigmaDropsTailBytes.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantFedBatchBypassesHwPreGate_preserves_oracle :
    mutantFedBatchBypassesHwPreGate.vars = positiveSpec.vars ∧
    mutantFedBatchBypassesHwPreGate.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantRxBatchPrematurePlaneACommit_preserves_oracle :
    mutantRxBatchPrematurePlaneACommit.vars = positiveSpec.vars ∧
    mutantRxBatchPrematurePlaneACommit.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantFedRxMidflightRevokeLeaksSlabs_preserves_oracle :
    mutantFedRxMidflightRevokeLeaksSlabs.vars = positiveSpec.vars ∧
    mutantFedRxMidflightRevokeLeaksSlabs.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantClusterRxSeqAssemblyFailLeaksSlabsOrCredit_preserves_oracle :
    mutantClusterRxSeqAssemblyFailLeaksSlabsOrCredit.vars = positiveSpec.vars ∧
    mutantClusterRxSeqAssemblyFailLeaksSlabsOrCredit.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantPdSeqRelayDanglingReadOrMismatchLeak_preserves_oracle :
    mutantPdSeqRelayDanglingReadOrMismatchLeak.vars = positiveSpec.vars ∧
    mutantPdSeqRelayDanglingReadOrMismatchLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantSeqlockTornReadOrNestedOversub_preserves_oracle :
    mutantSeqlockTornReadOrNestedOversub.vars = positiveSpec.vars ∧
    mutantSeqlockTornReadOrNestedOversub.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantStripedBorrowMigrationUnpinnedDeadlock_preserves_oracle :
    mutantStripedBorrowMigrationUnpinnedDeadlock.vars = positiveSpec.vars ∧
    mutantStripedBorrowMigrationUnpinnedDeadlock.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantSplitLeaseToctouOrphanFrame_preserves_oracle :
    mutantSplitLeaseToctouOrphanFrame.vars = positiveSpec.vars ∧
    mutantSplitLeaseToctouOrphanFrame.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantUnfrozenShardOrUnborrowedScatterWrite_preserves_oracle :
    mutantUnfrozenShardOrUnborrowedScatterWrite.vars = positiveSpec.vars ∧
    mutantUnfrozenShardOrUnborrowedScatterWrite.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantDirectDecodeUnvalidatedOrNoRollback_preserves_oracle :
    mutantDirectDecodeUnvalidatedOrNoRollback.vars = positiveSpec.vars ∧
    mutantDirectDecodeUnvalidatedOrNoRollback.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantShardedSlabForkOrUnverifiedBorrowTx_preserves_oracle :
    mutantShardedSlabForkOrUnverifiedBorrowTx.vars = positiveSpec.vars ∧
    mutantShardedSlabForkOrUnverifiedBorrowTx.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantDirectRingTxEarlyReleaseOrSlotLeak_preserves_oracle :
    mutantDirectRingTxEarlyReleaseOrSlotLeak.vars = positiveSpec.vars ∧
    mutantDirectRingTxEarlyReleaseOrSlotLeak.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

theorem mutantFusedMmapTxOversubOrSaturatedDrop_preserves_oracle :
    mutantFusedMmapTxOversubOrSaturatedDrop.vars = positiveSpec.vars ∧
    mutantFusedMmapTxOversubOrSaturatedDrop.invariants = positiveSpec.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/fabric_backends_and_oneshot_spec.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/FabricBackendsAndOneshotSpec.lean`.\n" ++
    "// POO-unified Axes E-H: SRFI-226 One-Shot N:M Async Staging / Tree-Race / Zero-GC,\n" ++
    "// Dual-Process SIGKILL Multi-Gen Takeover, Mid-Flight Revocation & 4D Credit Conservation,\n" ++
    "// Physical Route Override, Audit0ULP-Preserving Congestion Tightening, Roofline-Driven\n" ++
    "// RoCEv2 Coalescing, Post-Law-3 Zero-Phantom MMIO, EMUU-KV StagingKvCodec, C11 32:1 Doorbells, Verbs QP Mailbox, 32:1 Batched P/D Pre-Gate, 4-Way Striped Sigma_c Partition, Fed-Batch HW Pre-Gate, Two-Stage RX Batch Rehydration, Mid-Flight RX Revocation Rollback, Cluster 4D Credit-Conserved Zero-Copy emmu-seq Assembly Rollback, Lock-Free Prefill Gather-Read Arena-to-Arena P/D Seq Relay, Seqlock Shared Arena + Concurrency-Gated N:M SMP Fan-Out, 128B-Striped N:M Migration-Safe Reader Borrow Token, Single-Lease End-to-End 4D Relay, Topology-Sharded Lock-Free 4D Credit Bank + Borrow-Guarded Split Scatter-Write, Zero-Copy Direct-into-Arena Borrow-Guarded Decode + O(1) LIFO Slab Free-Stack, Topology-Sharded Slab Partition Pool + 3-State emmu-seq Release + Seqlock Prefill Borrow-Encode TX, Single-Pass Direct-Into-Ring TX Encode + Pre-Release UC/QP IP-Escape, & Single-Workbook Fused C11 mmap TX + Geometry-Derived Fair-Share Leasing + 35 delta mutants."
  positive := positiveSpec
  mutants :=
    [ mutantOneshotStwGcOrDoubleResume,
      mutantTbFiveMrExhaustionLeak,
      mutantRocePfcPauseStormDeadlock,
      mutantAscendSubFiveTwelveOrUbContention,
      mutantCancelLeaksArenaSlot,
      mutantBlockingCarrierPinsCore,
      mutantCancelLeaksScratchSlab,
      mutantDynamicWindReentryCrash,
      mutantTakeoverWithoutGenSyncRegresses,
      mutantTakeoverWithoutSlotSyncDestroysLatest,
      mutantTreeraceMidflightRevokedWins,
      mutantClusterTreeraceLeaksLoserCredit,
      mutantCongestionTighteningDegradesAudit0Ulp,
      mutantBridge0IgnoresSlotOverrideLeaksUc,
      mutantRoceDoorbellBeforeLaw3PhantomMmio,
      mutantRoceCoalesceDropsPendingOnEscape,
      mutantKvCodecForgedAudit0UlpDowngrade,
      mutantKvCodecDecodePlaneAOverrun,
      mutantC11DeferDoorbellPhantomMmio,
      mutantVerbsQpSkipRtrToRts,
      mutantBatchedPdPartialLaw3Bypass,
      mutantStripedFourSigmaDropsTailBytes,
      mutantFedBatchBypassesHwPreGate,
      mutantRxBatchPrematurePlaneACommit,
      mutantFedRxMidflightRevokeLeaksSlabs,
      mutantClusterRxSeqAssemblyFailLeaksSlabsOrCredit,
      mutantPdSeqRelayDanglingReadOrMismatchLeak,
      mutantSeqlockTornReadOrNestedOversub,
      mutantStripedBorrowMigrationUnpinnedDeadlock,
      mutantSplitLeaseToctouOrphanFrame,
      mutantUnfrozenShardOrUnborrowedScatterWrite,
      mutantDirectDecodeUnvalidatedOrNoRollback,
      mutantShardedSlabForkOrUnverifiedBorrowTx,
      mutantDirectRingTxEarlyReleaseOrSlotLeak,
      mutantFusedMmapTxOversubOrSaturatedDrop ]
  deltaBase := some "fabric_backends_and_oneshot_base"

end Kontinuum.QuintProjection.FabricBackendsAndOneshot

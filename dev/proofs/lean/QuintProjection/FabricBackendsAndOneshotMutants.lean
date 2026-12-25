import LeanPoo.Quint.Spec
import QuintProjection.FabricMixinBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Modular Red-Team Delta Mutants (#19-#37: C11 Doorbells, Verbs QP Mailbox,
32:1 Batched P/D, Two-Stage RX Rehydration, Zero-Copy Arena/Direct-TX,
Fused C11 mmap TX, Chunked Lease-Held Loopback RX & Chunk-Scoped Pooled RX)
(`dev/proofs/lean/QuintProjection/FabricBackendsAndOneshotMutants.lean`).

Factored out of `FabricBackendsAndOneshotSpec.lean` so every Quint projection
file stays strictly modular (`< 450` LOC) with uniform kernel-checked
oracle-preservation proofs.
-/

namespace Kontinuum.QuintProjection.FabricBackendsAndOneshotMutants

open LeanPoo.Quint
open Kontinuum.QuintProjection.FabricMixinBase

/-- Uniform builder for single-action fault-injection red-team delta mutants. -/
def mkActionFaultMutant (pos : QntSpec) (name action var : String) (val : QntExpr := .int 1) : QntSpec :=
  mkOracleMutant pos name (QntSpec.replaceActionUpdate action var val)

theorem mkActionFaultMutant_preserves_oracle (pos : QntSpec) (name action var : String) (val : QntExpr) :
    (mkActionFaultMutant pos name action var val).vars = pos.vars ∧
    (mkActionFaultMutant pos name action var val).invariants = pos.invariants :=
  mkOracleMutant_preserves_oracle _ _ _ (QntSpec.replaceActionUpdate_oraclePreserving _ _ _)

/-- Mutants #19-#36 covering C11 deferred doorbells, Verbs QP mailbox, batched P/D,
    two-phase RX rehydration, Seqlock/striped borrow, direct-into-arena/ring zero-copy,
    fused C11 mmap TX, and chunked lease-held loopback RX. -/
def relayAndDirectTxMutantSpecs : List (String × String × String × QntExpr) :=
  [ ("neg_c11_defer_doorbell_phantom_mmio", "enqueueRoceCoalescedWr", "roceDoorbells", .add (v "roceDoorbells") (.int 2)),
    ("neg_verbs_qp_skip_rtr_to_rts", "stepVerbsQpMailboxBringup", "verbsQpIllegalJump", .int 1),
    ("neg_batched_pd_partial_law3_bypass", "stepBatchedPdStreamPreGate", "batchPreGateFaults", .int 1),
    ("neg_striped_four_sigma_drops_tail_bytes", "stepStripedFourSigmaPartition", "stripedSigmaTailDropFaults", .int 1),
    ("neg_fed_batch_bypasses_hw_pregate", "stepFedAuthBatchHwPreGate", "fedBatchHwPreGateFaults", .int 1),
    ("neg_rx_batch_premature_plane_a_commit", "stepRxBatchTwoPhaseRehydrate", "rxBatchPrematureCommitFaults", .int 1),
    ("neg_fed_rx_midflight_revoke_leaks_slabs", "stepFedRxMidflightRevokeRollback", "fedRxMidflightSlabLeakFaults", .int 1),
    ("neg_cluster_rx_seq_assembly_fail_leaks_slabs_or_credit", "stepClusterRxSeqAssemblyRollback", "clusterRxSeqRollbackFaults", .int 1),
    ("neg_pd_seq_relay_dangling_read_or_mismatch_leak", "stepPdSeqGatherAndRelay", "pdSeqRelayGatherFaults", .int 1),
    ("neg_seqlock_torn_read_or_nested_oversub", "stepSeqlockReadAndGatedSmp", "seqlockTornOrOversubFaults", .int 1),
    ("neg_striped_borrow_migration_unpinned_deadlock", "stepStripedBorrowMigrationAndZeroAllocRelay", "stripedBorrowMigrationFaults", .int 1),
    ("neg_split_lease_toctou_orphan_frame", "stepSingleLeaseEndToEndRelay", "splitLeaseOrphanFrames", .int 1),
    ("neg_unfrozen_shard_or_unborrowed_scatter_write", "stepShardedCreditAndBorrowWrite", "shardedCreditOrBorrowWriteFaults", .int 1),
    ("neg_direct_decode_unvalidated_or_no_rollback", "stepDirectIntoArenaDecode", "directDecodeOrFreestackFaults", .int 1),
    ("neg_sharded_slab_fork_or_unverified_borrow_tx", "stepShardedSlabPoolAndBorrowTx", "shardedSlabPoolOrBorrowTxFaults", .int 1),
    ("neg_direct_ring_tx_early_release_or_slot_leak", "stepDirectIntoRingTxAndEscape", "directRingTxOrEscapeFaults", .int 1),
    ("neg_fused_mmap_tx_oversub_or_saturated_drop", "stepFusedMmapTxAndFairShare", "fusedMmapTxOrFairShareFaults", .int 1),
    ("neg_loopback_tx_slot_aliasing_or_callback_leak", "stepChunkedLeaseHeldLoopbackRx", "loopbackTxAliasingOrCallbackLeakFaults", .int 1),
    ("neg_chunk_double_release_or_pooled_rx_escape", "stepChunkScopedRxRollbackAndSealedPool", "chunkDoubleReleaseOrPooledEscapeFaults", .int 1),
    ("neg_mxfp4_lut17_oob_or_direct_stock4d_credit_bypass", "stepMxfp4LutAndDirectStock4dFastPath", "mxfp4LutOobOrDirectCreditFaults", .int 1),
    ("neg_loopback_saturation_bypass_or_q8_lut_oob", "stepCoopHelpingAndQ8LutFastPath", "coopHelpingLoopbackAndQ8LutFaults", .int 1),
    ("neg_verbs_qp_race_or_rx_len_mismatch", "stepVerbsQpAtomicAndRxRefill", "verbsQpRaceOrRxLenMismatchFaults", .int 1) ]

def buildRelayAndDirectTxMutants (pos : QntSpec) : List QntSpec :=
  relayAndDirectTxMutantSpecs.map fun (n, act, var, val) =>
    mkActionFaultMutant pos n act var val

theorem buildRelayAndDirectTxMutants_preserve_oracle (pos : QntSpec) :
    ∀ m ∈ buildRelayAndDirectTxMutants pos,
      m.vars = pos.vars ∧ m.invariants = pos.invariants := by
  intro m hm
  simp only [buildRelayAndDirectTxMutants, List.mem_map] at hm
  rcases hm with ⟨⟨n, act, var, val⟩, _, rfl⟩
  exact mkActionFaultMutant_preserves_oracle pos n act var val

end Kontinuum.QuintProjection.FabricBackendsAndOneshotMutants

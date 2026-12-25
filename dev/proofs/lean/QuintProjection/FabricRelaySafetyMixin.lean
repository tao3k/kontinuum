import LeanPoo.Quint.Spec

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Modular Zero-Copy Relay, Batch Stream & Loopback-Lease Safety Mixin Components
(`dev/proofs/lean/QuintProjection/FabricRelaySafetyMixin.lean`).

Factored out of `FabricMixinBase.lean` so every Quint projection module stays
strictly modular (`< 450` LOC) while preserving identical emitted Quint variable,
action, and invariant names in `roceIbFabricMixin`.
-/

namespace Kontinuum.QuintProjection.FabricRelaySafetyMixin

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def relayZeroCopyVars : List QntVar :=
  [ { name := "batchPreGateFaults", ty := .int, init := .int 0 },
    { name := "stripedSigmaTailDropFaults", ty := .int, init := .int 0 },
    { name := "fedBatchHwPreGateFaults", ty := .int, init := .int 0 },
    { name := "rxBatchPrematureCommitFaults", ty := .int, init := .int 0 },
    { name := "fedRxMidflightSlabLeakFaults", ty := .int, init := .int 0 },
    { name := "clusterRxSeqRollbackFaults", ty := .int, init := .int 0 },
    { name := "pdSeqRelayGatherFaults", ty := .int, init := .int 0 },
    { name := "seqlockTornOrOversubFaults", ty := .int, init := .int 0 },
    { name := "stripedBorrowMigrationFaults", ty := .int, init := .int 0 },
    { name := "splitLeaseOrphanFrames", ty := .int, init := .int 0 },
    { name := "shardedCreditOrBorrowWriteFaults", ty := .int, init := .int 0 },
    { name := "directDecodeOrFreestackFaults", ty := .int, init := .int 0 },
    { name := "shardedSlabPoolOrBorrowTxFaults", ty := .int, init := .int 0 },
    { name := "directRingTxOrEscapeFaults", ty := .int, init := .int 0 },
    { name := "fusedMmapTxOrFairShareFaults", ty := .int, init := .int 0 },
    { name := "loopbackTxAliasingOrCallbackLeakFaults", ty := .int, init := .int 0 },
    { name := "chunkDoubleReleaseOrPooledEscapeFaults", ty := .int, init := .int 0 },
    { name := "mxfp4LutOobOrDirectCreditFaults", ty := .int, init := .int 0 },
    { name := "coopHelpingLoopbackAndQ8LutFaults", ty := .int, init := .int 0 },
    { name := "verbsQpRaceOrRxLenMismatchFaults", ty := .int, init := .int 0 } ]

def relayZeroCopyActions : List QntAction :=
  [ { name := "stepBatchedPdStreamPreGate",
      updates := [("batchPreGateFaults", .int 0)] },
    { name := "stepStripedFourSigmaPartition",
      updates := [("stripedSigmaTailDropFaults", .int 0)] },
    { name := "stepFedAuthBatchHwPreGate",
      updates := [("fedBatchHwPreGateFaults", .int 0)] },
    { name := "stepRxBatchTwoPhaseRehydrate",
      updates := [("rxBatchPrematureCommitFaults", .int 0)] },
    { name := "stepFedRxMidflightRevokeRollback",
      updates := [("fedRxMidflightSlabLeakFaults", .int 0)] },
    { name := "stepClusterRxSeqAssemblyRollback",
      updates := [("clusterRxSeqRollbackFaults", .int 0)] },
    { name := "stepPdSeqGatherAndRelay",
      updates := [("pdSeqRelayGatherFaults", .int 0)] },
    { name := "stepSeqlockReadAndGatedSmp",
      updates := [("seqlockTornOrOversubFaults", .int 0)] },
    { name := "stepStripedBorrowMigrationAndZeroAllocRelay",
      updates := [("stripedBorrowMigrationFaults", .int 0)] },
    { name := "stepSingleLeaseEndToEndRelay",
      updates := [("splitLeaseOrphanFrames", .int 0)] },
    { name := "stepShardedCreditAndBorrowWrite",
      updates := [("shardedCreditOrBorrowWriteFaults", .int 0)] },
    { name := "stepDirectIntoArenaDecode",
      updates := [("directDecodeOrFreestackFaults", .int 0)] },
    { name := "stepShardedSlabPoolAndBorrowTx",
      updates := [("shardedSlabPoolOrBorrowTxFaults", .int 0)] },
    { name := "stepDirectIntoRingTxAndEscape",
      updates := [("directRingTxOrEscapeFaults", .int 0)] },
    { name := "stepFusedMmapTxAndFairShare",
      updates := [("fusedMmapTxOrFairShareFaults", .int 0)] },
    { name := "stepChunkedLeaseHeldLoopbackRx",
      updates := [("loopbackTxAliasingOrCallbackLeakFaults", .int 0)] },
    { name := "stepChunkScopedRxRollbackAndSealedPool",
      updates := [("chunkDoubleReleaseOrPooledEscapeFaults", .int 0)] },
    { name := "stepMxfp4LutAndDirectStock4dFastPath",
      updates := [("mxfp4LutOobOrDirectCreditFaults", .int 0)] },
    { name := "stepCoopHelpingAndQ8LutFastPath",
      updates := [("coopHelpingLoopbackAndQ8LutFaults", .int 0)] },
    { name := "stepVerbsQpAtomicAndRxRefill",
      updates := [("verbsQpRaceOrRxLenMismatchFaults", .int 0)] } ]

def relayZeroCopyConjuncts : List QntExpr :=
  [ QntExpr.eq (v "batchPreGateFaults") (.int 0),
    QntExpr.eq (v "stripedSigmaTailDropFaults") (.int 0),
    QntExpr.eq (v "fedBatchHwPreGateFaults") (.int 0),
    QntExpr.eq (v "rxBatchPrematureCommitFaults") (.int 0),
    QntExpr.eq (v "fedRxMidflightSlabLeakFaults") (.int 0),
    QntExpr.eq (v "clusterRxSeqRollbackFaults") (.int 0),
    QntExpr.eq (v "pdSeqRelayGatherFaults") (.int 0),
    QntExpr.eq (v "seqlockTornOrOversubFaults") (.int 0),
    QntExpr.eq (v "stripedBorrowMigrationFaults") (.int 0),
    QntExpr.eq (v "splitLeaseOrphanFrames") (.int 0),
    QntExpr.eq (v "shardedCreditOrBorrowWriteFaults") (.int 0),
    QntExpr.eq (v "directDecodeOrFreestackFaults") (.int 0),
    QntExpr.eq (v "shardedSlabPoolOrBorrowTxFaults") (.int 0),
    QntExpr.eq (v "directRingTxOrEscapeFaults") (.int 0),
    QntExpr.eq (v "fusedMmapTxOrFairShareFaults") (.int 0),
    QntExpr.eq (v "loopbackTxAliasingOrCallbackLeakFaults") (.int 0),
    QntExpr.eq (v "chunkDoubleReleaseOrPooledEscapeFaults") (.int 0),
    QntExpr.eq (v "mxfp4LutOobOrDirectCreditFaults") (.int 0),
    QntExpr.eq (v "coopHelpingLoopbackAndQ8LutFaults") (.int 0),
    QntExpr.eq (v "verbsQpRaceOrRxLenMismatchFaults") (.int 0) ]

end Kontinuum.QuintProjection.FabricRelaySafetyMixin

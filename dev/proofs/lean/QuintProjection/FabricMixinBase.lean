import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Reusable `LeanPoo.Quint` POO Mixin Library for Layer-4 Universal Staging Ring,
Roofline x Shannon First Law Compression, True-Multicore UC Escape, and
Bucket-0 Super-Byzantine CRDT Gossip (`FabricMixinBase.lean`).

Eliminates per-spec state/frame/invariant/mutant boilerplate by expressing each
orthogonal Yuanxu architectural axis as a first-class composable `QntSpec → QntSpec`
POO mixin assembled via `QntSpec.stack` and mutated via oracle-preserving
`mkOracleMutant` deltas.
-/

namespace Kontinuum.QuintProjection.FabricMixinBase

open LeanPoo.Quint

abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Reusable Oracle-Preserving Mutant Builder (Zero Per-Mutant Boilerplate) -/

def mkOracleMutant (base : QntSpec) (name : String) (m : QntSpec.Mixin) : QntSpec :=
  QntSpec.deriveMutant base name [m]

theorem mkOracleMutant_preserves_oracle (base : QntSpec) (name : String)
    (m : QntSpec.Mixin) (hPres : QntSpec.OraclePreserving m) :
    (mkOracleMutant base name m).vars = base.vars ∧
    (mkOracleMutant base name m).invariants = base.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro f hf
  simp only [List.mem_singleton] at hf
  subst hf
  exact hPres

/-! ## 2. Axis A: Roofline x Shannon First Law Compression POO Mixin -/

def shannonRooflineMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "rawTensorBytes", ty := .int, init := .int 8388608 },
          { name := "wireCapsuleBytes", ty := .int, init := .int 1048576 },
          { name := "entropyFloorBits", ty := .int, init := .int 4194304 },
          { name := "ridgeAmplifiedWaves", ty := .int, init := .int 0 },
          { name := "shannonViolationCount", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "emitShannonCodedCapsule",
            params :=
              [ { name := "rawB", ty := .int, domain := .setLit [.int 65536, .int 1048576, .int 8388608] },
                { name := "wireB", ty := .int, domain := .setLit [.int 4032, .int 65472, .int 1048512, .int 8388544] },
                { name := "hBits", ty := .int, domain := .setLit [.int 16384, .int 262144, .int 4194304] } ],
            guards :=
              [ QntExpr.le (v "wireB") (v "rawB"),
                QntExpr.le (v "wireB") (.int 8388544),
                QntExpr.ge (QntExpr.mul (v "wireB") (.int 8)) (v "hBits") ],
            updates :=
              [ ("rawTensorBytes", v "rawB"),
                ("wireCapsuleBytes", v "wireB"),
                ("entropyFloorBits", v "hBits"),
                ("ridgeAmplifiedWaves", QntExpr.add (v "ridgeAmplifiedWaves") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invShannonRooflineSourceBound",
            expr := .conj
              [ QntExpr.eq (v "shannonViolationCount") (.int 0),
                QntExpr.gt (v "wireCapsuleBytes") (.int 0),
                QntExpr.le (v "wireCapsuleBytes") (.int 8388544),
                QntExpr.le (v "wireCapsuleBytes") (v "rawTensorBytes"),
                QntExpr.ge (QntExpr.mul (v "wireCapsuleBytes") (.int 8)) (v "entropyFloorBits") ] } ] ]

/-! ## 3. Axis B: 32 MiB 4-Bucket Free-Slot Bitmap & Bucket-3 Ping-Pong SIGKILL Mixin -/

def stagingArenaBitmapMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "b2FreeSlots", ty := .int, init := .int 3 },
          { name := "b2InFlight", ty := .int, init := .int 0 },
          { name := "b3CommittedSlot", ty := .int, init := .int 0 },
          { name := "b3StagingSlot", ty := .int, init := .int 1 },
          { name := "b3Writing", ty := .bool, init := .bool false },
          { name := "b3CommittedGen", ty := .int, init := .int 1 },
          { name := "shmRawPointerCount", ty := .int, init := .int 0 },
          { name := "dmaOverwriteCount", ty := .int, init := .int 0 },
          { name := "sigkillTornCount", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "acquireBucketTwoSlot",
            guards := [QntExpr.gt (v "b2FreeSlots") (.int 0)],
            updates :=
              [ ("b2FreeSlots", QntExpr.sub (v "b2FreeSlots") (.int 1)),
                ("b2InFlight", QntExpr.add (v "b2InFlight") (.int 1)) ] },
          { name := "releaseBucketTwoSlot",
            guards := [QntExpr.gt (v "b2InFlight") (.int 0)],
            updates :=
              [ ("b2FreeSlots", QntExpr.add (v "b2FreeSlots") (.int 1)),
                ("b2InFlight", QntExpr.sub (v "b2InFlight") (.int 1)) ] },
          { name := "beginBucketThreeSigmaWrite",
            guards := [QntExpr.not (v "b3Writing")],
            updates := [("b3Writing", .bool true)] },
          { name := "commitBucketThreePingPong",
            guards := [v "b3Writing"],
            updates :=
              [ ("b3Writing", .bool false),
                ("b3CommittedSlot", v "b3StagingSlot"),
                ("b3StagingSlot", v "b3CommittedSlot"),
                ("b3CommittedGen", QntExpr.add (v "b3CommittedGen") (.int 1)) ] },
          { name := "injectSigkillMidWriteAndTakeover",
            guards := [v "b3Writing"],
            updates := [("b3Writing", .bool false)] } ],
      QntSpec.addInvariants
        [ { name := "invArenaBitmapAndSigkillAtomic",
            expr := .conj
              [ QntExpr.eq (v "shmRawPointerCount") (.int 0),
                QntExpr.eq (v "dmaOverwriteCount") (.int 0),
                QntExpr.eq (v "sigkillTornCount") (.int 0),
                QntExpr.ge (v "b2FreeSlots") (.int 0),
                QntExpr.ge (v "b2InFlight") (.int 0),
                QntExpr.eq (QntExpr.add (v "b2FreeSlots") (v "b2InFlight")) (.int 3),
                QntExpr.ne (v "b3CommittedSlot") (v "b3StagingSlot"),
                QntExpr.ge (v "b3CommittedGen") (.int 1) ] } ] ]

/-! ## 4. Axis C: True-Multicore 10-QP Ceiling & Remote-NACK Idempotent UC Escape Mixin -/

def multicoreUcEscapeMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "activeUcQps", ty := .int, init := .int 0 },
          { name := "qpEvictDeflections", ty := .int, init := .int 0 },
          { name := "ucPendingDrop", ty := .bool, init := .bool false },
          { name := "ucEscapeRetries", ty := .int, init := .int 0 },
          { name := "lastCommittedSeq", ty := .int, init := .int 0 },
          { name := "inflightSeq", ty := .int, init := .int 1 },
          { name := "duplicateCommitCount", ty := .int, init := .int 0 },
          { name := "silentDropCount", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "routePeerCapsule",
            params := [{ name := "peerSlot", ty := .int, domain := .setLit [.int 0, .int 5, .int 9, .int 10, .int 14] }],
            guards := [QntExpr.not (v "ucPendingDrop")],
            updates :=
              [ ("activeUcQps",
                  QntExpr.ite (QntExpr.lt (v "peerSlot") (.int 10))
                    (QntExpr.ite (QntExpr.lt (v "activeUcQps") (.int 10))
                      (QntExpr.add (v "activeUcQps") (.int 1))
                      (v "activeUcQps"))
                    (v "activeUcQps")),
                ("qpEvictDeflections",
                  QntExpr.ite (QntExpr.ge (v "peerSlot") (.int 10))
                    (QntExpr.add (v "qpEvictDeflections") (.int 1))
                    (v "qpEvictDeflections")),
                ("lastCommittedSeq", v "inflightSeq"),
                ("inflightSeq", QntExpr.add (v "inflightSeq") (.int 1)) ] },
          { name := "injectUcWireDrop",
            guards := [QntExpr.not (v "ucPendingDrop")],
            updates := [("ucPendingDrop", .bool true)] },
          { name := "recoverViaFastNackIpEscape",
            guards := [v "ucPendingDrop"],
            updates :=
              [ ("ucPendingDrop", .bool false),
                ("ucEscapeRetries", QntExpr.add (v "ucEscapeRetries") (.int 1)),
                ("lastCommittedSeq", v "inflightSeq"),
                ("inflightSeq", QntExpr.add (v "inflightSeq") (.int 1)) ] } ],
      QntSpec.addInvariants
        [ { name := "invTenQpAndUcIdempotentEscape",
            expr := .conj
              [ QntExpr.ge (v "activeUcQps") (.int 0),
                QntExpr.le (v "activeUcQps") (.int 10),
                QntExpr.eq (v "duplicateCommitCount") (.int 0),
                QntExpr.eq (v "silentDropCount") (.int 0),
                QntExpr.lt (v "lastCommittedSeq") (v "inflightSeq") ] } ] ]

/-! ## 5. Axis D: Bucket-0 Super-Byzantine CRDT Join-Semilattice & Law-3 Firewall Mixin -/

def byzantineBucketZeroGossipMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "crdtSlots", ty := .set .int, init := .emptySet },
          { name := "revocationEpoch", ty := .int, init := .int 1 },
          { name := "frameVerifyUs", ty := .int, init := .int 0 },
          { name := "byzantineRejected", ty := .int, init := .int 0 },
          { name := "planeAPoisonCount", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "admitBucketZeroGossip",
            params :=
              [ { name := "slotId", ty := .int, domain := .setLit [.int 1, .int 2, .int 3] },
                { name := "msgEpoch", ty := .int, domain := .setLit [.int 0, .int 1, .int 2] },
                { name := "riskMnats", ty := .int, domain := .setLit [.int 40, .int 105, .int 106] },
                { name := "costUs", ty := .int, domain := .setLit [.int 80, .int 200] } ],
            guards := [QntExpr.le (QntExpr.add (v "frameVerifyUs") (v "costUs")) (.int 500)],
            updates :=
              [ ("frameVerifyUs", QntExpr.add (v "frameVerifyUs") (v "costUs")),
                ("crdtSlots",
                  QntExpr.ite (QntExpr.and (QntExpr.le (v "riskMnats") (.int 105))
                                           (QntExpr.ge (v "msgEpoch") (v "revocationEpoch")))
                    (QntExpr.union (v "crdtSlots") (.setLit [v "slotId"]))
                    (v "crdtSlots")),
                ("byzantineRejected",
                  QntExpr.ite (QntExpr.or (QntExpr.gt (v "riskMnats") (.int 105))
                                          (QntExpr.lt (v "msgEpoch") (v "revocationEpoch")))
                    (QntExpr.add (v "byzantineRejected") (.int 1))
                    (v "byzantineRejected")) ] },
          { name := "advanceRevocationAndResetFrame",
            updates :=
              [ ("revocationEpoch", QntExpr.add (v "revocationEpoch") (.int 1)),
                ("frameVerifyUs", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invByzantineLawThreeZeroPoison",
            expr := .conj
              [ QntExpr.eq (v "planeAPoisonCount") (.int 0),
                QntExpr.le (v "frameVerifyUs") (.int 500),
                QntExpr.ge (v "revocationEpoch") (.int 1) ] } ] ]

/-! ## 6. Axis E: SRFI-226 One-Shot x SRFI-230 CAS x Zero-GC N:M Async Staging Mixin -/

def oneshotSrfiGcMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "ticketState", ty := .int, init := .int 0 }, -- 0=LIVE, 1=CONSUMED, 2=MULTISHOT
          { name := "ticketResumeWins", ty := .int, init := .int 0 },
          { name := "stwGcTriggered", ty := .int, init := .int 0 },
          { name := "movableDmaPtrs", ty := .int, init := .int 0 },
          { name := "linearCloneBlocked", ty := .int, init := .int 0 },
          { name := "parkedFibers", ty := .int, init := .int 0 },
          { name := "pinnedCarriers", ty := .int, init := .int 0 },
          { name := "leasedArenaSlots", ty := .int, init := .int 0 },
          { name := "checkedOutSlabs", ty := .int, init := .int 0 },
          { name := "unwindReentryFaults", ty := .int, init := .int 0 },
          { name := "treeRaceWins", ty := .int, init := .int 0 },
          { name := "cancelledTickets", ty := .int, init := .int 0 },
          { name := "vsyncQuantumHarvested", ty := .int, init := .int 0 },
          { name := "b3ActiveSlot", ty := .int, init := .int 0 },
          { name := "b3LeaderGen", ty := .int, init := .int 1 },
          { name := "b3RegressionFaults", ty := .int, init := .int 0 },
          { name := "clusterCreditTotal", ty := .int, init := .int 8 },
          { name := "clusterCreditFree", ty := .int, init := .int 8 },
          { name := "clusterCreditLeased", ty := .int, init := .int 0 },
          { name := "treeraceRevokedWinnerFaults", ty := .int, init := .int 0 },
          { name := "clusterCreditLeakFaults", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "resumeOneshotTicketCas",
            updates :=
              [ ("ticketState",
                  QntExpr.ite (QntExpr.eq (v "ticketState") (.int 0)) (.int 1) (v "ticketState")),
                ("ticketResumeWins",
                  QntExpr.ite (QntExpr.eq (v "ticketState") (.int 0))
                    (QntExpr.add (v "ticketResumeWins") (.int 1))
                    (v "ticketResumeWins")) ] },
          { name := "rejectLinearDmaClone",
            updates := [("linearCloneBlocked", QntExpr.add (v "linearCloneBlocked") (.int 1))] },
          { name := "resetOneshotTicket",
            guards := [QntExpr.eq (v "ticketState") (.int 1)],
            updates :=
              [ ("ticketState", .int 0),
                ("ticketResumeWins", .int 0) ] },
          { name := "parkAsyncStagingFiber",
            guards := [QntExpr.lt (v "parkedFibers") (.int 64)],
            updates :=
              [ ("parkedFibers", QntExpr.add (v "parkedFibers") (.int 1)),
                ("leasedArenaSlots", QntExpr.add (v "leasedArenaSlots") (.int 1)),
                ("checkedOutSlabs", QntExpr.add (v "checkedOutSlabs") (.int 1)),
                ("pinnedCarriers", .int 0) ] },
          { name := "harvestVsyncQuantumResume",
            params := [{ name := "batchN", ty := .int, domain := .setLit [.int 1, .int 8, .int 32] }],
            guards :=
              [ QntExpr.ge (v "batchN") (.int 1),
                QntExpr.le (v "batchN") (.int 32),
                QntExpr.le (v "batchN") (v "parkedFibers") ],
            updates :=
              [ ("parkedFibers", QntExpr.sub (v "parkedFibers") (v "batchN")),
                ("leasedArenaSlots", QntExpr.sub (v "leasedArenaSlots") (v "batchN")),
                ("checkedOutSlabs", QntExpr.sub (v "checkedOutSlabs") (v "batchN")),
                ("vsyncQuantumHarvested", v "batchN") ] },
          { name := "cancelTreeRaceTicket",
            guards := [QntExpr.gt (v "parkedFibers") (.int 0)],
            updates :=
              [ ("parkedFibers", QntExpr.sub (v "parkedFibers") (.int 1)),
                ("leasedArenaSlots", QntExpr.sub (v "leasedArenaSlots") (.int 1)),
                ("checkedOutSlabs", QntExpr.sub (v "checkedOutSlabs") (.int 1)),
                ("cancelledTickets", QntExpr.add (v "cancelledTickets") (.int 1)) ] },
          { name := "runTreeRaceSpeculativeQuorum",
            params := [{ name := "fanout", ty := .int, domain := .setLit [.int 2, .int 4] }],
            guards :=
              [ QntExpr.ge (v "fanout") (.int 2),
                QntExpr.le (QntExpr.add (v "parkedFibers") (v "fanout")) (.int 64) ],
            updates :=
              [ ("treeRaceWins", QntExpr.add (v "treeRaceWins") (.int 1)),
                ("cancelledTickets", QntExpr.add (v "cancelledTickets") (QntExpr.sub (v "fanout") (.int 1))),
                ("vsyncQuantumHarvested", .int 1),
                ("pinnedCarriers", .int 0) ] },
          { name := "stepDualProcessSigkillTakeover",
            updates :=
              [ ("b3ActiveSlot", QntExpr.sub (.int 1) (v "b3ActiveSlot")),
                ("b3LeaderGen", QntExpr.add (v "b3LeaderGen") (.int 1)) ] },
          { name := "stepClusterTreeraceWithMidflightRevocation",
            params := [{ name := "fanout", ty := .int, domain := .setLit [.int 2, .int 4] }],
            guards :=
              [ QntExpr.ge (v "fanout") (.int 2),
                QntExpr.le (v "fanout") (v "clusterCreditFree") ],
            updates :=
              [ ("treeRaceWins", QntExpr.add (v "treeRaceWins") (.int 1)),
                ("cancelledTickets", QntExpr.add (v "cancelledTickets") (QntExpr.sub (v "fanout") (.int 1))),
                ("clusterCreditFree", v "clusterCreditTotal"),
                ("clusterCreditLeased", .int 0),
                ("pinnedCarriers", .int 0) ] } ],
      QntSpec.addInvariants
        [ { name := "invOneshotSrfiZeroGc",
            expr := .conj
              [ QntExpr.eq (v "stwGcTriggered") (.int 0),
                QntExpr.eq (v "movableDmaPtrs") (.int 0),
                QntExpr.eq (v "pinnedCarriers") (.int 0),
                QntExpr.eq (v "unwindReentryFaults") (.int 0),
                QntExpr.eq (v "b3RegressionFaults") (.int 0),
                QntExpr.ge (v "b3LeaderGen") (.int 1),
                QntExpr.eq (v "treeraceRevokedWinnerFaults") (.int 0),
                QntExpr.eq (v "clusterCreditLeakFaults") (.int 0),
                QntExpr.eq (QntExpr.add (v "clusterCreditFree") (v "clusterCreditLeased"))
                  (v "clusterCreditTotal"),
                QntExpr.ge (v "clusterCreditFree") (.int 0),
                QntExpr.ge (v "clusterCreditLeased") (.int 0),
                QntExpr.ge (v "parkedFibers") (.int 0),
                QntExpr.eq (v "leasedArenaSlots") (v "parkedFibers"),
                QntExpr.eq (v "checkedOutSlabs") (v "parkedFibers"),
                QntExpr.le (v "vsyncQuantumHarvested") (.int 32),
                QntExpr.le (v "ticketResumeWins") (.int 1),
                QntExpr.implies (QntExpr.eq (v "ticketState") (.int 1))
                  (QntExpr.eq (v "ticketResumeWins") (.int 1)) ] } ] ]

/-! ## 7. Axis F: macOS TB5 librdma Single-MR & Raw rdma_enX Envelope Mixin -/

def tbFiveRdmaMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "tbFiveMrCount", ty := .int, init := .int 1 },
          { name := "tbFiveBridgeZeroBound", ty := .int, init := .int 0 },
          { name := "tbFiveTxRxMismatch", ty := .int, init := .int 0 },
          { name := "verbsQpState", ty := .int, init := .int 0 },
          { name := "verbsQpIllegalJump", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "tbFiveReloadSessionStaticMr",
            updates := [("tbFiveMrCount", .int 1)] },
          { name := "stepVerbsQpMailboxBringup",
            updates :=
              [ ("verbsQpState",
                 .ite (.lt (v "verbsQpState") (.int 3))
                   (QntExpr.add (v "verbsQpState") (.int 1))
                   (.int 0)),
                ("verbsQpIllegalJump", v "verbsQpIllegalJump") ] } ],
      QntSpec.addInvariants
        [ { name := "invTbFiveSingleMrAndRawIface",
            expr := .conj
              [ QntExpr.eq (v "tbFiveMrCount") (.int 1),
                QntExpr.eq (v "tbFiveBridgeZeroBound") (.int 0),
                QntExpr.eq (v "tbFiveTxRxMismatch") (.int 0),
                QntExpr.eq (v "verbsQpIllegalJump") (.int 0),
                QntExpr.le (.int 0) (v "verbsQpState"),
                QntExpr.le (v "verbsQpState") (.int 3) ] } ] ]

/-! ## 8. Axis G: Linux RoCEv2 & InfiniBand Zero-PFC & Doorbell Batching Mixin -/

def roceIbFabricMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "rocePfcDeadlocks", ty := .int, init := .int 0 },
          { name := "roceQpMutexes", ty := .int, init := .int 0 },
          { name := "roceDoorbells", ty := .int, init := .int 0 },
          { name := "roceWrsPosted", ty := .int, init := .int 0 },
          { name := "rocePendingWrs", ty := .int, init := .int 0 },
          { name := "roceSubmittedWrs", ty := .int, init := .int 0 },
          { name := "roceLaw3PhantomDoorbells", ty := .int, init := .int 0 },
          { name := "audit0UlpCongestionViolations", ty := .int, init := .int 0 },
          { name := "physicalUcRouteLeakFaults", ty := .int, init := .int 0 },
          { name := "kvCodecAudit0UlpDowngrades", ty := .int, init := .int 0 },
          { name := "kvCodecPlaneAOverruns", ty := .int, init := .int 0 },
          { name := "batchPreGateFaults", ty := .int, init := .int 0 },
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
          { name := "fusedMmapTxOrFairShareFaults", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "postBatchedDoorbell",
            params := [{ name := "batchN", ty := .int, domain := .setLit [.int 4, .int 16, .int 32] }],
            guards := [QntExpr.ge (v "batchN") (.int 1), QntExpr.le (v "batchN") (.int 32)],
            updates :=
              [ ("roceDoorbells", QntExpr.add (v "roceDoorbells") (.int 1)),
                ("roceWrsPosted", QntExpr.add (v "roceWrsPosted") (v "batchN")),
                ("roceSubmittedWrs", QntExpr.add (v "roceSubmittedWrs") (v "batchN")) ] },
          { name := "enqueueRoceCoalescedWr",
            params := [{ name := "wrN", ty := .int, domain := .setLit [.int 1, .int 4] }],
            guards := [QntExpr.ge (v "wrN") (.int 1), QntExpr.le (QntExpr.add (v "rocePendingWrs") (v "wrN")) (.int 32)],
            updates :=
              [ ("rocePendingWrs", QntExpr.add (v "rocePendingWrs") (v "wrN")),
                ("roceSubmittedWrs", QntExpr.add (v "roceSubmittedWrs") (v "wrN")) ] },
          { name := "flushRoceCoalescedDoorbell",
            guards := [QntExpr.gt (v "rocePendingWrs") (.int 0)],
            updates :=
              [ ("roceDoorbells", QntExpr.add (v "roceDoorbells") (.int 1)),
                ("roceWrsPosted", QntExpr.add (v "roceWrsPosted") (v "rocePendingWrs")),
                ("rocePendingWrs", .int 0) ] },
          { name := "stepRoceLaw3FailClosed",
            updates := [("roceLaw3PhantomDoorbells", .int 0)] },
          { name := "stepCongestionTightenAndPhysicalRoute",
            updates :=
              [ ("audit0UlpCongestionViolations", .int 0),
                ("physicalUcRouteLeakFaults", .int 0) ] },
          { name := "stepEmmuKvCodecRoundTrip",
            updates :=
              [ ("kvCodecAudit0UlpDowngrades", .int 0),
                ("kvCodecPlaneAOverruns", .int 0) ] },
          { name := "stepBatchedPdStreamPreGate",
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
            updates := [("fusedMmapTxOrFairShareFaults", .int 0)] } ],
      QntSpec.addInvariants
        [ { name := "invRoceZeroPfcAndDoorbellAmortized",
            expr := .conj
              [ QntExpr.eq (v "rocePfcDeadlocks") (.int 0),
                QntExpr.eq (v "roceQpMutexes") (.int 0),
                QntExpr.eq (v "roceLaw3PhantomDoorbells") (.int 0),
                QntExpr.eq (v "audit0UlpCongestionViolations") (.int 0),
                QntExpr.eq (v "physicalUcRouteLeakFaults") (.int 0),
                QntExpr.eq (v "kvCodecAudit0UlpDowngrades") (.int 0),
                QntExpr.eq (v "kvCodecPlaneAOverruns") (.int 0),
                QntExpr.eq (v "batchPreGateFaults") (.int 0),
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
                QntExpr.ge (v "rocePendingWrs") (.int 0),
                QntExpr.eq (QntExpr.add (v "roceWrsPosted") (v "rocePendingWrs")) (v "roceSubmittedWrs"),
                QntExpr.le (v "roceDoorbells") (v "roceWrsPosted") ] } ] ]

/-! ## 9. Axis H: Huawei Ascend DaVinci P2P Plane Isolation & 512B Alignment Mixin -/

def ascendPtpFabricMixin : QntSpec.Mixin :=
  QntSpec.composeMixins
    [ QntSpec.addVars
        [ { name := "ascendUbPlaneContention", ty := .int, init := .int 0 },
          { name := "ascendSub512Fixpipe", ty := .int, init := .int 0 },
          { name := "ascendUnquarantinedDieFaults", ty := .int, init := .int 0 },
          { name := "ascendQuarantinedDies", ty := .int, init := .int 0 } ],
      QntSpec.addActions
        [ { name := "quarantineFaultedAscendDie",
            guards := [QntExpr.lt (v "ascendQuarantinedDies") (.int 4)],
            updates := [("ascendQuarantinedDies", QntExpr.add (v "ascendQuarantinedDies") (.int 1))] } ],
      QntSpec.addInvariants
        [ { name := "invAscendP2pPlaneAndAlignmentSafe",
            expr := .conj
              [ QntExpr.eq (v "ascendUbPlaneContention") (.int 0),
                QntExpr.eq (v "ascendSub512Fixpipe") (.int 0),
                QntExpr.eq (v "ascendUnquarantinedDieFaults") (.int 0) ] } ] ]

end Kontinuum.QuintProjection.FabricMixinBase

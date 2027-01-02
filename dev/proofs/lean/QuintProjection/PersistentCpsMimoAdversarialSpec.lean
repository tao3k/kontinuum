import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import QuintProjection.PersistentCpsMimoBase

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO `.extension` adversarial test suite for
`persistent_cps_mimo_trace_jit_adversarial.qnt` (10 positive closed-loop
lifecycle runs + 14 red-team negative-control tests `[NEG 1..14]`),
auto-framing all 53 base variables directly from `PersistentCpsMimo.positiveSpec.vars`.
-/

namespace Kontinuum.QuintProjection.PersistentCpsMimoAdversarial

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def actInjectUnchecked : QntAction where
  name := "injectUncheckedMutant"
  params :=
    [ { name := "wgs", ty := .int },
      { name := "regs", ty := .int },
      { name := "sram", ty := .int },
      { name := "ep", ty := .int },
      { name := "extraDram", ty := .int },
      { name := "pktBytes", ty := .int },
      { name := "kvSplice", ty := .int },
      { name := "drift", ty := .int },
      { name := "occV", ty := .int },
      { name := "sramV", ty := .int },
      { name := "abaV", ty := .int },
      { name := "mimoV", ty := .int },
      { name := "gossipV", ty := .int },
      { name := "traceV", ty := .int },
      { name := "staleV", ty := .int },
      { name := "tcpPoisonV", ty := .int },
      { name := "incStaleV", ty := .int },
      { name := "meshPoisonV", ty := .int },
      { name := "swaWrapV", ty := .int },
      { name := "httpRecV", ty := .int },
      { name := "specRbV", ty := .int },
      { name := "backoffMsMut", ty := .int },
      { name := "backoffV", ty := .int } ]
  updates :=
    [ ("launchedWgs", v "wgs"),
      ("kernelRegs", v "regs"),
      ("reqSramBytes", v "sram"),
      ("ticketEpoch", v "ep"),
      ("mimoExtraDramBytes", v "extraDram"),
      ("lastGossipPktBytes", v "pktBytes"),
      ("directKvSpliceCount", v "kvSplice"),
      ("strictDriftCount", v "drift"),
      ("peerBackoffMs", v "backoffMsMut"),
      ("occupancyViolations", v "occV"),
      ("sramOverflowViolations", v "sramV"),
      ("epochAbaViolations", v "abaV"),
      ("mimoDramBlowupViolations", v "mimoV"),
      ("gossipAdmissionViolations", v "gossipV"),
      ("traceDriftOrSpliceViolations", v "traceV"),
      ("staleBoundsSkipViolations", v "staleV"),
      ("tcpWirePoisonViolations", v "tcpPoisonV"),
      ("incrementalStaleViolations", v "incStaleV"),
      ("meshPoisonAdmittedViolations", v "meshPoisonV"),
      ("swaWrapViolations", v "swaWrapV"),
      ("httpReconcileViolations", v "httpRecV"),
      ("specRollbackViolations", v "specRbV"),
      ("antiEntropyBackoffViolations", v "backoffV") ]
  includeInStep := false

private def mkNeg (name invName : String) (args : List Int) : QntRun where
  name := name
  steps :=
    [ .call "injectUncheckedMutant" (args.map QntExpr.int),
      .expect (QntExpr.and (QntExpr.not (v invName)) (QntExpr.not (v "invAll"))) ]

def adversarialRuns : List QntRun :=
  [ { name := "positiveDynamicHardwareChunkedCpsAndPostCompactionGossipTest",
      steps :=
        [ .call "stepConfigureHardwareEnvelope" [.int 32, .int 2, .int 56, .int 32768],
          .call "stepScheduleChunkedCpsWave" [.int 64, .int 48, .int 4096, .int 8192, .int 1],
          .call "stepScheduleChunkedCpsWave" [.int 64, .int 48, .int 2048, .int 2048, .int 1],
          .call "stepAdmitMimoDarkSlot" [.bool true, .bool false, .bool false, .int 100400000],
          .call "stepCompactContext" [],
          .call "stepIngestGossipCartridge" [.int 300, .bool true, .int 777, .int 3, .int 2, .int 8],
          .call "stepIngestGossipCartridge" [.int 228, .bool false, .int 777, .int 3, .int 2, .int 8],
          .call "stepIngestGossipCartridge" [.int 228, .bool true, .int 999, .int 3, .int 2, .int 8],
          .call "stepIngestGossipCartridge" [.int 228, .bool true, .int 777, .int 1, .int 2, .int 8],
          .call "stepIngestGossipCartridge" [.int 228, .bool true, .int 777, .int 3, .int 2, .int 8],
          .call "stepSingleWaveVerifyTrace" [.bool false, .int 10, .int 10],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "hwCores") (.int 32),
              QntExpr.eq (v "launchedWgs") (.int 64),
              QntExpr.eq (v "reqSramBytes") (.int 16384),
              QntExpr.eq (v "ticketEpoch") (.int 2),
              QntExpr.eq (v "cartridgeCount") (.int 1),
              QntExpr.eq (v "cartridgeConfidence") (.int 4),
              QntExpr.eq (v "lastGossipPktBytes") (.int 228),
              QntExpr.eq (v "directKvSpliceCount") (.int 0) ]) ] },
    { name := "positiveStrictMismatchDemotesConfidenceWithoutDriftTest",
      steps :=
        [ .call "stepIngestGossipCartridge" [.int 200, .bool true, .int 777, .int 3, .int 2, .int 6],
          .call "stepSingleWaveVerifyTrace" [.bool false, .int 14, .int 10],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "cartridgeConfidence") (.int 2),
              QntExpr.eq (v "strictDriftCount") (.int 0),
              QntExpr.eq (v "totalVerifiedSteps") (.int 1) ]) ] },
    { name := "positiveQuotientCanonicalClassAcceptsEquivalentDraftTest",
      steps :=
        [ .call "stepIngestGossipCartridge" [.int 200, .bool true, .int 777, .int 2, .int 2, .int 6],
          .call "stepSingleWaveVerifyTrace" [.bool true, .int 11, .int 10],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "cartridgeConfidence") (.int 3),
              QntExpr.eq (v "directKvSpliceCount") (.int 0),
              QntExpr.eq (v "totalVerifiedSteps") (.int 1) ]) ] },
    { name := "positiveSuper32EpochFreshnessAndTcpWireReplayGuardTest",
      steps :=
        [ .call "stepDispatchGqaSuper32" [.bool false],
          .call "stepAdvanceKvWriteEpoch" [],
          .call "stepDispatchGqaSuper32" [.bool false],
          .call "stepRebuildSuper32Envelopes" [],
          .call "stepDispatchGqaSuper32" [.bool false],
          .call "stepTcpPeerIngestTraceGossip" [.int 1, .bool false, .bool false, .int 200, .bool true, .int 777, .int 3, .int 2, .int 8],
          .call "stepTcpPeerIngestTraceGossip" [.int 2, .bool true, .bool false, .int 200, .bool true, .int 777, .int 3, .int 2, .int 8],
          .call "stepTcpPeerIngestTraceGossip" [.int 1, .bool true, .bool false, .int 200, .bool true, .int 777, .int 3, .int 2, .int 8],
          .call "stepTcpPeerIngestTraceGossip" [.int 1, .bool true, .bool true, .int 200, .bool true, .int 777, .int 3, .int 2, .int 8],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "super32AnnihilatedWaves") (.int 2),
              QntExpr.eq (v "super32FallbackWaves") (.int 1),
              QntExpr.eq (v "super32BoundsEpoch") (v "kvWriteEpoch"),
              QntExpr.eq (v "cartridgeCount") (.int 1),
              QntExpr.eq (v "tcpReplayRejectedCount") (.int 1) ]) ] },
    { name := "positiveIncrementalSuper32AppendAndCompactionFallbackTest",
      steps :=
        [ .call "stepAppendKvMonotonic" [.int 4],
          .call "stepIncrementalUpdateSuper32" [],
          .call "stepDispatchGqaSuper32" [.bool false],
          .call "stepCompactContext" [],
          .call "stepIncrementalUpdateSuper32" [],
          .call "stepDispatchGqaSuper32" [.bool false],
          .call "stepDispatchGqaSuper32" [.bool true],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "super32IncrementalUpdates") (.int 1),
              QntExpr.eq (v "super32FullRebuilds") (.int 2),
              QntExpr.eq (v "super32AnnihilatedWaves") (.int 2),
              QntExpr.eq (v "super32FallbackWaves") (.int 1),
              QntExpr.eq (v "super32BoundsEpoch") (v "kvWriteEpoch"),
              QntExpr.eq (v "super32BoundsCompactionEpoch") (v "kvCompactionEpoch") ]) ] },
    { name := "positiveMultiPeerPartitionRecoveryReconcileTest",
      steps :=
        [ .call "stepReconcileMeshPeer" [.bool true, .int 1, .bool true, .bool false, .int 200, .bool true, .int 777, .int 8, .int 8, .int 8],
          .call "stepReconcileMeshPeer" [.bool false, .int 1, .bool false, .bool false, .int 200, .bool true, .int 777, .int 8, .int 8, .int 8],
          .call "stepReconcileMeshPeer" [.bool false, .int 1, .bool true, .bool false, .int 200, .bool false, .int 777, .int 8, .int 8, .int 8],
          .call "stepReconcileMeshPeer" [.bool false, .int 1, .bool true, .bool false, .int 200, .bool true, .int 777, .int 8, .int 8, .int 8],
          .call "stepReconcileMeshPeer" [.bool false, .int 1, .bool true, .bool true, .int 200, .bool true, .int 777, .int 8, .int 8, .int 8],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "meshPeerErrorCount") (.int 1),
              QntExpr.eq (v "cartridgeCount") (.int 1),
              QntExpr.eq (v "tcpReplayRejectedCount") (.int 1),
              QntExpr.eq (v "meshPoisonAdmittedViolations") (.int 0) ]) ] },
    { name := "positiveMultilayerSwaWrapFailClosedGlobalAnnihilatedTest",
      steps :=
        [ .call "stepAppendKvMonotonic" [.int 32],
          .call "stepIncrementalUpdateSuper32" [],
          .call "stepDispatchMultiLayerSuper32" [.bool true, .int 128, .int 128],
          .call "stepDispatchMultiLayerSuper32" [.bool false, .int 4096, .int 0],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "swaWrapFallbackCount") (.int 1),
              QntExpr.eq (v "super32FallbackWaves") (.int 1),
              QntExpr.eq (v "super32AnnihilatedWaves") (.int 1),
              QntExpr.eq (v "swaWrapViolations") (.int 0) ]) ] },
    { name := "positiveHttpTraceJitReconcileFirewallBoundsAndZeroPoisonTest",
      steps :=
        [ .call "stepHttpTraceJitReconcile" [.int 1, .bool true, .int 3, .bool true, .bool true, .int 0, .int 2],
          .call "stepHttpTraceJitReconcile" [.int 1, .bool false, .int 20, .bool true, .bool true, .int 0, .int 2],
          .call "stepHttpTraceJitReconcile" [.int 1, .bool false, .int 3, .bool false, .bool true, .int 0, .int 2],
          .call "stepHttpTraceJitReconcile" [.int 1, .bool false, .int 3, .bool true, .bool true, .int 1, .int 2],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "httpReconcileRejectedCount") (.int 3),
              QntExpr.eq (v "meshPeerErrorCount") (.int 1),
              QntExpr.eq (v "cartridgeCount") (.int 2),
              QntExpr.eq (v "httpReconcileViolations") (.int 0) ]) ] },
    { name := "positiveSpeculativeWaveIsolationAndRollbackRecoveryTest",
      steps :=
        [ .call "stepSpeculativeWaveOrRollback" [.int 4, .bool false],
          .call "stepSpeculativeWaveOrRollback" [.int 1, .bool false],
          .call "stepSpeculativeWaveOrRollback" [.int 1, .bool true],
          .call "stepIncrementalUpdateSuper32" [],
          .call "stepSpeculativeWaveOrRollback" [.int 1, .bool false],
          .call "stepRebuildSuper32Envelopes" [],
          .call "stepSpeculativeWaveOrRollback" [.int 1, .bool false],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "specVerifyBypassCount") (.int 1),
              QntExpr.eq (v "specRollbackCount") (.int 1),
              QntExpr.eq (v "super32IncrementalUpdates") (.int 0),
              QntExpr.eq (v "super32FullRebuilds") (.int 2),
              QntExpr.eq (v "super32AnnihilatedWaves") (.int 2),
              QntExpr.eq (v "super32FallbackWaves") (.int 2),
              QntExpr.eq (v "specRollbackViolations") (.int 0) ]) ] },
    { name := "positiveAntiEntropyBackoffAndSelfHealingTest",
      steps :=
        [ .call "stepAntiEntropyPeerTick" [.bool false, .int 100, .int 0],
          .call "stepAntiEntropyPeerTick" [.bool false, .int 100, .int 0],
          .call "stepAntiEntropyPeerTick" [.bool false, .int 100, .int 0],
          .call "stepAntiEntropyPeerTick" [.bool true, .int 100, .int 2],
          .expect (.conj
            [ v "invAll",
              QntExpr.eq (v "meshPeerErrorCount") (.int 3),
              QntExpr.eq (v "peerConsecFailures") (.int 0),
              QntExpr.eq (v "peerBackoffMs") (.int 0),
              QntExpr.eq (v "antiEntropySelfHeals") (.int 1),
              QntExpr.eq (v "cartridgeCount") (.int 2),
              QntExpr.eq (v "antiEntropyBackoffViolations") (.int 0) ]) ] },
    mkNeg "neg1OverOccupancyDeadlockCaughtTest" "invOccupancySafe"
      [65, 44, 16384, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    mkNeg "neg2ChunkedSramOverflowCaughtTest" "invSramBudgetSafe"
      [16, 44, 49152, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    mkNeg "neg3UnticketedEpochAbaCaughtTest" "invEpochMonotonicSafe"
      [16, 44, 16384, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    mkNeg "neg4OffSpineMoeDramBlowupCaughtTest" "invMimoZeroExtraDram"
      [16, 44, 16384, 1, 100400000, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    mkNeg "neg5OversizedGossipFrameCaughtTest" "invGossipBounded"
      [16, 44, 16384, 1, 0, 300, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    mkNeg "neg6DirectKvSpliceOrDriftCaughtTest" "invTraceZeroSpliceZeroDrift"
      [16, 44, 16384, 1, 0, 228, 1, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    mkNeg "neg7StaleSuper32BoundsFalseSkipCaughtTest" "invSuper32EpochFresh"
      [16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0],
    mkNeg "neg8TcpBadCrcOrPoisonTraceGossipCaughtTest" "invTcpTraceWireSafe"
      [16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0],
    mkNeg "neg9IncrementalSuper32AfterCompactionCaughtTest" "invSuper32IncrementalSafe"
      [16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0],
    mkNeg "neg10MeshPartitionByzantinePoisonCaughtTest" "invMeshReconcileSafe"
      [16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0],
    mkNeg "neg11SwaWrapIncrementalOrRewriteCorruptCaughtTest" "invSwaWrapSafe"
      [16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0],
    mkNeg "neg12HttpReconcileQuarantinedOrOversizedAdmittedCaughtTest" "invHttpReconcileSafe"
      [16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0],
    mkNeg "neg13SpecRollbackReusedStaleSuper32EnvelopeCaughtTest" "invSpecRollbackSafe"
      [16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0],
    mkNeg "neg14UnboundedAntiEntropyBackoffOrStuckPartitionCaughtTest" "invAntiEntropyBackoffSafe"
      [16, 44, 16384, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16000, 1] ]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind (.extension (PersistentCpsMimo.positiveSpec.vars.map QntVar.name)),
      QntSpec.addImports [{ spec := "import persistent_cps_mimo_trace_jit.* from \"./persistent_cps_mimo_trace_jit\"" }],
      QntSpec.addActions [actInjectUnchecked],
      QntSpec.addRuns adversarialRuns ]
    (QntSpec.empty "persistent_cps_mimo_trace_jit_adversarial")

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoAdversarialSpec.lean`.\n" ++
    "// Red-Team vs Blue-Team Adversarial Suite for `persistent_cps_mimo_trace_jit.qnt`."
  positive := adversarialSpec

end Kontinuum.QuintProjection.PersistentCpsMimoAdversarial

import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

`LeanPoo.Quint` POO Single-Source-of-Truth specification for:
1. `persistent_cps_mimo_helpers.qnt` (`.library` shared pure helpers)
2. `persistent_cps_mimo_trace_jit.qnt` (53-variable state machine auto-framed
   without any manual `keep*` helpers, plus 3 oracle-preserving red-team delta
   mutants via `emitDeltaSuite`).
-/

namespace Kontinuum.QuintProjection.PersistentCpsMimo

open LeanPoo.Quint

private abbrev v (s : String) : QntExpr := .var s

def helpersSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.setModuleKind .library,
      QntSpec.addPureDefs
        [ { name := "canonicalClass",
            params := [("tok", .int)],
            retTy := .int,
            body := QntExpr.mul (QntExpr.div (v "tok") (.int 2)) (.int 2) },
          { name := "sramForChunk",
            params := [("h", .int), ("cf", .int)],
            retTy := .int,
            body := QntExpr.mul (QntExpr.add (v "h") (v "cf")) (.int 4) } ] ]
    (QntSpec.empty "persistent_cps_mimo_helpers")

def helpersArtifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_helpers.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoBase.lean`.\n" ++
    "// Shared pure helper functions for `persistent_cps_mimo_trace_jit`."
  positive := helpersSpec

def baseVars : List QntVar :=
  [ { name := "hwCores", ty := .int, init := .int 16 },
    { name := "hwKRes", ty := .int, init := .int 2 },
    { name := "hwMaxRegs", ty := .int, init := .int 56 },
    { name := "hwSramBudget", ty := .int, init := .int 32768 },
    { name := "launchedWgs", ty := .int, init := .int 16 },
    { name := "kernelRegs", ty := .int, init := .int 44 },
    { name := "reqSramBytes", ty := .int, init := .int 16384 },
    { name := "hiddenDim", ty := .int, init := .int 2048 },
    { name := "chunkF", ty := .int, init := .int 2048 },
    { name := "ticketEpoch", ty := .int, init := .int 1 },
    { name := "mimoExtraDramBytes", ty := .int, init := .int 0 },
    { name := "mimoPhaseSplit", ty := .bool, init := .bool true },
    { name := "kvWriteEpoch", ty := .int, init := .int 1 },
    { name := "kvCompactionEpoch", ty := .int, init := .int 1 },
    { name := "kvLen", ty := .int, init := .int 128 },
    { name := "super32BoundsEpoch", ty := .int, init := .int 1 },
    { name := "super32BoundsCompactionEpoch", ty := .int, init := .int 1 },
    { name := "super32IndexedNKv", ty := .int, init := .int 128 },
    { name := "super32IncrementalUpdates", ty := .int, init := .int 0 },
    { name := "super32FullRebuilds", ty := .int, init := .int 1 },
    { name := "super32AnnihilatedWaves", ty := .int, init := .int 0 },
    { name := "super32FallbackWaves", ty := .int, init := .int 0 },
    { name := "localModelFp", ty := .int, init := .int 777 },
    { name := "prefixPos", ty := .int, init := .int 128 },
    { name := "cartridgeCount", ty := .int, init := .int 0 },
    { name := "cartridgeConfidence", ty := .int, init := .int 0 },
    { name := "lastGossipPktBytes", ty := .int, init := .int 0 },
    { name := "directKvSpliceCount", ty := .int, init := .int 0 },
    { name := "strictDriftCount", ty := .int, init := .int 0 },
    { name := "totalVerifiedSteps", ty := .int, init := .int 0 },
    { name := "tcpReplayRejectedCount", ty := .int, init := .int 0 },
    { name := "meshPeerErrorCount", ty := .int, init := .int 0 },
    { name := "swaWrapFallbackCount", ty := .int, init := .int 0 },
    { name := "httpReconcileRejectedCount", ty := .int, init := .int 0 },
    { name := "specVerifyBypassCount", ty := .int, init := .int 0 },
    { name := "specRollbackCount", ty := .int, init := .int 0 },
    { name := "peerConsecFailures", ty := .int, init := .int 0 },
    { name := "peerBackoffMs", ty := .int, init := .int 0 },
    { name := "peerMaxBackoffMs", ty := .int, init := .int 8000 },
    { name := "antiEntropySelfHeals", ty := .int, init := .int 0 },
    { name := "occupancyViolations", ty := .int, init := .int 0 },
    { name := "sramOverflowViolations", ty := .int, init := .int 0 },
    { name := "epochAbaViolations", ty := .int, init := .int 0 },
    { name := "mimoDramBlowupViolations", ty := .int, init := .int 0 },
    { name := "gossipAdmissionViolations", ty := .int, init := .int 0 },
    { name := "traceDriftOrSpliceViolations", ty := .int, init := .int 0 },
    { name := "staleBoundsSkipViolations", ty := .int, init := .int 0 },
    { name := "tcpWirePoisonViolations", ty := .int, init := .int 0 },
    { name := "incrementalStaleViolations", ty := .int, init := .int 0 },
    { name := "meshPoisonAdmittedViolations", ty := .int, init := .int 0 },
    { name := "swaWrapViolations", ty := .int, init := .int 0 },
    { name := "httpReconcileViolations", ty := .int, init := .int 0 },
    { name := "specRollbackViolations", ty := .int, init := .int 0 },
    { name := "antiEntropyBackoffViolations", ty := .int, init := .int 0 } ]

def actConfigureHw : QntAction where
  name := "stepConfigureHardwareEnvelope"
  params :=
    [ { name := "cores", ty := .int, domain := .setLit [.int 8, .int 16, .int 19, .int 32, .int 64] },
      { name := "kRes", ty := .int, fixedArg := some (.int 2) },
      { name := "maxRegs", ty := .int, fixedArg := some (.int 56) },
      { name := "sramBudget", ty := .int, fixedArg := some (.int 32768) } ]
  guards :=
    [ QntExpr.gt (v "cores") (.int 0),
      QntExpr.gt (v "kRes") (.int 0),
      QntExpr.gt (v "maxRegs") (.int 0),
      QntExpr.ge (v "sramBudget") (.int 4096) ]
  updates :=
    [ ("hwCores", v "cores"),
      ("hwKRes", v "kRes"),
      ("hwMaxRegs", v "maxRegs"),
      ("hwSramBudget", v "sramBudget"),
      ("launchedWgs",
        QntExpr.ite (QntExpr.le (v "launchedWgs") (QntExpr.mul (v "cores") (v "kRes")))
          (v "launchedWgs") (QntExpr.mul (v "cores") (v "kRes"))),
      ("kernelRegs",
        QntExpr.ite (QntExpr.le (v "kernelRegs") (v "maxRegs")) (v "kernelRegs") (v "maxRegs")),
      ("reqSramBytes",
        QntExpr.ite (QntExpr.le (v "reqSramBytes") (v "sramBudget")) (v "reqSramBytes") (.int 4096)) ]

def actScheduleCps : QntAction where
  name := "stepScheduleChunkedCpsWave"
  params :=
    [ { name := "reqWgs", ty := .int, domain := .setLit [.int 1, .int 16, .int 32, .int 38, .int 129] },
      { name := "regs", ty := .int, domain := .setLit [.int 44, .int 52, .int 68] },
      { name := "h", ty := .int, domain := .setLit [.int 1024, .int 2048, .int 4096] },
      { name := "cf", ty := .int, domain := .setLit [.int 512, .int 2048, .int 8192] },
      { name := "prodEpoch", ty := .int, domain := .setLit [.int 0, .int 1, .int 2, .int 3] } ]
  lets :=
    [ ("neededSram", .call "sramForChunk" [v "h", v "cf"]),
      ("occOk", .conj
        [ QntExpr.ge (v "reqWgs") (.int 1),
          QntExpr.le (v "reqWgs") (QntExpr.mul (v "hwCores") (v "hwKRes")),
          QntExpr.le (v "regs") (v "hwMaxRegs") ]),
      ("sramOk", .conj
        [ QntExpr.gt (v "h") (.int 0),
          QntExpr.gt (v "cf") (.int 0),
          QntExpr.le (v "neededSram") (v "hwSramBudget") ]),
      ("epochOk", QntExpr.ge (v "prodEpoch") (v "ticketEpoch")),
      ("admitted", .conj [v "occOk", v "sramOk", v "epochOk"]) ]
  updates :=
    [ ("launchedWgs", QntExpr.ite (v "admitted") (v "reqWgs") (v "launchedWgs")),
      ("kernelRegs", QntExpr.ite (v "admitted") (v "regs") (v "kernelRegs")),
      ("reqSramBytes", QntExpr.ite (v "admitted") (v "neededSram") (v "reqSramBytes")),
      ("hiddenDim", QntExpr.ite (v "admitted") (v "h") (v "hiddenDim")),
      ("chunkF", QntExpr.ite (v "admitted") (v "cf") (v "chunkF")),
      ("ticketEpoch", QntExpr.ite (v "admitted") (QntExpr.add (v "prodEpoch") (.int 1)) (v "ticketEpoch")) ]

def actAdmitMimo : QntAction where
  name := "stepAdmitMimoDarkSlot"
  params :=
    [ { name := "phaseSplit", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "sharesParent", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "expertSubset", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "alienBytes", ty := .int, fixedArg := some (.int 100400000) } ]
  lets :=
    [ ("extraBytes",
        QntExpr.ite (v "phaseSplit") (.int 0)
          (QntExpr.ite (QntExpr.and (v "sharesParent") (v "expertSubset")) (.int 0) (v "alienBytes"))),
      ("admitted", QntExpr.eq (v "extraBytes") (.int 0)) ]
  updates :=
    [ ("mimoExtraDramBytes", QntExpr.ite (v "admitted") (.int 0) (v "mimoExtraDramBytes")),
      ("mimoPhaseSplit", QntExpr.ite (v "admitted") (v "phaseSplit") (v "mimoPhaseSplit")) ]

def actAppendKv : QntAction where
  name := "stepAppendKvMonotonic"
  params := [{ name := "delta", ty := .int, domain := .setLit [.int 1, .int 4, .int 32] }]
  guards := [QntExpr.ge (v "delta") (.int 1)]
  updates :=
    [ ("kvWriteEpoch", QntExpr.add (v "kvWriteEpoch") (.int 1)),
      ("kvLen", QntExpr.add (v "kvLen") (v "delta")) ]

def actAdvanceKvAlias : QntAction where
  name := "stepAdvanceKvWriteEpoch"
  updates :=
    [ ("kvWriteEpoch", QntExpr.add (v "kvWriteEpoch") (.int 1)),
      ("kvLen", QntExpr.add (v "kvLen") (.int 1)) ]
  includeInStep := false

def actIncSuper32 : QntAction where
  name := "stepIncrementalUpdateSuper32"
  lets :=
    [ ("canIncremental", .conj
        [ QntExpr.eq (v "super32BoundsCompactionEpoch") (v "kvCompactionEpoch"),
          QntExpr.ge (v "super32BoundsEpoch") (.int 1),
          QntExpr.ge (v "super32IndexedNKv") (.int 1),
          QntExpr.gt (v "kvLen") (v "super32IndexedNKv") ]) ]
  updates :=
    [ ("super32BoundsEpoch", QntExpr.ite (v "canIncremental") (v "kvWriteEpoch") (v "super32BoundsEpoch")),
      ("super32IndexedNKv", QntExpr.ite (v "canIncremental") (v "kvLen") (v "super32IndexedNKv")),
      ("super32IncrementalUpdates",
        QntExpr.ite (v "canIncremental")
          (QntExpr.add (v "super32IncrementalUpdates") (.int 1)) (v "super32IncrementalUpdates")) ]

def actRebuildSuper32 : QntAction where
  name := "stepRebuildSuper32Envelopes"
  updates :=
    [ ("super32BoundsEpoch", v "kvWriteEpoch"),
      ("super32BoundsCompactionEpoch", v "kvCompactionEpoch"),
      ("super32IndexedNKv", v "kvLen"),
      ("super32FullRebuilds", QntExpr.add (v "super32FullRebuilds") (.int 1)) ]

def actDispatchSuper32 : QntAction where
  name := "stepDispatchGqaSuper32"
  params := [{ name := "autoRebuild", ty := .bool, domain := .setLit [.bool true, .bool false] }]
  lets :=
    [ ("fresh", QntExpr.and
        (QntExpr.eq (v "super32BoundsEpoch") (v "kvWriteEpoch"))
        (QntExpr.eq (v "super32BoundsCompactionEpoch") (v "kvCompactionEpoch"))),
      ("canIncremental", .conj
        [ v "autoRebuild", QntExpr.not (v "fresh"),
          QntExpr.eq (v "super32BoundsCompactionEpoch") (v "kvCompactionEpoch"),
          QntExpr.ge (v "super32BoundsEpoch") (.int 1),
          QntExpr.ge (v "super32IndexedNKv") (.int 1),
          QntExpr.gt (v "kvLen") (v "super32IndexedNKv") ]),
      ("needFull", .conj [v "autoRebuild", QntExpr.not (v "fresh"), QntExpr.not (v "canIncremental")]),
      ("canAnnihilate", QntExpr.or (v "fresh") (v "autoRebuild")) ]
  updates :=
    [ ("super32BoundsEpoch", QntExpr.ite (v "autoRebuild") (v "kvWriteEpoch") (v "super32BoundsEpoch")),
      ("super32BoundsCompactionEpoch",
        QntExpr.ite (v "needFull") (v "kvCompactionEpoch") (v "super32BoundsCompactionEpoch")),
      ("super32IndexedNKv", QntExpr.ite (v "autoRebuild") (v "kvLen") (v "super32IndexedNKv")),
      ("super32IncrementalUpdates",
        QntExpr.ite (v "canIncremental")
          (QntExpr.add (v "super32IncrementalUpdates") (.int 1)) (v "super32IncrementalUpdates")),
      ("super32FullRebuilds",
        QntExpr.ite (v "needFull") (QntExpr.add (v "super32FullRebuilds") (.int 1)) (v "super32FullRebuilds")),
      ("super32AnnihilatedWaves",
        QntExpr.ite (v "canAnnihilate")
          (QntExpr.add (v "super32AnnihilatedWaves") (.int 1)) (v "super32AnnihilatedWaves")),
      ("super32FallbackWaves",
        QntExpr.ite (v "canAnnihilate")
          (v "super32FallbackWaves") (QntExpr.add (v "super32FallbackWaves") (.int 1))) ]

def actCompactContext : QntAction where
  name := "stepCompactContext"
  updates :=
    [ ("kvWriteEpoch", QntExpr.add (v "kvWriteEpoch") (.int 1)),
      ("kvCompactionEpoch", QntExpr.add (v "kvCompactionEpoch") (.int 1)),
      ("kvLen", .int 64),
      ("prefixPos", .int 0) ]

def actIngestGossip : QntAction where
  name := "stepIngestGossipCartridge"
  params :=
    [ { name := "pktBytes", ty := .int, domain := .setLit [.int 128, .int 228, .int 300] },
      { name := "sealOk", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "frameFp", ty := .int, domain := .setLit [.int 777, .int 999] },
      { name := "hitCount", ty := .int, domain := .setLit [.int 1, .int 3] },
      { name := "minK", ty := .int, fixedArg := some (.int 2) },
      { name := "payloadLen", ty := .int, fixedArg := some (.int 8) } ]
  lets :=
    [ ("admitted", .conj
        [ QntExpr.gt (v "pktBytes") (.int 0),
          QntExpr.le (v "pktBytes") (.int 256),
          v "sealOk",
          QntExpr.eq (v "frameFp") (v "localModelFp"),
          QntExpr.ge (v "hitCount") (v "minK"),
          QntExpr.gt (v "payloadLen") (.int 0) ]) ]
  updates :=
    [ ("cartridgeCount", QntExpr.ite (v "admitted") (QntExpr.add (v "cartridgeCount") (.int 1)) (v "cartridgeCount")),
      ("cartridgeConfidence", QntExpr.ite (v "admitted") (v "hitCount") (v "cartridgeConfidence")),
      ("lastGossipPktBytes", QntExpr.ite (v "admitted") (v "pktBytes") (v "lastGossipPktBytes")) ]

def actTcpIngest : QntAction where
  name := "stepTcpPeerIngestTraceGossip"
  params :=
    [ { name := "wireVer", ty := .int, domain := .setLit [.int 1, .int 2] },
      { name := "crcOk", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "isReplay", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "pktBytes", ty := .int, domain := .setLit [.int 128, .int 228, .int 300] },
      { name := "sealOk", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "frameFp", ty := .int, domain := .setLit [.int 777, .int 999] },
      { name := "hitCount", ty := .int, fixedArg := some (.int 3) },
      { name := "minK", ty := .int, fixedArg := some (.int 2) },
      { name := "payloadLen", ty := .int, fixedArg := some (.int 8) } ]
  lets :=
    [ ("admitted", .conj
        [ QntExpr.eq (v "wireVer") (.int 1),
          v "crcOk",
          QntExpr.not (v "isReplay"),
          QntExpr.gt (v "pktBytes") (.int 0),
          QntExpr.le (v "pktBytes") (.int 256),
          v "sealOk",
          QntExpr.eq (v "frameFp") (v "localModelFp"),
          QntExpr.ge (v "hitCount") (v "minK"),
          QntExpr.gt (v "payloadLen") (.int 0) ]) ]
  updates :=
    [ ("cartridgeCount", QntExpr.ite (v "admitted") (QntExpr.add (v "cartridgeCount") (.int 1)) (v "cartridgeCount")),
      ("cartridgeConfidence", QntExpr.ite (v "admitted") (v "hitCount") (v "cartridgeConfidence")),
      ("lastGossipPktBytes", QntExpr.ite (v "admitted") (v "pktBytes") (v "lastGossipPktBytes")),
      ("tcpReplayRejectedCount",
        QntExpr.ite (v "isReplay") (QntExpr.add (v "tcpReplayRejectedCount") (.int 1)) (v "tcpReplayRejectedCount")) ]

def actReconcileMesh : QntAction where
  name := "stepReconcileMeshPeer"
  params :=
    [ { name := "peerFailed", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "wireVer", ty := .int, fixedArg := some (.int 1) },
      { name := "crcOk", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "isReplay", ty := .bool, fixedArg := some (.bool false) },
      { name := "pktBytes", ty := .int, fixedArg := some (.int 200) },
      { name := "sealOk", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "frameFp", ty := .int, domain := .setLit [.int 777, .int 999] },
      { name := "hitCount", ty := .int, fixedArg := some (.int 8) },
      { name := "minK", ty := .int, fixedArg := some (.int 8) },
      { name := "payloadLen", ty := .int, fixedArg := some (.int 8) } ]
  lets :=
    [ ("admitted", .conj
        [ QntExpr.not (v "peerFailed"),
          QntExpr.eq (v "wireVer") (.int 1),
          v "crcOk",
          QntExpr.not (v "isReplay"),
          QntExpr.gt (v "pktBytes") (.int 0),
          QntExpr.le (v "pktBytes") (.int 256),
          v "sealOk",
          QntExpr.eq (v "frameFp") (v "localModelFp"),
          QntExpr.ge (v "hitCount") (v "minK"),
          QntExpr.gt (v "payloadLen") (.int 0) ]) ]
  updates :=
    [ ("cartridgeCount", QntExpr.ite (v "admitted") (QntExpr.add (v "cartridgeCount") (.int 1)) (v "cartridgeCount")),
      ("cartridgeConfidence", QntExpr.ite (v "admitted") (v "hitCount") (v "cartridgeConfidence")),
      ("lastGossipPktBytes", QntExpr.ite (v "admitted") (v "pktBytes") (v "lastGossipPktBytes")),
      ("tcpReplayRejectedCount",
        QntExpr.ite (QntExpr.and (QntExpr.not (v "peerFailed")) (v "isReplay"))
          (QntExpr.add (v "tcpReplayRejectedCount") (.int 1)) (v "tcpReplayRejectedCount")),
      ("meshPeerErrorCount",
        QntExpr.ite (v "peerFailed") (QntExpr.add (v "meshPeerErrorCount") (.int 1)) (v "meshPeerErrorCount")) ]

def actVerifyTrace : QntAction where
  name := "stepSingleWaveVerifyTrace"
  params :=
    [ { name := "quotientMode", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "draftTok", ty := .int, domain := .setLit [.int 10, .int 11, .int 14] },
      { name := "targetTok", ty := .int, domain := .setLit [.int 10, .int 12] } ]
  lets :=
    [ ("matched",
        QntExpr.ite (v "quotientMode")
          (QntExpr.eq (.call "canonicalClass" [v "draftTok"]) (.call "canonicalClass" [v "targetTok"]))
          (QntExpr.eq (v "draftTok") (v "targetTok"))),
      ("nextConf",
        QntExpr.ite (v "matched") (QntExpr.add (v "cartridgeConfidence") (.int 1))
          (QntExpr.ite (QntExpr.gt (v "cartridgeConfidence") (.int 0))
            (QntExpr.sub (v "cartridgeConfidence") (.int 1)) (.int 0))) ]
  guards := [QntExpr.gt (v "cartridgeCount") (.int 0)]
  updates :=
    [ ("prefixPos", QntExpr.add (v "prefixPos") (.int 1)),
      ("cartridgeConfidence", v "nextConf"),
      ("totalVerifiedSteps", QntExpr.add (v "totalVerifiedSteps") (.int 1)) ]

def actMultiLayerSuper32 : QntAction where
  name := "stepDispatchMultiLayerSuper32"
  params :=
    [ { name := "layerIsSwa", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "layerCap", ty := .int, domain := .setLit [.int 128, .int 512, .int 4096] },
      { name := "layerSwaWin", ty := .int, fixedArg := some (QntExpr.ite (v "layerIsSwa") (.int 128) (.int 0)) } ]
  lets :=
    [ ("linearUnwrapped", .conj
        [ QntExpr.ge (v "kvLen") (.int 1),
          QntExpr.le (v "kvLen") (v "layerCap"),
          QntExpr.or (QntExpr.not (v "layerIsSwa")) (QntExpr.le (v "kvLen") (v "layerSwaWin")) ]),
      ("fresh", .conj
        [ QntExpr.eq (v "super32BoundsEpoch") (v "kvWriteEpoch"),
          QntExpr.eq (v "super32BoundsCompactionEpoch") (v "kvCompactionEpoch"),
          QntExpr.eq (v "super32IndexedNKv") (v "kvLen") ]),
      ("canAnn", QntExpr.and (v "linearUnwrapped") (v "fresh")) ]
  updates :=
    [ ("super32AnnihilatedWaves",
        QntExpr.ite (v "canAnn") (QntExpr.add (v "super32AnnihilatedWaves") (.int 1)) (v "super32AnnihilatedWaves")),
      ("super32FallbackWaves",
        QntExpr.ite (v "canAnn") (v "super32FallbackWaves") (QntExpr.add (v "super32FallbackWaves") (.int 1))),
      ("swaWrapFallbackCount",
        QntExpr.ite (QntExpr.not (v "linearUnwrapped"))
          (QntExpr.add (v "swaWrapFallbackCount") (.int 1)) (v "swaWrapFallbackCount")) ]

def actHttpReconcile : QntAction where
  name := "stepHttpTraceJitReconcile"
  params :=
    [ { name := "tenantDomain", ty := .int, domain := .setLit [.int 0, .int 1] },
      { name := "tenantQuarantined", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "peerCount", ty := .int, domain := .setLit [.int 0, .int 3, .int 20] },
      { name := "entriesValid", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "timeoutValid", ty := .bool, fixedArg := some (.bool true) },
      { name := "failedPeers", ty := .int, fixedArg := some (QntExpr.ite (QntExpr.ge (v "peerCount") (.int 1)) (.int 1) (.int 0)) },
      { name := "honestNew", ty := .int, fixedArg := some (.int 1) } ]
  lets :=
    [ ("forbidden", QntExpr.or (QntExpr.le (v "tenantDomain") (.int 0)) (v "tenantQuarantined")),
      ("badRequest", .disj
        [ QntExpr.le (v "peerCount") (.int 0),
          QntExpr.gt (v "peerCount") (.int 16),
          QntExpr.not (v "entriesValid"),
          QntExpr.not (v "timeoutValid") ]),
      ("admitted", QntExpr.and (QntExpr.not (v "forbidden")) (QntExpr.not (v "badRequest"))) ]
  guards :=
    [ QntExpr.ge (v "failedPeers") (.int 0),
      QntExpr.le (v "failedPeers") (v "peerCount"),
      QntExpr.ge (v "honestNew") (.int 0) ]
  updates :=
    [ ("cartridgeCount",
        QntExpr.ite (v "admitted") (QntExpr.add (v "cartridgeCount") (v "honestNew")) (v "cartridgeCount")),
      ("meshPeerErrorCount",
        QntExpr.ite (v "admitted") (QntExpr.add (v "meshPeerErrorCount") (v "failedPeers")) (v "meshPeerErrorCount")),
      ("httpReconcileRejectedCount",
        QntExpr.ite (v "admitted") (v "httpReconcileRejectedCount") (QntExpr.add (v "httpReconcileRejectedCount") (.int 1))) ]

def actSpecRollback : QntAction where
  name := "stepSpeculativeWaveOrRollback"
  params :=
    [ { name := "batch", ty := .int, domain := .setLit [.int 1, .int 4] },
      { name := "rollback", ty := .bool, domain := .setLit [.bool true, .bool false] } ]
  lets :=
    [ ("canRewrite", .conj
        [ QntExpr.not (v "rollback"),
          QntExpr.eq (v "batch") (.int 1),
          QntExpr.eq (v "super32BoundsEpoch") (v "kvWriteEpoch"),
          QntExpr.eq (v "super32BoundsCompactionEpoch") (v "kvCompactionEpoch"),
          QntExpr.eq (v "super32IndexedNKv") (v "kvLen") ]),
      ("nextKvLen",
        QntExpr.ite (QntExpr.and (v "rollback") (QntExpr.gt (v "kvLen") (.int 32)))
          (QntExpr.sub (v "kvLen") (.int 16)) (v "kvLen")) ]
  guards := [QntExpr.ge (v "batch") (.int 1)]
  updates :=
    [ ("kvWriteEpoch", QntExpr.ite (v "rollback") (QntExpr.add (v "kvWriteEpoch") (.int 1)) (v "kvWriteEpoch")),
      ("kvCompactionEpoch", QntExpr.ite (v "rollback") (QntExpr.add (v "kvCompactionEpoch") (.int 1)) (v "kvCompactionEpoch")),
      ("kvLen", v "nextKvLen"),
      ("super32AnnihilatedWaves",
        QntExpr.ite (v "canRewrite") (QntExpr.add (v "super32AnnihilatedWaves") (.int 1)) (v "super32AnnihilatedWaves")),
      ("super32FallbackWaves",
        QntExpr.ite (QntExpr.and (QntExpr.not (v "rollback")) (QntExpr.not (v "canRewrite")))
          (QntExpr.add (v "super32FallbackWaves") (.int 1)) (v "super32FallbackWaves")),
      ("specVerifyBypassCount",
        QntExpr.ite (QntExpr.and (QntExpr.not (v "rollback")) (QntExpr.gt (v "batch") (.int 1)))
          (QntExpr.add (v "specVerifyBypassCount") (.int 1)) (v "specVerifyBypassCount")),
      ("specRollbackCount",
        QntExpr.ite (v "rollback") (QntExpr.add (v "specRollbackCount") (.int 1)) (v "specRollbackCount")) ]

def actAntiEntropyTick : QntAction where
  name := "stepAntiEntropyPeerTick"
  params :=
    [ { name := "probeHealthy", ty := .bool, domain := .setLit [.bool true, .bool false] },
      { name := "baseBackoffMs", ty := .int, fixedArg := some (.int 100) },
      { name := "honestNew", ty := .int, fixedArg := some (.int 1) } ]
  lets :=
    [ ("nextFails", QntExpr.ite (v "probeHealthy") (.int 0) (QntExpr.add (v "peerConsecFailures") (.int 1))),
      ("rawBo",
        QntExpr.ite (v "probeHealthy") (.int 0)
          (QntExpr.ite (QntExpr.eq (v "peerConsecFailures") (.int 0))
            (v "baseBackoffMs") (QntExpr.mul (v "peerBackoffMs") (.int 2)))),
      ("nextBo",
        QntExpr.ite (QntExpr.gt (v "rawBo") (v "peerMaxBackoffMs")) (v "peerMaxBackoffMs") (v "rawBo")),
      ("healed", QntExpr.and (v "probeHealthy") (QntExpr.gt (v "peerConsecFailures") (.int 0))) ]
  guards :=
    [ QntExpr.ge (v "baseBackoffMs") (.int 10),
      QntExpr.le (v "baseBackoffMs") (v "peerMaxBackoffMs"),
      QntExpr.ge (v "honestNew") (.int 0) ]
  updates :=
    [ ("cartridgeCount",
        QntExpr.ite (v "probeHealthy") (QntExpr.add (v "cartridgeCount") (v "honestNew")) (v "cartridgeCount")),
      ("meshPeerErrorCount",
        QntExpr.ite (v "probeHealthy") (v "meshPeerErrorCount") (QntExpr.add (v "meshPeerErrorCount") (.int 1))),
      ("peerConsecFailures", v "nextFails"),
      ("peerBackoffMs", v "nextBo"),
      ("antiEntropySelfHeals",
        QntExpr.ite (v "healed") (QntExpr.add (v "antiEntropySelfHeals") (.int 1)) (v "antiEntropySelfHeals")) ]

def baseInvariants : List QntInv :=
  [ { name := "invOccupancySafe",
      expr := .conj
        [ QntExpr.gt (v "hwCores") (.int 0),
          QntExpr.gt (v "hwKRes") (.int 0),
          QntExpr.ge (v "launchedWgs") (.int 1),
          QntExpr.le (v "launchedWgs") (QntExpr.mul (v "hwCores") (v "hwKRes")),
          QntExpr.le (v "kernelRegs") (v "hwMaxRegs"),
          QntExpr.eq (v "occupancyViolations") (.int 0) ] },
    { name := "invSramBudgetSafe",
      expr := QntExpr.and (QntExpr.le (v "reqSramBytes") (v "hwSramBudget"))
        (QntExpr.eq (v "sramOverflowViolations") (.int 0)) },
    { name := "invEpochMonotonicSafe",
      expr := QntExpr.and (QntExpr.ge (v "ticketEpoch") (.int 1))
        (QntExpr.eq (v "epochAbaViolations") (.int 0)) },
    { name := "invMimoZeroExtraDram",
      expr := QntExpr.and (QntExpr.eq (v "mimoExtraDramBytes") (.int 0))
        (QntExpr.eq (v "mimoDramBlowupViolations") (.int 0)) },
    { name := "invGossipBounded",
      expr := QntExpr.and (QntExpr.le (v "lastGossipPktBytes") (.int 256))
        (QntExpr.eq (v "gossipAdmissionViolations") (.int 0)) },
    { name := "invTraceZeroSpliceZeroDrift",
      expr := .conj
        [ QntExpr.eq (v "directKvSpliceCount") (.int 0),
          QntExpr.eq (v "strictDriftCount") (.int 0),
          QntExpr.eq (v "traceDriftOrSpliceViolations") (.int 0) ] },
    { name := "invSuper32EpochFresh",
      expr := .conj
        [ QntExpr.ge (v "kvWriteEpoch") (.int 1),
          QntExpr.le (v "super32BoundsEpoch") (v "kvWriteEpoch"),
          QntExpr.eq (v "staleBoundsSkipViolations") (.int 0) ] },
    { name := "invTcpTraceWireSafe",
      expr := QntExpr.eq (v "tcpWirePoisonViolations") (.int 0) },
    { name := "invSuper32IncrementalSafe",
      expr := .conj
        [ QntExpr.ge (v "kvCompactionEpoch") (.int 1),
          QntExpr.le (v "super32BoundsCompactionEpoch") (v "kvCompactionEpoch"),
          QntExpr.eq (v "incrementalStaleViolations") (.int 0) ] },
    { name := "invMeshReconcileSafe",
      expr := QntExpr.eq (v "meshPoisonAdmittedViolations") (.int 0) },
    { name := "invSwaWrapSafe",
      expr := QntExpr.eq (v "swaWrapViolations") (.int 0) },
    { name := "invHttpReconcileSafe",
      expr := QntExpr.eq (v "httpReconcileViolations") (.int 0) },
    { name := "invSpecRollbackSafe",
      expr := QntExpr.eq (v "specRollbackViolations") (.int 0) },
    { name := "invAntiEntropyBackoffSafe",
      expr := .conj
        [ QntExpr.ge (v "peerBackoffMs") (.int 0),
          QntExpr.le (v "peerBackoffMs") (v "peerMaxBackoffMs"),
          QntExpr.eq (v "antiEntropyBackoffViolations") (.int 0) ] } ]

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addImports [{ spec := "import persistent_cps_mimo_helpers.* from \"./persistent_cps_mimo_helpers\"" }],
      QntSpec.addVars baseVars,
      QntSpec.addActions
        [ actConfigureHw, actScheduleCps, actAdmitMimo, actAppendKv, actAdvanceKvAlias,
          actIncSuper32, actRebuildSuper32, actDispatchSuper32, actCompactContext,
          actIngestGossip, actTcpIngest, actReconcileMesh, actVerifyTrace,
          actMultiLayerSuper32, actHttpReconcile, actSpecRollback, actAntiEntropyTick ],
      QntSpec.addInvariants baseInvariants ]
    (QntSpec.empty "persistent_cps_mimo_trace_jit")

def mutantUncheckedMimoDram : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_mimo_admits_alien_dram"
    [ QntSpec.replaceActionUpdate "stepAdmitMimoDarkSlot" "mimoExtraDramBytes" (v "extraBytes") ]

def mutantOversizedGossip : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_gossip_admits_oversized_pkt"
    [ QntSpec.replaceActionUpdate "stepIngestGossipCartridge" "lastGossipPktBytes" (v "pktBytes") ]

def mutantUnboundedBackoff : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg_anti_entropy_unbounded_backoff"
    [ QntSpec.overrideAction "stepAntiEntropyPeerTick" fun a =>
        { a with
          params :=
            [ { name := "probeHealthy", ty := .bool, fixedArg := some (.bool false) },
              { name := "baseBackoffMs", ty := .int, fixedArg := some (.int 16000) },
              { name := "honestNew", ty := .int, fixedArg := some (.int 1) } ],
          guards := [QntExpr.ge (v "baseBackoffMs") (.int 10), QntExpr.ge (v "honestNew") (.int 0)],
          updates := a.updates.map fun (k, rhs) =>
            if k == "peerBackoffMs" then (k, v "rawBo") else (k, rhs) } ]

theorem mutantUncheckedMimoDram_preserves_oracle :
    mutantUncheckedMimoDram.vars = positiveSpec.vars ∧
    mutantUncheckedMimoDram.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantOversizedGossip_preserves_oracle :
    mutantOversizedGossip.vars = positiveSpec.vars ∧
    mutantOversizedGossip.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.replaceActionUpdate_oraclePreserving _ _ _

theorem mutantUnboundedBackoff_preserves_oracle :
    mutantUnboundedBackoff.vars = positiveSpec.vars ∧
    mutantUnboundedBackoff.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm; simp only [List.mem_singleton] at hm; subst hm
  exact QntSpec.overrideAction_oraclePreserving _ _

def mainArtifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/PersistentCpsMimoBase.lean`.\n" ++
    "// Persistent CPS Chunked F-Streaming, Phase-Split MIMO, Super32, & Trace-JIT State Machine."
  positive := positiveSpec
  mutants := [mutantUncheckedMimoDram]
  deltaBase := some "persistent_cps_mimo_trace_jit_base"

end Kontinuum.QuintProjection.PersistentCpsMimo

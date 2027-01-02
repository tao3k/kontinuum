import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Single-Source-of-Truth `LeanPoo.Quint` C4-MOP Specification for Global
SpinLock Elimination (`dev/proofs/quint/persistent-cps-mimo-trace-jit/global_spinlock_free_lease_seqlock_negative_mutants.qnt`):
  - Layer 1 (`ClhFifoGateLayer`): CLH FIFO queue ownership + exception-safe cancel handoff.
  - Layer 2 (`Conserved2DLedgerLayer`): split-phase 2D conserved resource ledger (`TOTAL0=10, TOTAL1=10`).
  - Layer 3 (`SeqlockReaderLayer`): lock-free 0-B/op SRFI-230 seqlock reader + gate fallback.

Composed via `composeSpecByC4` matching `GlobalSpinlockFreeLeaseSeqlockAndClhSafety.lean`'s
C4 diamond, eliminating >300 lines of hand-copied 24-variable frame boilerplate, and
deriving 6 oracle-preserving surgical red-team mutants via `QntSpec.deriveMutant` + `emitDeltaSuite`.
-/

namespace Kontinuum.QuintProjection.GlobalSpinlockFreeLease

open LeanPoo.Object
open LeanPoo.Quint

private def v (n : String) : QntExpr := .var n

private def headerText : String :=
  "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
  "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
  "//\n" ++
  "// Generated deterministically from `dev/proofs/lean/QuintProjection/GlobalSpinlockFreeLeaseSpec.lean`\n" ++
  "// via `LeanPoo.Quint` (`composeSpecByC4` + `QntSpec.deriveMutant` + `emitDeltaSuite`).\n" ++
  "// Zero manual 24-variable frame boilerplate; zero shadow drift."

inductive SpinlockFreeProfile where
  | clhSeqlockLedger2D
  deriving DecidableEq, Repr

instance : C4Dispatch SpinlockFreeProfile where
  precedence
    | .clhSeqlockLedger2D => ["SeqlockReaderLayer", "Conserved2DLedgerLayer", "ClhFifoGateLayer"]

private def fifoNextOwner : QntExpr :=
  .ite ((v "queue").length.gt (.int 0)) (.method (v "queue") "head" []) (.int 0)

private def fifoNextQueue : QntExpr :=
  .ite ((v "queue").length.gt (.int 0)) (.method (v "queue") "tail" []) .emptyList

private def mkLayer (ms : List QntSpec.Mixin) : QntSpec.Mixin :=
  fun _ inherited => QntSpec.stack ms inherited

def clhLayer : QntSpec.Mixin :=
  mkLayer
    [ QntSpec.addInvariants
        [ { name := "invMutualExclusion",
            expr := (v "mutexViolation").not.and (v "fifoViolation").not },
          { name := "invCancelHandoffSafe", expr := .not (v "handoffBroken") } ],
      QntSpec.addActions
        [ { name := "writerEnqueue",
            params := [{ name := "tid", ty := .int, domain := v "WRITERS" }],
            guards :=
              [ (v "tid").inSet (v "WRITERS"),
                (v "owner").ne (v "tid"),
                .not (.call "inQueue" [v "queue", v "tid"]) ],
            updates :=
              [ ("owner", .ite (((v "owner").eq (.int 0)).and ((v "queue").length.eq (.int 0)))
                            (v "tid") (v "owner")),
                ("queue", .ite (((v "owner").eq (.int 0)).and ((v "queue").length.eq (.int 0)))
                            (v "queue") ((v "queue").append (v "tid"))),
                ("cancelled", (v "cancelled").exclude (.setLit [v "tid"])) ] },
          { name := "writerCancelQueued",
            params := [{ name := "tid", ty := .int, domain := v "WRITERS" }],
            guards :=
              [ (v "tid").inSet (v "WRITERS"),
                (v "owner").ne (v "tid"),
                .call "inQueue" [v "queue", v "tid"] ],
            updates :=
              [ ("queue", .call "removeFromQueue" [v "queue", v "tid"]),
                ("cancelled", (v "cancelled").union (.setLit [v "tid"])) ] } ],
      QntSpec.addPureDefs
        [ { name := "inQueue",
            params := [("q", .list .int), ("tid", .int)],
            retTy := .bool,
            body := (v "q").foldl2 (.bool false) "acc" "x" ((v "acc").or ((v "x").eq (v "tid"))) },
          { name := "removeFromQueue",
            params := [("q", .list .int), ("tid", .int)],
            retTy := .list .int,
            body := (v "q").foldl2 .emptyList "acc" "x"
              (.ite ((v "x").eq (v "tid")) (v "acc") ((v "acc").append (v "x"))) } ],
      QntSpec.addVars
        [ { name := "owner", ty := .int, init := .int 0 },
          { name := "queue", ty := .list .int, init := .emptyList },
          { name := "cancelled", ty := .set .int, init := .emptySet },
          { name := "handoffBroken", ty := .bool, init := .bool false },
          { name := "mutexViolation", ty := .bool, init := .bool false },
          { name := "fifoViolation", ty := .bool, init := .bool false } ],
      QntSpec.addConsts
        [ { name := "WRITERS", value := .setLit [.int 1, .int 2, .int 3] } ] ]

def ledgerLayer : QntSpec.Mixin :=
  mkLayer
    [ QntSpec.addInvariants
        [ { name := "invQuiescentConservation",
            expr := (((v "seq").mod (.int 2)).eq (.int 0)).implies
              (.conj
                [ (v "free0").ge (.int 0), (v "free1").ge (.int 0),
                  (v "leased0").ge (.int 0), (v "leased1").ge (.int 0),
                  ((v "free0").add (v "leased0")).eq (v "TOTAL0"),
                  ((v "free1").add (v "leased1")).eq (v "TOTAL1"),
                  (v "leased0").eq ((v "liveHandles").mul (.int 2)),
                  (v "leased1").eq (v "liveHandles") ]) },
          { name := "invEpochMonotone",
            expr := ((v "epoch").eq (v "committedOps")).and ((v "epoch").ge (.int 0)) } ],
      QntSpec.addActions
        [ { name := "ownerBeginAcquire",
            guards := [(v "owner").ne (.int 0), (v "wPhase").eq (.int 0),
                       (v "free0").ge (.int 2), (v "free1").ge (.int 1)],
            updates :=
              [ ("seq", (v "seq").add (.int 1)),
                ("free0", (v "free0").sub (.int 2)),
                ("free1", (v "free1").sub (.int 1)),
                ("wPhase", .int 1), ("wOp", .str "acquire"),
                ("wReq0", .int 2), ("wReq1", .int 1) ] },
          { name := "ownerFinishAcquire",
            guards := [(v "owner").ne (.int 0), (v "wPhase").eq (.int 1), (v "wOp").eq (.str "acquire")],
            updates :=
              [ ("leased0", (v "leased0").add (v "wReq0")),
                ("leased1", (v "leased1").add (v "wReq1")),
                ("liveHandles", (v "liveHandles").add (.int 1)),
                ("handleReleased", .bool false),
                ("seq", (v "seq").add (.int 1)),
                ("epoch", (v "epoch").add (.int 1)),
                ("committedOps", (v "committedOps").add (.int 1)),
                ("wPhase", .int 0), ("wOp", .str "none"),
                ("wReq0", .int 0), ("wReq1", .int 0),
                ("owner", fifoNextOwner), ("queue", fifoNextQueue) ] },
          { name := "ownerBeginRelease",
            guards := [(v "owner").ne (.int 0), (v "wPhase").eq (.int 0),
                       (v "liveHandles").gt (.int 0), (v "leased0").ge (.int 2), (v "leased1").ge (.int 1)],
            updates :=
              [ ("seq", (v "seq").add (.int 1)),
                ("leased0", (v "leased0").sub (.int 2)),
                ("leased1", (v "leased1").sub (.int 1)),
                ("wPhase", .int 1), ("wOp", .str "release"),
                ("wReq0", .int 2), ("wReq1", .int 1) ] },
          { name := "ownerFinishRelease",
            guards := [(v "owner").ne (.int 0), (v "wPhase").eq (.int 1), (v "wOp").eq (.str "release")],
            updates :=
              [ ("free0", (v "free0").add (v "wReq0")),
                ("free1", (v "free1").add (v "wReq1")),
                ("liveHandles", (v "liveHandles").sub (.int 1)),
                ("handleReleased", ((v "liveHandles").sub (.int 1)).eq (.int 0)),
                ("seq", (v "seq").add (.int 1)),
                ("epoch", (v "epoch").add (.int 1)),
                ("committedOps", (v "committedOps").add (.int 1)),
                ("wPhase", .int 0), ("wOp", .str "none"),
                ("wReq0", .int 0), ("wReq1", .int 0),
                ("owner", fifoNextOwner), ("queue", fifoNextQueue) ] } ],
      QntSpec.addVars
        [ { name := "wPhase", ty := .int, init := .int 0 },
          { name := "wOp", ty := .str, init := .str "none" },
          { name := "wReq0", ty := .int, init := .int 0 },
          { name := "wReq1", ty := .int, init := .int 0 },
          { name := "seq", ty := .int, init := .int 0 },
          { name := "free0", ty := .int, init := v "TOTAL0" },
          { name := "free1", ty := .int, init := v "TOTAL1" },
          { name := "leased0", ty := .int, init := .int 0 },
          { name := "leased1", ty := .int, init := .int 0 },
          { name := "liveHandles", ty := .int, init := .int 0 },
          { name := "handleReleased", ty := .bool, init := .bool true },
          { name := "epoch", ty := .int, init := .int 0 },
          { name := "committedOps", ty := .int, init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "TOTAL0", value := .int 10 },
          { name := "TOTAL1", value := .int 10 } ] ]

def seqlockLayer : QntSpec.Mixin :=
  mkLayer
    [ QntSpec.addInvariants
        [ { name := "invNoTornRead", expr := .not (v "tornReadObserved") },
          { name := "invNoFalseNegative", expr := .not (v "falseNegativeConserved") } ],
      QntSpec.addActions
        [ { name := "readerStart",
            guards := [(v "rState").eq (.int 0)],
            updates :=
              [ ("rState", .ite (((v "seq").mod (.int 2)).eq (.int 1)) (.int 0) (.int 1)),
                ("rV0", .ite (((v "seq").mod (.int 2)).eq (.int 1)) (v "rV0") (v "seq")),
                ("rFree0", .ite (((v "seq").mod (.int 2)).eq (.int 1)) (v "rFree0") (v "free0")),
                ("rFree1", .ite (((v "seq").mod (.int 2)).eq (.int 1)) (v "rFree1") (v "free1")),
                ("rRetries", .ite (((v "seq").mod (.int 2)).eq (.int 1))
                               (.ite ((v "rRetries").ge (v "RETRY_CAP")) (.int 0) ((v "rRetries").add (.int 1)))
                               (v "rRetries")) ] },
          { name := "readerFinish",
            lets :=
              [ ("v1", v "seq"),
                ("obs0", (v "rFree0").add (v "leased0")),
                ("obs1", (v "rFree1").add (v "leased1")) ],
            guards := [(v "rState").eq (.int 1)],
            updates :=
              [ ("rState", .int 0),
                ("rRetries", .ite ((v "v1").eq (v "rV0")) (.int 0)
                               (.ite ((v "rRetries").ge (v "RETRY_CAP")) (.int 0) ((v "rRetries").add (.int 1)))),
                ("tornReadObserved",
                  .ite ((v "v1").eq (v "rV0"))
                    ((v "tornReadObserved").or (((v "obs0").ne (v "TOTAL0")).or ((v "obs1").ne (v "TOTAL1"))))
                    (v "tornReadObserved")) ] } ],
      QntSpec.addVars
        [ { name := "rState", ty := .int, init := .int 0 },
          { name := "rV0", ty := .int, init := .int 0 },
          { name := "rFree0", ty := .int, init := .int 0 },
          { name := "rFree1", ty := .int, init := .int 0 },
          { name := "rRetries", ty := .int, init := .int 0 },
          { name := "tornReadObserved", ty := .bool, init := .bool false },
          { name := "falseNegativeConserved", ty := .bool, init := .bool false } ],
      QntSpec.addConsts
        [ { name := "RETRY_CAP", value := .int 2 } ] ]

def protocolLayers : List (String × QntSpec.Mixin) :=
  [ ("ClhFifoGateLayer", clhLayer),
    ("Conserved2DLedgerLayer", ledgerLayer),
    ("SeqlockReaderLayer", seqlockLayer) ]

def positiveSpec : QntSpec :=
  let composed :=
    composeSpecByC4 protocolLayers SpinlockFreeProfile.clhSeqlockLedger2D
      (QntSpec.empty "global_spinlock_free_positive")
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "positiveSmokeTest",
            steps :=
              [ .call "writerEnqueue" [.int 1], .call "writerEnqueue" [.int 2],
                .call "writerCancelQueued" [.int 2], .call "writerEnqueue" [.int 3],
                .call "readerStart", .call "ownerBeginAcquire", .call "readerFinish",
                .call "ownerFinishAcquire", .call "readerStart", .call "readerFinish",
                .call "ownerBeginRelease", .call "ownerFinishRelease",
                .expect (.conj [v "invAll", (v "liveHandles").eq (.int 0),
                                (v "free0").eq (v "TOTAL0"), (v "epoch").eq (.int 2)]) ] } ] ]
    composed

/-! ## Six Surgical Red-Team Negative Mutants (Zero Manual Framing!) -/

def neg1ReaderSkipsV1Recheck : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg1_reader_skips_v1_recheck"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyReaderFinish",
          lets := [("obs0", (v "rFree0").add (v "leased0")), ("obs1", (v "rFree1").add (v "leased1"))],
          guards := [(v "rState").eq (.int 1)],
          updates :=
            [ ("rState", .int 0), ("rRetries", .int 0),
              ("tornReadObserved",
                (v "tornReadObserved").or (((v "obs0").ne (v "TOTAL0")).or ((v "obs1").ne (v "TOTAL1")))) ] } ]

def neg2WriterForgetsOddSeqlock : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg2_writer_forgets_odd_seqlock"
    [ QntSpec.setRuns [], QntSpec.dropActionUpdate "ownerBeginAcquire" "seq" ]

def neg3ClhBypassMutex : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg3_clh_bypass_mutex"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyBypassGate",
          guards := [(v "owner").ne (.int 0)],
          updates := [("mutexViolation", .bool true)] } ]

def neg4CancelDropsHandoff : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg4_cancel_drops_handoff"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyCancelDropsHandoff",
          params := [{ name := "tid", ty := .int, domain := v "WRITERS" }],
          guards := [(v "tid").inSet (v "WRITERS"), (v "owner").ne (v "tid"),
                     .call "inQueue" [v "queue", v "tid"]],
          updates :=
            [ ("queue", .call "removeFromQueue" [v "queue", v "tid"]),
              ("cancelled", (v "cancelled").union (.setLit [v "tid"])),
              ("handoffBroken", .bool true) ] } ]

def neg5ReleaseWithoutCasDoubleCredit : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg5_release_without_cas_double_credit"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyDoubleRelease",
          guards := [(v "owner").ne (.int 0), (v "wPhase").eq (.int 0), v "handleReleased"],
          updates :=
            [ ("free0", (v "free0").add (.int 2)), ("free1", (v "free1").add (.int 1)),
              ("seq", (v "seq").add (.int 2)), ("epoch", (v "epoch").add (.int 1)),
              ("committedOps", (v "committedOps").add (.int 1)) ] } ]

def neg6FallbackReturnsFalse : QntSpec :=
  QntSpec.deriveMutant positiveSpec "neg6_fallback_returns_false_on_retry_exhaust"
    [ QntSpec.setRuns [],
      QntSpec.injectAction
        { name := "buggyReaderExhaustFalse",
          guards := [(v "rState").eq (.int 0), ((v "seq").mod (.int 2)).eq (.int 1),
                     (v "rRetries").ge (v "RETRY_CAP")],
          updates := [("rRetries", .int 0), ("falseNegativeConserved", .bool true)] } ]

def allMutants : List QntSpec :=
  [ neg1ReaderSkipsV1Recheck, neg2WriterForgetsOddSeqlock, neg3ClhBypassMutex,
    neg4CancelDropsHandoff, neg5ReleaseWithoutCasDoubleCredit, neg6FallbackReturnsFalse ]

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/persistent-cps-mimo-trace-jit/global_spinlock_free_lease_seqlock_negative_mutants.qnt"
  header := headerText
  positive := positiveSpec
  mutants := allMutants
  deltaBase := some "global_spinlock_free_base"

theorem neg2_preserves_oracle :
    neg2WriterForgetsOddSeqlock.vars = positiveSpec.vars ∧
    neg2WriterForgetsOddSeqlock.invariants = positiveSpec.invariants := by
  apply QntSpec.deriveMutant_preserves_oracle
  intro m hm
  simp only [List.mem_cons, List.not_mem_nil, or_false] at hm
  rcases hm with rfl | rfl
  · exact QntSpec.setRuns_oraclePreserving []
  · exact QntSpec.dropActionUpdate_oraclePreserving "ownerBeginAcquire" "seq"

end Kontinuum.QuintProjection.GlobalSpinlockFreeLease

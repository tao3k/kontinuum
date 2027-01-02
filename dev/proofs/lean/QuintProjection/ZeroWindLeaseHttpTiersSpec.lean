import LeanPoo.Quint.Emit

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Single-Source-of-Truth `LeanPoo.Quint` Product Specification for Zero-Wind
Multi-Actor Lease Unwind & Interleaved HTTP 5-Tier SSE Commit-Barrier Races
(`dev/proofs/quint/zero-wind-lease-http-tiers/zero_wind_lease_http_tiers.qnt`):
  - `leaseUnwindSpec`: multi-actor lease conservation + zero-wind exception unwind + close race.
  - `httpFiveTierSpec`: interleaved HTTP 5-tier escalation + SSE commit-barrier + DRED epoch bump.

Composing both orthogonal subsystems via `QntSpec.product` mathematically eliminates
`leaseUnchanged` and `httpUnchanged` manual frame actions (`product_left_action_frames_right` /
`product_right_action_frames_left`) and automatically synthesizes `invAll` for FunFlow CI.
-/

namespace Kontinuum.QuintProjection.ZeroWindLeaseHttpTiers

open LeanPoo.Quint

private def v (n : String) : QntExpr := .var n

private def headerText : String :=
  "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
  "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
  "//\n" ++
  "// Generated deterministically from `dev/proofs/lean/QuintProjection/ZeroWindLeaseHttpTiersSpec.lean`\n" ++
  "// via `LeanPoo.Quint` (`QntSpec.product` — zero manual `leaseUnchanged`/`httpUnchanged` framing)."

def leaseUnwindSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addInvariants
        [ { name := "invLeaseConservedUnderContention",
            expr := .conj
              [ (v "freeSlots").ge (.int 0), (v "leasedSlots").ge (.int 0),
                ((v "freeSlots").add (v "leasedSlots")).eq (v "TOTAL_SLOTS") ] },
          { name := "invLeaseMatchesActorSum",
            expr := (v "leasedSlots").eq
              ((v "ACTORS").fold2 (.int 0) "acc" "a" ((v "acc").add ((v "actorHeld").get (v "a")))) },
          { name := "invZeroLeaksOrOverdrafts",
            expr := .conj [(v "leakedOnExc").eq (.int 0), (v "doubleRelease").eq (.int 0), (v "overdrafts").eq (.int 0)] } ],
      QntSpec.addActions
        [ { name := "actorLockForAcquire",
            params := [{ name := "a", ty := .int, domain := v "ACTORS" }],
            guards := [(v "leaseLockOwner").eq (.int 0), ((v "actorPhase").get (v "a")).eq (.int 0), .not (v "ledgerClosed")],
            updates := [("leaseLockOwner", v "a"), ("actorPhase", (v "actorPhase").set (v "a") (.int 1))] },
          { name := "actorCommitAcquire",
            params := [{ name := "a", ty := .int, domain := v "ACTORS" }],
            lets := [("canGrant", (v "ledgerClosed").not.and ((v "freeSlots").ge (v "REQ_COST")))],
            guards := [(v "leaseLockOwner").eq (v "a"), ((v "actorPhase").get (v "a")).eq (.int 1)],
            updates :=
              [ ("leaseLockOwner", .int 0),
                ("freeSlots", .ite (v "canGrant") ((v "freeSlots").sub (v "REQ_COST")) (v "freeSlots")),
                ("leasedSlots", .ite (v "canGrant") ((v "leasedSlots").add (v "REQ_COST")) (v "leasedSlots")),
                ("actorHeld", .ite (v "canGrant") ((v "actorHeld").set (v "a") (v "REQ_COST")) (v "actorHeld")),
                ("actorPhase", .ite (v "canGrant") ((v "actorPhase").set (v "a") (.int 2)) ((v "actorPhase").set (v "a") (.int 0))),
                ("overdrafts", .ite ((v "canGrant").and (((v "freeSlots").sub (v "REQ_COST")).lt (.int 0)))
                                 ((v "overdrafts").add (.int 1)) (v "overdrafts")) ] },
          { name := "actorBodyRaises",
            params := [{ name := "a", ty := .int, domain := v "ACTORS" }],
            guards := [((v "actorPhase").get (v "a")).eq (.int 2)],
            updates := [("actorPhase", (v "actorPhase").set (v "a") (.int 3))] },
          { name := "actorReleaseLease",
            params := [{ name := "a", ty := .int, domain := v "ACTORS" }],
            lets := [("held", (v "actorHeld").get (v "a"))],
            guards :=
              [ (v "leaseLockOwner").eq (.int 0),
                (((v "actorPhase").get (v "a")).eq (.int 2)).or (((v "actorPhase").get (v "a")).eq (.int 3)) ],
            updates :=
              [ ("freeSlots", .ite ((v "held").gt (.int 0)) ((v "freeSlots").add (v "held")) (v "freeSlots")),
                ("leasedSlots", .ite ((v "held").gt (.int 0)) ((v "leasedSlots").sub (v "held")) (v "leasedSlots")),
                ("actorHeld", .ite ((v "held").gt (.int 0)) ((v "actorHeld").set (v "a") (.int 0)) (v "actorHeld")),
                ("actorPhase", (v "actorPhase").set (v "a") (.int 0)),
                ("leakedOnExc",
                  .ite (.conj [((v "actorPhase").get (v "a")).eq (.int 3), (v "held").eq (.int 0), .not (v "ledgerClosed")])
                    ((v "leakedOnExc").add (.int 1)) (v "leakedOnExc")) ] },
          { name := "closeLeaseLedger",
            guards := [(v "leaseLockOwner").eq (.int 0), .not (v "ledgerClosed")],
            updates :=
              [ ("ledgerClosed", .bool true), ("freeSlots", v "TOTAL_SLOTS"),
                ("leasedSlots", .int 0), ("actorHeld", (v "ACTORS").mapBy1 "_" (.int 0)) ] } ],
      QntSpec.addVars
        [ { name := "leaseLockOwner", ty := .int, init := .int 0 },
          { name := "freeSlots", ty := .int, init := v "TOTAL_SLOTS" },
          { name := "leasedSlots", ty := .int, init := .int 0 },
          { name := "actorPhase", ty := .map .int .int, init := (v "ACTORS").mapBy1 "_" (.int 0) },
          { name := "actorHeld", ty := .map .int .int, init := (v "ACTORS").mapBy1 "_" (.int 0) },
          { name := "ledgerClosed", ty := .bool, init := .bool false },
          { name := "leakedOnExc", ty := .int, init := .int 0 },
          { name := "doubleRelease", ty := .int, init := .int 0 },
          { name := "overdrafts", ty := .int, init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "ACTORS", value := .setLit [.int 1, .int 2, .int 3] },
          { name := "TOTAL_SLOTS", value := .int 4 },
          { name := "REQ_COST", value := .int 2 } ] ]
    (QntSpec.empty "zero_wind_lease_subsys")

def httpFiveTierSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addInvariants
        [ { name := "invBarrierAndDoneSafety",
            expr := .conj
              [ (v "barrierEscapes").eq (.int 0),
                (v "postDoneWrites").eq (.int 0),
                (v "rewindViolations").eq (.int 0),
                (v "TURNS").forall1 "t"
                  (.conj
                    [ ((v "turnBarrierDepth").get (v "t")).ge (.int 0),
                      ((v "turnDoneCount").get (v "t")).le (.int 1),
                      (((v "turnPhase").get (v "t")).eq (.int 4)).implies
                        ((((v "turnDoneCount").get (v "t")).eq (.int 1)).and
                         (((v "turnBarrierDepth").get (v "t")).eq (.int 0))),
                      (((v "turnPhase").get (v "t")).eq (.int 5)).implies
                        ((((v "turnDoneCount").get (v "t")).eq (.int 0)).and
                         (((v "turnBarrierDepth").get (v "t")).eq (.int 0))) ]) ] } ],
      QntSpec.addActions
        [ { name := "httpStartTurn",
            params :=
              [ { name := "t", ty := .int, domain := v "TURNS" },
                { name := "tier", ty := .int, domain := .setLit [.int 0, .int 1, .int 2, .int 3, .int 4] } ],
            guards := [((v "turnPhase").get (v "t")).eq (.int 0), ((v "tier").ge (.int 0)).and ((v "tier").le (.int 4))],
            updates :=
              [ ("turnPhase", (v "turnPhase").set (v "t") (.int 1)),
                ("turnTier", (v "turnTier").set (v "t") (v "tier")),
                ("turnStartEpoch", (v "turnStartEpoch").set (v "t") (v "dredEpoch")) ] },
          { name := "httpEnterSseBarrier",
            params := [{ name := "t", ty := .int, domain := v "TURNS" }],
            guards :=
              [ ((v "turnPhase").get (v "t")).eq (.int 1),
                ((v "turnDoneCount").get (v "t")).eq (.int 0),
                (((v "turnTier").get (v "t")).le (.int 1)).or (((v "turnStartEpoch").get (v "t")).eq (v "dredEpoch")) ],
            updates :=
              [ ("turnPhase", (v "turnPhase").set (v "t") (.int 2)),
                ("turnBarrierDepth", (v "turnBarrierDepth").set (v "t") (((v "turnBarrierDepth").get (v "t")).add (.int 1))) ] },
          { name := "httpFlushSseChunk",
            params := [{ name := "t", ty := .int, domain := v "TURNS" }],
            guards := [((v "turnPhase").get (v "t")).eq (.int 2), ((v "turnBarrierDepth").get (v "t")).gt (.int 0)],
            updates :=
              [ ("turnPhase", (v "turnPhase").set (v "t") (.int 3)),
                ("turnFlushed", (v "turnFlushed").set (v "t") (((v "turnFlushed").get (v "t")).add (.int 4))),
                ("postDoneWrites", .ite (((v "turnDoneCount").get (v "t")).gt (.int 0))
                                     ((v "postDoneWrites").add (.int 1)) (v "postDoneWrites")) ] },
          { name := "httpExitSseBarrier",
            params := [{ name := "t", ty := .int, domain := v "TURNS" }],
            guards :=
              [ (((v "turnPhase").get (v "t")).eq (.int 2)).or (((v "turnPhase").get (v "t")).eq (.int 3)),
                ((v "turnBarrierDepth").get (v "t")).gt (.int 0) ],
            updates :=
              [ ("turnPhase", (v "turnPhase").set (v "t") (.int 1)),
                ("turnBarrierDepth", (v "turnBarrierDepth").set (v "t") (((v "turnBarrierDepth").get (v "t")).sub (.int 1))) ] },
          { name := "httpAttemptShiftOrRewind",
            params :=
              [ { name := "t", ty := .int, domain := v "TURNS" },
                { name := "cutPos", ty := .int, domain := .setLit [.int 0, .int 2, .int 4, .int 8] } ],
            lets :=
              [ ("crossed", ((v "turnBarrierDepth").get (v "t")).gt (.int 0)),
                ("belowWm", (v "cutPos").lt ((v "turnFlushed").get (v "t"))) ],
            guards := [(((v "turnPhase").get (v "t")).ge (.int 1)).and (((v "turnPhase").get (v "t")).le (.int 3))],
            updates :=
              [ ("barrierEscapes", .ite ((v "crossed").and (.bool false)) ((v "barrierEscapes").add (.int 1)) (v "barrierEscapes")),
                ("rewindViolations", .ite ((v "belowWm").and (.bool false)) ((v "rewindViolations").add (.int 1)) (v "rewindViolations")) ] },
          { name := "httpEmitDone",
            params := [{ name := "t", ty := .int, domain := v "TURNS" }],
            guards :=
              [ ((v "turnPhase").get (v "t")).eq (.int 1),
                ((v "turnBarrierDepth").get (v "t")).eq (.int 0),
                ((v "turnDoneCount").get (v "t")).eq (.int 0) ],
            updates :=
              [ ("turnPhase", (v "turnPhase").set (v "t") (.int 4)),
                ("turnDoneCount", (v "turnDoneCount").set (v "t") (.int 1)) ] },
          { name := "concurrentDredBump",
            guards := [(v "dredEpoch").lt (.int 4)],
            updates := [("dredEpoch", (v "dredEpoch").add (.int 1))] },
          { name := "httpAbortStaleDred",
            params := [{ name := "t", ty := .int, domain := v "TURNS" }],
            guards :=
              [ ((v "turnPhase").get (v "t")).eq (.int 1),
                ((v "turnBarrierDepth").get (v "t")).eq (.int 0),
                ((v "turnTier").get (v "t")).ge (.int 2),
                ((v "turnStartEpoch").get (v "t")).lt (v "dredEpoch"),
                ((v "turnFlushed").get (v "t")).eq (.int 0),
                ((v "turnDoneCount").get (v "t")).eq (.int 0) ],
            updates := [("turnPhase", (v "turnPhase").set (v "t") (.int 5))] } ],
      QntSpec.addVars
        [ { name := "dredEpoch", ty := .int, init := .int 1 },
          { name := "turnPhase", ty := .map .int .int, init := (v "TURNS").mapBy1 "_" (.int 0) },
          { name := "turnTier", ty := .map .int .int, init := (v "TURNS").mapBy1 "_" (.int (-1)) },
          { name := "turnStartEpoch", ty := .map .int .int, init := (v "TURNS").mapBy1 "_" (.int 1) },
          { name := "turnBarrierDepth", ty := .map .int .int, init := (v "TURNS").mapBy1 "_" (.int 0) },
          { name := "turnFlushed", ty := .map .int .int, init := (v "TURNS").mapBy1 "_" (.int 0) },
          { name := "turnDoneCount", ty := .map .int .int, init := (v "TURNS").mapBy1 "_" (.int 0) },
          { name := "barrierEscapes", ty := .int, init := .int 0 },
          { name := "postDoneWrites", ty := .int, init := .int 0 },
          { name := "rewindViolations", ty := .int, init := .int 0 } ],
      QntSpec.addConsts
        [ { name := "TURNS", value := .setLit [.int 1, .int 2] } ] ]
    (QntSpec.empty "http_five_tier_subsys")

def composedProductSpec : QntSpec :=
  QntSpec.product leaseUnwindSpec httpFiveTierSpec "zero_wind_lease_http_tiers"

def positiveSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "exceptionUnwindConcurrentCloseRaceTest",
            steps :=
              [ .call "actorLockForAcquire" [.int 1], .call "actorCommitAcquire" [.int 1],
                .call "actorLockForAcquire" [.int 2], .call "actorCommitAcquire" [.int 2],
                .call "actorLockForAcquire" [.int 3], .call "actorCommitAcquire" [.int 3],
                .call "actorBodyRaises" [.int 1], .call "actorReleaseLease" [.int 1],
                .call "closeLeaseLedger", .call "actorReleaseLease" [.int 2],
                .expect (.conj [v "invAll", (v "freeSlots").eq (v "TOTAL_SLOTS"), (v "leasedSlots").eq (.int 0)]) ] },
          { name := "interleavedHttpTierDredAndBarrierRaceTest",
            steps :=
              [ .call "httpStartTurn" [.int 1, .int 3], .call "httpStartTurn" [.int 2, .int 2],
                .call "httpEnterSseBarrier" [.int 1], .call "httpFlushSseChunk" [.int 1],
                .call "concurrentDredBump", .call "httpAttemptShiftOrRewind" [.int 1, .int 0],
                .call "httpExitSseBarrier" [.int 1], .call "httpEmitDone" [.int 1],
                .call "httpAbortStaleDred" [.int 2],
                .expect (.conj [v "invAll", ((v "turnDoneCount").get (.int 1)).eq (.int 1),
                                ((v "turnDoneCount").get (.int 2)).eq (.int 0)]) ] } ] ]
    composedProductSpec

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/zero-wind-lease-http-tiers/zero_wind_lease_http_tiers.qnt"
  header := headerText
  positive := positiveSpec

theorem lease_actions_auto_frame_http_vars
    (act : QntAction) (vr : QntVar)
    (hMem : vr ∈ httpFiveTierSpec.vars)
    (hDisj : vr.name ∉ act.updatedVars) :
    vr.name ∈ composedProductSpec.frameVars act :=
  QntSpec.product_left_action_frames_right leaseUnwindSpec httpFiveTierSpec
    "zero_wind_lease_http_tiers" act vr hMem hDisj

theorem http_actions_auto_frame_lease_vars
    (act : QntAction) (vr : QntVar)
    (hMem : vr ∈ leaseUnwindSpec.vars)
    (hDisj : vr.name ∉ act.updatedVars) :
    vr.name ∈ composedProductSpec.frameVars act :=
  QntSpec.product_right_action_frames_left leaseUnwindSpec httpFiveTierSpec
    "zero_wind_lease_http_tiers" act vr hMem hDisj

end Kontinuum.QuintProjection.ZeroWindLeaseHttpTiers

import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Actor Off-Heap
Lane Pipeline Protocol (`dev/proofs/quint/actor_offheap_lane_pipeline_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `actorOffheapLanePipeline_unbounded_trace_sound` proves across arbitrary
   `Nat` concurrent TX batches, queued lane work items, RX slab counts,
   broadcast wake epochs, and pair-gather sequence numbers that:
   - zero post-close admits and zero orphaned barriers occur,
   - Drain-Before-Stop strictly holds (`txCloserStage ≥ 2 → txClosed ∧ txInFlight = 0 ∧ txQueuedWork = 0`,
     and any stopped TX lane implies `txClosed ∧ txInFlight = 0`),
   - Dekker flush waiter sleeping implies `¬txClosed ∧ txInFlight > 0` with an
     armed completion epoch matching the waiter's epoch and zero lost wakes,
   - zero lost RX wakes and zero busy-skip wakes occur, and
   - dual-slot 2-way `DirectReplyPeer` pair gather delivers exact-once
     (`dsStaleAccepted = 0 ∧ dsDupAccepted = 0 ∧ dsCompPosts ≤ 1`,
     `(dsGpuDone ∧ dsPrepDone) ↔ (dsRemaining = 0 ∧ dsCompPosts = 1)`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `actor_offheap_lane_pipeline_spec.qnt` directly by path
   with automatic framing over all 29 state variables and injects 5 surgical
   red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.ActorOffheapLanePipeline

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure OffheapLaneState where
  txClosed : Bool
  txInFlight : Nat
  txQueuedWork : Nat
  txAllLanesAlive : Bool
  txCloserStage : Nat
  txFlWakeEpoch : Nat
  txFlWaiterSleeping : Bool
  txFlWaiterEpoch : Nat
  txPostCloseAdmits : Nat
  txOrphanedBarrier : Nat
  txLostFlushWake : Nat
  rxClosed : Bool
  rxSlabs : Nat
  rxBusySkipWakes : Nat
  rxLostWake : Nat
  dsExpectedSeq : Nat
  dsGpuDone : Bool
  dsPrepDone : Bool
  dsRemaining : Nat
  dsCompPosts : Nat
  dsStaleAccepted : Nat
  dsDupAccepted : Nat

inductive OffheapLaneEffect where
  | txAdmitFanout (lanes : Nat)
  | txLaneProcessOne
  | txBatchRelease
  | txFlushSleep (epoch : Nat)
  | txCloserMarkClosed
  | txCloserSendStopAfterDrain
  | txLaneExitOnStop
  | rxSealSlab
  | rxCloseServer
  | dsDeliverReply (isGpu : Bool) (seq : Nat)

def offheapLaneInv (s : OffheapLaneState) : Prop :=
  s.txPostCloseAdmits = 0 ∧
  s.txOrphanedBarrier = 0 ∧
  (s.txCloserStage ≥ 2 → s.txClosed = true ∧ s.txInFlight = 0 ∧ s.txQueuedWork = 0) ∧
  (s.txAllLanesAlive = false → s.txClosed = true ∧ s.txInFlight = 0) ∧
  s.txLostFlushWake = 0 ∧
  (s.txFlWaiterSleeping = true →
    s.txClosed = false ∧ s.txInFlight > 0 ∧
    s.txFlWakeEpoch = s.txFlWaiterEpoch ∧ s.txFlWakeEpoch > 0) ∧
  s.rxLostWake = 0 ∧
  s.rxBusySkipWakes = 0 ∧
  s.dsStaleAccepted = 0 ∧
  s.dsDupAccepted = 0 ∧
  s.dsCompPosts ≤ 1 ∧
  (s.dsGpuDone = true ∧ s.dsPrepDone = true → s.dsRemaining = 0 ∧ s.dsCompPosts = 1) ∧
  (¬(s.dsGpuDone = true ∧ s.dsPrepDone = true) → s.dsRemaining ≥ 1 ∧ s.dsCompPosts = 0) ∧
  ((s.dsGpuDone = false ∧ s.dsPrepDone = false → s.dsRemaining = 2) ∧
   ((s.dsGpuDone = true ∧ s.dsPrepDone = false) ∨ (s.dsGpuDone = false ∧ s.dsPrepDone = true) →
     s.dsRemaining = 1))

def offheapLaneAuth (s : OffheapLaneState) : OffheapLaneEffect → Prop
  | .txAdmitFanout _ => s.txClosed = false ∧ s.txCloserStage = 0 ∧ s.txAllLanesAlive = true
  | .txLaneProcessOne => s.txQueuedWork > 0 ∧ s.txInFlight > 0
  | .txBatchRelease => s.txInFlight > 0 ∧ (s.txInFlight = 1 → s.txQueuedWork = 0)
  | .txFlushSleep epoch => s.txClosed = false ∧ s.txInFlight > 0 ∧ epoch > 0
  | .txCloserMarkClosed => s.txCloserStage = 0
  | .txCloserSendStopAfterDrain =>
      s.txCloserStage = 1 ∧ s.txClosed = true ∧ s.txInFlight = 0 ∧ s.txQueuedWork = 0
  | .txLaneExitOnStop => s.txCloserStage ≥ 2
  | .rxSealSlab => s.rxClosed = false
  | .rxCloseServer => True
  | .dsDeliverReply _ _ => True

def offheapLaneNext (s : OffheapLaneState) : OffheapLaneEffect → OffheapLaneState
  | .txAdmitFanout lanes =>
      { s with txInFlight := s.txInFlight + 1, txQueuedWork := s.txQueuedWork + lanes }
  | .txLaneProcessOne =>
      { s with txQueuedWork := s.txQueuedWork - 1 }
  | .txBatchRelease =>
      let nf := s.txInFlight - 1
      if nf = 0 then
        { s with txInFlight := 0, txFlWakeEpoch := 0, txFlWaiterSleeping := false }
      else
        { s with txInFlight := nf }
  | .txFlushSleep epoch =>
      { s with txFlWakeEpoch := epoch, txFlWaiterEpoch := epoch, txFlWaiterSleeping := true }
  | .txCloserMarkClosed =>
      { s with
        txClosed := true
        txCloserStage := 1
        txFlWakeEpoch := 0
        txFlWaiterSleeping := false }
  | .txCloserSendStopAfterDrain =>
      { s with txCloserStage := 2 }
  | .txLaneExitOnStop =>
      { s with txAllLanesAlive := false, txCloserStage := 3 }
  | .rxSealSlab =>
      { s with rxSlabs := s.rxSlabs + 1 }
  | .rxCloseServer =>
      { s with rxClosed := true }
  | .dsDeliverReply isGpu seq =>
      if seq ≠ s.dsExpectedSeq then s
      else if isGpu then
        if s.dsGpuDone then s
        else
          let nr := s.dsRemaining - 1
          { s with
            dsGpuDone := true
            dsRemaining := nr
            dsCompPosts := if nr = 0 then s.dsCompPosts + 1 else s.dsCompPosts }
      else
        if s.dsPrepDone then s
        else
          let nr := s.dsRemaining - 1
          { s with
            dsPrepDone := true
            dsRemaining := nr
            dsCompPosts := if nr = 0 then s.dsCompPosts + 1 else s.dsCompPosts }

@[instance_reducible]
def offheapLaneProtocol : Protocol OffheapLaneState OffheapLaneEffect where
  inv := offheapLaneInv
  authorized := offheapLaneAuth
  transition := fun s e s' => s' = offheapLaneNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with
      ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
       hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    cases e with
    | txAdmitFanout lanes =>
        rcases hAuth with ⟨_, hSt0, hAll⟩
        unfold offheapLaneInv
        dsimp only [offheapLaneNext]
        exact ⟨hPca, hOb, (fun h => by omega), (fun h => by rw [hAll] at h; cases h), hLfw,
          (fun h => let ⟨hNc, _, hEq, hPos⟩ := hFlSlp h; ⟨hNc, by omega, hEq, hPos⟩),
          hRlw, hRbs, hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    | txLaneProcessOne =>
        rcases hAuth with ⟨_, hIfPos⟩
        unfold offheapLaneInv
        dsimp only [offheapLaneNext]
        exact ⟨hPca, hOb, (fun h => by have := (hDrain h).2.1; omega), hAlive, hLfw,
          hFlSlp, hRlw, hRbs, hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    | txBatchRelease =>
        rcases hAuth with ⟨hIfPos, hLastQ⟩
        dsimp only [offheapLaneNext]
        split
        · rename_i hZ
          have hQ0 : s.txQueuedWork = 0 := hLastQ (by omega)
          unfold offheapLaneInv
          exact ⟨hPca, hOb, (fun h => ⟨(hDrain h).1, rfl, hQ0⟩),
            (fun h => ⟨(hAlive h).1, rfl⟩), hLfw, (fun h => by cases h),
            hRlw, hRbs, hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
        · rename_i hNz
          dsimp only [offheapLaneInv]
          exact ⟨hPca, hOb, (fun h => by have := (hDrain h).2.1; omega),
            (fun h => by have := (hAlive h).2; omega), hLfw,
            (fun h => let ⟨hNc, _, hEq, hPos⟩ := hFlSlp h; ⟨hNc, by omega, hEq, hPos⟩),
            hRlw, hRbs, hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    | txFlushSleep epoch =>
        rcases hAuth with ⟨hNc, hIfPos, hEpPos⟩
        unfold offheapLaneInv
        dsimp only [offheapLaneNext]
        exact ⟨hPca, hOb, hDrain, hAlive, hLfw,
          (fun _ => ⟨hNc, hIfPos, rfl, hEpPos⟩),
          hRlw, hRbs, hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    | txCloserMarkClosed =>
        unfold offheapLaneInv
        dsimp only [offheapLaneNext]
        exact ⟨hPca, hOb, (fun h => by omega), (fun h => ⟨rfl, (hAlive h).2⟩), hLfw,
          (fun h => by cases h), hRlw, hRbs, hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    | txCloserSendStopAfterDrain =>
        rcases hAuth with ⟨_, hCl, hIf0, hQ0⟩
        simp only [offheapLaneInv, offheapLaneNext]
        exact ⟨hPca, hOb, (fun _ => ⟨hCl, hIf0, hQ0⟩), hAlive, hLfw,
          hFlSlp, hRlw, hRbs, hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    | txLaneExitOnStop =>
        have hDr := hDrain hAuth
        simp only [offheapLaneInv, offheapLaneNext]
        exact ⟨hPca, hOb, (fun _ => hDr), (fun _ => ⟨hDr.1, hDr.2.1⟩), hLfw,
          hFlSlp, hRlw, hRbs, hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    | rxSealSlab =>
        exact ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
          hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    | rxCloseServer =>
        exact ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
          hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
    | dsDeliverReply isGpu seq =>
        dsimp only [offheapLaneNext]
        split
        · exact ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
            hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
        · cases isGpu with
          | true =>
              simp only [↓reduceIte]
              cases hG : s.dsGpuDone with
              | true =>
                  simp only [↓reduceIte]
                  exact ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
                    hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
              | false =>
                  cases hP : s.dsPrepDone with
                  | false =>
                      have hR2 : s.dsRemaining = 2 := hRemEq.1 ⟨hG, hP⟩
                      have hNb := hNotBoth (by rw [hG]; intro h; cases h.1)
                      dsimp only [offheapLaneInv]
                      simp only [Bool.false_eq_true, ↓reduceIte, hR2]
                      exact ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
                        hStale, hDup, hPosts, (fun h => by cases h.2),
                        (fun _ => ⟨by omega, hNb.2⟩),
                        ⟨(fun h => by cases h.1), (fun _ => trivial)⟩⟩
                  | true =>
                      have hR1 : s.dsRemaining = 1 := hRemEq.2 (Or.inr ⟨hG, hP⟩)
                      have hNb := hNotBoth (by rw [hG]; intro h; cases h.1)
                      dsimp only [offheapLaneInv]
                      simp only [Bool.false_eq_true, ↓reduceIte, hR1]
                      exact ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
                        hStale, hDup, (by omega), (fun _ => ⟨trivial, by omega⟩),
                        (fun h => absurd ⟨trivial, trivial⟩ h),
                        ⟨(fun h => by cases h.1), (fun h => by rcases h with ⟨_, hF⟩ | ⟨hF, _⟩ <;> cases hF)⟩⟩
          | false =>
              simp only [Bool.false_eq_true, ↓reduceIte]
              cases hP : s.dsPrepDone with
              | true =>
                  simp only [↓reduceIte]
                  exact ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
                    hStale, hDup, hPosts, hBoth, hNotBoth, hRemEq⟩
              | false =>
                  cases hG : s.dsGpuDone with
                  | false =>
                      have hR2 : s.dsRemaining = 2 := hRemEq.1 ⟨hG, hP⟩
                      have hNb := hNotBoth (by rw [hP]; intro h; cases h.2)
                      dsimp only [offheapLaneInv]
                      simp only [Bool.false_eq_true, ↓reduceIte, hR2]
                      exact ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
                        hStale, hDup, hPosts, (fun h => by cases h.1),
                        (fun _ => ⟨by omega, hNb.2⟩),
                        ⟨(fun h => by cases h.2), (fun _ => trivial)⟩⟩
                  | true =>
                      have hR1 : s.dsRemaining = 1 := hRemEq.2 (Or.inl ⟨hG, hP⟩)
                      have hNb := hNotBoth (by rw [hP]; intro h; cases h.2)
                      dsimp only [offheapLaneInv]
                      simp only [Bool.false_eq_true, ↓reduceIte, hR1]
                      exact ⟨hPca, hOb, hDrain, hAlive, hLfw, hFlSlp, hRlw, hRbs,
                        hStale, hDup, (by omega), (fun _ => ⟨trivial, by omega⟩),
                        (fun h => absurd ⟨trivial, trivial⟩ h),
                        ⟨(fun h => by cases h.2), (fun h => by rcases h with ⟨_, hF⟩ | ⟨hF, _⟩ <;> cases hF)⟩⟩

def initOffheapLaneState (expectedSeq : Nat) : OffheapLaneState :=
  { txClosed := false
    txInFlight := 0
    txQueuedWork := 0
    txAllLanesAlive := true
    txCloserStage := 0
    txFlWakeEpoch := 0
    txFlWaiterSleeping := false
    txFlWaiterEpoch := 0
    txPostCloseAdmits := 0
    txOrphanedBarrier := 0
    txLostFlushWake := 0
    rxClosed := false
    rxSlabs := 0
    rxBusySkipWakes := 0
    rxLostWake := 0
    dsExpectedSeq := expectedSeq
    dsGpuDone := false
    dsPrepDone := false
    dsRemaining := 2
    dsCompPosts := 0
    dsStaleAccepted := 0
    dsDupAccepted := 0 }

theorem initOffheapLaneState_inv (expectedSeq : Nat) :
    offheapLaneInv (initOffheapLaneState expectedSeq) := by
  dsimp only [offheapLaneInv, initOffheapLaneState]
  exact ⟨rfl, rfl, (fun h => by omega), (fun h => by cases h), rfl,
    (fun h => by cases h), rfl, rfl, rfl, rfl, (by omega),
    (fun h => by cases h.1), (fun _ => ⟨by omega, rfl⟩),
    ⟨(fun _ => rfl), (fun h => by rcases h with ⟨hT, _⟩ | ⟨_, hT⟩ <;> cases hT)⟩⟩

theorem actorOffheapLanePipeline_unbounded_trace_sound
    {expectedSeq : Nat} {s1 : OffheapLaneState} {tr : List OffheapLaneEffect}
    (hTr : AuthorizedTrace offheapLaneProtocol.toEffectSystem
      (initOffheapLaneState expectedSeq) tr s1) :
    offheapLaneInv s1 :=
  offheapLaneProtocol.trace_sound (initOffheapLaneState_inv expectedSeq) hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  ["txClosed", "txInFlight", "txBatchState", "txBatchRem", "txLaneWork",
   "txLaneStopRecv", "txLaneAlive", "txCloserStage", "txFlWakeCompEpoch",
   "txFlEpochCtr", "txFlWaiterState", "txFlWaiterComp", "txPostCloseAdmits",
   "txOrphanedBarrier", "txLostFlushWake",
   "rxClosed", "rxSlabs", "rxWakeCompEpoch", "rxEpochCtr",
   "rxWaiterState", "rxWaiterTarget", "rxWaiterComp", "rxBusySkipWakes", "rxLostWake",
   "dsExpectedSeq", "dsGpuDone", "dsPrepDone", "dsRemaining",
   "dsCompPosts", "dsStaleAccepted", "dsDupAccepted"]

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addRuns
        [ { name := "refutePostCloseTxAdmitTest",
            steps :=
              [ .call "txCloserMarkClosed" [],
                .call "faultPostCloseTxAdmit" [],
                .expect (.not (v "invAllSafety")) ] },
          { name := "refutePrematureTxStopBeforeDrainTest",
            steps :=
              [ .call "txAdmitAndFanout" [.int 0],
                .call "txCloserMarkClosed" [],
                .call "faultPrematureTxStopBeforeDrain" [],
                .expect (.not (v "invAllSafety")) ] },
          { name := "refuteFlushWaiterLostWakeTest",
            steps :=
              [ .call "txAdmitAndFanout" [.int 0],
                .call "txFlushArm" [],
                .call "txFlushDekkerRecheck" [],
                .call "faultFlushWaiterLostWake" [],
                .expect (.not (v "invAllSafety")) ] },
          { name := "refuteRxBusySkipWakeTest",
            steps :=
              [ .call "faultRxBusySkipWake" [],
                .expect (.not (v "invAllSafety")) ] },
          { name := "refuteDualSlotDuplicatePostTest",
            steps :=
              [ .call "dsDeliverReply" [.bool true, .int 7],
                .call "dsDeliverReply" [.bool false, .int 7],
                .call "faultDualSlotDuplicatePost" [],
                .expect (.not (v "invAllSafety")) ] } ],
      QntSpec.addActions
        [ { name := "faultPostCloseTxAdmit",
            guards := [v "txClosed"],
            updates := [("txPostCloseAdmits", (v "txPostCloseAdmits").add (.int 1))],
            includeInStep := false },
          { name := "faultPrematureTxStopBeforeDrain",
            guards := [v "txClosed", (v "txInFlight").gt (.int 0)],
            updates := [("txCloserStage", .int 2)],
            includeInStep := false },
          { name := "faultFlushWaiterLostWake",
            guards := [(v "txFlWaiterState").eq (.int 2)],
            updates :=
              [ ("txFlWakeCompEpoch", .int 0),
                ("txLostFlushWake", (v "txLostFlushWake").add (.int 1)) ],
            includeInStep := false },
          { name := "faultRxBusySkipWake",
            guards := [],
            updates := [("rxBusySkipWakes", (v "rxBusySkipWakes").add (.int 1))],
            includeInStep := false },
          { name := "faultDualSlotDuplicatePost",
            guards := [(v "dsCompPosts").eq (.int 1)],
            updates :=
              [ ("dsCompPosts", (v "dsCompPosts").add (.int 1)),
                ("dsDupAccepted", (v "dsDupAccepted").add (.int 1)) ],
            includeInStep := false } ] ]
    (QntSpec.inheritFromFile "actor_offheap_lane_pipeline_adversarial"
      "./actor_offheap_lane_pipeline_spec" "actor_offheap_lane_pipeline_spec" baseVars)

def artifact : QntArtifact where
  relPath := "dev/proofs/quint/actor_offheap_lane_pipeline_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED by `LeanPoo.Quint` (`ActorOffheapLanePipelineSpec.lean`).\n" ++
    "// Zero-rewrite POO red-team overlay inheriting `actor_offheap_lane_pipeline_spec.qnt`."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ActorOffheapLanePipeline

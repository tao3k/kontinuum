import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Actor Data-Plane
Lifecycle Protocol (`dev/proofs/quint/actor_data_plane_lifecycle_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `actorDataPlaneLifecycle_unbounded_trace_sound` proves across arbitrary `Nat`
   concurrent senders, arbitrary `Nat` Treiber slab puts/purges, and arbitrary
   supervisor `maxRestarts : Nat` that:
   - zero use-after-unmap and zero post-close orphan slab accesses occur,
   - unmap/purge and drain-completion posting happen strictly after `dpClosed`
     and `dpActiveOps = 0`, with `dpCloseClaimed ≤ 1`,
   - exact stage slab conservation holds (`stLiveCounter + stReleasedCounter = stTotalPuts`
     and `stLiveCounter = stEntrySlabs + (if stLatePutInFlight then 1 else 0)`),
   - restart window length never exceeds `maxRestarts`, and
   - `DirectReplyPeer` posts at most once with zero caller-mailbox corruption.
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `actor_data_plane_lifecycle_spec.qnt` directly by path
   with automatic framing over all 22 state variables and injects 6 surgical
   red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.ActorDataPlaneLifecycle

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure ActorDataPlaneState where
  dpClosed : Bool
  dpActiveOps : Nat
  dpDrainPosted : Bool
  dpCloseClaimed : Nat
  dpUnmapped : Bool
  dpUseAfterUnmap : Nat
  dpPostCloseOrphan : Nat
  stEntryPresent : Bool
  stEntryClosed : Bool
  stEntrySlabs : Nat
  stLiveCounter : Nat
  stReleasedCounter : Nat
  stTotalPuts : Nat
  stLatePutInFlight : Bool
  maxRestarts : Nat
  supWindowLen : Nat
  supEscalated : Bool
  supRestartCount : Nat
  drpSent : Bool
  drpPostedCount : Nat
  drpCallerMailboxCorrupted : Nat

inductive ActorDataPlaneEffect where
  | dpEnter
  | dpExit
  | dpBeginClose
  | dpCompleteUnmap
  | stBeginPut
  | stFinishPutCas
  | stStealOrPurge
  | supCasFault
  | supAdvanceWindowExpire
  | drpSendAndReply

def dataPlaneInv (s : ActorDataPlaneState) : Prop :=
  s.dpUseAfterUnmap = 0 ∧
  s.dpPostCloseOrphan = 0 ∧
  s.dpCloseClaimed ≤ 1 ∧
  (s.dpUnmapped = true → s.dpClosed = true ∧ s.dpActiveOps = 0) ∧
  (s.dpDrainPosted = true → s.dpClosed = true ∧ s.dpActiveOps = 0) ∧
  (s.dpClosed = true → s.dpCloseClaimed = 1) ∧
  (s.dpClosed = false → s.dpCloseClaimed = 0) ∧
  s.stLiveCounter + s.stReleasedCounter = s.stTotalPuts ∧
  s.stLiveCounter = s.stEntrySlabs + (if s.stLatePutInFlight then 1 else 0) ∧
  s.supWindowLen ≤ s.maxRestarts ∧
  s.drpPostedCount ≤ 1 ∧
  s.drpCallerMailboxCorrupted = 0

def dataPlaneAuth (s : ActorDataPlaneState) : ActorDataPlaneEffect → Prop
  | .dpEnter => True
  | .dpExit => s.dpActiveOps > 0
  | .dpBeginClose => True
  | .dpCompleteUnmap => s.dpClosed = true ∧ s.dpDrainPosted = true ∧ s.dpUnmapped = false
  | .stBeginPut => s.stLatePutInFlight = false
  | .stFinishPutCas => s.stLatePutInFlight = true
  | .stStealOrPurge => s.stEntryPresent = true ∧ s.stEntryClosed = false
  | .supCasFault => True
  | .supAdvanceWindowExpire => True
  | .drpSendAndReply => True

def dataPlaneNext (s : ActorDataPlaneState) :
    ActorDataPlaneEffect → ActorDataPlaneState
  | .dpEnter =>
      if s.dpClosed then s
      else { s with dpActiveOps := s.dpActiveOps + 1 }
  | .dpExit =>
      let nextAct := s.dpActiveOps - 1
      { s with
          dpActiveOps := nextAct
          dpDrainPosted := if s.dpClosed && nextAct == 0 then true else s.dpDrainPosted }
  | .dpBeginClose =>
      if s.dpClosed then s
      else
        { s with
            dpClosed := true
            dpCloseClaimed := s.dpCloseClaimed + 1
            dpDrainPosted := if s.dpActiveOps == 0 then true else s.dpDrainPosted }
  | .dpCompleteUnmap =>
      { s with dpUnmapped := true }
  | .stBeginPut =>
      { s with
          stEntryPresent := true
          stEntryClosed := if s.stEntryPresent then s.stEntryClosed else false
          stLiveCounter := s.stLiveCounter + 1
          stTotalPuts := s.stTotalPuts + 1
          stLatePutInFlight := true }
  | .stFinishPutCas =>
      if s.stEntryClosed then
        { s with
            stLiveCounter := s.stLiveCounter - 1
            stReleasedCounter := s.stReleasedCounter + 1
            stLatePutInFlight := false }
      else
        { s with
            stEntrySlabs := s.stEntrySlabs + 1
            stLatePutInFlight := false }
  | .stStealOrPurge =>
      { s with
          stEntryClosed := true
          stEntryPresent := false
          stEntrySlabs := 0
          stLiveCounter := s.stLiveCounter - s.stEntrySlabs
          stReleasedCounter := s.stReleasedCounter + s.stEntrySlabs }
  | .supCasFault =>
      if s.supEscalated then s
      else if s.supWindowLen < s.maxRestarts then
        { s with
            supWindowLen := s.supWindowLen + 1
            supRestartCount := s.supRestartCount + 1 }
      else
        { s with supEscalated := true }
  | .supAdvanceWindowExpire =>
      { s with supWindowLen := 0 }
  | .drpSendAndReply =>
      if !s.drpSent then { s with drpSent := true }
      else if s.drpPostedCount == 0 then { s with drpPostedCount := 1 }
      else s

def dataPlaneInitState (maxRestarts : Nat) : ActorDataPlaneState where
  dpClosed := false
  dpActiveOps := 0
  dpDrainPosted := false
  dpCloseClaimed := 0
  dpUnmapped := false
  dpUseAfterUnmap := 0
  dpPostCloseOrphan := 0
  stEntryPresent := false
  stEntryClosed := false
  stEntrySlabs := 0
  stLiveCounter := 0
  stReleasedCounter := 0
  stTotalPuts := 0
  stLatePutInFlight := false
  maxRestarts := maxRestarts
  supWindowLen := 0
  supEscalated := false
  supRestartCount := 0
  drpSent := false
  drpPostedCount := 0
  drpCallerMailboxCorrupted := 0

theorem dataPlaneInit_valid (maxRestarts : Nat) :
    dataPlaneInv (dataPlaneInitState maxRestarts) := by
  refine ⟨rfl, rfl, Nat.zero_le 1, (fun h => by cases h), (fun h => by cases h),
    (fun h => by cases h), fun _ => rfl, rfl, rfl, Nat.zero_le maxRestarts, Nat.zero_le 1, rfl⟩

@[instance_reducible]
def actorDataPlaneLifecycleProtocol :
    Protocol ActorDataPlaneState ActorDataPlaneEffect where
  inv := dataPlaneInv
  authorized := dataPlaneAuth
  transition := fun s e s' => s' = dataPlaneNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
      hCons, hLive, hWin, hDrp, hMbx⟩
    cases e with
    | dpEnter =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        cases hC : s.dpClosed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          have hNotUnmap : s.dpUnmapped = false := by
            cases hU : s.dpUnmapped
            · rfl
            · have := (hUnmap hU).1; rw [hC] at this; cases this
          have hNotDrain : s.dpDrainPosted = false := by
            cases hD : s.dpDrainPosted
            · rfl
            · have := (hDrain hD).1; rw [hC] at this; cases this
          exact ⟨hUau, hOrph, hClaim, by simp [hNotUnmap], by simp [hNotDrain],
            False.elim, fun _ => hCl0 hC, hCons, hLive, hWin, hDrp, hMbx⟩
        · simp only [↓reduceIte]
          exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0, hCons, hLive, hWin, hDrp, hMbx⟩
    | dpExit =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        dsimp only [dataPlaneAuth] at hAuth
        have hNotUnmap : s.dpUnmapped = false := by
          cases hU : s.dpUnmapped
          · rfl
          · have := (hUnmap hU).2; omega
        have hNotDrain : s.dpDrainPosted = false := by
          cases hD : s.dpDrainPosted
          · rfl
          · have := (hDrain hD).2; omega
        refine ⟨hUau, hOrph, hClaim, by simp [hNotUnmap], ?_, hCl1, hCl0,
          hCons, hLive, hWin, hDrp, hMbx⟩
        intro hPost
        by_cases hTrig : (s.dpClosed && (s.dpActiveOps - 1 == 0)) = true
        · simp only [Bool.and_eq_true, beq_iff_eq] at hTrig
          exact hTrig
        · simp [hTrig, hNotDrain] at hPost
    | dpBeginClose =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        cases hC : s.dpClosed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          have hClaim0 : s.dpCloseClaimed = 0 := hCl0 hC
          have hNotUnmap : s.dpUnmapped = false := by
            cases hU : s.dpUnmapped
            · rfl
            · have := (hUnmap hU).1; rw [hC] at this; cases this
          have hNotDrain : s.dpDrainPosted = false := by
            cases hD : s.dpDrainPosted
            · rfl
            · have := (hDrain hD).1; rw [hC] at this; cases this
          refine ⟨hUau, hOrph, (by omega), (by simp [hNotUnmap]), ?_,
            (fun _ => by omega), (fun h => by cases h), hCons, hLive, hWin, hDrp, hMbx⟩
          intro hD
          by_cases hAct0 : (s.dpActiveOps == 0) = true
          · exact ⟨trivial, beq_iff_eq.mp hAct0⟩
          · simp [hAct0, hNotDrain] at hD
        · simp only [↓reduceIte]
          exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0, hCons, hLive, hWin, hDrp, hMbx⟩
    | dpCompleteUnmap =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        rcases hAuth with ⟨hC, hD, _⟩
        have hDrained := hDrain hD
        exact ⟨hUau, hOrph, hClaim, fun _ => hDrained, hDrain, hCl1, hCl0,
          hCons, hLive, hWin, hDrp, hMbx⟩
    | stBeginPut =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        rw [hAuth] at hLive
        simp only [Bool.false_eq_true, ↓reduceIte] at hLive
        exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
          (by omega), (by simp; omega), hWin, hDrp, hMbx⟩
    | stFinishPutCas =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        rw [hAuth] at hLive
        simp only [↓reduceIte] at hLive
        cases s.stEntryClosed
        · simp only [Bool.false_eq_true, ↓reduceIte]
          exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
            hCons, (by simp; omega), hWin, hDrp, hMbx⟩
        · simp only [↓reduceIte]
          exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
            (by omega), (by simp; omega), hWin, hDrp, hMbx⟩
    | stStealOrPurge =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
          (by cases hL : s.stLatePutInFlight <;> simp [hL] at hLive <;> omega),
          (by cases hL : s.stLatePutInFlight <;> simp [hL] at hLive ⊢ <;> omega),
          hWin, hDrp, hMbx⟩
    | supCasFault =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        cases s.supEscalated
        · simp only [Bool.false_eq_true, ↓reduceIte]
          by_cases hLt : s.supWindowLen < s.maxRestarts
          · simp only [hLt, ↓reduceIte]
            exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
              hCons, hLive, by omega, hDrp, hMbx⟩
          · simp only [hLt, ↓reduceIte]
            exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
              hCons, hLive, hWin, hDrp, hMbx⟩
        · simp only [↓reduceIte]
          exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
            hCons, hLive, hWin, hDrp, hMbx⟩
    | supAdvanceWindowExpire =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
          hCons, hLive, Nat.zero_le s.maxRestarts, hDrp, hMbx⟩
    | drpSendAndReply =>
        dsimp only [dataPlaneNext, dataPlaneInv]
        cases s.drpSent
        · simp only [Bool.not_false, ↓reduceIte]
          exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
            hCons, hLive, hWin, hDrp, hMbx⟩
        · simp only [Bool.not_true, Bool.false_eq_true, ↓reduceIte]
          by_cases h0 : (s.drpPostedCount == 0) = true
          · simp only [h0, ↓reduceIte]
            exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
              hCons, hLive, hWin, Nat.le_refl 1, hMbx⟩
          · simp only [h0, Bool.false_eq_true, ↓reduceIte]
            exact ⟨hUau, hOrph, hClaim, hUnmap, hDrain, hCl1, hCl0,
              hCons, hLive, hWin, hDrp, hMbx⟩

theorem actorDataPlaneLifecycle_unbounded_trace_sound
    {s0 s1 : ActorDataPlaneState} {tr : List ActorDataPlaneEffect}
    (hInit : actorDataPlaneLifecycleProtocol.inv s0)
    (hTr : AuthorizedTrace actorDataPlaneLifecycleProtocol.toEffectSystem s0 tr s1) :
    dataPlaneInv s1 :=
  actorDataPlaneLifecycleProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "dpClosedBit", "dpActiveOps", "dpDrainPosted", "dpCloseClaimed",
    "dpUnmappedOrPurged", "dpUseAfterUnmap", "dpPostCloseOrphan", "dpSenderState",
    "stEntryPresent", "stEntryClosed", "stEntrySlabs", "stLiveCounter",
    "stReleasedCounter", "stTotalPuts", "stLatePutInFlight", "supClock",
    "supWindowLen", "supEscalated", "supRestartCount", "drpSent",
    "drpPostedCount", "drpCallerMailboxCorrupted" ]

private def faultPrematureUnmapWithActiveOps : QntAction :=
  { name := "faultPrematureUnmapWithActiveOps"
    guards := [.gt (v "dpActiveOps") (.int 0)]
    updates := [("dpUnmappedOrPurged", .bool true)]
    includeInStep := false }

private def faultDoubleCloseClaim : QntAction :=
  { name := "faultDoubleCloseClaim"
    guards := [.eq (v "dpCloseClaimed") (.int 1)]
    updates := [("dpCloseClaimed", .int 2)]
    includeInStep := false }

private def faultDrainPostedBeforeZeroOps : QntAction :=
  { name := "faultDrainPostedBeforeZeroOps"
    guards := [.gt (v "dpActiveOps") (.int 0)]
    updates := [("dpDrainPosted", .bool true)]
    includeInStep := false }

private def faultStageLiveCounterLeak : QntAction :=
  { name := "faultStageLiveCounterLeak"
    guards := []
    updates := [("stLiveCounter", .add (v "stLiveCounter") (.int 1))]
    includeInStep := false }

private def faultRestartWindowOverflow : QntAction :=
  { name := "faultRestartWindowOverflow"
    guards := []
    updates := [("supWindowLen", .add (v "MAX_RESTARTS") (.int 1))]
    includeInStep := false }

private def faultDuplicateDirectReplyPost : QntAction :=
  { name := "faultDuplicateDirectReplyPost"
    guards := [.eq (v "drpPostedCount") (.int 1)]
    updates := [("drpPostedCount", .int 2)]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultPrematureUnmapWithActiveOps,
          faultDoubleCloseClaim,
          faultDrainPostedBeforeZeroOps,
          faultStageLiveCounterLeak,
          faultRestartWindowOverflow,
          faultDuplicateDirectReplyPost ],
      QntSpec.addRuns
        [ { name := "actorDataPlaneFullConvergenceTest"
            steps :=
              [ .call "dpEnter" [.int 1],
                .call "dpBeginClose" [],
                .call "dpEnter" [.int 2],
                .call "dpExit" [.int 1],
                .call "dpCompleteUnmapOrPurge" [],
                .call "stGetOrCreateAndBeginPut" [],
                .call "stFinishPutCas" [],
                .call "stGetOrCreateAndBeginPut" [],
                .call "stStealOrPurgeEntry" [],
                .call "stFinishPutCas" [],
                .call "supCasFault" [],
                .call "supCasFault" [],
                .call "supCasFault" [],
                .call "drpSendAndReply" [],
                .call "drpSendAndReply" [],
                .expect (.conj
                  [ v "invAll",
                    v "dpUnmappedOrPurged",
                    .eq (v "stLiveCounter") (.int 0),
                    .eq (v "stReleasedCounter") (.int 2),
                    v "supEscalated",
                    .eq (v "drpPostedCount") (.int 1) ]) ] },
          { name := "faultPrematureUnmapWithActiveOpsRefutedTest"
            steps :=
              [ .call "dpEnter" [.int 1],
                .call "faultPrematureUnmapWithActiveOps" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultDoubleCloseClaimRefutedTest"
            steps :=
              [ .call "dpBeginClose" [],
                .call "faultDoubleCloseClaim" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultDrainPostedBeforeZeroOpsRefutedTest"
            steps :=
              [ .call "dpEnter" [.int 1],
                .call "dpBeginClose" [],
                .call "faultDrainPostedBeforeZeroOps" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultStageLiveCounterLeakRefutedTest"
            steps :=
              [ .call "stGetOrCreateAndBeginPut" [],
                .call "stFinishPutCas" [],
                .call "faultStageLiveCounterLeak" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultRestartWindowOverflowRefutedTest"
            steps :=
              [ .call "faultRestartWindowOverflow" [],
                .expect (.not (v "invAll")) ] },
          { name := "faultDuplicateDirectReplyPostRefutedTest"
            steps :=
              [ .call "drpSendAndReply" [],
                .call "drpSendAndReply" [],
                .call "faultDuplicateDirectReplyPost" [],
                .expect (.not (v "invAll")) ] } ] ]
    (QntSpec.inheritFromFile
      "actor_data_plane_lifecycle_adversarial"
      "./actor_data_plane_lifecycle_spec"
      "actor_data_plane_lifecycle_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/actor_data_plane_lifecycle_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorDataPlaneLifecycleSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Actor Data-Plane Lifecycle."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ActorDataPlaneLifecycle

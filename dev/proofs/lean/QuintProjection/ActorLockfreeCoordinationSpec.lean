import LeanPoo.Quint.Spec
import LeanPoo.Quint.Emit
import LeanPoo.Quint.Loader
import LeanPoo.Proof.Protocol

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Two-Layer `LeanPoo.Quint` Dual Proof & Red-Team Overlay for the Lock-Free
Multi-Actor Coordination Protocol
(`dev/proofs/quint/actor_lockfree_coordination_spec.qnt`).

1. **Unbounded `LeanPoo.Proof.Protocol` Safety Theorem**:
   `actorLockfreeCoordination_unbounded_trace_sound` proves across arbitrary
   `Nat` actor IDs, page addresses, CDCL clause tags, and epochs that:
   - zero double-unmap occurs (`∀ addr, closeCount addr ≤ 1`) and a mapped page
     never simultaneously holds a popped unclosed ownership token,
   - once-program installation publishes a single sticky winner observed by all
     actors (`onceObserved a = 0 ∨ onceObserved a = onceProg`),
   - every committed CDCL clause tag is permanently retained (`cdclCommitted ⊆ cdclStore`),
   - monotonic race-epoch CAS never regresses (`epochMaxObserved ≤ raceEpoch`),
   - turn abort-reason latch is strictly first-writer-wins (`turnAbortReason = firstLatchedReason`),
   - `DirectReplyPeer` resolves at most once (`directReplyPosts ≤ 1` and
     `directReplyState = 0 ↔ directReplyPosts = 0`).
2. **Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension**:
   Inherits unmodified `actor_lockfree_coordination_spec.qnt` directly by path
   with automatic framing over all 23 state variables and injects 6 surgical
   red-team fault actions as refutation runs.
-/

namespace Kontinuum.QuintProjection.ActorLockfreeCoordination

open LeanPoo.Quint
open LeanPoo.Proof
open LeanPoo.Functional.Transformation

private abbrev v (s : String) : QntExpr := .var s

/-! ## 1. Unbounded `LeanPoo.Proof.Protocol` Safety Proof -/

structure ActorLockfreeState where
  mapped : Nat → Bool
  poppedHeld : Nat → Bool
  closeCount : Nat → Nat
  onceProg : Nat
  onceObserved : Nat → Nat
  cdclStore : Nat → Bool
  cdclCommitted : Nat → Bool
  raceEpoch : Nat
  epochMaxObserved : Nat
  turnAbortReason : Nat
  firstLatchedReason : Nat
  directReplyState : Nat
  directReplyPosts : Nat

inductive ActorLockfreeEffect where
  | allocPage (addr : Nat)
  | popPage (addr : Nat)
  | closeArena (addr : Nat)
  | raceOnceInstall (actor : Nat)
  | commitCdclLearn (tag : Nat)
  | commitEpochCas (cand : Nat)
  | raceTurnAbortReason (reason : Nat)
  | raceDirectReply (isTimeout : Bool)

def coordInv (s : ActorLockfreeState) : Prop :=
  (∀ addr, s.closeCount addr ≤ 1) ∧
  (∀ addr, s.mapped addr = true → s.poppedHeld addr = false) ∧
  (∀ addr, s.poppedHeld addr = true → s.closeCount addr = 0) ∧
  (∀ a, s.onceObserved a = 0 ∨ s.onceObserved a = s.onceProg) ∧
  (∀ tag, s.cdclCommitted tag = true → s.cdclStore tag = true) ∧
  s.epochMaxObserved ≤ s.raceEpoch ∧
  s.turnAbortReason = s.firstLatchedReason ∧
  s.directReplyPosts ≤ 1 ∧
  (s.directReplyState = 0 → s.directReplyPosts = 0) ∧
  (s.directReplyState ≠ 0 → s.directReplyPosts = 1)

def coordAuth (s : ActorLockfreeState) : ActorLockfreeEffect → Prop
  | .allocPage addr => s.mapped addr = false ∧ s.poppedHeld addr = false
  | .popPage addr => s.mapped addr = true ∧ s.poppedHeld addr = false ∧ s.closeCount addr = 0
  | .closeArena addr => s.poppedHeld addr = true
  | .raceOnceInstall _ => True
  | .commitCdclLearn _ => True
  | .commitEpochCas _ => True
  | .raceTurnAbortReason reason => reason > 0
  | .raceDirectReply _ => True

def coordNext (s : ActorLockfreeState) : ActorLockfreeEffect → ActorLockfreeState
  | .allocPage addr =>
      { s with
          mapped := fun x => if x == addr then true else s.mapped x
          closeCount := fun x => if x == addr then 0 else s.closeCount x }
  | .popPage addr =>
      { s with
          mapped := fun x => if x == addr then false else s.mapped x
          poppedHeld := fun x => if x == addr then true else s.poppedHeld x }
  | .closeArena addr =>
      { s with
          poppedHeld := fun x => if x == addr then false else s.poppedHeld x
          closeCount := fun x => if x == addr then s.closeCount x + 1 else s.closeCount x }
  | .raceOnceInstall actor =>
      let winner := if s.onceProg == 0 then actor + 1 else s.onceProg
      { s with
          onceProg := winner
          onceObserved := fun a => if a == actor then winner else s.onceObserved a }
  | .commitCdclLearn tag =>
      { s with
          cdclStore := fun t => if t == tag then true else s.cdclStore t
          cdclCommitted := fun t => if t == tag then true else s.cdclCommitted t }
  | .commitEpochCas cand =>
      let nextEp := if cand > s.raceEpoch then cand else s.raceEpoch
      { s with
          raceEpoch := nextEp
          epochMaxObserved := max s.epochMaxObserved nextEp }
  | .raceTurnAbortReason reason =>
      let nextR := if s.turnAbortReason == 0 then reason else s.turnAbortReason
      { s with
          turnAbortReason := nextR
          firstLatchedReason := if s.firstLatchedReason == 0 then nextR else s.firstLatchedReason }
  | .raceDirectReply isTimeout =>
      if s.directReplyState == 0 then
        { s with
            directReplyState := if isTimeout then 2 else 1
            directReplyPosts := s.directReplyPosts + 1 }
      else s

def coordInitState : ActorLockfreeState where
  mapped := fun _ => false
  poppedHeld := fun _ => false
  closeCount := fun _ => 0
  onceProg := 0
  onceObserved := fun _ => 0
  cdclStore := fun _ => false
  cdclCommitted := fun _ => false
  raceEpoch := 0
  epochMaxObserved := 0
  turnAbortReason := 0
  firstLatchedReason := 0
  directReplyState := 0
  directReplyPosts := 0

theorem coordInit_valid : coordInv coordInitState := by
  refine ⟨fun _ => Nat.zero_le 1, (fun _ h => by cases h), (fun _ h => by cases h),
    fun _ => Or.inl rfl, (fun _ h => by cases h), Nat.le_refl 0, rfl, Nat.zero_le 1,
    fun _ => rfl, fun h => False.elim (h rfl)⟩

@[instance_reducible]
def actorLockfreeCoordinationProtocol :
    Protocol ActorLockfreeState ActorLockfreeEffect where
  inv := coordInv
  authorized := coordAuth
  transition := fun s e s' => s' = coordNext s e
  step_sound := by
    intro s e s' hInv hAuth hStep
    subst hStep
    rcases hInv with ⟨hClose, hMapPop, hPopZero, hOnce, hCdcl, hEp, hLatch, hPosts, hZero, hNonZero⟩
    cases e with
    | allocPage addr =>
        dsimp only [coordNext, coordInv]
        rcases hAuth with ⟨_, hPopFalse⟩
        refine ⟨fun x => ?_, fun x hx => ?_, fun x hx => ?_, hOnce, hCdcl, hEp, hLatch,
          hPosts, hZero, hNonZero⟩
        · by_cases hEq : x == addr
          · simp [hEq]
          · simp [hEq, hClose x]
        · by_cases hEq : x == addr
          · have hxa : x = addr := eq_of_beq hEq
            subst hxa; exact hPopFalse
          · simp [hEq] at hx; exact hMapPop x hx
        · by_cases hEq : x == addr
          · simp [hEq]
          · simp [hEq, hPopZero x hx]
    | popPage addr =>
        dsimp only [coordNext, coordInv]
        rcases hAuth with ⟨_, _, hC0⟩
        refine ⟨hClose, fun x hx => ?_, fun x hx => ?_, hOnce, hCdcl, hEp, hLatch,
          hPosts, hZero, hNonZero⟩
        · by_cases hEq : x == addr
          · simp [hEq] at hx
          · simp [hEq] at hx ⊢; exact hMapPop x hx
        · by_cases hEq : x == addr
          · have hxa : x = addr := eq_of_beq hEq
            subst hxa; exact hC0
          · simp [hEq] at hx; exact hPopZero x hx
    | closeArena addr =>
        dsimp only [coordNext, coordInv]
        have hC0 : s.closeCount addr = 0 := hPopZero addr hAuth
        refine ⟨fun x => ?_, fun x hx => ?_, fun x hx => ?_, hOnce, hCdcl, hEp, hLatch,
          hPosts, hZero, hNonZero⟩
        · by_cases hEq : x == addr
          · have hxa : x = addr := eq_of_beq hEq
            subst hxa; simp [hC0]
          · simp [hEq, hClose x]
        · by_cases hEq : x == addr
          · simp [hEq]
          · simp [hEq, hMapPop x hx]
        · by_cases hEq : x == addr
          · simp [hEq] at hx
          · simp [hEq] at hx ⊢; exact hPopZero x hx
    | raceOnceInstall actor =>
        dsimp only [coordNext, coordInv]
        refine ⟨hClose, hMapPop, hPopZero, fun a => ?_, hCdcl, hEp, hLatch,
          hPosts, hZero, hNonZero⟩
        by_cases hEq : a == actor
        · simp [hEq]
        · simp only [hEq]
          cases hP : s.onceProg with
          | zero =>
              have hObs := hOnce a
              rw [hP] at hObs
              rcases hObs with h0 | h0 <;> exact Or.inl h0
          | succ k =>
              have hObs := hOnce a
              rw [hP] at hObs
              simpa [hP] using hObs
    | commitCdclLearn tag =>
        dsimp only [coordNext, coordInv]
        refine ⟨hClose, hMapPop, hPopZero, hOnce, fun t ht => ?_, hEp, hLatch,
          hPosts, hZero, hNonZero⟩
        by_cases hEq : t == tag
        · simp [hEq]
        · simp [hEq] at ht ⊢; exact hCdcl t ht
    | commitEpochCas cand =>
        dsimp only [coordNext, coordInv]
        refine ⟨hClose, hMapPop, hPopZero, hOnce, hCdcl, ?_, hLatch, hPosts, hZero, hNonZero⟩
        by_cases hGt : cand > s.raceEpoch
        · simp [hGt]; omega
        · simp [hGt]; omega
    | raceTurnAbortReason reason =>
        dsimp only [coordNext, coordInv]
        refine ⟨hClose, hMapPop, hPopZero, hOnce, hCdcl, hEp, ?_, hPosts, hZero, hNonZero⟩
        rw [hLatch]
        cases s.firstLatchedReason <;> simp
    | raceDirectReply isTimeout =>
        dsimp only [coordNext, coordInv]
        by_cases h0 : s.directReplyState = 0
        · have hP0 := hZero h0
          have hBeq : (s.directReplyState == 0) = true := beq_iff_eq.mpr h0
          simp only [hBeq, ↓reduceIte, hP0]
          cases isTimeout <;>
            exact ⟨hClose, hMapPop, hPopZero, hOnce, hCdcl, hEp, hLatch,
              Nat.le_refl 1, (fun h => by cases h), fun _ => trivial⟩
        · have hBeq : (s.directReplyState == 0) = false := beq_false_of_ne h0
          simp only [hBeq, Bool.false_eq_true, ↓reduceIte]
          exact ⟨hClose, hMapPop, hPopZero, hOnce, hCdcl, hEp, hLatch, hPosts, hZero, hNonZero⟩

theorem actorLockfreeCoordination_unbounded_trace_sound
    {s0 s1 : ActorLockfreeState} {tr : List ActorLockfreeEffect}
    (hInit : actorLockfreeCoordinationProtocol.inv s0)
    (hTr : AuthorizedTrace actorLockfreeCoordinationProtocol.toEffectSystem s0 tr s1) :
    coordInv s1 :=
  actorLockfreeCoordinationProtocol.trace_sound hInit hTr

/-! ## 2. Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension -/

private def baseVars : List String :=
  [ "pageDir", "pageVersion", "freeTarget", "freeSnapVer", "freePopped",
    "arenaCloseCount", "arenaAllocGen", "onceProg", "onceObserved",
    "cdclStore", "cdclVer", "cdclSnapVer", "cdclPendingTag", "cdclCommitted",
    "raceEpoch", "epochMaxObserved", "epochSnap", "activeCoalescers",
    "abortedCoalescers", "turnAbortReason", "firstLatchedReason",
    "directReplyState", "directReplyPosts" ]

private def faultDoubleArenaClose : QntAction :=
  { name := "faultDoubleArenaClose"
    guards := [.eq (.get (v "arenaCloseCount") (.int 1)) (.int 1)]
    updates := [("arenaCloseCount", QntExpr.set (v "arenaCloseCount") (.int 1) (.int 2))]
    includeInStep := false }

private def faultOnceWinnerOverwrite : QntAction :=
  { name := "faultOnceWinnerOverwrite"
    guards := [.ne (v "onceProg") (.int 0)]
    updates := [("onceProg", .add (v "onceProg") (.int 1))]
    includeInStep := false }

private def faultCdclLostCommittedClause : QntAction :=
  { name := "faultCdclLostCommittedClause"
    guards := [.inSet (.int 10) (v "cdclCommitted")]
    updates := [("cdclStore", .exclude (v "cdclStore") (.setLit [.int 10]))]
    includeInStep := false }

private def faultRaceEpochRegression : QntAction :=
  { name := "faultRaceEpochRegression"
    guards := [.gt (v "epochMaxObserved") (.int 0)]
    updates := [("raceEpoch", .sub (v "epochMaxObserved") (.int 1))]
    includeInStep := false }

private def faultTurnAbortReasonOverwrite : QntAction :=
  { name := "faultTurnAbortReasonOverwrite"
    guards := [.ne (v "firstLatchedReason") (.int 0)]
    updates := [("turnAbortReason", .add (v "firstLatchedReason") (.int 1))]
    includeInStep := false }

private def faultDoubleDirectReplyPost : QntAction :=
  { name := "faultDoubleDirectReplyPost"
    guards := [.eq (v "directReplyPosts") (.int 1)]
    updates := [("directReplyPosts", .int 2)]
    includeInStep := false }

def adversarialSpec : QntSpec :=
  QntSpec.stack
    [ QntSpec.addActions
        [ faultDoubleArenaClose,
          faultOnceWinnerOverwrite,
          faultCdclLostCommittedClause,
          faultRaceEpochRegression,
          faultTurnAbortReasonOverwrite,
          faultDoubleDirectReplyPost ],
      QntSpec.addRuns
        [ { name := "actorLockfreeFullConvergenceTest"
            steps :=
              [ .call "allocPage" [.int 1],
                .call "beginFreeRead" [.int 0, .int 1],
                .call "beginFreeRead" [.int 1, .int 1],
                .call "attemptFreeCasPop" [.int 0],
                .call "attemptFreeCasPop" [.int 1],
                .call "completeArenaClose" [.int 0],
                .call "raceOnceInstall" [.int 2],
                .call "raceOnceInstall" [.int 0],
                .call "beginCdclLearn" [.int 0, .int 10],
                .call "commitCdclLearn" [.int 0],
                .call "beginEpochCas" [.int 0],
                .call "commitEpochCas" [.int 0, .int 4],
                .call "raceTurnAbortReason" [.int 2],
                .call "raceTurnAbortReason" [.int 1],
                .call "raceDirectReply" [.bool false],
                .call "raceDirectReply" [.bool true],
                .expect (.conj
                  [ v "inv_all",
                    .eq (.get (v "arenaCloseCount") (.int 1)) (.int 1),
                    .eq (v "onceProg") (.int 3),
                    .eq (v "raceEpoch") (.int 4),
                    .eq (v "turnAbortReason") (.int 2),
                    .eq (v "directReplyPosts") (.int 1) ]) ] },
          { name := "faultDoubleArenaCloseRefutedTest"
            steps :=
              [ .call "allocPage" [.int 1],
                .call "beginFreeRead" [.int 0, .int 1],
                .call "attemptFreeCasPop" [.int 0],
                .call "completeArenaClose" [.int 0],
                .call "faultDoubleArenaClose" [],
                .expect (.not (v "inv_all")) ] },
          { name := "faultOnceWinnerOverwriteRefutedTest"
            steps :=
              [ .call "raceOnceInstall" [.int 1],
                .call "faultOnceWinnerOverwrite" [],
                .expect (.not (v "inv_all")) ] },
          { name := "faultCdclLostCommittedClauseRefutedTest"
            steps :=
              [ .call "beginCdclLearn" [.int 0, .int 10],
                .call "commitCdclLearn" [.int 0],
                .call "faultCdclLostCommittedClause" [],
                .expect (.not (v "inv_all")) ] },
          { name := "faultRaceEpochRegressionRefutedTest"
            steps :=
              [ .call "beginEpochCas" [.int 0],
                .call "commitEpochCas" [.int 0, .int 3],
                .call "faultRaceEpochRegression" [],
                .expect (.not (v "inv_all")) ] },
          { name := "faultTurnAbortReasonOverwriteRefutedTest"
            steps :=
              [ .call "raceTurnAbortReason" [.int 2],
                .call "faultTurnAbortReasonOverwrite" [],
                .expect (.not (v "inv_all")) ] },
          { name := "faultDoubleDirectReplyPostRefutedTest"
            steps :=
              [ .call "raceDirectReply" [.bool false],
                .call "faultDoubleDirectReplyPost" [],
                .expect (.not (v "inv_all")) ] } ] ]
    (QntSpec.inheritFromFile
      "actor_lockfree_coordination_adversarial"
      "./actor_lockfree_coordination_spec"
      "actor_lockfree_coordination_spec"
      baseVars)

def adversarialArtifact : QntArtifact where
  relPath := "dev/proofs/quint/actor_lockfree_coordination_adversarial.qnt"
  header :=
    "// SPDX-FileCopyrightText: 2026 tao3k team and Contributors\n" ++
    "// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later\n" ++
    "//\n" ++
    "// GENERATED FROM `dev/proofs/lean/QuintProjection/ActorLockfreeCoordinationSpec.lean`.\n" ++
    "// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Lock-Free Actor Coordination."
  positive := adversarialSpec

end Kontinuum.QuintProjection.ActorLockfreeCoordination

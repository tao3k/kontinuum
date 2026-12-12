/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Namespace: Proofs.Lean.Server.ActorLockFreeCoordination
  Feature:   ActorLockFreeCoordinationProtocol

  Unbounded universal Lean 4 formalization on `tao3k/lean-poo` (`v4.34.0`) for
  lock-free native `:std/actor` coordination and universal `DirectReplyPeer` serving:
    - Section A: Four-tier C3 prototype precedence linearization & SlotSpec.
    - Section B: Typed `RecordDescription` cold-slot framing (`rawCoordinationMutexBudget = 0`,
      `doublePageUnmapBudget = 0`, `duplicateCdclClauseBudget = 0`, `epochRegressionBudget = 0`,
      `maxObservationWindow = 16`, `maxActorProtocolModuleLines <= 650`) and arbitrary-length
      hot-slot `Patch` / `Obligation` invariance.
    - Section C: `SharedCellRefinement` & `ComponentPublication` once-publication closure.
    - Section D: Unbounded monotonic race-epoch CAS lattice conservation over arbitrary streams.
    - Section E: Unbounded linearizable deduplicating CDCL clause-store union conservation.
    - Section F: Unbounded bounded-window observation ring capacity & freshness invariant.
    - Section G: Unbounded at-most-once linearizable page-buffer directory pop invariant.
    - Section H: Unbounded first-writer-wins abort-reason latching & additive turn accumulation.

  Strictly separated from Quint: Lean 4 proves unbounded universal invariants over
  arbitrary streams, clause sets, and directories, while Quint explores bounded
  fine-grained multi-Actor concurrent interleavings in
  `dev/proofs/quint/actor_lockfree_coordination_spec.qnt`.
-/

import LeanPoo.Prototype.SlotSpec
import LeanPoo.Prototype.C3
import LeanPoo.Prototype.RecordDescription
import LeanPoo.Prototype.SharedCellRefinement
import LeanPoo.Proof.Patch
import LeanPoo.Proof.Invalidation
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.ActorLockFreeCoordinationProtocol

open LeanPoo.Prototype
open LeanPoo.Prototype.Recursive.Shared
open LeanPoo.Proof
open LeanPoo.Functional.ComponentPublication

/-! ## Section A: Four-Tier Protocol C3 Precedence & SlotSpec -/

def lockFreeCoordinationHierarchy : List (String × List String) :=
  [ ("base-actor-lockfree-coordination",           [])
  , ("lockfree-page-directory-and-once-cdcl-store",       ["base-actor-lockfree-coordination"])
  , ("lockfree-turn-accumulator-and-coalescer-registry",  ["lockfree-page-directory-and-once-cdcl-store"])
  , ("direct-reply-universal-serving",                    ["lockfree-turn-accumulator-and-coalescer-registry"]) ]

#guard (LeanPoo.Prototype.C3.linearize lockFreeCoordinationHierarchy "direct-reply-universal-serving").toOption ==
  some [ "direct-reply-universal-serving"
       , "lockfree-turn-accumulator-and-coalescer-registry"
       , "lockfree-page-directory-and-once-cdcl-store"
       , "base-actor-lockfree-coordination" ]

def optCoordMethod (spec : Option (SlotSpec Self α)) : Method Self α :=
  match spec with
  | none   => Method.identity
  | some s => s.toMethod

def composeCoordProtocol
    (directOpt turnOpt pageOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α) : Method Self α :=
  Method.compose (optCoordMethod directOpt)
    (Method.compose (optCoordMethod turnOpt)
      (Method.compose (optCoordMethod pageOpt) baseSpec.toMethod))

theorem directReplyUniversalServingWins
    (v : α)
    (turnOpt pageOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeCoordProtocol (some (.constant v)) turnOpt pageOpt baseSpec self fallback = v :=
  rfl

theorem turnAccAndCoalescerWinsOverPageDir
    (v : α)
    (pageOpt : Option (SlotSpec Self α))
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeCoordProtocol none (some (.constant v)) pageOpt baseSpec self fallback = v :=
  rfl

theorem pageDirAndCdclWinsOverBase
    (v : α)
    (baseSpec : SlotSpec Self α)
    (self : Self) (fallback : Next α) :
    composeCoordProtocol none none (some (.constant v)) baseSpec self fallback = v :=
  rfl

theorem baseLockFreeCoordinationFallbackHolds
    (v : α)
    (self : Self) (fallback : Next α) :
    composeCoordProtocol none none none (.constant v) self fallback = v :=
  rfl

/-! ## Section B: Typed `RecordDescription` Cold-Slot Framing & Hot `Patch` Stability -/

inductive CoordSlot where
  | rawCoordinationMutexBudget
  | doublePageUnmapBudget
  | duplicateCdclClauseBudget
  | epochRegressionBudget
  | maxObservationWindow
  | maxActorProtocolModuleLines
  | hotDirectReplyCallsSlot
  | hotCasRetriesSlot
  | hotRaceEpochSlot
  | hotCdclClauseCountSlot
  deriving DecidableEq, Repr

def CoordSlot.isCold : CoordSlot → Bool
  | .rawCoordinationMutexBudget  => true
  | .doublePageUnmapBudget       => true
  | .duplicateCdclClauseBudget   => true
  | .epochRegressionBudget       => true
  | .maxObservationWindow        => true
  | .maxActorProtocolModuleLines => true
  | .hotDirectReplyCallsSlot     => false
  | .hotCasRetriesSlot           => false
  | .hotRaceEpochSlot            => false
  | .hotCdclClauseCountSlot      => false

abbrev CoordVal (_ : CoordSlot) := Nat

def zeroCoordBudgetDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun n => decide (n = 0), display := toString }

def exactObsWindowDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun n => decide (n = 16), display := toString }

def coordModuleLineBoundDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun n => decide (n ≤ 650), display := toString }

def unrestrictedCoordNatDesc (nm : String) : Descriptor Nat :=
  { name := nm, accepts := fun _ => true, display := toString }

def coordRecordDesc : RecordDescription CoordSlot CoordVal :=
  { name := "KontinuumActorLockFreeCoordination"
    keys :=
      [ .rawCoordinationMutexBudget, .doublePageUnmapBudget, .duplicateCdclClauseBudget
      , .epochRegressionBudget, .maxObservationWindow, .maxActorProtocolModuleLines
      , .hotDirectReplyCallsSlot, .hotCasRetriesSlot
      , .hotRaceEpochSlot, .hotCdclClauseCountSlot ]
    label := fun
      | .rawCoordinationMutexBudget  => "raw-coordination-mutex-budget"
      | .doublePageUnmapBudget       => "double-page-unmap-budget"
      | .duplicateCdclClauseBudget   => "duplicate-cdcl-clause-budget"
      | .epochRegressionBudget       => "epoch-regression-budget"
      | .maxObservationWindow        => "max-observation-window"
      | .maxActorProtocolModuleLines => "max-actor-protocol-module-lines"
      | .hotDirectReplyCallsSlot     => "hot-direct-reply-calls-slot"
      | .hotCasRetriesSlot           => "hot-cas-retries-slot"
      | .hotRaceEpochSlot            => "hot-race-epoch-slot"
      | .hotCdclClauseCountSlot      => "hot-cdcl-clause-count-slot"
    field := fun
      | .rawCoordinationMutexBudget  => zeroCoordBudgetDesc      "raw-coordination-mutex-zero"
      | .doublePageUnmapBudget       => zeroCoordBudgetDesc      "double-page-unmap-zero"
      | .duplicateCdclClauseBudget   => zeroCoordBudgetDesc      "duplicate-cdcl-clause-zero"
      | .epochRegressionBudget       => zeroCoordBudgetDesc      "epoch-regression-zero"
      | .maxObservationWindow        => exactObsWindowDesc       "max-observation-window-exact"
      | .maxActorProtocolModuleLines => coordModuleLineBoundDesc "max-actor-protocol-module-lines-bound"
      | .hotDirectReplyCallsSlot     => unrestrictedCoordNatDesc "hot-direct-reply-calls-nat"
      | .hotCasRetriesSlot           => unrestrictedCoordNatDesc "hot-cas-retries-nat"
      | .hotRaceEpochSlot            => unrestrictedCoordNatDesc "hot-race-epoch-nat"
      | .hotCdclClauseCountSlot      => unrestrictedCoordNatDesc "hot-cdcl-clause-count-nat" }

theorem hotDirectReplyUpdatePreservesColdSlots
    (rec : Record CoordSlot CoordVal)
    (nextCalls : Nat)
    (hAcc : coordRecordDesc.accepts rec = true)
    (other : CoordSlot)
    (hNe : other ≠ .hotDirectReplyCallsSlot) :
    (coordRecordDesc.set rec .hotDirectReplyCallsSlot nextCalls).map
        coordRecordDesc.accepts = .ok true ∧
    (coordRecordDesc.set rec .hotDirectReplyCallsSlot nextCalls).map
        (fun updated => updated.lookup other) = .ok (rec.lookup other) := by
  have hDecl : coordRecordDesc.keys.any
      (fun candidate => decide (candidate = CoordSlot.hotDirectReplyCallsSlot)) = true := by
    decide
  have hField : (coordRecordDesc.field .hotDirectReplyCallsSlot).accepts nextCalls = true := rfl
  exact ⟨
    RecordDescription.set_preserves_accepts
      coordRecordDesc rec .hotDirectReplyCallsSlot nextCalls hAcc hDecl hField,
    RecordDescription.set_lookup_other
      coordRecordDesc rec .hotDirectReplyCallsSlot other nextCalls hNe hDecl hField
  ⟩

abbrev CoordState := State CoordSlot CoordVal
abbrev CoordPatch := Patch CoordSlot CoordVal

def CoordPatch.noop : CoordPatch where
  apply := fun st k => st k
  touched := []
  frame := by intro _ _ _; rfl
  obligations := []

def foldCoordPatches (ps : List CoordPatch) : CoordPatch :=
  ps.foldl Patch.then CoordPatch.noop

def HotCoordPatch (p : CoordPatch) : Prop :=
  ∀ k ∈ p.touched, k.isCold = false

private theorem foldlHotCoordPatch
    (acc : CoordPatch) (ps : List CoordPatch)
    (hAcc : HotCoordPatch acc)
    (hPs : ∀ p ∈ ps, HotCoordPatch p) :
    HotCoordPatch (ps.foldl Patch.then acc) := by
  induction ps generalizing acc with
  | nil => exact hAcc
  | cons p rest ih =>
      apply ih
      · intro k hk
        simp [Patch.then] at hk
        rcases hk with hInAcc | hInP
        · exact hAcc k hInAcc
        · exact hPs p (by simp) k hInP
      · intro q hq
        exact hPs q (by simp [hq])

theorem arbitraryHotCoordPatchesPreserveAllColdSlots
    (ps : List CoordPatch)
    (hHot : ∀ p ∈ ps, HotCoordPatch p)
    (st : CoordState)
    (slot : CoordSlot)
    (hCold : slot.isCold = true) :
    (foldCoordPatches ps).apply st slot = st slot := by
  have hAllHot : HotCoordPatch (foldCoordPatches ps) :=
    foldlHotCoordPatch CoordPatch.noop ps (fun _ hk => nomatch hk) hHot
  apply (foldCoordPatches ps).frame
  intro hTouched
  have hF := hAllHot slot hTouched
  rw [hCold] at hF
  cases hF

def oblLockFreeCoordinationContract : Obligation CoordSlot CoordVal where
  dependencies :=
    [ .rawCoordinationMutexBudget, .doublePageUnmapBudget
    , .duplicateCdclClauseBudget, .epochRegressionBudget
    , .maxObservationWindow, .maxActorProtocolModuleLines ]
  holds := fun st =>
    st .rawCoordinationMutexBudget = 0 ∧
    st .doublePageUnmapBudget = 0 ∧
    st .duplicateCdclClauseBudget = 0 ∧
    st .epochRegressionBudget = 0 ∧
    st .maxObservationWindow = 16 ∧
    st .maxActorProtocolModuleLines ≤ 650
  stable := by
    intro before after hAgree hHolds
    have hRm := hAgree .rawCoordinationMutexBudget (by simp)
    have hDu := hAgree .doublePageUnmapBudget (by simp)
    have hDc := hAgree .duplicateCdclClauseBudget (by simp)
    have hEr := hAgree .epochRegressionBudget (by simp)
    have hOw := hAgree .maxObservationWindow (by simp)
    have hMl := hAgree .maxActorProtocolModuleLines (by simp)
    rw [← hRm, ← hDu, ← hDc, ← hEr, ← hOw, ← hMl]
    exact hHolds

def hotCoordAtomicStepPatch
    (nextCalls nextRetries nextEpoch nextClauses : Nat) : CoordPatch where
  apply := fun st k => match k with
    | .hotDirectReplyCallsSlot => nextCalls
    | .hotCasRetriesSlot       => nextRetries
    | .hotRaceEpochSlot        => nextEpoch
    | .hotCdclClauseCountSlot  => nextClauses
    | other                    => st other
  touched :=
    [ .hotDirectReplyCallsSlot, .hotCasRetriesSlot
    , .hotRaceEpochSlot, .hotCdclClauseCountSlot ]
  frame := by
    intro st k hNot
    cases k <;> simp at hNot ⊢
  obligations := []

theorem hotCoordStepPreservesCoordinationObligation
    (st : CoordState)
    (nextCalls nextRetries nextEpoch nextClauses : Nat)
    (hHolds : oblLockFreeCoordinationContract.holds st) :
    oblLockFreeCoordinationContract.holds
      ((hotCoordAtomicStepPatch nextCalls nextRetries nextEpoch nextClauses).apply st) := by
  apply oblLockFreeCoordinationContract.stable st
    ((hotCoordAtomicStepPatch nextCalls nextRetries nextEpoch nextClauses).apply st)
  · intro dep hDep
    simp [oblLockFreeCoordinationContract] at hDep
    rcases hDep with rfl | rfl | rfl | rfl | rfl | rfl <;> rfl
  · exact hHolds

/-! ## Section C: `SharedCellRefinement` & `ComponentPublication` Closure -/

theorem sharedAscentOnceProgramSingleBuild
    {Code : Type} (code : Code) (events : List SharedCell.Event)
    (st : CellRefinement.State)
    (htrans : CellRefinement.replay {} events = some st)
    (hready : st.stage = .ready) :
    (CellRefinement.project code st).code = some code ∧ st.builds = 1 :=
  CellRefinement.ready_current code events st htrans hready

theorem sharedAscentOnceProgramWaitFreeHit
    (st : CellRefinement.State) (hready : st.stage = .ready) :
    CellRefinement.step st .forceResult = some { st with reads := st.reads + 1 } :=
  CellRefinement.result_hit_preserves st hready

structure LockFreeCoordCert where
  rawCoordinationMutexCount   : Nat
  doublePageUnmapCount        : Nat
  duplicateCdclClauseCount    : Nat
  epochRegressionCount        : Nat
  maxObservationWindow        : Nat
  maxActorProtocolModuleLines : Nat
  deriving DecidableEq, Repr

def coordCertAdmissible (c : LockFreeCoordCert) : Bool :=
  decide (c.rawCoordinationMutexCount = 0 ∧
          c.doublePageUnmapCount = 0 ∧
          c.duplicateCdclClauseCount = 0 ∧
          c.epochRegressionCount = 0 ∧
          c.maxObservationWindow = 16 ∧
          c.maxActorProtocolModuleLines ≤ 650)

def publishLockFreeCoordOnce
    (currentHead : Option LockFreeCoordCert)
    (cand : LockFreeCoordCert) :
    Result (Option LockFreeCoordCert) :=
  installChecked (none : Option LockFreeCoordCert)
    currentHead (some cand)
    (0 : Nat) (0 : Nat)
    (coordCertAdmissible cand)

theorem coordPublicationRejectsInvalidContract
    (currentHead : Option LockFreeCoordCert)
    (cand : LockFreeCoordCert)
    (hInvalid : coordCertAdmissible cand = false) :
    publishLockFreeCoordOnce currentHead cand = ⟨currentHead, false⟩ := by
  simp [publishLockFreeCoordOnce, installChecked, install, hInvalid]

theorem coordPublicationPermanentOnceValid
    (existing cand : LockFreeCoordCert) :
    publishLockFreeCoordOnce (some existing) cand = ⟨some existing, false⟩ := by
  simp [publishLockFreeCoordOnce, installChecked, install]

/-! ## Section D: Unbounded Monotonic Race-Epoch CAS Lattice -/

def advanceEpoch (cur cand : Nat) : Nat :=
  max cur cand

def advanceEpochStream (init : Nat) (cands : List Nat) : Nat :=
  cands.foldl advanceEpoch init

theorem advanceEpochMonotone (cur cand : Nat) :
    cur ≤ advanceEpoch cur cand :=
  Nat.le_max_left cur cand

theorem advanceEpochCoversCandidate (cur cand : Nat) :
    cand ≤ advanceEpoch cur cand :=
  Nat.le_max_right cur cand

theorem advanceEpochIdempotent (cur cand : Nat) :
    advanceEpoch (advanceEpoch cur cand) cand = advanceEpoch cur cand := by
  simp [advanceEpoch, Nat.max_assoc]

theorem advanceEpochCommutative (cur a b : Nat) :
    advanceEpoch (advanceEpoch cur a) b = advanceEpoch (advanceEpoch cur b) a := by
  simp only [advanceEpoch]
  rw [Nat.max_assoc, Nat.max_comm a b, ← Nat.max_assoc]

theorem advanceEpochStreamMonotone (init : Nat) (cands : List Nat) :
    init ≤ advanceEpochStream init cands := by
  induction cands generalizing init with
  | nil => exact Nat.le_refl init
  | cons c cs ih =>
    exact Nat.le_trans (advanceEpochMonotone init c) (ih (advanceEpoch init c))

theorem advanceEpochStreamCoversAll (init : Nat) (cands : List Nat) :
    ∀ x ∈ cands, x ≤ advanceEpochStream init cands := by
  induction cands generalizing init with
  | nil =>
    intro x hx
    cases hx
  | cons c cs ih =>
    intro x hx
    simp only [List.mem_cons] at hx
    rcases hx with rfl | hmem
    · exact Nat.le_trans (advanceEpochCoversCandidate init x)
                         (advanceEpochStreamMonotone (advanceEpoch init x) cs)
    · exact ih (advanceEpoch init c) x hmem

/-! ## Section E: Unbounded Linearizable Deduplicating CDCL Clause-Store Union -/

def learnOne [DecidableEq α] (s : List α) (tag : α) : List α × Nat :=
  if tag ∈ s then (s, 0) else (tag :: s, 1)

def learnMany [DecidableEq α] (s : List α) (tags : List α) : List α × Nat :=
  tags.foldl
    (fun acc t =>
      let res := learnOne acc.1 t
      (res.1, acc.2 + res.2))
    (s, 0)

theorem learnOnePreservesNodup [DecidableEq α] (s : List α) (tag : α)
    (hnd : s.Nodup) : (learnOne s tag).1.Nodup := by
  unfold learnOne
  split
  · exact hnd
  · rename_i hnot
    exact List.nodup_cons.mpr ⟨hnot, hnd⟩

theorem learnOneSubset [DecidableEq α] (s : List α) (tag x : α)
    (hx : x ∈ s) : x ∈ (learnOne s tag).1 := by
  unfold learnOne
  split
  · exact hx
  · exact List.mem_cons_of_mem tag hx

theorem learnOneContainsTag [DecidableEq α] (s : List α) (tag : α) :
    tag ∈ (learnOne s tag).1 := by
  unfold learnOne
  split
  · assumption
  · exact List.mem_cons_self

theorem learnOneLengthConservation [DecidableEq α] (s : List α) (tag : α) :
    (learnOne s tag).1.length = s.length + (learnOne s tag).2 := by
  unfold learnOne
  split <;> simp

private theorem learnManyAux [DecidableEq α] (tags : List α) (s : List α) (k : Nat)
    (hnd : s.Nodup) :
    let res := tags.foldl (fun acc t => ((learnOne acc.1 t).1, acc.2 + (learnOne acc.1 t).2)) (s, k)
    res.1.Nodup ∧
    (∀ x ∈ s, x ∈ res.1) ∧
    (∀ x ∈ tags, x ∈ res.1) ∧
    res.1.length + k = s.length + res.2 := by
  induction tags generalizing s k with
  | nil =>
    refine ⟨hnd, ?_, ?_, ?_⟩
    · intro x hx; exact hx
    · intro x hx; cases hx
    · simp
  | cons t ts ih =>
    simp only [List.foldl_cons]
    have hnd1 := learnOnePreservesNodup s t hnd
    have hlen1 := learnOneLengthConservation s t
    have hrec := ih (learnOne s t).1 (k + (learnOne s t).2) hnd1
    rcases hrec with ⟨hndFinal, hsub1, htags1, hlenFinal⟩
    refine ⟨hndFinal, ?_, ?_, ?_⟩
    · intro x hx
      exact hsub1 x (learnOneSubset s t x hx)
    · intro x hx
      simp only [List.mem_cons] at hx
      rcases hx with rfl | hmem
      · exact hsub1 x (learnOneContainsTag s x)
      · exact htags1 x hmem
    · omega

theorem learnManySoundAndConserved [DecidableEq α] (s tags : List α)
    (hnd : s.Nodup) :
    (learnMany s tags).1.Nodup ∧
    (∀ x ∈ s, x ∈ (learnMany s tags).1) ∧
    (∀ x ∈ tags, x ∈ (learnMany s tags).1) ∧
    (learnMany s tags).1.length = s.length + (learnMany s tags).2 := by
  have h := learnManyAux tags s 0 hnd
  simpa [learnMany] using h

/-! ## Section F: Unbounded Bounded-Window Observation Ring Capacity & Freshness -/

def pushObservation (cap : Nat) (obs : α) (cur : List α) : List α :=
  (obs :: cur).take cap

theorem pushObservationBounded (cap : Nat) (obs : α) (cur : List α) :
    (pushObservation cap obs cur).length ≤ cap := by
  simp [pushObservation, List.length_take]
  exact Nat.min_le_left cap (cur.length + 1)

theorem pushObservationRetainsNewest (cap : Nat) (obs : α) (cur : List α)
    (hcap : 0 < cap) :
    obs ∈ pushObservation cap obs cur := by
  cases cap with
  | zero => exact False.elim (Nat.lt_irrefl 0 hcap)
  | succ m =>
    simp [pushObservation]

/-! ## Section G: Unbounded At-Most-Once Linearizable Page-Buffer Directory Pop -/

def popPageKey (k : Nat) : List (Nat × Nat) → Option Nat × List (Nat × Nat)
  | [] => (none, [])
  | (addr, sz) :: rest =>
      if addr = k then
        (some sz, rest)
      else
        let (found, tail) := popPageKey k rest
        (found, (addr, sz) :: tail)

theorem popPageKeyKeysSubset (k : Nat) (dir : List (Nat × Nat)) :
    ∀ a ∈ (popPageKey k dir).2.map Prod.fst, a ∈ dir.map Prod.fst := by
  induction dir with
  | nil =>
    intro a ha
    cases ha
  | cons p ps ih =>
    rcases p with ⟨addr, sz⟩
    unfold popPageKey
    split
    · intro a ha
      exact List.mem_cons_of_mem addr ha
    · intro a ha
      simp only [List.map_cons, List.mem_cons] at ha ⊢
      rcases ha with rfl | htail
      · exact Or.inl rfl
      · exact Or.inr (ih a htail)

theorem popPageKeyPreservesDistinctKeysAndRemovesTarget
    (k : Nat) (dir : List (Nat × Nat))
    (hnd : (dir.map Prod.fst).Nodup) :
    ((popPageKey k dir).2.map Prod.fst).Nodup ∧
    k ∉ (popPageKey k dir).2.map Prod.fst := by
  induction dir with
  | nil =>
    simp [popPageKey]
  | cons p ps ih =>
    rcases p with ⟨addr, sz⟩
    simp only [List.map_cons, List.nodup_cons] at hnd
    rcases hnd with ⟨haddrNotIn, hpsNd⟩
    unfold popPageKey
    split
    · rename_i heq
      subst heq
      exact ⟨hpsNd, haddrNotIn⟩
    · rename_i hne
      have hrec := ih hpsNd
      rcases hrec with ⟨htailNd, hkNotInTail⟩
      refine ⟨?_, ?_⟩
      · simp only [List.map_cons, List.nodup_cons]
        refine ⟨?_, htailNd⟩
        intro hmem
        exact haddrNotIn (popPageKeyKeysSubset k ps addr hmem)
      · simp only [List.map_cons, List.mem_cons, not_or]
        exact ⟨Ne.symm hne, hkNotInTail⟩

theorem popPageKeyAbsentReturnsNone (k : Nat) (dir : List (Nat × Nat))
    (habsent : k ∉ dir.map Prod.fst) :
    popPageKey k dir = (none, dir) := by
  induction dir with
  | nil => rfl
  | cons p ps ih =>
    rcases p with ⟨addr, sz⟩
    simp only [List.map_cons, List.mem_cons, not_or] at habsent
    rcases habsent with ⟨hne, hrest⟩
    have hrec := ih hrest
    simp [popPageKey, Ne.symm hne, hrec]

theorem popPageKeyAtMostOnceZeroDoubleUnmap
    (k : Nat) (dir : List (Nat × Nat))
    (hnd : (dir.map Prod.fst).Nodup) :
    (popPageKey k (popPageKey k dir).2).1 = none := by
  have h := popPageKeyPreservesDistinctKeysAndRemovesTarget k dir hnd
  rw [popPageKeyAbsentReturnsNone k (popPageKey k dir).2 h.2]

/-! ## Section H: Unbounded First-Writer-Wins Abort-Reason Latch & Turn Accumulation -/

def latchFirstReason (cur : Option α) (cand : α) : Option α :=
  match cur with
  | none   => some cand
  | some r => some r

theorem latchFirstReasonIrreversible (r cand : α) :
    latchFirstReason (some r) cand = some r := rfl

theorem latchFirstReasonStreamPreservesFirst (r : α) (cands : List α) :
    cands.foldl latchFirstReason (some r) = some r := by
  induction cands with
  | nil => rfl
  | cons _ cs ih => exact ih

theorem turnAccumulatorSumAppend (xs ys : List Nat) :
    (xs ++ ys).sum = xs.sum + ys.sum :=
  List.sum_append

end Kontinuum.ActorLockFreeCoordinationProtocol

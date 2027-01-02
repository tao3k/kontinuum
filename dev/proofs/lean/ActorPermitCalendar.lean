-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts

namespace Kontinuum.ActorPermitCalendar

/-- Each start is a complete, nonpreemptible worker interval that fits the
    issued release, deadline and fixed reservations of one calendar offer. -/
structure Job where
  cost : Nat
  starts : List Nat

def firstFree (ready release cost lo hi : Nat) : Nat :=
  let t := max ready release
  if t+cost ≤ lo ∨ hi ≤ t then t else hi

/-- Specialization used by the executable calendar with one pre-existing
    tokenizer reservation [lo,hi). Every other choice may start later. -/
theorem firstFree_exact (ready release cost lo hi due : Nat) :
    firstFree ready release cost lo hi + cost ≤ due ↔
      ∃ s, ready ≤ s ∧ release ≤ s ∧ (s+cost ≤ lo ∨ hi ≤ s) ∧ s+cost ≤ due := by
  unfold firstFree
  dsimp only
  split <;> rename_i h
  · constructor
    · intro fits; exact ⟨max ready release, by omega, by omega, h, fits⟩
    · rintro ⟨s,hr,hw,_,hd⟩; omega
  · constructor
    · intro fits; exact ⟨hi, by omega, by omega, Or.inr (Nat.le_refl _), fits⟩
    · rintro ⟨s,hr,hw,disj,hd⟩; omega

def byTime (v : Option Nat) (t : Nat) : Prop := ∃ n, v = some n ∧ n ≤ t
instance (v : Option Nat) (t : Nat) : Decidable (byTime v t) := by
  cases v with
  | none => exact isFalse (by simp [byTime])
  | some n => exact decidable_of_iff (n ≤ t) (by simp [byTime])

def best : Option Nat → Option Nat → Option Nat
  | none, b => b
  | a, none => a
  | some a, some b => some (min a b)

theorem best_by (a b : Option Nat) (t : Nat) :
    byTime (best a b) t ↔ byTime a t ∨ byTime b t := by
  cases a <;> cases b <;> simp [best, byTime] <;> omega

def put (v : Option Nat) (j : Job) : Option Nat :=
  j.starts.foldr (fun s b => if byTime v s then best (some (s+j.cost)) b else b) none

theorem put_by (v : Option Nat) (j : Job) (t : Nat) :
    byTime (put v j) t ↔ ∃ s ∈ j.starts, byTime v s ∧ s+j.cost ≤ t := by
  rcases j with ⟨d, starts⟩
  unfold put
  induction starts with
  | nil => simp [byTime]
  | cons x xs ih =>
    have cons_iff : (∃ s ∈ x::xs, byTime v s ∧ s+d ≤ t) ↔
        (byTime v x ∧ x+d ≤ t) ∨ ∃ s ∈ xs, byTime v s ∧ s+d ≤ t := by
      constructor
      · rintro ⟨s,hs,h⟩
        rcases List.mem_cons.mp hs with eq | rest
        · subst s; exact .inl h
        · exact .inr ⟨s,rest,h⟩
      · rintro (h | ⟨s,hs,h⟩)
        · exact ⟨x,by simp,h⟩
        · exact ⟨s,List.mem_cons_of_mem x hs,h⟩
    rw [cons_iff, List.foldr_cons]
    split <;> rename_i h
    · rw [best_by, ih]
      have one : byTime (some (x+d)) t ↔ x+d ≤ t := by simp [byTime]
      rw [one]; simp [h]
    · rw [ih]; simp [h]

/-- Jobs on each actor appear in reverse prefix order. Fits includes
    intentional idle time, arbitrary legal start choices and both actor
    interleavings. Each constructor records an actual last job. -/
inductive Fits : List Job → List Job → Nat → Prop
  | start (t) : Fits [] [] t
  | lastA {a b s t} (j) : Fits a b s → s ∈ j.starts → s+j.cost ≤ t → Fits (j::a) b t
  | lastB {a b s t} (j) : Fits a b s → s ∈ j.starts → s+j.cost ≤ t → Fits a (j::b) t

def earliest : List Job → List Job → Option Nat
  | [], [] => some 0
  | j::a, [] => put (earliest a []) j
  | [], k::b => put (earliest [] b) k
  | j::a, k::b => best (put (earliest a (k::b)) j) (put (earliest (j::a) b) k)
termination_by a b => a.length + b.length

/-- A table cell is sufficient for every possible remaining deadline.
    The executable Quint model fills each cell once, including unreachable
    cells. This specification also covers calendars with no valid starts. -/
theorem admission_exact (a b : List Job) (t : Nat) :
    byTime (earliest a b) t ↔ Fits a b t := by
  induction a, b using earliest.induct generalizing t with
  | case1 => simp [earliest, byTime, Fits.start]
  | case2 j a ih =>
    rw [earliest, put_by]
    constructor
    · rintro ⟨s,hs,hp,ht⟩; exact .lastA j ((ih s).mp hp) hs ht
    · intro h; cases h with
      | lastA _ hp hs ht => exact ⟨_,hs,(ih _).mpr hp,ht⟩
  | case3 k b ih =>
    rw [earliest, put_by]
    constructor
    · rintro ⟨s,hs,hp,ht⟩; exact .lastB k ((ih s).mp hp) hs ht
    · intro h; cases h with
      | lastB _ hp hs ht => exact ⟨_,hs,(ih _).mpr hp,ht⟩
  | case4 j a k b left right =>
    rw [earliest, best_by, put_by, put_by]
    constructor
    · rintro (⟨s,hs,hp,ht⟩ | ⟨s,hs,hp,ht⟩)
      · exact .lastA j ((left s).mp hp) hs ht
      · exact .lastB k ((right s).mp hp) hs ht
    · intro h; cases h with
      | lastA _ hp hs ht => exact Or.inl ⟨_,hs,(left _).mpr hp,ht⟩
      | lastB _ hp hs ht => exact Or.inr ⟨_,hs,(right _).mpr hp,ht⟩

#print axioms admission_exact
#print axioms firstFree_exact

/-- B must occupy precisely [wake,wake+b). If one whole A cannot fit
    before that turn, even its best legal atomic start finishes after B. -/
theorem atomic_peer_bound (wake b early tail start : Nat)
    (long : wake < early+tail)
    (apart : start+early+tail ≤ wake ∨ wake+b ≤ start) :
    wake+b+early+tail ≤ start+early+tail := by omega

/-- Save includes exit and acknowledged release of the worker. Restore
    includes reacquisition and revalidation. B keeps its original interval. -/
theorem range_yield_wins (wake b early tail save restore : Nat) (long : wake < early+tail) :
    (early+save ≤ wake ∧ ∀ start, (start+early+tail ≤ wake ∨ wake+b ≤ start) →
      wake+b+restore+tail < start+early+tail) ↔ early+save ≤ wake ∧ restore < early := by
  constructor
  · rintro ⟨fit,faster⟩
    have atEarliest := faster (wake+b) (Or.inr (Nat.le_refl _))
    exact ⟨fit,by omega⟩
  · rintro ⟨fit,cheap⟩
    refine ⟨fit,fun start apart => ?_⟩
    have lower := atomic_peer_bound wake b early tail start long apart
    omega

#print axioms atomic_peer_bound
#print axioms range_yield_wins

/-! ## Code-Bound Model-Graph Family Catalog & Admissibility Safety
    (`profiles/inference/model-graph-families.ss`) -/

private def familyCatalogAdmitOk (archIdLen : Nat) (protoAdmissible : Bool) : Bool :=
  decide (1 ≤ archIdLen ∧ archIdLen ≤ 128) && protoAdmissible

theorem familyCatalogAdmitFailClosed (archIdLen : Nat) (protoAdmissible : Bool) :
    familyCatalogAdmitOk archIdLen protoAdmissible = true ↔
      ((1 ≤ archIdLen ∧ archIdLen ≤ 128) ∧ protoAdmissible = true) := by
  simp [familyCatalogAdmitOk, Bool.and_eq_true, decide_eq_true_eq]

private def buggyFamilyStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (6, 0, false) => [("registerValidFamily", (6, 1, false))]
  | (6, 1, false) => [("buggy_empty_arch_or_inadmissible_proto", (0, 2, true))]
  | _ => []

private def buggyFamilySys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (6, 0, false))
    [(6, 0, false), (6, 1, false), (0, 2, true)]
    buggyFamilyStep

theorem backwardSearchRefutesFamilyBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyFamilySys [(0, 2, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (6, 0, false)
          , steps := [("registerValidFamily", (6, 1, false)),
                      ("buggy_empty_arch_or_inadmissible_proto", (0, 2, true))] },
          by native_decide, rfl⟩

private def fixedFamilyStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (6, 0, false) => [("registerValidFamily", (6, 1, false))]
  | (6, 1, false) => [("rejectEmptyArchOrInadmissibleProto", (6, 1, false))]
  | _ => []

private def fixedFamilySys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (6, 0, false))
    [(6, 0, false), (6, 1, false), (0, 2, true)]
    fixedFamilyStep

theorem backwardSearchFixedFamilyExhausts :
    (LeanPoo.Verification.backwardSearch fixedFamilySys [(0, 2, true)] 6 32).isRefuted = false :=
  rfl

private def exportedFamilyAttackJson : String :=
  match LeanPoo.Verification.backwardSearch buggyFamilySys [(0, 2, true)] 6 32 with
  | .refuted tr =>
      tr.toJsonString
        (fun s => Lean.Json.mkObj
          [("archIdLen", Lean.Json.num s.1),
           ("registeredCount", Lean.Json.num s.2.1),
           ("unsafeObserved", Lean.Json.bool s.2.2)])
        Lean.Json.str
  | _ => ""

#guard (Lean.Json.parse exportedFamilyAttackJson).isOk == true
#guard (exportedFamilyAttackJson.splitOn "buggy_empty_arch_or_inadmissible_proto").length > 1

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry:  modelGraphFamilyCatalogAndAdmissibilitySafetyEntry
  proves: [firstFree_exact,
           admission_exact,
           atomic_peer_bound,
           range_yield_wins,
           familyCatalogAdmitFailClosed,
           backwardSearchRefutesFamilyBypass,
           backwardSearchFixedFamilyExhausts]

end Kontinuum.ActorPermitCalendar

-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.PeerPrefixRetirement

/-- Observations are ordered, irreversible branch commits. A commit may
    include the selected ID, state version, cut and sink bytes. -/
def common [DecidableEq A] : List A → List A → List A
  | a::as, b::bs => if a = b then a :: common as bs else []
  | _,_ => []

theorem prefix_common [DecidableEq A] (p x y : List A) :
    p <+: common x y ↔ p <+: x ∧ p <+: y := by
  induction x generalizing y p with
  | nil => cases p <;> simp [common]
  | cons a as ih =>
    cases y with
    | nil => cases p <;> simp [common]
    | cons b bs =>
      cases p with
      | nil => simp
      | cons hd tl =>
        by_cases h : a = b
        · subst b; simp [common,List.cons_prefix_cons,ih,and_assoc,and_left_comm]
        · simp [common,h,List.cons_prefix_cons]; grind

/-- At least one completion is reachable. Check the maximal early prefix
    against every completion permitted after the current observation. -/
def justified [DecidableEq A] (one : List A) : List (List A) → List A
  | [] => one
  | x::xs => common x (justified one xs)

theorem earliest_safe [DecidableEq A] (p one : List A) (others : List (List A)) :
    p <+: justified one others ↔ ∀ w ∈ one::others, p <+: w := by
  induction others with
  | nil => simp [justified]
  | cons a as ih =>
    rw [justified,prefix_common,ih]
    simp only [List.mem_cons,forall_eq_or_imp]
    grind

theorem whole_fault_possible [DecidableEq A] (success : List A) :
    justified success [[]] = [] := by simp [justified,common]

/-- Only the root ticket controls the independently admitted B commit.
    Later outcomes include success, missing child, cancel and fault. -/
theorem root_success_settles_peer [DecidableEq A] (result : List A) (suffix : List (List A))
    (independent : ∀ outcome ∈ suffix, outcome = result) :
    justified result suffix = result := by
  have same (xs : List A) : common xs xs = xs := by
    induction xs with
    | nil => rfl
    | cons x xs ih => simp [common,ih]
  induction suffix with
  | nil => rfl
  | cons x xs ih =>
    rw [justified,independent x (by simp),ih (fun y hy => independent y (by simp [hy])),same]

/-- A versioned def-use and effect closure is sound if the complete peer
    observation (including its right to commit) depends only on its reads.
    A suffix execution may change arbitrary state within its write closure. -/
theorem separated_effects {K V A : Type} (reads writes : K → Prop)
    (peer : (K → V) → List A) (root finalState : K → V)
    (closed : ∀ x y, (∀ k, reads k → x k = y k) → peer x = peer y)
    (effect : ∀ k, ¬ writes k → finalState k = root k)
    (disjoint : ∀ k, reads k → ¬ writes k) : peer finalState = peer root := by
  exact closed _ _ (fun k r => effect k (disjoint k r))

/-- A private handoff protects endangered operand cells, with every other
    borrow held through its actual last read. A later writer can supply an
    arbitrary new bit on any unprotected hazard. Concrete ranges, queue
    order, generations and last-use fences establish the hazard set. -/
def observed (saved : K → Bool) (old changed : K → Bool) (k : K) :=
  if saved k then old k else changed k

theorem minimum_saved (reads hazards saved : K → Bool) :
    (∀ old changed : K → Bool, (∀ k, hazards k = false → changed k = old k) →
      ∀ k, reads k = true → observed saved old changed k = old k) ↔
    ∀ k, reads k = true → hazards k = true → saved k = true := by
  constructor
  · intro safe k needed hazard
    have same := safe (fun _ => false) hazards (fun _ h => h) k needed
    cases hs : saved k <;> simp_all [observed]
  · intro covered old changed untouched k needed
    cases h : hazards k
    · simp [observed,untouched k h]
    · simp [observed,covered k needed h]

/-- Uniform queue time from root start. child includes the dependent device
    work; extra is the additional gap after root. host is the peer review,
    flush and preparation through its next submission. tail is the same
    remaining service for the next cut in both routes. -/
def wholeNext (root child host tail : Nat) := root+child+host+tail
def splitNext (setup root child extra host tail : Nat) :=
  setup+root+max (child+extra) host+tail

theorem next_improves (setup root child extra host tail : Nat) :
    splitNext setup root child extra host tail < wholeNext root child host tail ↔
      setup+extra < host ∧ setup < child := by
  simp [splitNext,wholeNext]; omega

theorem overlap_limit (setup root child host tail : Nat) :
    splitNext setup root child 0 host tail + min child host =
      wholeNext root child host tail + setup := by
  simp [splitNext,wholeNext]; omega

theorem first_cut_improves (setup root child flush : Nat) :
    setup+root+flush < root+child+flush ↔ setup < child := by omega

/-- Compared with a host-dependent split, both paths owe the identical
    child body and adoption work. A prequeued child pays setup and gap. -/
theorem child_beats_host_feedback (setup root gap feedback child adopt : Nat) :
    setup+root+gap+child+adopt < root+feedback+child+adopt ↔ setup+gap < feedback := by omega

#print axioms earliest_safe
#print axioms whole_fault_possible
#print axioms root_success_settles_peer
#print axioms separated_effects
#print axioms minimum_saved
#print axioms next_improves
#print axioms overlap_limit
#print axioms first_cut_improves
#print axioms child_beats_host_feedback
end Kontinuum.PeerPrefixRetirement

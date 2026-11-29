-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ReplayAdmission

namespace Kontinuum.ReservedHead
open ActorServiceClock ReplayAdmission TokenPieceMask
open LineageAttention.Admission (finish)

/-- Entries are in the same policy order used at submit. One entry covers
    a prefix of the positive support sizes. Test its time bound only if it
    is the first match for some still-uncovered size in the interval. -/
def check (limit : E → Nat) (fits : E → Bool) (hi : Nat) : Nat → List E → Bool
  | lo, [] => decide (hi < lo)
  | lo, e::es =>
    if hi < lo then true else if limit e < lo then check limit fits hi lo es
    else fits e && check limit fits hi (limit e+1) es

def pick (limit : E → Nat) (es : List E) (n : Nat) :=
  es.find? (fun e => decide (n ≤ limit e))

def shortlist (limit : E → Nat) (hi : Nat) : Nat → List E → List E
  | _, [] => []
  | lo, e::es =>
    if hi < lo then [] else if limit e < lo then shortlist limit hi lo es
    else e :: shortlist limit hi (limit e+1) es

theorem same_binary (limit : E → Nat) (hi : Nat) (es : List E) (lo n : Nat)
    (low : lo ≤ n) (high : n ≤ hi) :
    pick limit (shortlist limit hi lo es) n = pick limit es n := by
  induction es generalizing lo with
  | nil => rfl
  | cons e es ih =>
    have room : ¬hi < lo := by omega
    by_cases skip : limit e < lo
    · have miss : ¬n ≤ limit e := by omega
      simpa [shortlist,room,skip,pick,miss] using ih lo low
    · by_cases hit : n ≤ limit e
      · simp [shortlist,room,skip,pick,hit]
      · simpa [shortlist,room,skip,pick,hit] using ih (limit e+1) (by omega)

theorem check_exact (limit : E → Nat) (fits : E → Bool) (hi lo : Nat) (es : List E) :
    check limit fits hi lo es = true ↔ ∀ n, lo ≤ n → n ≤ hi →
      ∃ e, pick limit es n = some e ∧ fits e = true := by
  induction es generalizing lo with
  | nil =>
    constructor
    · intro ok n l h
      have empty : hi < lo := of_decide_eq_true ok
      omega
    · intro h
      by_cases empty : hi < lo
      · simp [check,empty]
      · obtain ⟨_,found,_⟩ := h lo (Nat.le_refl _) (by omega)
        simp [pick] at found
  | cons e es ih =>
    have first (n : Nat) (hn : n ≤ limit e) : pick limit (e::es) n = some e := by simp [pick,hn]
    have later (n : Nat) (hn : ¬n ≤ limit e) : pick limit (e::es) n = pick limit es n := by simp [pick,hn]
    by_cases empty : hi < lo
    · simp [check,empty]; omega
    by_cases skip : limit e < lo
    · simp only [check,empty,skip,ite_false,ite_true,ih]
      constructor <;> intro h n low high
      · rw [later n (by omega)]; exact h n low high
      · simpa only [later n (by omega)] using h n low high
    · simp only [check,empty,skip,ite_false,Bool.and_eq_true_iff,ih]
      constructor
      · rintro ⟨ok,tail⟩ n low high
        by_cases inside : n ≤ limit e
        · exact ⟨e,first n inside,ok⟩
        · rw [later n inside]; exact tail n (by omega) high
      · intro h
        obtain ⟨w,found,ok⟩ := h lo (Nat.le_refl _) (by omega)
        rw [first lo (by omega)] at found
        cases found
        refine ⟨ok,?_⟩
        intro n low high
        simpa only [later n (by omega)] using h n (by omega) high

/-- Requalifying an ordered catalog for another load preserves the service
    decision when the new entries have the same support ceilings and satisfy
    the same individual time checks. The actual binaries and weights may differ. -/
theorem requalified_catalog (bind : E → F) (oldLimit : E → Nat) (newLimit : F → Nat)
    (oldFits : E → Bool) (newFits : F → Bool) (entries : List E) (lo hi : Nat)
    (caps : ∀ e ∈ entries, newLimit (bind e) = oldLimit e)
    (budget : ∀ e ∈ entries, newFits (bind e) = oldFits e) :
    check newLimit newFits hi lo (entries.map bind) = check oldLimit oldFits hi lo entries := by
  induction entries generalizing lo with
  | nil => rfl
  | cons e es ih =>
    have rest := fun l => ih l (fun x hx => caps x (List.mem_cons_of_mem _ hx))
      (fun x hx => budget x (List.mem_cons_of_mem _ hx))
    simp only [List.map_cons,check,caps e (by simp),budget e (by simp),rest]

structure HeadKey where
  model : EngineRefinement.Binding
  order : Nat
  checkedScores : Bool
  deriving DecidableEq

/-- The loader has already qualified the binary's state, numeric and
    return laws for this key. costs include the row's worker/reviewer path. -/
structure Entry where
  binary : Nat
  key : HeadKey
  rows : Nat
  greedy : Bool
  gatherCap : Option Nat
  costs : Costs

def ceiling (key : HeadKey) (width : Nat) (e : Entry) : Nat :=
  if e.key = key ∧ e.rows = 1 ∧ e.greedy ∧ 0 < e.costs.gpu ∧
      (key.checkedScores = true → width ≤ 2^31) then
    min width (e.gatherCap.getD width) else 0

def support (s : Snapshot P C) (width : Nat) :=
  (List.range width).filter (fun id => (successor s id).isSome)

/-- One token with an accepted byte/semantic transition suffices to prove
    positivity before scanning the whole vocabulary. -/
theorem support_bounds (s : Snapshot P C) (width id : Nat) (mapped : id < width)
    (accepted : (successor s id).isSome = true) :
    1 ≤ (support s width).length ∧ (support s width).length ≤ width := by
  have mem : id ∈ support s width := by simp [support,mapped,accepted]
  exact ⟨List.length_pos_of_mem mem,by simpa [support] using
    (List.length_filter_le (fun t => (successor s t).isSome) (List.range width))⟩

/-- The contract decoder supplies evidence against the original snapshot.
    A published receipt has exact support. Before publication the witness
    can be any mapped ID with an accepted transition at this checkpoint. -/
inductive CountEvidence (s : Snapshot P C) (width : Nat) : Nat → Nat → Prop where
  | pending (id : Nat) (mapped : id < width) (accepted : (successor s id).isSome = true) :
      CountEvidence s width 1 width
  | ready (n : Nat) (nonempty : 0 < n) (exactCount : n = (support s width).length) :
      CountEvidence s width n n

theorem CountEvidence.bounds (h : CountEvidence s width lo hi) :
    0 < lo ∧ lo ≤ (support s width).length ∧ (support s width).length ≤ hi := by
  cases h with
  | pending id mapped accepted => exact ⟨by decide,support_bounds _ _ _ mapped accepted⟩
  | ready n pos eqn => exact ⟨pos,by omega,by omega⟩

def withinDeadline (c : Clock) (f : Frontier) (wake due : Nat) (e : Entry) :=
  decide (finish (gates c f) (route c e.costs) wake ≤ due)

/-- Same pinned catalog and qualified snapshot at mask publication. The
    grant includes A's submission and durable FIFO head. Each selectable
    B binary contributes its own pack/device/callback pair to the bound. -/
theorem published_head (s : Snapshot P C) (key : HeadKey) (width lo hi : Nat)
    (entries : List Entry) (c : Clock) (grant wake due : Nat)
    (cmd bound : Command) (cmdFit : cmd.Within bound) (actual other : OtherSlot)
    (otherFit : actual.Within other) (evidence : CountEvidence s width lo hi) :
    let f := afterReplay (retirementLimit c.gap) grant (before (retirementLimit c.gap) grant other) bound
    let live := afterReplay (retireAt c) grant (before (retireAt c) grant actual) cmd
    check (ceiling key width) (withinDeadline c f wake due) hi lo entries = true →
    ∃ e, pick (ceiling key width) entries (support s width).length = some e ∧
      pick (ceiling key width) (shortlist (ceiling key width) hi lo entries) (support s width).length = some e ∧
      e.key = key ∧ e.rows = 1 ∧ e.greedy = true ∧
      ∀ work : Costs, work.Within e.costs → ∀ t ≤ wake, sealedAt c live work t ≤ due := by
  intro f live certificate
  obtain ⟨positive,low,high⟩ := evidence.bounds
  obtain ⟨e,chosen,onTime⟩ := (check_exact ..).1 certificate _ low high
  have qualifies := List.find?_some (by exact chosen)
  change decide ((support s width).length ≤ ceiling key width e) = true at qualifies
  have covered := of_decide_eq_true qualifies
  unfold ceiling at covered
  split at covered
  · rename_i entry
    refine ⟨e,chosen,(same_binary _ _ _ _ _ low high).trans chosen,entry.1,entry.2.1,entry.2.2.1,?_⟩
    intro work service t ready
    exact Nat.le_trans (actual_seals_by_budget c (frontier_bound c grant cmd bound cmdFit actual other otherFit) service ready)
      (Nat.le_trans (calendar_refines_admission ..) (of_decide_eq_true onTime))
  · omega

#print axioms check_exact
#print axioms same_binary
#print axioms published_head
#print axioms requalified_catalog
end Kontinuum.ReservedHead

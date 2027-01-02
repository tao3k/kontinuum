-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace ConditionalLabels

/-- The vertices are the union of requested IDs. An edge means co-membership
in an authorized panel. Integers also model dyadic logits at a common scale. -/
inductive Reach {α : Type} (E : α → α → Prop) : α → α → Prop where
  | refl (i) : Reach E i i
  | step {i j k} : Reach E i j → (E j k ∨ E k j) → Reach E i k

def contrast (z : α → Int) (i j : α) := z i - z j

theorem sameObservations {α : Type} (E : α → α → Prop) (a b : α → Int) :
    (∀ i j, E i j → contrast a i j = contrast b i j) ↔
    (∀ i j, Reach E i j → a i - b i = a j - b j) := by
  constructor
  · intro h i j p
    induction p with
    | refl => rfl
    | @step j k _ e ih =>
      rcases e with e | e
      · have t := h j k e
        unfold contrast at t
        omega
      · have t := h k j e
        unfold contrast at t
        omega
  · intro h i j e
    have t := h i j (.step (.refl i) (.inl e))
    unfold contrast
    omega

/-- Any anchor in each component works, including one outside a particular
panel. The anchored differences suffice even for unlisted within-component pairs. -/
theorem reconstruct (z : α → Int) (anchor : α → α) (i j : α)
    (same : anchor i = anchor j) :
    contrast z i j = contrast z i (anchor i) - contrast z j (anchor j) := by
  simp only [contrast, same]
  omega

theorem anchorsIff {α : Type} (E : α → α → Prop) (a b : α → Int) (anchor : α → α)
    (covers : ∀ i, Reach E i (anchor i))
    (consistent : ∀ i j, E i j → anchor i = anchor j) :
    (∀ i j, E i j → contrast a i j = contrast b i j) ↔
    (∀ i, contrast a i (anchor i) = contrast b i (anchor i)) := by
  constructor
  · intro h i
    have t := (sameObservations E a b).mp h i (anchor i) (covers i)
    unfold contrast
    omega
  · intro h i j e
    rw [reconstruct a anchor i j (consistent i j e),
        reconstruct b anchor i j (consistent i j e), h i, h j]

/-- Assign arbitrary independent values to all non-anchor coordinates. With
one fixed anchor per component the integer quotient has U-C free coordinates.
This statement puts no bit bound on encodings of tuples of integers. -/
theorem realize (anchor : α → α) (fixed : ∀ i, anchor (anchor i) = anchor i)
    (v : α → Int) (zeroAtRoot : ∀ i, anchor i = i → v i = 0) :
    ∃ z : α → Int, ∀ i, contrast z i (anchor i) = v i := by
  exact ⟨v, fun i => by simp [contrast, zeroAtRoot (anchor i) (fixed i)]⟩

/-- Independent shifts preserve each of two panels but change a bridge. -/
private def shifted (i : Nat) : Int := if i < 2 then 0 else 6
example : contrast shifted 0 1 = 0 ∧ contrast shifted 2 3 = 0 ∧
    contrast shifted 1 2 ≠ 0 := by decide

/-- A factorization test over the actual reachable producer states. The decoder
only takes attainable summaries. This also applies to an opaque nonlinear head. -/
theorem factorsOnImage (keep : α → β) (observe : α → γ) :
    (∀ x y, keep x = keep y → observe x = observe y) ↔
    ∃ decode : {b : β // ∃ x, keep x = b} → γ,
      ∀ x, decode ⟨keep x, x, rfl⟩ = observe x := by
  classical
  constructor
  · intro h
    refine ⟨fun b => observe (Classical.choose b.property), ?_⟩
    intro x
    exact h _ x (Classical.choose_spec (show ∃ y, keep y = keep x from ⟨x, rfl⟩))
  · rintro ⟨decode, ok⟩ x y h
    have eq : (⟨keep x, x, rfl⟩ : {b : β // ∃ z, keep z = b}) = ⟨keep y, y, rfl⟩ :=
      Subtype.ext h
    exact (ok x).symm.trans ((congrArg decode eq).trans (ok y))

/-- For a linear producer and a linear retained statistic it suffices and is
necessary to test the null space. This uses an abstract difference operation
and its preservation by both maps; it does not assume floating-point linearity. -/
theorem kernelTest (delta : α → α → α) (origin : α)
    (keep : α → ι → Int) (observe : α → κ → Int)
    (zeroK : ∀ i, keep origin i = 0) (zeroO : ∀ j, observe origin j = 0)
    (subK : ∀ x y i, keep (delta x y) i = keep x i - keep y i)
    (subO : ∀ x y j, observe (delta x y) j = observe x j - observe y j) :
    (∀ x y, keep x = keep y → observe x = observe y) ↔
    (∀ x, (∀ i, keep x i = 0) → ∀ j, observe x j = 0) := by
  constructor
  · intro h x k j
    have hk : keep x = keep origin := funext fun i => (k i).trans (zeroK i).symm
    exact (congrFun (h x origin hk) j).trans (zeroO j)
  · intro h x y k
    funext j
    have hz := h (delta x y) (fun i => by rw [subK, k, Int.sub_self]) j
    rw [subO] at hz
    omega

/-- Fix the token numerator. A positive mass has the same globally normalized
probability under two positive totals exactly when the totals agree. Fractions
are compared by cross multiplication, without transcendental assumptions. -/
theorem globalMassIdentification (m u v : Nat) (hm : 0 < m) :
    m * v = m * u ↔ u = v := by
  constructor
  · intro eq
    exact (Nat.eq_of_mul_eq_mul_left hm eq).symm
  · intro eq
    rw [eq]

/-- Keeping a selected mass and its within-panel odds loses outside mass. A
singleton label has conditional probability one in both rows but global
probabilities 2/3 and 2/5. -/
example : 2 * (2 + 1) ≠ 2 * (2 + 3) := by decide

/-- For a fixed row and exact arithmetic, restoring both selected score and
its row-specific log partition restores their difference. The cost or method
of obtaining the normalizer is independent of this identity. -/
theorem globalRead (score : α → Int) (replay : α → Int) (lse cached : Int)
    (id : α) (row : replay id = score id) (samePartition : cached = lse) :
    replay id - cached = score id - lse := by rw [row, samePartition]

/-- If later marginal reads cost the same for both policies, the crossover
depends on positions captured and positions actually queried, independently
of how many additional reads are submitted to either already-normalized row. -/
theorem eagerVsLazy (captures used : Nat) (captureExtra firstSaving tail : Nat) :
    captures * captureExtra + tail ≤ used * firstSaving + tail ↔
    captures * captureExtra ≤ used * firstSaving := by omega

/-- Split at the changed ID. Replacing one mass preserves both untouched
segments, including when replacement is zero (a hard ban). -/
theorem replaceOneMass (before after : List Nat) (old replacement : Nat) :
    (before ++ replacement :: after).sum =
      (before ++ old :: after).sum - old + replacement := by
  simp only [List.sum_append, List.sum_cons]
  omega

/-- The independently accumulated tail exactly supplies the new denominator
when the changed ID is the chosen leader. -/
theorem replaceLeader (before after : List Nat) (replacement : Nat) :
    (before ++ replacement :: after).sum = (before ++ after).sum + replacement := by
  simp only [List.sum_append, List.sum_cons]
  omega

/-- For a different ID there are two distinct summands. Removing the smaller
leaves at least half the total. Equal leading masses are permitted. -/
theorem nonleaderRemainder (other leader total : Nat)
    (maximal : other ≤ leader) (distinctMass : other + leader ≤ total) :
    2 * other ≤ total ∧ total ≤ 2 * (total - other) := by omega

theorem banLeavesPositiveMass (before after : List Nat)
    (survivor : 0 < before.sum + after.sum) :
    0 < (before ++ 0 :: after).sum := by
  simpa using survivor

/-- In exact mass units both observations, including a queried self-ban,
agree as fractions whenever the independent tail and scores are restored. -/
theorem editedRead (before after : List Nat) (old replacement target : Nat)
    (sameId : Bool) :
    (if sameId then replacement else target,
       (before ++ old :: after).sum - old + replacement) =
    (if sameId then replacement else target, (before ++ replacement :: after).sum) := by
  rw [replaceOneMass before after old replacement]

end ConditionalLabels

namespace CrossPosition

/-- A prepared rectangle can compute extra columns privately. The observable
answer selects only the original owner's requested columns in order and uses
that owner's partition. Lane and column maps need only invert on requests. -/
theorem orderedDelivery {Owner Lane Token Column : Type}
    (owner : Lane → Owner) (lane : Owner → Lane) (id : Column → Token)
    (locate : Token → Column) (score : Owner → Token → Int) (partition : Owner → Int)
    (matrix : Lane → Column → Int) (who : Owner) (wanted : List Token)
    (bound : owner (lane who) = who)
    (covered : ∀ t ∈ wanted, id (locate t) = t)
    (qualified : ∀ l c, matrix l c = score (owner l) (id c)) :
    wanted.map (fun t => matrix (lane who) (locate t) - partition (owner (lane who))) =
      wanted.map (fun t => score who t - partition who) := by
  apply List.map_congr_left
  intro t ht
  rw [qualified, bound, covered t ht]

/-- Revocation after submission cannot be compensated by a valid physical
result. Both the request incarnation and the current authority must hold at read. -/
def publish (captured current : Nat) (live : Bool) (v : α) : Option α :=
  if captured == current && live then some v else none

theorem deliversIff (captured current : Nat) (live : Bool) (v : α) :
    publish captured current live v = some v ↔ captured = current ∧ live = true := by
  cases live <;> by_cases h : captured = current <;> simp [publish, h]

/-- Even instantaneous compute cannot remove the time spent waiting for
the last arrival under a wait-for-all policy. Times share one monotone clock. -/
theorem firstWaitLowerBound (first last done : Nat) (joined : last ≤ done) :
    last - first ≤ done - first := by omega

/-- With n+1 owners, s common columns and p owner-private columns, the
union rectangle adds (n+1)*n*p cells to the independent projections. -/
theorem extraCells (n s p : Nat) :
    (n+1)*(s+(n+1)*p) = (n+1)*(s+p) + (n+1)*n*p := by
  simp only [Nat.add_mul, Nat.mul_add, Nat.one_mul, Nat.mul_assoc]
  omega

example : (11 : Int) - 19 ≠ 11 - 23 := by decide

end CrossPosition

namespace FirstLayout

/-- Stable incremental costs with the same common cost c. The crossover
compares the extra bind cost with the total savings on later executions. -/
theorem packedWins (c setup uses base saving : Nat) :
    c + setup + uses * base ≤ c + uses * (base+saving) ↔ setup ≤ uses*saving := by
  rw [Nat.mul_add]
  omega

/-- For an unknown lifetime, rent at most r times and then buy. Assumptions
price one qualified shape in a single work currency with stable saving d.
The twofold bound compares only the incremental premium to the best offline
choice. Initialization, invalidation, or changing prices need fresh accounting. -/
theorem boundedPremium (r d setup n : Nat)
    (below : r*d ≤ setup) (crosses : setup ≤ (r+1)*d) :
    (if n ≤ r then n*d else r*d+setup) ≤ 2 * min (n*d) setup := by
  split
  next h =>
    have hsave := Nat.mul_le_mul_right d h
    rw [Nat.min_eq_left (Nat.le_trans hsave below)]
    omega
  next h =>
    have hsteps : r+1 ≤ n := by omega
    have hbuy := Nat.le_trans crosses (Nat.mul_le_mul_right d hsteps)
    rw [Nat.min_eq_right hbuy]
    omega

/-- Borrowing the interval, including any private holes, restores every
requested column in order. The lower bound prevents truncated subtraction. -/
theorem borrowInOrder (lo : Nat) (ids : List Nat) (score : Nat → Int)
    (start : ∀ i ∈ ids, lo ≤ i) :
    ids.map (fun i => score (lo + (i-lo))) = ids.map score := by
  apply List.map_congr_left
  intro i hi
  have h := start i hi
  have eq : lo + (i-lo) = i := by omega
  rw [eq]

end FirstLayout

namespace LayoutEdits

/-- One physical write can introduce at most its one replacement value. -/
def applyWrites (old : Nat → Nat) : List (Nat × Nat) → Nat → Nat
  | [] => old
  | (slot, id) :: rest =>
    applyWrites (fun j => if j = slot then id else old j) rest

theorem valueOrigin (old : Nat → Nat) (writes : List (Nat × Nat)) (j : Nat) :
    (∃ i, old i = applyWrites old writes j) ∨
      applyWrites old writes j ∈ writes.map Prod.snd := by
  induction writes generalizing old with
  | nil => exact Or.inl ⟨j, rfl⟩
  | cons w rest ih =>
    obtain ⟨slot,id⟩ := w
    let base := fun j => if j = slot then id else old j
    change (∃ i, old i = applyWrites base rest j) ∨
      applyWrites base rest j ∈ id :: rest.map Prod.snd
    rcases ih base with ⟨i,hi⟩ | hi
    · by_cases h : i = slot
      · have e : id = applyWrites base rest j := by simpa [base,h] using hi
        exact Or.inr (List.mem_cons.mpr (Or.inl e.symm))
      · exact Or.inl ⟨i,by simpa [base,h] using hi⟩
    · exact Or.inr (List.mem_cons.mpr (Or.inr hi))

/-- Every distinct newly required named row needs a write into an initially
packed store lacking that ID, irrespective of output order and slot choices.
IDs model distinct physical rows; there is no credit for content aliases. -/
theorem minimumWrites (old : Nat → Nat) (writes : List (Nat × Nat)) (missing : List Nat)
    (distinct : missing.Nodup) (absent : ∀ t ∈ missing, ∀ i, old i ≠ t)
    (served : ∀ t ∈ missing, ∃ j, applyWrites old writes j = t) :
    missing.length ≤ writes.length := by
  have subset : missing ⊆ writes.map Prod.snd := by
    intro t ht
    obtain ⟨j,hj⟩ := served t ht
    rcases valueOrigin old writes j with ⟨i,hi⟩ | hw
    · exact False.elim (absent t ht i (hi.trans hj))
    · simpa [hj] using hw
  simpa using distinct.length_le_of_subset subset

/-- A saved column map can outlive publication of a different map for the
same payload, provided every cell used by the old computation retains its value. -/
theorem oldRead (old current : Nat → Int) (snapshot : List Nat)
    (stable : ∀ j ∈ snapshot, current j = old j) :
    snapshot.map current = snapshot.map old := by
  exact List.map_congr_left stable

/-- A shared projection over any observed prefix of a layout history needs
at most the seed width plus the number of slot writes in the whole window.
The finite seed names every initial physical ID. Duplicate observations or
reintroduction of an earlier ID do not enlarge the bound. -/
theorem windowUnionBound (old : Nat → Nat) (seed : List Nat)
    (writes : List (Nat × Nat)) (observed : List Nat)
    (initial : ∀ j, old j ∈ seed) (distinct : observed.Nodup)
    (witness : ∀ t ∈ observed, ∃ pre post j,
        writes = pre ++ post ∧ applyWrites old pre j = t) :
    observed.length ≤ seed.length + writes.length := by
  have subset : observed ⊆ seed ++ writes.map Prod.snd := by
    intro t ht
    obtain ⟨pre,post,j,rfl,hj⟩ := witness t ht
    rcases valueOrigin old pre j with ⟨i,hi⟩ | hw
    · exact List.mem_append_left _ (hi.trans hj ▸ initial i)
    · rw [List.map_append]
      exact List.mem_append_right _ (List.mem_append_left _ (hj ▸ hw))
  simpa using distinct.length_le_of_subset subset

example : [1,0].map (fun i : Nat => if i = 0 then 3 else 7) ≠
          [0,1].map (fun i : Nat => if i = 0 then 3 else 7) := by decide

end LayoutEdits

namespace TeacherRead

/-- Outer rows start at the first scored target's causal predecessor. An empty
row advances the position. Inner order and multiplicity are observable. -/
def render (score : Nat → Nat → α) (start : Nat) : List (List Nat) → List (List α)
  | [] => []
  | ids :: rows => ids.map (score start) :: render score (start+1) rows

/-- This exactly characterizes the information a ragged report needs from
a teacher. It applies after the row's requested normalization is fixed. -/
theorem sameReportIff (a b : Nat → Nat → α) (start : Nat) (rows : List (List Nat)) :
    render a start rows = render b start rows ↔
    ∀ (i : Fin rows.length) (id : Nat), id ∈ rows[i] → a (start+i.val) id = b (start+i.val) id := by
  induction rows generalizing start with
  | nil => simp [render]
  | cons ids rest ih =>
    simp only [render, List.cons.injEq]
    constructor
    · rintro ⟨first, tail⟩ i id h
      cases i using Fin.cases with
      | zero =>
        simpa using (List.map_inj_left.mp first id h)
      | succ j =>
        have e := (ih (start+1)).mp tail j id h
        simpa [Nat.add_assoc, Nat.add_comm, Nat.add_left_comm] using e
    · intro h
      constructor
      · apply List.map_congr_left
        intro id hi
        simpa using h 0 id hi
      · apply (ih (start+1)).mpr
        intro j id hj
        have e := h j.succ id hj
        simpa [Nat.add_assoc, Nat.add_comm, Nat.add_left_comm] using e

/-- Weights with the same leading class and total mass can assign different
probability to a named lower-ranked ID. -/
example : (8+2+1 : Nat) = 8+1+2 ∧ 8 > 2 ∧ 2 > 1 ∧
    render (fun _ id => [8,2,1][id]?.getD 0) 0 [[1]] ≠
    render (fun _ id => [8,1,2][id]?.getD 0) 0 [[1]] := by decide

end TeacherRead

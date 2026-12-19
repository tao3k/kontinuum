-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.ProfileWitnessMaintenance

/-- A witness certifies one conclusion over a fixed catalog of admissible worlds. -/
def Sufficient (allowed good : W → Prop) (read : W → Nat → V) (base : W) (keys : List Nat) :=
  ∀ w, allowed w → (∀ k ∈ keys, read base k = read w k) → good w

theorem distinguishes_all_rivals (allowed good : W → Prop) (read : W → Nat → V)
    (base : W) (keys : List Nat) :
    Sufficient allowed good read base keys ↔
      ∀ w, allowed w → ¬ good w → ∃ k ∈ keys, read base k ≠ read w k := by
  classical
  constructor
  · intro witness w admiss bad
    apply Classical.byContradiction
    intro missed
    apply bad (witness w admiss ?_)
    intro k hk
    apply Classical.byContradiction
    exact fun ne => missed ⟨k,hk,ne⟩
  · intro cuts w admiss same
    apply Classical.byContradiction
    intro bad
    obtain ⟨k,hk,diff⟩ := cuts w admiss bad
    exact diff (same k hk)

theorem reuse_after_delta (allowed good : W → Prop) (read : W → Nat → V)
    (base now : W) (keys delta : List Nat) (proof : Sufficient allowed good read base keys)
    (live : allowed now) (complete : ∀ k ∈ keys, read base k ≠ read now k → k ∈ delta)
    (checked : ∀ k ∈ keys, k ∈ delta → read base k = read now k) : good now := by
  apply proof now live
  intro k hk
  apply Classical.byContradiction
  exact fun ne => ne (checked k hk (complete k hk ne))

abbrev Path := List Nat
def Blocked (paths : List Path) (off : Nat → Bool) :=
  ∀ p ∈ paths, ∃ k ∈ p, off k = true
def Hits (paths : List Path) (keys : List Nat) :=
  ∀ p ∈ paths, ∃ k ∈ p, k ∈ keys

/-- Exact for independently variable Boolean guards in a complete path catalogue.
    The forward implication constructs the world with every unwatched guard open. -/
theorem forced_blockage (paths : List Path) (keys : List Nat) :
    (∀ off, (∀ k ∈ keys, off k = true) → Blocked paths off) ↔ Hits paths keys := by
  constructor
  · intro universal p hp
    let bit := fun k => decide (k ∈ keys)
    obtain ⟨k,hk,closed⟩ := universal bit (by simp [bit]) p hp
    exact ⟨k,hk,of_decide_eq_true closed⟩
  · intro hit off closed p hp
    obtain ⟨k,hk,hw⟩ := hit p hp
    exact ⟨k,hk,closed k hw⟩

/-- A changed witness can be repaired by another currently blocked cut. -/
theorem replace_support (paths : List Path) (newOff : Nat → Bool) (alternative : List Nat)
    (complete : Hits paths alternative) (valid : ∀ k ∈ alternative, newOff k = true) :
    Blocked paths newOff := (forced_blockage paths alternative).mpr complete newOff valid

def remaining (paths : List Path) (kept : List Nat) :=
  paths.filter (fun p => !p.any (fun k => decide (k ∈ kept)))

theorem repair_residual (paths : List Path) (kept extra : List Nat) :
    Hits paths (kept ++ extra) ↔ Hits (remaining paths kept) extra := by
  classical
  have rem (p : Path) : p ∈ remaining paths kept ↔ p ∈ paths ∧ ∀ k ∈ p, k ∉ kept := by
    simp [remaining]
  constructor
  · intro old p hp
    obtain ⟨path,miss⟩ := (rem p).mp hp
    obtain ⟨k,hk,blocked⟩ := old p path
    exact ⟨k,hk,(List.mem_append.mp blocked).resolve_left (miss k hk)⟩
  · intro fresh p hp
    by_cases hit : ∃ k ∈ p, k ∈ kept
    · obtain ⟨k,hk,hw⟩ := hit
      exact ⟨k,hk,List.mem_append_left _ hw⟩
    · obtain ⟨k,hk,hw⟩ := fresh p ((rem p).mpr ⟨hp,fun k hpk hw => hit ⟨k,hpk,hw⟩⟩)
      exact ⟨k,hk,List.mem_append_right _ hw⟩

structure Edge where
  src : Nat
  dst : Nat
  guard : Nat
  deriving DecidableEq

def Separates (edges : List Edge) (side : Nat → Bool) (watch : List Nat) :=
  ∀ e ∈ edges, side e.src = true → side e.dst = false → e.guard ∈ watch

inductive Walk (edges : List Edge) : Nat → Nat → Path → Prop where
  | stay (v : Nat) : Walk edges v v []
  | step (e : Edge) (member : e ∈ edges) (tail : Walk edges e.dst v ks) :
      Walk edges e.src v (e.guard :: ks)

theorem boundary_hits_walks (sep : Separates edges side watch) (path : Walk edges a b ks)
    (inside : side a = true) (outside : side b = false) : ∃ k ∈ ks, k ∈ watch := by
  induction path with
  | stay => simp_all
  | step e member _ ih =>
    cases h : side e.dst with
    | false => exact ⟨_,List.mem_cons_self,sep e member inside h⟩
    | true =>
      obtain ⟨k,hk,hw⟩ := ih h outside
      exact ⟨k,List.mem_cons_of_mem _ hk,hw⟩

/-- Each genuinely new edge must be covered by the authoritative change interval.
    The vertex classification and guard meanings are fixed. Deletions need no proof
    for separation, although they can invalidate a packed lower-bound path. -/
theorem topology_delta (prev next additions : List Edge) (side : Nat → Bool) (watch : List Nat)
    (before : Separates prev side watch)
    (complete : ∀ e ∈ next, e ∈ prev ∨ e ∈ additions)
    (newCrossings : Separates additions side watch) : Separates next side watch := by
  intro e he left right
  rcases complete e he with old | fresh
  · exact before e old left right
  · exact newCrossings e fresh left right

/-- A new edge need only visit certificates in its source-side posting, minus
    the destination-side and guard postings. The equation assumes exact postings
    for the same registrations and graph semantics. -/
theorem boundary_index (sides guards : Nat → Nat → Bool) (onSide watching : Nat → Nat → Bool)
    (sideIndex : ∀ v id, onSide v id = sides id v)
    (guardIndex : ∀ k id, watching k id = guards id k) (e : Edge) (id : Nat) :
    (onSide e.src id && !onSide e.dst id && !watching e.guard id) =
    (sides id e.src && !sides id e.dst && !guards id e.guard) := by
  simp [sideIndex,guardIndex]

def tally (xs : List α) (f : α → Nat) := (xs.map f).sum

private theorem mono_sum (xs : List α) (f g : α → Nat) (h : ∀ x ∈ xs, f x ≤ g x) :
    tally xs f ≤ tally xs g := by
  induction xs with
  | nil => exact Nat.le_refl _
  | cons x xs ih =>
    exact Nat.add_le_add (h x List.mem_cons_self) (ih (fun y hy => h y (List.mem_cons_of_mem x hy)))

private theorem member_le (xs : List α) (f : α → Nat) (x : α) (hx : x ∈ xs) :
    f x ≤ tally xs f := by
  induction xs with
  | nil => simp at hx
  | cons a xs ih =>
    rcases List.mem_cons.mp hx with rfl | hx
    · exact Nat.le_add_right _ _
    · exact Nat.le_trans (ih hx) (Nat.le_add_left ..)

private theorem add_sum (xs : List α) (f g : α → Nat) :
    tally xs (fun x => f x + g x) = tally xs f + tally xs g := by
  induction xs with
  | nil => rfl
  | cons _ _ ih => simp [tally] at ih ⊢; omega

@[simp] private theorem sum_zero (xs : List α) : tally xs (fun _ => 0) = 0 := by
  induction xs with
  | nil => rfl
  | cons x xs ih => change 0 + _ = _; rw [Nat.zero_add]; exact ih

private theorem swap_sum (xs : List α) (ys : List β) (f : α → β → Nat) :
    tally xs (fun x => tally ys (f x)) = tally ys (fun y => tally xs (fun x => f x y)) := by
  induction xs with
  | nil => exact (sum_zero ys).symm
  | cons a xs ih =>
    change tally ys (f a) + tally xs _ = tally ys (fun y => f a y + tally xs (fun x => f x y))
    rw [add_sum, ih]

/-- A guard has one physical catalogue entry even if it occurs on many paths. -/
def price (catalog watch : List Nat) (fee : Nat → Nat) :=
  tally catalog (fun k => if k ∈ watch then fee k else 0)

structure Packed where
  path : Path
  units : Nat

def incidence (q : Packed) (k : Nat) := if k ∈ q.path then q.units else 0
def load (qs : List Packed) (k : Nat) := tally qs (fun q => incidence q k)
def mass (qs : List Packed) := tally qs Packed.units

/-- Packing lower bound for distinct guard identities, including shared labels.
    A feasible packing need not attain the optimum on a general path family. -/
theorem packing_bound (paths : List Path) (catalog watch : List Nat) (fee : Nat → Nat)
    (qs : List Packed) (listed : watch ⊆ catalog) (cover : Hits paths watch)
    (real : ∀ q ∈ qs, q.path ∈ paths) (fits : ∀ k ∈ watch, load qs k ≤ fee k) :
    mass qs ≤ price catalog watch fee := by
  let used := fun q k => if k ∈ watch then incidence q k else 0
  calc
    mass qs ≤ tally qs (fun q => tally catalog (used q)) := by
      apply mono_sum
      intro q hq
      obtain ⟨k,hp,hw⟩ := cover _ (real q hq)
      simpa [used,incidence,hw,hp] using member_le catalog (used q) k (listed hw)
    _ = tally catalog (fun k => tally qs (fun q => used q k)) := swap_sum ..
    _ ≤ price catalog watch fee := by
      apply mono_sum
      intro k _
      by_cases hw : k ∈ watch
      · simpa [used, hw, load] using fits k hw
      · simp [used, hw]

/-- Tight primal and dual witnesses let an untrusted proposer certify optimality.
    Check capacity on every eligible guard, including guards the proposal omitted. -/
theorem tight_is_optimal (paths : List Path) (catalog chosen : List Nat) (fee : Nat → Nat)
    (qs : List Packed) (real : ∀ q ∈ qs, q.path ∈ paths)
    (capacity : ∀ k ∈ catalog, load qs k ≤ fee k)
    (tight : price catalog chosen fee = mass qs) (alternative : List Nat)
    (listed : alternative ⊆ catalog) (sound : Hits paths alternative) :
    price catalog chosen fee ≤ price catalog alternative fee := by
  rw [tight]
  exact packing_bound paths catalog alternative fee qs listed sound real
    (fun k hk => capacity k (listed hk))

theorem certified_minimum (paths : List Path) (catalog chosen : List Nat)
    (off : Nat → Bool) (fee : Nat → Nat) (qs : List Packed)
    (admitted : chosen ⊆ catalog) (closed : ∀ k ∈ chosen, off k = true)
    (cover : Hits paths chosen) (real : ∀ q ∈ qs, q.path ∈ paths)
    (capacity : ∀ k ∈ catalog, load qs k ≤ fee k) (tight : price catalog chosen fee = mass qs) :
    chosen ⊆ catalog ∧ Blocked paths off ∧ ∀ alt, alt ⊆ catalog → Hits paths alt →
      price catalog chosen fee ≤ price catalog alt fee := by
  exact ⟨admitted, replace_support paths off chosen cover closed,
    fun alt h c => tight_is_optimal paths catalog chosen fee qs real capacity tight alt h c⟩

/-- For every left/right pair there is a possible route needing both guards open. -/
def pairPaths (left right : List Nat) : List Path :=
  left.flatMap (fun l => right.map (fun r => [l,r]))

theorem pair_cut_iff (ls rs watch : List Nat) :
    Hits (pairPaths ls rs) watch ↔ ls ⊆ watch ∨ rs ⊆ watch := by
  classical
  constructor
  · intro all
    by_cases left : ls ⊆ watch
    · exact Or.inl left
    · apply Or.inr
      intro r hr
      apply Classical.byContradiction
      intro absent
      apply left
      intro l hl
      obtain ⟨k,hk,hw⟩ := all [l,r] (List.mem_flatMap.mpr ⟨l,hl,List.mem_map.mpr ⟨r,hr,rfl⟩⟩)
      simp only [List.mem_cons,List.not_mem_nil,or_false] at hk
      rcases hk with rfl | rfl
      · exact hw
      · contradiction
  · intro side p path
    obtain ⟨l,hl,r,hr,rfl⟩ := (show ∃ l ∈ ls, ∃ r ∈ rs, [l,r] = p by
      simpa [pairPaths] using path)
    rcases side with h | h
    · exact ⟨l,by simp,h hl⟩
    · exact ⟨r,by simp,h hr⟩

private theorem price_mono (us a b : List Nat) (f : Nat → Nat) (sub : a ⊆ b) :
    price us a f ≤ price us b f := by
  apply mono_sum
  intro k _
  by_cases h : k ∈ a
  · simp [h,sub h]
  · simp [h]

theorem pair_minimum (us ls rs watch : List Nat) (f : Nat → Nat)
    (hit : Hits (pairPaths ls rs) watch) :
    min (price us ls f) (price us rs f) ≤ price us watch f := by
  rcases (pair_cut_iff ..).mp hit with h | h
  · exact Nat.le_trans (Nat.min_le_left ..) (price_mono us ls watch f h)
  · exact Nat.le_trans (Nat.min_le_right ..) (price_mono us rs watch f h)

theorem surviving_left_required (ls rs watch : List Nat)
    (hit : Hits (pairPaths ls rs) watch) (r : Nat) (right : r ∈ rs) (opened : r ∉ watch) :
    ls ⊆ watch := ((pair_cut_iff ..).mp hit).resolve_right (fun side => opened (side right))

theorem both_sides_attainable (ls rs : List Nat) :
    Hits (pairPaths ls rs) ls ∧ Hits (pairPaths ls rs) rs :=
  ⟨(pair_cut_iff ..).mpr (Or.inl (fun _ h => h)), (pair_cut_iff ..).mpr (Or.inr (fun _ h => h))⟩

/-- Each consumer owns its proof. Physical observation fees are charged once
    per qualified guard identity in the union, even for mixed assignments. -/
theorem shared_guard_lower (ids catalog : List Nat) (shared : Nat) (localWatches : Nat → List Nat)
    (fee : Nat → Nat) (certified : ∀ i ∈ ids, i ∈ localWatches i ∨ shared ∈ localWatches i) :
    min (price catalog ids fee) (price catalog [shared] fee) ≤
      price catalog (ids.flatMap localWatches) fee := by
  apply pair_minimum
  intro p hp
  obtain ⟨i,hi,eq⟩ := List.mem_flatMap.mp hp
  simp at eq
  subst p
  rcases certified i hi with privateKey | sharedKey
  · exact ⟨i,by simp,List.mem_flatMap.mpr ⟨i,hi,privateKey⟩⟩
  · exact ⟨shared,by simp,List.mem_flatMap.mpr ⟨i,hi,sharedKey⟩⟩

/-- An average or a high update rate alone cannot replace a billed repair trace.
    Both arms share ordinary publication and authorization work. -/
theorem maintenance_pays (shared fullIndex witnessIndex repairs setup : Nat) :
    shared + setup + witnessIndex + repairs < shared + fullIndex ↔
    setup + witnessIndex + repairs < fullIndex := by omega

/-- The pre-existing full index updates one aggregate per billed batch.
    Both start from classified facts. One right-side break causes a full left
    read and a replacement of the two right postings by 64 left postings. -/
theorem switch_threshold (batches build sideWork common : Nat) :
    common + 2 + build + 1 + 64 + 66 + sideWork < common + 66 + batches + 1 ↔
    66 + build + sideWork < batches := by omega

end Kontinuum.ProfileWitnessMaintenance

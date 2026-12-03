-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import StructuralContextReads

namespace Kontinuum.SharedOrgSubtreeMove
open StructuralContextReads

/-- Relative to the detached Org ownership subtree. Cross-links and inherited
    attributes with other dependencies use their own writes and registrations. -/
inductive Scope where
  | outer (id : Nat)
  | inner (id : Nat)
  deriving DecidableEq

structure MoveCut where
  parents : List Nat
  allowed : Bool

def membership (c : MoveCut) (localPath : List Nat) : Scope → Bool
  | .outer id => c.allowed && c.parents.contains id
  | .inner id => c.allowed && localPath.contains id

/-- An inherited hard deny factors at the moving edge. Per-heading predicates
    and local grants are evaluated inside the reusable subtree summary. -/
theorem path_grant (permit : Nat → Bool) (parents localPath : List Nat) :
    (parents ++ localPath).all permit = (parents.all permit && localPath.all permit) := by
  simp

/-- Even keys identify a subscribed external scope. The odd key identifies
    the postings for active scopes inside this particular detached subtree. -/
def posting (root : Nat) : Scope → Nat
  | .outer id => 2*id
  | .inner _ => 2*root+1

def visibleParents (c : MoveCut) := if c.allowed then c.parents else []

def writes (root : Nat) (old fresh : MoveCut) :=
  let a := visibleParents old
  let b := visibleParents fresh
  ((a.filter (fun id => !b.contains id) ++ b.filter (fun id => !a.contains id)).map (2*·)) ++
    (if old.allowed == fresh.allowed then [] else [2*root+1])

theorem lookup_complete (root : Nat) (old fresh : MoveCut) (path : List Nat) (q : Scope)
    (changed : membership old path q ≠ membership fresh path q) :
    posting root q ∈ writes root old fresh := by
  cases old with | mk a x =>
    cases fresh with | mk b y =>
      cases q with
      | outer id =>
        cases x <;> cases y <;>
          simp_all [membership, posting, writes, visibleParents, List.mem_map,
            List.mem_filter]
        all_goals grind
      | inner id =>
        cases x <;> cases y <;> simp_all [membership, posting, writes, visibleParents]

/-- A compressed directory of occupied scope buckets under the moved root.
    An optional root represents an empty directory. Empty children and unary
    branches do not occupy nodes in the enumeration. -/
inductive Anchors where
  | leaf (first : Nat) (others : List Nat)
  | fork (left right : Anchors)

def Anchors.ids : Anchors → List Nat
  | .leaf q qs => q::qs
  | .fork l r => l.ids ++ r.ids

def Anchors.collect : Anchors → List Nat → List Nat
  | .leaf q qs, tail => q :: (qs ++ tail)
  | .fork l r, tail => l.collect (r.collect tail)

theorem Anchors.collect_exact (d : Anchors) (tail : List Nat) :
    d.collect tail = d.ids ++ tail := by
  induction d generalizing tail with
  | leaf => rfl
  | fork l r il ir => simp [Anchors.collect, Anchors.ids, il, ir, List.append_assoc]

def Anchors.nodes : Anchors → Nat
  | .leaf .. => 1
  | .fork l r => 1 + l.nodes + r.nodes

theorem Anchors.sparse (d : Anchors) : d.nodes + 1 ≤ 2 * d.ids.length := by
  induction d with
  | leaf => simp [Anchors.nodes, Anchors.ids]; omega
  | fork l r il ir => simp only [Anchors.nodes, Anchors.ids, List.length_append]; omega

def inheritedReaders (d : Option Anchors) :=
  match d with
  | none => []
  | some t => t.collect []

/-- Ordinary scope postings are keyed by even IDs. Probe them at the parent
    cut. Open the detached subtree's directory only when its gate flips. -/
def dispatch (root : Nat) (idx : Index) (d : Option Anchors) (old fresh : MoveCut) :=
  let keys := writes root old fresh
  (affected idx keys ++ (if keys.contains (2*root+1) then inheritedReaders d else [])).eraseDups

def Installed (id : Nat) (rows : List (Nat × List Nat)) (d : Option Anchors) : Scope → Prop
  | .outer s => (id,[2*s]) ∈ rows
  | .inner _ => id ∈ inheritedReaders d

theorem untouched_query (root id : Nat) (rows : List (Nat × List Nat)) (d : Option Anchors)
    (q : Scope) (installed : Installed id rows d q) (old fresh : MoveCut)
    (miss : id ∉ dispatch root (indexRows rows) d old fresh) :
    ∀ path, membership old path q = membership fresh path q := by
  intro path
  apply Classical.byContradiction
  intro h
  apply miss
  have hit := lookup_complete root old fresh path q h
  simp only [dispatch, List.mem_eraseDups, List.mem_append]
  cases q with
  | outer s => exact Or.inl ((affected_iff ..).2 ⟨_,hit,_,installed,rfl,by simp [posting]⟩)
  | inner s =>
    right
    change 2*root+1 ∈ writes root old fresh at hit
    change id ∈ inheritedReaders d at installed
    simpa [hit] using installed

def movedRows (cut : MoveCut) (q : Scope) (rows : List (Nat × List Nat))
    (accepted : Nat → Bool) :=
  (rows.filter fun r => accepted r.1 && membership cut r.2 q).map Prod.fst

theorem untouched_rows (root id : Nat) (index : List (Nat × List Nat)) (d : Option Anchors)
    (q : Scope) (installed : Installed id index d q) (old fresh : MoveCut)
    (miss : id ∉ dispatch root (indexRows index) d old fresh)
    (tasks : List (Nat × List Nat)) (accepted : Nat → Bool) :
    movedRows old q tasks accepted = movedRows fresh q tasks accepted := by
  simp only [movedRows, untouched_query root id index d q installed old fresh miss]

/-- Rank keys encode a fixed total order with stable element identity as a
    tie-break. Inputs are disjoint child partitions sorted by that order. -/
abbrev leRank (a b : Nat) : Bool := decide (a ≤ b)
def combine (k : Nat) (a b : List Nat) := (List.merge a b leRank).take k

private theorem merge_cut (k i j : Nat) (a b : List Nat) (hi : k ≤ i) (hj : k ≤ j) :
    combine k (a.take i) (b.take j) = combine k a b := by
  induction k generalizing i j a b with
  | zero => simp [combine]
  | succ k ih =>
    cases i with
    | zero => omega
    | succ i =>
      cases j with
      | zero => omega
      | succ j =>
        cases a with
        | nil => simp [combine, List.take_take, Nat.min_eq_left hj]
        | cons x xs =>
          cases b with
          | nil => simp only [combine, List.take_nil, List.merge_right, List.take_take,
                     Nat.min_eq_left hi]
          | cons y ys =>
            by_cases h : leRank x y = true
            · simpa only [combine, List.take_succ_cons, List.cons_merge_cons_pos _ _ _ h,
                List.cons.injEq, true_and] using
                congrArg (List.cons x) (ih i (j+1) xs (y::ys) (by omega) (by omega))
            · simpa only [combine, List.take_succ_cons, List.cons_merge_cons_neg _ _ _ h,
                List.cons.injEq, true_and] using
                congrArg (List.cons y) (ih (i+1) j (x::xs) ys (by omega) (by omega))

theorem summaries_exact (k : Nat) (a b : List Nat) :
    combine k (a.take k) (b.take k) = combine k a b :=
  merge_cut k k k a b (by omega) (by omega)

/-- Sibling summaries are already bound to this visibility/rank projection;
    rebuild the path only. An empty replacement models detachment or denial. -/
def repair (k : Nat) (subtree : List Nat) (siblings : List (List Nat)) :=
  siblings.foldl (combine k) subtree

def full (subtree : List Nat) (siblings : List (List Nat)) :=
  siblings.foldl (fun a b => List.merge a b leRank) subtree

theorem full_inventory (a : List Nat) (ss : List (List Nat)) :
    (full a ss).Perm (a ++ ss.flatten) := by
  induction ss generalizing a with
  | nil => simp [full]
  | cons s ss ih =>
    exact (ih (List.merge a s leRank)).trans (by
      simpa [List.append_assoc] using
        (List.merge_perm_append (xs := a) (ys := s) (le := leRank)).append_right ss.flatten)

theorem full_ranked (a : List Nat) (ss : List (List Nat)) (ha : a.Pairwise (fun x y => leRank x y = true))
    (hs : ∀ s ∈ ss, s.Pairwise (fun x y => leRank x y = true)) :
    (full a ss).Pairwise (fun x y => leRank x y = true) := by
  induction ss generalizing a with
  | nil => exact ha
  | cons s ss ih =>
    apply ih
    · apply List.pairwise_merge (fun x y z => by simp [leRank]; omega)
        (fun x y => by simp [leRank]; omega) a s ha (hs s (by simp))
    · intro t ht
      exact hs t (by simp [ht])

theorem repair_exact (k : Nat) (subtree : List Nat) (siblings : List (List Nat)) :
    repair k (subtree.take k) (siblings.map (List.take k)) = (full subtree siblings).take k := by
  induction siblings generalizing subtree with
  | nil => rfl
  | cons s rest ih =>
    simp only [repair, full, List.map_cons, List.foldl_cons]
    rw [summaries_exact]
    exact ih (List.merge subtree s leRank)

/-- Number of ranked input entries presented to the merges, including
    repeated entries at successive levels. Index and payload work are separate. -/
def inputSlots (k : Nat) (a : List Nat) : List (List Nat) → Nat
  | [] => 0
  | s::rest => a.length + s.length + inputSlots k (combine k a s) rest

theorem repair_budget (k : Nat) (a : List Nat) (ss : List (List Nat)) (ha : a.length ≤ k)
    (hs : ∀ s ∈ ss, s.length ≤ k) : inputSlots k a ss ≤ (2*k)*ss.length := by
  induction ss generalizing a with
  | nil => simp [inputSlots]
  | cons s ss ih =>
    have next : (combine k a s).length ≤ k := by
      rw [combine, List.length_take]
      exact Nat.min_le_left ..
    have tail := ih (combine k a s) next (fun t ht => hs t (by simp [ht]))
    have side := hs s (by simp)
    simp only [inputSlots, List.length_cons, Nat.mul_succ]
    omega

#guard writes 30 ⟨[0,1],true⟩ ⟨[0,2],true⟩ == [2,4]
#guard writes 30 ⟨[0,1],true⟩ ⟨[0,2],false⟩ == [0,2,61]
#guard repair 2 [] [[4,8]] == [4,8]
#guard repair 2 [1,3] [[2,6]] == [1,2]
-- Two old winner lists coincide; deleting rank 1 exposes different runners-up.
#guard combine 1 [1] [4] == combine 1 [1] [8]
#guard combine 1 [] [4] != combine 1 [] [8]

end Kontinuum.SharedOrgSubtreeMove

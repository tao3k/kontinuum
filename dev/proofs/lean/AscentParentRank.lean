-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.C4.Ranked

namespace Kontinuum.AscentParentRank
open LeanPoo.C4

abbrev Edges (α : Type) := α → α → Prop

/-- Least positive closure of the two ancestor rules in ascent-live.ss. -/
inductive Anc {α : Type} (p : Edges α) : α → α → Prop
  | edge {a b} : p a b → Anc p a b
  | extend {a b c} : p a b → Anc p b c → Anc p a c

def Parent (g : Graph) : Edges String := fun child parent =>
  ∃ node ∈ g.nodes, node.name = child ∧ parent ∈ node.parentOrders.flatten

def Descends {α} (rank : α → Nat) (p : Edges α) := ∀ a b, p a b → rank b < rank a

theorem from_leanpoo {g : Graph} (cert : Ranked g) : Descends cert.rank (Parent g) := by
  intro a b ⟨node,mem,name,edge⟩
  rw [← name]
  exact cert.parentLower node mem b edge

private def rootAndIsland : Graph := ⟨[⟨"root",[],false⟩,⟨"island",[["island"]],false⟩]⟩
-- Even an isolated self-loop outside the requested root is checked.
#guard !(rootAndIsland.checkRank (fun _ => 0)).toOption.isSome
#guard ((⟨[⟨"root",[],false⟩,⟨"leaf",[["root"]],false⟩]⟩ : Graph).checkRank
    (fun s => if s = "root" then 0 else 1)).toOption.isSome

theorem decreases {α} {p : Edges α} {rank : α → Nat} (ok : Descends rank p)
    {a b} (derived : Anc p a b) : rank b < rank a := by
  induction derived with
  | edge e => exact ok _ _ e
  | extend e _ ih => exact Nat.lt_trans ih (ok _ _ e)

theorem no_cycle_rows {α} {p : Edges α} {rank : α → Nat} (ok : Descends rank p) (x : α) :
    ¬ Anc p x x := fun h => (Nat.lt_irrefl _) (decreases ok h)

/-- This is the authoritative publication of the next relation. Events not
    pinned to this old/new pair do not establish its edge set. -/
def edit {α} (old erased added : Edges α) : Edges α :=
  fun a b => (old a b ∧ ¬ erased a b) ∨ added a b

theorem repair {α} {old erased added : Edges α} {rank : α → Nat}
    (before : Descends rank old) (insertions : Descends rank added) :
    Descends rank (edit old erased added) := by
  intro a b h
  rcases h with ⟨oldEdge,_⟩ | newEdge
  · exact before _ _ oldEdge
  · exact insertions _ _ newEdge

/-- Distinct ancestor pairs cannot exceed the cartesian product of the
    complete endpoint universe. This bound does not enumerate the product. -/
theorem ancestor_budget {α} (nodes : List α) (rows : List (α × α)) (dedup : rows.Nodup)
    (cover : ∀ ab ∈ rows, ab.1 ∈ nodes ∧ ab.2 ∈ nodes) :
    rows.length ≤ nodes.length * nodes.length := by
  have sub : rows ⊆ nodes.flatMap (fun a => nodes.map (Prod.mk a)) := by
    intro ab h
    obtain ⟨l,r⟩ := cover ab h
    exact List.mem_flatMap.mpr ⟨ab.1,l,List.mem_map.mpr ⟨ab.2,r,rfl⟩⟩
  have size (xs : List α) :
      (xs.flatMap (fun a => nodes.map (Prod.mk a))).length = xs.length * nodes.length := by
    induction xs with
    | nil => simp
    | cons a xs ih => simp [List.flatMap_cons,ih,Nat.succ_mul,Nat.add_comm]
  simpa [size] using dedup.length_le_of_subset sub

structure Counts where
  input : Nat
  residual : Nat -- all other derived rows, including coupled
  ancestors : Nat

def fits (c : Counts) : Prop :=
  c.input ≤ 2048 ∧ c.residual+c.ancestors ≤ 16384 ∧ c.input+c.residual+c.ancestors ≤ 65536

theorem ordinary_limits (c : Counts) (u r : Nat) (covered : c.ancestors ≤ u*u)
    (others : c.residual ≤ r) (inputOK : c.input ≤ 2048)
    (derivedOK : r+u*u ≤ 16384) (outputOK : c.input+r+u*u ≤ 65536) : fits c := by
  unfold fits
  omega

/-- Chain fixture. A row of the full closure exists for every smaller parent
    index, including the immediately preceding vertex. -/
def previous (a b : Nat) : Prop := a = b+1

theorem chain_exact (a b : Nat) : Anc previous a b ↔ b < a := by
  constructor
  · apply decreases (rank := id)
    intro i j h
    change i = j+1 at h
    change j < i
    omega
  · intro h
    induction a with
    | zero => omega
    | succ a ih =>
      by_cases last : b = a
      · subst b; exact .edge rfl
      · exact .extend (b := a) rfl (ih (by omega))

def chainRows : Nat → Nat
  | 0 => 0
  | n+1 => chainRows n + (List.range n).length

theorem chain_count (n : Nat) : 2 * chainRows n = n * (n-1) := by
  induction n with
  | zero => rfl
  | succ n ih =>
    cases n with
    | zero => rfl
    | succ k =>
      change 2 * (chainRows (k+1) + (List.range (k+1)).length) = (k+1+1)*(k+1)
      change 2 * chainRows (k+1) = (k+1)*k at ih
      rw [List.length_range,Nat.mul_add,ih,Nat.mul_comm (k+1) k,← Nat.add_mul]

/-- Explicit units let the adopter price the rank proof, missed bounded cases
    and exact-cache hits before selecting this specialization. -/
theorem break_even (common misses rows perRow rankBuild upkeep fallback : Nat) :
    common + rankBuild + upkeep + fallback < common + misses * rows * perRow ↔
    rankBuild + upkeep + fallback < misses * rows * perRow := by omega

example : chainRows 64 = 2016 := by decide
example : ¬ fits ⟨511,0,chainRows 256⟩ := by
  have h := chain_count 256
  simp only [fits]
  omega

/-- Every nonempty path starts in the child column of the EDB and
    ends in its parent column. This holds even for a path of length one. -/
theorem path_endpoints {α} {p : Edges α} {a b} (h : Anc p a b) :
    (∃ y, p a y) ∧ (∃ x, p x b) := by
  induction h with
  | edge direct => exact ⟨⟨_,direct⟩,⟨_,direct⟩⟩
  | extend head _ tail => exact ⟨⟨_,head⟩,tail.2⟩

private def oriented {α} (rank : α → Nat) (a b : α) :=
  if rank b < rank a then (a,b) else (b,a)

/-- Proof-only inventory, one candidate for each unordered pair.
    The admission path uses the closed formula, never this enumeration. -/
private def pairs {α} (rank : α → Nat) : List α → List (α × α)
  | [] => []
  | x :: xs => xs.map (oriented rank x) ++ pairs rank xs

private theorem contains_pair {α} (rank : α → Nat) (xs : List α) (a b : α)
    (ha : a ∈ xs) (hb : b ∈ xs) (lt : rank b < rank a) : (a,b) ∈ pairs rank xs := by
  induction xs with
  | nil => simp at ha
  | cons x xs ih =>
    simp only [pairs,List.mem_append,List.mem_map]
    rcases List.mem_cons.mp ha with rfl | ax
    · have bx : b ∈ xs := (List.mem_cons.mp hb).resolve_left (fun eq => by subst eq; omega)
      exact Or.inl ⟨b,bx,by simp [oriented,lt]⟩
    · rcases List.mem_cons.mp hb with rfl | bx
      · exact Or.inl ⟨a,ax,by simp [oriented,Nat.not_lt_of_ge (Nat.le_of_lt lt)]⟩
      · exact Or.inr (ih ax bx)

private theorem pairs_length {α} (rank : α → Nat) (xs : List α) :
    (pairs rank xs).length = chainRows xs.length := by
  induction xs with
  | nil => rfl
  | cons x xs ih => simp [pairs,chainRows,ih,Nat.add_comm]

/-- The three sizes come from the normalized parent table. The proof
    accepts an over-cover of the vertex domain; duplicate inventory entries
    only weaken the bound. Relation rows themselves have set semantics. -/
def parentBound (nodes children parents : Nat) := min (nodes*(nodes-1)/2) (children*parents)

theorem closure_bound {α} (rank : α → Nat) (es : List (α × α)) (domain : List α)
    (children parents : List α) (childOK : ∀ e ∈ es, e.1 ∈ children ∧ e.1 ∈ domain)
    (parentOK : ∀ e ∈ es, e.2 ∈ parents ∧ e.2 ∈ domain)
    (checked : Descends rank (fun a b => (a,b) ∈ es)) (rows : List (α × α))
    (unique : rows.Nodup) (generated : ∀ e ∈ rows, Anc (fun a b => (a,b) ∈ es) e.1 e.2) :
    rows.length ≤ parentBound domain.length children.length parents.length := by
  have endpoints (e) (h : e ∈ rows) := path_endpoints (generated e h)
  have triangular : rows ⊆ pairs rank domain := by
    intro e h
    obtain ⟨⟨p,cp⟩,⟨c,pc⟩⟩ := endpoints e h
    exact contains_pair rank domain _ _ (childOK _ cp).2 (parentOK _ pc).2 (decreases checked (generated e h))
  have rectangle : rows ⊆ children.flatMap (fun a => parents.map (Prod.mk a)) := by
    intro e h
    obtain ⟨⟨p,cp⟩,⟨c,pc⟩⟩ := endpoints e h
    exact List.mem_flatMap.mpr ⟨e.1,(childOK _ cp).1,List.mem_map.mpr ⟨e.2,(parentOK _ pc).1,rfl⟩⟩
  have productSize (xs : List α) : (xs.flatMap (fun a => parents.map (Prod.mk a))).length
      = xs.length * parents.length := by
    induction xs with
    | nil => simp
    | cons x xs ih => simp [ih,Nat.succ_mul,Nat.add_comm]
  have ht := unique.length_le_of_subset triangular
  have hr := unique.length_le_of_subset rectangle
  rw [pairs_length] at ht
  rw [productSize] at hr
  have form := chain_count domain.length
  exact Nat.le_min.mpr ⟨by omega,hr⟩

/-- Construct column inventories from the same normalized facts as the
    evaluator. Isolated nodes cannot occur in a nonempty ancestor row. -/
def columnBound {α} [DecidableEq α] (es : List (α × α)) :=
  let c := (es.map Prod.fst).eraseDups
  let p := (es.map Prod.snd).eraseDups
  parentBound (c ++ p).eraseDups.length c.length p.length

theorem column_bound_sound {α} [DecidableEq α] (rank : α → Nat) (es rows : List (α × α))
    (checked : Descends rank (fun a b => (a,b) ∈ es)) (unique : rows.Nodup)
    (generated : ∀ e ∈ rows, Anc (fun a b => (a,b) ∈ es) e.1 e.2) :
    rows.length ≤ columnBound es := by
  unfold columnBound
  apply closure_bound rank es _ _ _ _ _ checked rows unique generated
  · intro e h
    have mem := List.mem_map.mpr (⟨e,h,rfl⟩ : ∃ x ∈ es, Prod.fst x = e.1)
    simp [mem]
  · intro e h
    have mem := List.mem_map.mpr (⟨e,h,rfl⟩ : ∃ x ∈ es, Prod.snd x = e.2)
    simp [mem]

/-- If no middle vertex can connect two edges, positive closure is exactly
    the base relation. This includes a large matching and a one-level star. -/
theorem no_middle_exact {α} {p : Edges α}
    (disjoint : ∀ {a b c}, p a b → p b c → False) (a c : α) :
    Anc p a c ↔ p a c := by
  constructor
  · intro h
    cases h with
    | edge e => exact e
    | extend e tail =>
      obtain ⟨z,hz⟩ := (path_endpoints tail).1
      exact False.elim (disjoint e hz)
  · exact Anc.edge

def noMiddle {α} [DecidableEq α] (es : List (α × α)) : Bool :=
  let parents := (es.map Prod.snd).eraseDups
  (es.map Prod.fst).eraseDups.all (fun c => !(parents.contains c))

/-- For the two distinct-column inventories this list is their union.
    The hot root supplies its maintained cardinality. -/
def endpointUnion {α} [DecidableEq α] (children parents : List α) :=
  parents ++ children.filter (fun c => !(parents.contains c))

theorem disjoint_from_counts {α} [DecidableEq α] (children parents : List α) :
    (endpointUnion children parents).length = parents.length + children.length ↔
      children.all (fun c => !(parents.contains c)) = true := by
  simp only [endpointUnion,List.length_append,Nat.add_right_inj,List.length_filter_eq_length_iff,
    List.all_eq_true]

def indexedBound {α} [DecidableEq α] (es : List (α × α)) :=
  if noMiddle es then es.eraseDups.length else columnBound es

theorem indexed_bound_sound {α} [DecidableEq α] (rank : α → Nat) (es rows : List (α × α))
    (checked : Descends rank (fun a b => (a,b) ∈ es)) (unique : rows.Nodup)
    (generated : ∀ e ∈ rows, Anc (fun a b => (a,b) ∈ es) e.1 e.2) :
    rows.length ≤ indexedBound es := by
  unfold indexedBound
  split
  next ok =>
    have disjoint {a b c : α} (ab : (a,b) ∈ es) (bc : (b,c) ∈ es) : False := by
      have hp : b ∈ es.map Prod.snd := List.mem_map.mpr ⟨(a,b),ab,rfl⟩
      have hc : b ∈ es.map Prod.fst := List.mem_map.mpr ⟨(b,c),bc,rfl⟩
      have rejected := List.all_eq_true.mp ok b (by simpa using hc)
      simp [hp] at rejected
    apply unique.length_le_of_subset
    intro e he
    have edge := (no_middle_exact (p := fun a b => (a,b) ∈ es)
      (fun h j => disjoint h j) e.1 e.2).mp (generated e he)
    simpa using edge
  next => exact column_bound_sound rank es rows checked unique generated

theorem guarded_budget (c : Counts) (bound : Nat) (cert : c.ancestors ≤ bound)
    (i : c.input ≤ 2048) (d : c.residual+bound ≤ 16384)
    (o : c.input+c.residual+bound ≤ 65536) : fits c := by unfold fits; omega

example : parentBound 512 511 1 = 511 ∧ parentBound 181 180 180 = 16290 ∧
    parentBound 182 181 181 = 16471 := by decide

/-- The residual computation runs against all current non-parent relations;
    its sorted four answers and raw input count pass through. Ordinary
    fallback owns exact native errors, including any input/session error.
    This layer starts after ordinary input validation and a successful
    private residual evaluation. -/
structure Residual where
  invalidated : List String
  picEligible : List String
  deadOverrides : List String
  sharedPeers : List String
  inputOccurrences : Nat
  otherDerived : Nat -- includes coupled, excludes cycle_node
  deriving DecidableEq

abbrev Result := Option (List String × Residual)

def report (r : Residual) (anc : List (String × String)) : Result :=
  let cycle := (anc.filter (fun e => e.1 == e.2)).map Prod.fst
  let derived := r.otherDerived + cycle.length + anc.length
  if r.inputOccurrences ≤ 2048 ∧ derived ≤ 16384 ∧ r.inputOccurrences+derived ≤ 65536
  then some (cycle,r) else none

def specialize (rank : String → Nat) (edges : List (String × String))
    (r : Residual) (ordinary : Unit → Result) : Result :=
  let bound := indexedBound edges
  if edges.all (fun e => decide (rank e.2 < rank e.1)) &&
    decide (r.inputOccurrences ≤ 2048 ∧ r.otherDerived+bound ≤ 16384 ∧
      r.inputOccurrences+r.otherDerived+bound ≤ 65536)
  then some ([],r) else ordinary ()

theorem same_observation (rank : String → Nat) (edges rows : List (String × String))
    (unique : rows.Nodup) (r : Residual)
    (generated : ∀ e ∈ rows, Anc (fun a b => (a,b) ∈ edges) e.1 e.2) :
    specialize rank edges r (fun _ => report r rows) = report r rows := by
  simp only [specialize]
  split
  next ok =>
    obtain ⟨h,limits⟩ := Bool.and_eq_true_iff.mp ok
    have down : Descends rank (fun a b => (a,b) ∈ edges) := by
      intro a b ab
      exact of_decide_eq_true (List.all_eq_true.mp h _ ab)
    have zero : rows.filter (fun e => e.1 == e.2) = [] := by
      apply List.filter_eq_nil_iff.mpr
      intro e he
      have dec := decreases down (generated e he)
      have ne : e.1 ≠ e.2 := fun eq => by rw [eq] at dec; omega
      simp [ne]
    have bound := indexed_bound_sound rank edges rows down unique generated
    obtain ⟨i,d,o⟩ := of_decide_eq_true limits
    have d' : r.otherDerived+rows.length ≤ 16384 := by omega
    have o' : r.inputOccurrences+(r.otherDerived+rows.length) ≤ 65536 := by omega
    simp [report,zero,i,d',o']
  next => rfl

end Kontinuum.AscentParentRank

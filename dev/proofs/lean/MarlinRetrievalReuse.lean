-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
namespace Kontinuum.MarlinRetrievalReuse

/- The GQL query declares an order on (semantic sort value, structural ID).
IDs are stable, collision-checked representatives of governed structural
terms within a binding. Enumeration order and source coordinates are absent. -/
structure OrderKey where
  score : Nat
  stableId : Nat
  deriving DecidableEq, Repr

def before (a b : OrderKey) : Prop :=
  a.score < b.score ∨ (a.score = b.score ∧ a.stableId < b.stableId)
instance (a b : OrderKey) : Decidable (before a b) := by unfold before; infer_instance

private theorem strict_ne {a b : OrderKey} (h : before a b) : a ≠ b := by
  intro eq
  subst b
  simp [before] at h

private theorem before_chain {a b c : OrderKey} (ab : before a b ∨ a = b)
    (bc : before b c) : before a c := by
  rcases ab with h | rfl
  · unfold before at *
    omega
  · exact bc

structure Row where
  key : OrderKey
  payload : Nat
  deriving DecidableEq, Repr

inductive Edit where
  | insert (row : Row)
  | erase (key : OrderKey)
  deriving Repr

def Edit.key : Edit → OrderKey
  | .insert row => row.key
  | .erase key => key

def insertRow (x : Row) : List Row → List Row
  | [] => [x]
  | r :: rs => if before r.key x.key then r :: insertRow x rs else x :: r :: rs

def editRows (rs : List Row) : Edit → List Row
  | .insert x => insertRow x rs
  | .erase key => rs.filter (fun r => r.key != key)

private theorem edit_after (kept tail : List Row) (op : Edit)
    (afterAll : ∀ r ∈ kept, before r.key op.key) :
    editRows (kept ++ tail) op = kept ++ editRows tail op := by
  induction kept with
  | nil => simp
  | cons h rest ih =>
    have hh := afterAll h (by simp)
    have hr := ih (fun r mem => afterAll r (by simp [mem]))
    cases op with
    | insert row =>
      change before h.key row.key at hh
      simpa [editRows,insertRow,hh] using congrArg (List.cons h) hr
    | erase key =>
      change before h.key key at hh
      simpa [editRows,strict_ne hh] using congrArg (List.cons h) hr

theorem journal_after (kept tail : List Row) (ops : List Edit) (fence : OrderKey)
    (headBound : ∀ r ∈ kept, before r.key fence ∨ r.key = fence)
    (deltaBound : ∀ op ∈ ops, before fence op.key) :
    ops.foldl editRows (kept ++ tail) = kept ++ ops.foldl editRows tail := by
  induction ops generalizing tail with
  | nil => rfl
  | cons op rest ih =>
    have h := edit_after kept tail op (fun r mem =>
      before_chain (headBound r mem) (deltaBound op (by simp)))
    simp only [List.foldl_cons, h]
    exact ih _ (fun e mem => deltaBound e (by simp [mem]))

/-- A full window owns its saved last ordered key. Checking one bound per edit
preserves the projected rows including their payload and their order. -/
theorem bounded_view (kept tail : List Row) (ops : List Edit) (fence : OrderKey)
    (headBound : ∀ r ∈ kept, before r.key fence ∨ r.key = fence) (deltaBound : ∀ op ∈ ops, before fence op.key) :
    (ops.foldl editRows (kept ++ tail)).take kept.length = kept := by
  rw [journal_after kept tail ops fence headBound deltaBound, List.take_left]

/- Each atom is a full reusable page (or one token for a token trie). A donor
is a resident path including its ancestry, not necessarily a request ID. The
caller supplies exact equality at that cut, live backing and authority.
All comparisons share a sealed model input and the same eligibility policy. -/
structure Atom (D : Type) where
  weight : Nat
  accepts : D → Bool

def survivors (pool : List D) (atoms : List (Atom D)) : List D :=
  atoms.foldl (fun ds atom => ds.filter atom.accepts) pool

theorem survivor_iff (pool : List D) (atoms : List (Atom D)) (d : D) :
    d ∈ survivors pool atoms ↔ d ∈ pool ∧ ∀ a ∈ atoms, a.accepts d = true := by
  induction atoms generalizing pool with
  | nil => simp [survivors]
  | cons a rest ih =>
    change d ∈ survivors (pool.filter a.accepts) rest ↔ _
    rw [ih, List.mem_filter]
    simp only [List.forall_mem_cons]
    exact ⟨fun h => ⟨h.1.1,h.1.2,h.2⟩, fun h => ⟨⟨h.1,h.2.1⟩,h.2.2⟩⟩

def prefixWork (pool : List D) : List (Atom D) → Nat
  | [] => 0
  | a :: rest =>
    let next := pool.filter a.accepts
    if next.isEmpty then 0 else a.weight + prefixWork next rest

/-- Reference trie asks whether any original path matches the entire prefix
at every new depth. This may revisit paths previously ruled out. -/
def trieWork (pool : List D) (prior : D → Bool) : List (Atom D) → Nat
  | [] => 0
  | a :: rest =>
    let through := fun d => a.accepts d && prior d
    if pool.any through then a.weight + trieWork pool through rest else 0

theorem prefix_eq_trie (pool : List D) (prior : D → Bool) (atoms : List (Atom D)) :
    prefixWork (pool.filter prior) atoms = trieWork pool prior atoms := by
  induction atoms generalizing prior with
  | nil => rfl
  | cons a rest ih =>
    let through := fun d => a.accepts d && prior d
    simp only [prefixWork,trieWork,List.filter_filter]
    change (if (pool.filter through).isEmpty then 0 else
      a.weight + prefixWork (pool.filter through) rest) =
      (if pool.any through then a.weight + trieWork pool through rest else 0)
    rw [ih]
    cases h : pool.any through with
    | false =>
      have := List.filter_eq_nil_iff.mpr (List.any_eq_false.mp h)
      simp [this]
    | true =>
      obtain ⟨d,hd,hp⟩ := List.any_eq_true.mp h
      have mem := List.mem_filter.mpr (And.intro hd hp)
      cases e : pool.filter through with
      | nil => simp [e] at mem
      | cons => rfl

def localWork (pool : List D) (atoms : List (Atom D)) :=
  (atoms.map fun a => if pool.any a.accepts then a.weight else 0).sum

def weight (atoms : List (Atom D)) := (atoms.map Atom.weight).sum

theorem prefix_le_total (ds : List D) (atoms : List (Atom D)) :
    prefixWork ds atoms ≤ weight atoms := by
  induction atoms generalizing ds with
  | nil => simp [prefixWork, weight]
  | cons a rest ih =>
    simp only [prefixWork, weight, List.map_cons,List.sum_cons]
    split
    · omega
    · exact Nat.add_le_add_left (ih _) _

/-- Lower bound for arbitrarily correlated traces: certify one resident path
through a given cut; no assumptions about the tokens after that cut. -/
theorem stable_head (ds : List D) (head tail : List (Atom D)) (d : D)
    (resident : d ∈ ds) (same : ∀ a ∈ head, a.accepts d = true) :
    weight head ≤ prefixWork ds (head ++ tail) := by
  induction head generalizing ds with
  | nil => simp [weight]
  | cons a rest ih =>
    have live : d ∈ ds.filter a.accepts := List.mem_filter.mpr ⟨resident, same a (by simp)⟩
    have ne : (ds.filter a.accepts).isEmpty = false := by
      cases h : ds.filter a.accepts with
      | nil => simp [h] at live
      | cons => rfl
    simpa [prefixWork, weight, ne] using Nat.add_le_add_left
      (ih _ live (fun x hx => same x (by simp [hx]))) a.weight

structure Visit (D : Type) where
  donors : List D
  atoms : List (Atom D)

def visitsHit (xs : List (Visit D)) := (xs.map fun v => prefixWork v.donors v.atoms).sum
def visitsTotal (xs : List (Visit D)) := (xs.map fun v => weight v.atoms).sum
def visitsMiss (xs : List (Visit D)) :=
  (xs.map fun v => weight v.atoms - prefixWork v.donors v.atoms).sum

theorem trace_balance (xs : List (Visit D)) :
    visitsHit xs + visitsMiss xs = visitsTotal xs := by
  induction xs with
  | nil => rfl
  | cons v rest ih =>
    have := prefix_le_total v.donors v.atoms
    simp only [visitsHit,visitsMiss,visitsTotal,List.map_cons,List.sum_cons] at *
    omega

theorem ninety_percent (xs : List (Visit D)) :
    9 * visitsTotal xs ≤ 10 * visitsHit xs ↔ 10 * visitsMiss xs ≤ visitsTotal xs := by
  have := trace_balance xs
  omega

/-- One donor per warm visit is enough. Peer identities and suffixes may all
differ. A caller counts the first cold visit in the denominator separately. -/
theorem warm_family (head : List (Atom D)) (xs : List (List D × List (Atom D)))
    (warm : ∀ x ∈ xs, ∃ d ∈ x.1, ∀ a ∈ head, a.accepts d = true) :
    xs.length * weight head ≤ visitsHit
      (xs.map (fun x => (⟨x.1,head ++ x.2⟩ : Visit D))) := by
  induction xs with
  | nil => simp [visitsHit]
  | cons x rest ih =>
    obtain ⟨d,hd,ha⟩ := warm x (by simp)
    have hx := stable_head x.1 head x.2 d hd ha
    have ht := ih (fun y hy => warm y (by simp [hy]))
    simpa [visitsHit,Nat.add_mul,Nat.add_comm] using Nat.add_le_add hx ht

/- Source identity locates an object. Its selected fields determine the
actual input to a pure host or numeric producer. Lists here are already
framed, with the tokenizer boundary state accounted for by the producer. -/
structure ScopeFrame where
  relation : String
  kind : String
  symbol : String
  deriving DecidableEq, Repr

/-- Typed structure of the selector expression. Exact descendants can
add parser-defined segments below the canonical item. -/
structure Locator where
  language : String
  ownerPath : String
  scopes : List ScopeFrame
  kind : String
  symbol : String
  descendants : List (String × String)
  deriving DecidableEq, Repr

structure SyntaxItem where
  locator : Locator
  selected : List Nat
  byteStart : Nat
  deriving DecidableEq, Repr

def candidates (q : Locator) (tree : List SyntaxItem) :=
  tree.filter (fun n => decide (n.locator = q))
def uniqueItem : List SyntaxItem → Option SyntaxItem
  | [n] => some n
  | _ => none

def selectedCode (q : Locator) (tree : List SyntaxItem) :=
  (uniqueItem (candidates q tree)).map (fun n => (n.locator,n.selected))
def livePosition (q : Locator) (tree : List SyntaxItem) :=
  (uniqueItem (candidates q tree)).map SyntaxItem.byteStart

def shifted (delta : Nat) (n : SyntaxItem) := {n with byteStart := delta + n.byteStart}

private theorem shifted_candidates (q : Locator) (tree : List SyntaxItem) (delta : Nat) :
    candidates q (tree.map (shifted delta)) = (candidates q tree).map (shifted delta) := by
  induction tree with
  | nil => rfl
  | cons n rest ih =>
    by_cases h : n.locator = q <;> simp [candidates,shifted,h] at ih ⊢ <;> exact ih

theorem resolve_after_move (q : Locator) (tree : List SyntaxItem) (delta : Nat) :
    selectedCode q (tree.map (shifted delta)) = selectedCode q tree ∧
    livePosition q (tree.map (shifted delta)) = (livePosition q tree).map (delta + ·) := by
  simp only [selectedCode,livePosition,shifted_candidates]
  cases candidates q tree with
  | nil => exact ⟨rfl,rfl⟩
  | cons n rest =>
    cases rest <;> exact ⟨rfl,rfl⟩

theorem unrelated_insert (q : Locator) (sib : SyntaxItem) (tree : List SyntaxItem)
    (other : sib.locator ≠ q) : candidates q (sib :: tree) = candidates q tree := by
  simp [candidates,other]

theorem unique_at_same_position (old other : SyntaxItem) (h : old.locator ≠ other.locator) :
    selectedCode old.locator [{other with byteStart := old.byteStart}] = none := by
  simp [selectedCode,candidates,Ne.symm h,uniqueItem]

theorem ambiguous (x y : SyntaxItem) (h : x.locator = y.locator) :
    selectedCode x.locator [x,y] = none := by
  simp [selectedCode,candidates,h,uniqueItem]

/-- Disjoint concrete syntax pieces cover the current wire, including
trivia and delimiters. A piece can represent a whole subtree with a known
byte measure. The selector index is a projection of that concrete cut. -/
structure Piece where
  locator : Locator
  selected : List Nat
  width : Nat

def layout (start : Nat) : List Piece → List SyntaxItem
  | [] => []
  | p :: rest => ⟨p.locator,p.selected,start⟩ :: layout (start + p.width) rest

theorem layout_shift (pieces : List Piece) (start delta : Nat) :
    layout (delta + start) pieces = (layout start pieces).map (shifted delta) := by
  induction pieces generalizing start with
  | nil => rfl
  | cons p rest ih =>
    simp only [layout,List.map_cons,shifted,Nat.add_assoc]
    exact congrArg (List.cons _) (ih (start+p.width))

/-- The current source position follows the selected expression through
concatenation. Inserting another subtree before it pays that subtree's
concrete byte width. The lookup keeps the governed structural projection. -/
theorem prepend_syntax (q : Locator) (first : Piece) (rest : List Piece)
    (other : first.locator ≠ q) :
    selectedCode q (layout 0 (first :: rest)) = selectedCode q (layout 0 rest) ∧
    livePosition q (layout 0 (first :: rest)) =
      (livePosition q (layout 0 rest)).map (first.width + ·) := by
  have move := resolve_after_move q (layout 0 rest) first.width
  rw [← layout_shift] at move
  simpa [selectedCode,livePosition,layout,candidates,other] using move

structure OrgView where
  contractId : Nat
  body : List Nat
def orgFields (body : Bool) (o : OrgView) :=
  if body then o.contractId :: o.body else [o.contractId]

theorem body_edit (o : OrgView) (bs : List Nat) :
    orgFields false {o with body := bs} = orgFields false o := rfl

/-- Composition all the way to token IDs. The renderer takes exactly the
three governed projections and the tokenizer sees the complete wire. This
statement fixes the other framing fields and private prompt envelope. -/
theorem same_model_input (q : Locator) (tree : List SyntaxItem) (o : OrgView) (delta : Nat) (body : List Nat)
    (kept tail : List Row) (ops : List Edit) (fence : OrderKey)
    (headBound : ∀ r ∈ kept, before r.key fence ∨ r.key = fence) (deltaBound : ∀ op ∈ ops, before fence op.key)
    (render : Option (Locator × List Nat) → List Nat → List Row → Wire) (encode : Wire → List Nat) :
    encode (render (selectedCode q (tree.map (shifted delta)))
      (orgFields false {o with body := body})
      ((ops.foldl editRows (kept ++ tail)).take kept.length)) =
    encode (render (selectedCode q tree) (orgFields false o) kept) := by
  rw [bounded_view kept tail ops fence headBound deltaBound,(resolve_after_move q tree delta).1,body_edit]

structure LocalInputs where
  binding : Nat  -- immutable operator, weights, adapter, numeric and framing contract
  tokens : List Nat
  positions : List Nat
  deriving DecidableEq

/-- Region legality supplies this factorization through the complete inputs.
A different authorized donor can witness each independent region. -/
theorem mixed_local_donors (key : State → I → LocalInputs) (emit : I → LocalInputs → V)
    (target : State) (donor : I → State) (indices : List I)
    (covered : ∀ i ∈ indices, key (donor i) i = key target i) :
    indices.map (fun i => emit i (key (donor i) i)) =
      indices.map (fun i => emit i (key target i)) := by
  induction indices with
  | nil => rfl
  | cons i rest ih =>
    simp only [List.map_cons,covered i (by simp)]
    rw [ih (fun j hj => covered j (by simp [hj]))]

/-- One retained regional entry. A key is the complete authorized local input
under a fixed operator. This recurrence charges the first fill and every
incompatible key. Eviction breaks a run into separately charged epochs. -/
def builds [DecidableEq K] (last : Option K) : List K → Nat
  | [] => 0
  | k :: ks => (if last = some k then 0 else 1) + builds (some k) ks

theorem resident_repeats [DecidableEq K] (k : K) (n : Nat) :
    builds (some k) (List.replicate n k) = 0 := by
  induction n with
  | zero => rfl
  | succ n ih => simp [List.replicate_succ,builds,ih]

theorem one_region_build [DecidableEq K] (k : K) (n : Nat) :
    builds none (List.replicate (n+1) k) = 1 := by
  rw [List.replicate_succ]
  simp [builds,resident_repeats]

theorem distinct_leading_page (pool : List D) (first : Atom D) (tail : List (Atom D))
    (different : ∀ d ∈ pool, ¬ first.accepts d = true) :
    prefixWork pool (first :: tail) = 0 := by
  simp [prefixWork,List.filter_eq_nil_iff.mpr different]

-- Sixty-four distinct first pages, one interior 256-row projection.
-- Costs are illustrative units of the addressed stage.
example : let calls := 64
          let ordinary := calls * 256
          let regional := builds none (List.replicate calls 7) * 256 + 128 + calls * 8
          ordinary = 16384 ∧ regional = 896 ∧ 10 * regional ≤ ordinary := by decide

/- Certificate probes use immutable, already-authorized metadata. Reorder
only independent pure checks of one candidate. Actual prompt order is fixed. -/
inductive Probe | asp | org | gql deriving DecidableEq, Repr
abbrev Outcome := Probe → Bool

def charge (price : Probe → Nat) (r : Outcome) : List Probe → Nat
  | [] => 0
  | p :: rest => price p + if r p then charge price r rest else 0

theorem permuted_admission (a b : List Probe) (perm : a.Perm b) (r : Outcome) :
    a.all r = b.all r := by
  apply Bool.eq_iff_iff.mpr
  simp only [List.all_eq_true]
  exact ⟨fun h p mem => h p (perm.mem_iff.mpr mem), fun h p mem => h p (perm.mem_iff.mp mem)⟩

def cost (price : Probe → Nat) (xs : List Outcome) (order : List Probe) :=
  (xs.map fun r => charge price r order).sum
def failures (xs : List Outcome) (p : Probe) := xs.countP (fun r => !(r p))

/-- xs is the possibly correlated cohort still alive after the common prefix
of checks. Both orders reach the same suffix on precisely the same rows. -/
theorem swap_cost (xs : List Outcome) (p q : Probe) (rest : List Probe) (price : Probe → Nat) :
    cost price xs (p::q::rest) + price q * failures xs p =
    cost price xs (q::p::rest) + price p * failures xs q := by
  induction xs with
  | nil => simp [cost,failures]
  | cons r xs ih =>
    cases hp : r p <;> cases hq : r q <;>
      simp [cost,charge,failures,hp,hq,Nat.mul_add] at ih ⊢ <;> omega

theorem order_by_rejection (xs : List Outcome) (p q : Probe) (rest : List Probe) (price : Probe → Nat) :
    cost price xs (p::q::rest) ≤ cost price xs (q::p::rest) ↔
      price p * failures xs q ≤ price q * failures xs p := by
  have := swap_cost xs p q rest price
  omega

/-- Work prices use the same unit. 'avoidable' is work the incumbent still
does on these exact inputs. Shared savings stay outside both sides. -/
theorem net_gain (common avoidable publication checks maintenance retention fallback : Nat) :
    common + publication + checks + maintenance + retention + fallback < common + avoidable ↔
    publication + checks + maintenance + retention + fallback < avoidable := by omega

namespace Fixture
open Probe
private def page (w : Nat) (ds : List Nat) : Atom Nat := ⟨w, (ds.contains ·)⟩
private def trace (sets : List (List Nat)) : Visit Nat := ⟨[1,2],sets.map (page 16)⟩

-- Same per-source hit counts in both two-visit traces. The weights are
-- sixteen committed token positions per page, with a separate pending token.
example : visitsHit [trace [[1],[1],[1]],trace [[],[],[]]] = 48 ∧
    visitsHit [trace [[1],[],[1]],trace [[],[1],[]]] = 16 := by decide

example : prefixWork [1,2] [page 16 [1], page 16 [2], page 16 [2]] = 16 ∧
    localWork [1,2] [page 16 [1], page 16 [2], page 16 [2]] = 48 := by decide

-- Nineteen warm visits after one cold visit. The eighteen stable pages
-- can be any mixture of source types. Unique tails miss on every visit.
private def sharedRun : List (Atom Nat) := List.replicate 18 (page 16 [1]) ++ [page 16 []]
private def family : List (Visit Nat) := [⟨[],sharedRun⟩] ++ List.replicate 19 ⟨[1],sharedRun⟩
example : visitsHit family = 5472 ∧ visitsTotal family = 6080 := by decide

private def price : Probe → Nat | asp => 2 | org => 1 | gql => 8
private def outcomes : List Outcome := List.replicate 6 (fun p => p != asp) ++
  [fun p => p != org, fun _ => true]
private def orders := [[asp,org,gql],[asp,gql,org],[org,asp,gql],
                       [org,gql,asp],[gql,asp,org],[gql,org,asp]]
example : orders.map (cost price outcomes) = [26,34,30,78,82,86] := by decide

-- The one accepted candidate saves 32 incremental pointwise rows. Shared
-- costs cancel. All hypotheses below are in one chosen work currency.
example : 32 * 1 < cost price outcomes [asp,org,gql] + 6 + 8 + 6 + 2 ∧
    cost price outcomes [asp,org,gql] + 6 + 8 + 6 + 2 < 32 * 2 := by decide

-- Visible rows rank by (score,structural ID). Payload edits
-- to retained keys, overtake, and insertion in an underfilled window matter.
private def rs : List Row := [⟨⟨0,2⟩,10⟩,⟨⟨1,5⟩,20⟩,⟨⟨2,9⟩,30⟩]
example : (editRows rs (.insert ⟨⟨1,4⟩,80⟩)).take 2 ≠ rs.take 2 ∧
    (editRows (editRows rs (.erase ⟨0,2⟩)) (.insert ⟨⟨0,2⟩,99⟩)).take 2 ≠ rs.take 2 ∧
    (editRows rs (.insert ⟨⟨3,17⟩,100⟩)).take 4 ≠ rs.take 4 := by decide
end Fixture
end Kontinuum.MarlinRetrievalReuse

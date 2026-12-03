-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import GraphKvSlotEdit
import GraphKvLayerRepair
import LeanPoo.Functional.KeyIndex
import DependencyInvalidation

namespace Kontinuum.GraphKvRegionReuse
open GraphKvSlotEdit
open LeanPoo.Functional.Requirements (KeyIndex)
namespace Frame
open Ascent.DependencyInvalidation

-- Keys denote immutable producer cells within one renderer/tokenizer binding.
-- 0 = ordered ancestor span, 1 = N's header through '@', 2 = remaining wire.
abbrev Cells := Nat → List Char
abbrev Writes := List (Nat × List Char)

def publish (old : Nat → S) : List (Nat × S) → Nat → S
  | [] => old
  | (key, bytes) :: rest => publish (fun k => if k = key then bytes else old k) rest

private theorem preserved (old : Nat → S) (w : List (Nat × S)) (k : Nat) (absent : k ∉ w.map Prod.fst) :
    publish old w k = old k := by
  induction w generalizing old with
  | nil => rfl
  | cons entry rest ih =>
    rcases entry with ⟨key,bytes⟩
    simp only [List.map_cons,List.mem_cons,not_or] at absent
    simp [publish, ih _ absent.2, absent.1]

inductive Cut | ancestors | stem deriving DecidableEq, BEq, Repr

def keys : Cut → List Nat | .ancestors => [0] | .stem => [0,1]

def pre (c : Cut) (s : Cells) := match c with
  | .ancestors => s 0
  | .stem => s 0 ++ s 1

def tailBytes (c : Cut) (s : Cells) := match c with
  | .ancestors => s 1 ++ s 2
  | .stem => s 2

def wireBytes (s : Cells) := s 0 ++ (s 1 ++ s 2)
theorem splitWire (c : Cut) (s : Cells) : pre c s ++ tailBytes c s = wireBytes s := by
  cases c <;> simp [pre,tailBytes,wireBytes,List.append_assoc]

inductive Node | source (k : Nat) | region
private def reads (deps : List Nat) : Node → Node → Prop
  | .source a, .source b => a = b
  | .source a, .region => a ∈ deps
  | .region, _ => False

def hits {deps : List Nat} (idx : KeyIndex deps) (w : List (Nat × S)) := w.any fun e => idx.contains e.1

private theorem hits_iff {deps : List Nat} (idx : KeyIndex deps) (w : List (Nat × S)) :
    hits idx w = true ↔ ∃ k ∈ deps, k ∈ w.map Prod.fst := by
  simp only [hits,List.any_eq_true,KeyIndex.contains_iff,List.mem_map]
  constructor
  · rintro ⟨e,mem,hit⟩
    exact ⟨e.1,hit,e,mem,rfl⟩
  · rintro ⟨k,hit,e,mem,rfl⟩
    exact ⟨e,mem,hit⟩

private def Value (S V : Type) : Node → Type
  | .source _ => S
  | .region => V

/-- A registered deterministic region may be anywhere in the computation.
Its producer must prove locality against its complete read set. The runtime
uses the hash membership query on changed keys; the locality proof is erased. -/
theorem clean_region {S V : Type} {deps : List Nat} (idx : KeyIndex deps) (eval : (Nat → S) → V)
    (localLaw : ∀ s t, (∀ k ∈ deps, s k = t k) → eval s = eval t)
    (old : Nat → S) (w : List (Nat × S)) (clean : hits idx w = false) :
    eval old = eval (publish old w) := by
  let changed : Node → Prop
    | .source k => k ∈ w.map Prod.fst
    | .region => ∃ k ∈ deps, k ∈ w.map Prod.fst
  let lift (s : Nat → S) : State Node (Value S V)
    | .source k => s k
    | .region => eval old
  let step (s : State Node (Value S V)) : State Node (Value S V)
    | .source k => s (.source k)
    | .region => eval (fun k => s (.source k))
  have closed : Closed (reads deps) changed := by
    intro a b edge dirty
    cases a with
    | region => cases b <;> cases edge
    | source k =>
      cases b with
      | region => exact ⟨k,edge,dirty⟩
      | source j => exact (show k = j from edge) ▸ dirty
  have localStep : Local (reads deps) step := by
    intro s t n h
    cases n with
    | source k => exact h (.source k) rfl
    | region => exact localLaw _ _ (fun k member => h (.source k) member)
  have agree : AgreeOutside changed (lift old) (lift (publish old w)) := by
    intro target untouched
    cases target with
    | region => rfl
    | source k => exact (preserved old w k untouched).symm
  exact step_frame (reads deps) changed step closed localStep agree .region
    (fun h => Bool.noConfusion (clean.symm.trans ((hits_iff ..).mpr h)))

theorem clean_prefix (c : Cut) (idx : KeyIndex (keys c)) (old : Cells) (w : Writes)
    (clean : hits idx w = false) : pre c old = pre c (publish old w) := by
  apply clean_region idx (pre c) _ old w clean
  intro s t h
  cases c with
  | ancestors => exact h 0 (by simp [keys])
  | stem =>
    change s 0 ++ s 1 = t 0 ++ t 1
    rw [h 0 (by simp [keys]), h 1 (by simp [keys])]
end Frame

open Frame

-- The donor token view and source publication are exact typed identities.
-- Building a row pays for tokenization and for verifying equality once.
structure Row (c : Cut) (old : Cells) (donor : List Nat) where
  count : Nat
  donorTail : List Nat
  closed : sealedEnd (pre c old) = true
  width : count = (encode (pre c old)).length
  aligned : donor = encode (pre c old) ++ donorTail

def issue (c : Cut) (old : Cells) (donor : List Nat) : Option (Row c old donor) := do
  let prefixIDs := encode (pre c old)
  if hc : sealedEnd (pre c old) = true then
    if hm : donor.take prefixIDs.length = prefixIDs then
      return ⟨prefixIDs.length,donor.drop prefixIDs.length,hc,rfl,by
        exact (List.take_append_drop prefixIDs.length donor).symm.trans
          (congrArg (· ++ donor.drop prefixIDs.length) hm)⟩
    else none
  else none

structure Work where
  matched : Nat
  pairs : Nat
  deriving BEq, Repr

def compareTokens : List Nat → List Nat → Work
  | x :: xs, y :: ys => if x = y then
      let w := compareTokens xs ys
      ⟨w.matched+1,w.pairs+1⟩ else ⟨0,1⟩
  | _,_ => ⟨0,0⟩

theorem compare_exact (a b : List Nat) : (compareTokens a b).matched = lcp a b := by
  induction a generalizing b with
  | nil => cases b <;> rfl
  | cons x xs ih => cases b with
    | nil => rfl
    | cons y ys => by_cases h : x = y <;> simp [compareTokens,lcp,h,ih]

-- For a mismatch the only operation on fresh bytes is peekToken. The equal
-- branch can tokenize the dirty suffix to continue after the boundary token.
def probe (donorTail : List Nat) (bytes : List Char) : Work :=
  match donorTail, peekToken bytes with
  | x :: xs, some y => if x = y then
      let w := compareTokens xs (encode bytes).tail
      ⟨w.matched+1,w.pairs+1⟩ else ⟨0,1⟩
  | _,_ => ⟨0,0⟩

theorem probe_exact (d : List Nat) (bytes : List Char) : (probe d bytes).matched = lcp d (encode bytes) := by
  unfold probe
  rw [peekToken_exact]
  cases d <;> cases encode bytes with
  | nil => rfl
  | cons y ys =>
    first | rfl | (rename_i x xs; by_cases h : x = y <;> simp [h,lcp,compare_exact])

private theorem front_lcp (p a b : List Nat) : lcp (p ++ a) (p ++ b) = p.length + lcp a b := by
  induction p with
  | nil => simp
  | cons x xs ih => simp [lcp,ih,Nat.succ_add]

def resume (row : Row c old donor) (fresh : Cells) : Work :=
  let w := probe row.donorTail (tailBytes c fresh)
  ⟨row.count+w.matched,w.pairs⟩

theorem resume_exact (row : Row c old donor) (fresh : Cells) (same : pre c old = pre c fresh) :
    (resume row fresh).matched = lcp donor (encode (wireBytes fresh)) := by
  have closed := row.closed
  rw [same] at closed
  simp only [resume,probe_exact]
  conv => rhs; rw [← splitWire c,encode_at_cut closed,← same,row.aligned,front_lcp]
  rw [row.width]

structure Link where
  binding : Nat  -- exact interned source namespace, layout/renderer, tokenizer and scanner policy
  parent : Nat
  child : Nat
  deriving DecidableEq

-- POO owns the complete write log. Constructing a publication by applying
-- its writes supplies 'exact' by reflexivity; no comparison of snapshots.
structure Journal (old fresh : Cells) where
  link : Link
  writes : Writes
  exact : publish old writes = fresh

structure Indices where
  ancestors : KeyIndex (keys .ancestors)
  stem : KeyIndex (keys .stem)

def buildIndices : Indices := ⟨KeyIndex.ofKeys _, KeyIndex.ofKeys _⟩

structure Permit (c : Cut) (old fresh : Cells) where
  clean : Bool
  sound : clean = true → pre c old = pre c fresh

private def assess (j : Journal old fresh) (c : Cut) (idx : KeyIndex (keys c)) :
    Permit c old fresh := ⟨!(hits idx j.writes), by
  intro clean
  rw [← j.exact]
  exact clean_prefix c idx old j.writes (by simpa using clean)⟩

-- One preparation per publication/footprint, shared by all eligible donors.
def prepare (idx : Indices) (expected : Link) (report : Option (Journal old fresh)) :
    Permit .stem old fresh × Permit .ancestors old fresh :=
  match report with
  | some j => if j.link = expected then
      (assess j .stem idx.stem, assess j .ancestors idx.ancestors)
    else denied
  | none => denied
where denied := (⟨false,by simp⟩, ⟨false,by simp⟩)

structure Rows (old : Cells) (donor : List Nat) where
  stem : Option (Row .stem old donor)
  ancestors : Option (Row .ancestors old donor)

inductive Path | stem | ancestors | full deriving DecidableEq, BEq, Repr

def execute (rows : Rows old donor) (p : Permit .stem old fresh × Permit .ancestors old fresh) :
    Path × Work :=
  if let (true, some row) := (p.1.clean, rows.stem) then (.stem, resume row fresh)
  else if let (true, some row) := (p.2.clean, rows.ancestors) then (.ancestors, resume row fresh)
  else (.full, compareTokens donor (encode (wireBytes fresh)))

theorem execute_exact (rows : Rows old donor) (p : Permit .stem old fresh × Permit .ancestors old fresh) :
    (execute rows p).2.matched = lcp donor (encode (wireBytes fresh)) := by
  unfold execute
  split
  next h => exact resume_exact _ _ (p.1.sound (congrArg Prod.fst h))
  next =>
    split
    next h => exact resume_exact _ _ (p.2.sound (congrArg Prod.fst h))
    next => exact compare_exact ..

theorem cold_first_mismatch (p xs ys : List Nat) (x y : Nat) (different : x ≠ y) :
    compareTokens (p ++ x :: xs) (p ++ y :: ys) = ⟨p.length,p.length+1⟩ := by
  induction p with
  | nil => simp [compareTokens,different]
  | cons t ts ih => simp [compareTokens,ih]

theorem warm_first_mismatch (row : Row c old donor) (fresh : Cells) (x y : Nat) (xs : List Nat)
    (left : row.donorTail = x :: xs) (right : peekToken (tailBytes c fresh) = some y)
    (different : x ≠ y) : resume row fresh = ⟨row.count,1⟩ := by
  simp [resume,probe,left,right,different]

-- H includes initial issuance/retention, validation, dispatch and all extra
-- work converted to token-pair comparison cost over the observation period.
-- F denotes comparisons that fall back to a full scan of the same length.
theorem break_even (hits misses l h : Nat) :
    h + hits + misses*(l+1) < (hits+misses)*(l+1) ↔ h < hits*l := by
  rw [Nat.add_mul,Nat.mul_add hits]
  simp

theorem double_at_53 (hits misses h : Nat) :
    2*(h + hits + misses*54) ≤ (hits+misses)*54 ↔ 2*h + 54*misses ≤ 52*hits := by omega

section
open LeanPoo.Object
/-- The class revision discharges precisely the inherited part of the
operator input. Other computational dependencies come from the IR. -/
theorem inherited_region {Key Atom Inputs Output : Type} {Val : Key → Type}
    [BEq Key] [LawfulBEq Key] [Hashable Key] [DecidableEq Key]
    {oldPlan newPlan : Plan Key Val} {spec : Dependencies Key Val newPlan}
    {roots keys : List Key} (revision : Revision spec roots keys) (old : Instance Key Val oldPlan)
    (resolver : ∀ k, k ∉ roots → oldPlan.resolve k old.state = newPlan.resolve k old.state)
    (slots : List Key) (extract : (k : Key) → Option (Val k) → List Atom)
    (stableSlots : ∀ k ∈ slots, k ∉ revision.touched)
    (op : List Atom → Inputs → Output) (before after : Inputs) (otherReads : before = after) :
    op (slots.flatMap (fun k => extract k (old.state k))) before =
    op (slots.flatMap (fun k => extract k (revision.instanceValue.state k))) after := by
  rw [InheritedGraphQuery.stable_render_inputs revision old resolver extract slots stableSlots, otherReads]
end

-- Independent continuations may consume the same K/V producer with different
-- queries. Only the producer work is shared.
theorem fanout_exact (build : I → V) (useKV : C → V → O) (inputs : C → I)
    (consumers : List C) (common : I) (evidence : ∀ c ∈ consumers, inputs c = common) :
    consumers.map (fun c => useKV c (build (inputs c))) =
      (let saved := build common; consumers.map (fun c => useKV c saved)) := by
  apply List.map_congr_left
  intro c member
  rw [evidence c member]

-- d+1 consumers, producer cost p, unavoidable consumer cost q, extra
-- qualification, materialization and delivery cost h, all in one unit.
theorem fanout_profitable (d p q h : Nat) :
    p + (d+1)*q + h < (d+1)*(p+q) ↔ h < d*p := by
  rw [Nat.mul_add,Nat.add_mul d 1 p,Nat.one_mul]
  omega

-- A pointwise K/V producer can reuse an interior span at unchanged
-- position IDs. Decoder histories may differ before that span. Hidden states
-- that read contextual attention do not generally satisfy this factorization.
theorem pointwise_span (emit : Nat → Nat → V) (pos : Nat) (left right middle tail : List Nat)
    (positions : left.length = right.length) :
    ((((left ++ middle ++ tail).zipIdx pos).map (fun (t,i) => emit i t)).drop left.length).take middle.length =
    ((((right ++ middle ++ tail).zipIdx pos).map (fun (t,i) => emit i t)).drop right.length).take middle.length := by
  simp [List.zipIdx_append,List.map_append,List.append_assoc,positions]

/-- Sources for one interior K/V slice after the IR has resolved an
operator. Cells 0,1,2 contain its token span, position IDs and resolved
operator binding. Cell 3 is earlier history. This registration applies to
a position-local producer. Other operators must supply their own read law. -/
theorem retained_pointwise {V : Type} (emit : List Nat → Nat → Nat → V) (old : Nat → List Nat)
    (w : List (Nat × List Nat)) (idx : KeyIndex [0,1,2]) (clean : hits idx w = false) :
    let region (s : Nat → List Nat) := ((s 0).zip (s 1)).map (fun (t,i) => emit (s 2) i t)
    region old = region (publish old w) := by
  let region (s : Nat → List Nat) := ((s 0).zip (s 1)).map (fun (t,i) => emit (s 2) i t)
  apply clean_region idx region _ old w clean
  intro s t h
  simp only [region,h 0 (by simp), h 1 (by simp), h 2 (by simp)]

/-- A publication can certify the two unchanged token/embedding spans as one
    indexed observation. The certificate covers both sides of the edit and
    includes any boundary state the tokenizer or embedding observes. -/
theorem indexed_layer_repair {S H K : Type} {T : Nat} (edit : Nat)
    (embed : (Nat → S) → Fin T → H) (old : Nat → S) (writes : List (Nat × S))
    {keys : List Nat} (idx : KeyIndex keys)
    (localLaw : ∀ a b, (∀ k ∈ keys, a k = b k) →
      ∀ i : Fin T, i.val ≠ edit → embed a i = embed b i)
    (noHit : (writes.any fun e => idx.contains e.1) = false)
    (s : GraphKvLayerRepair.Stack T H K) (need : Fin T → Bool)
    (d : GraphKvLayerRepair.Donor T H K) (unused : H)
    (held : ∀ st i, d.hasH st i = true →
      d.storedH st i = GraphKvLayerRepair.reference (embed old) st i)
    (pinned : ∀ st op (i : Fin T), GraphKvLayerRepair.marked edit (GraphKvLayerRepair.reach st) i = false →
      d.storedKV st op i = op.project i (GraphKvLayerRepair.reference (embed old) st i)) :
    let new := embed (publish old writes)
    let repaired := GraphKvLayerRepair.repair edit new d unused s need
    (∀ i, need i = true → repaired.1 i = GraphKvLayerRepair.reference new s i) ∧
      repaired.2 = GraphKvLayerRepair.images new s := by
  let observe := fun a (i : {p : Fin T // p.val ≠ edit}) => embed a i.val
  have stable := clean_region idx observe
    (fun a b h => funext fun i => localLaw a b h i.val i.property) old writes noHit
  exact GraphKvLayerRepair.repair_exact (embed old) _ edit d unused
    (fun i clean => congrFun stable ⟨i,clean⟩) held pinned s need

namespace Witness
private def cells (e : Edit) : Cells
  | 0 => ancestorBytes
  | 1 => bStem
  | 2 => bRest e
  | _ => []

private def b0 := cells ⟨1,8⟩
private def b1 := cells ⟨2,9⟩
private def delta : Writes := [(2,bRest ⟨3,8⟩)]
private def b2 := publish b1 delta
private def ids0 := encode (wireBytes b0)
private def saved : Rows b1 ids0 := ⟨issue .stem b1 ids0, issue .ancestors b1 ids0⟩
private def link : Link := ⟨7,11,12⟩

private def check (w : Writes) (sent : Option Link := some link) (r : Rows b1 ids0 := saved) :=
  let report := sent.map fun l => (⟨l,w,rfl⟩ : Journal b1 (publish b1 w))
  execute r (prepare buildIndices link report)

-- All three wire/token streams agree with the original inherited-class
-- witness, including the revisions executed in sequence.
private def sameModel : Except LeanPoo.C4.Error Bool := do
  let a ← observePublication "B" []
  let b ← observePublication "B" [⟨2,9⟩]
  let c ← observePublication "B" [⟨2,9⟩,⟨3,8⟩]
  let lastEight (xs : List Nat) := xs.drop (xs.length - 8)
  let positioned (xs : List Nat) := (xs.zipIdx).drop (xs.length - 8)
  let histories (xs : List Nat) := (trail (fun (past : List Nat) t => t :: past) [] xs).drop 64
  return a.tokens == ids0 && b.tokens == encode (wireBytes b1) && c.tokens == encode (wireBytes b2) &&
    a.order == b.order && b.order == c.order && [a.mask,b.mask,c.mask] == [some 9,some 10,some 9] &&
    lcp a.tokens b.tokens == 53 &&
    lastEight a.tokens == lastEight b.tokens && positioned a.tokens == positioned b.tokens &&
    histories a.tokens != histories b.tokens &&
    lastEight b.tokens == lastEight c.tokens && positioned b.tokens != positioned c.tokens

#guard sameModel.toOption == some true
#guard (saved.ancestors.map Row.count, saved.stem.map Row.count) == (some 50, some 53)
#guard (peekToken (bRest ⟨1,8⟩),peekToken (bRest ⟨2,9⟩),peekToken (bRest ⟨3,8⟩)) ==
  (some 256,some 257,some 'v'.toNat)
#guard check delta == (.stem,⟨53,1⟩)
#guard compareTokens ids0 (encode (wireBytes b2)) == ⟨53,54⟩
-- A conservative producer reissues N's whole header. The ancestral cut
-- remains good even when the new header is byte-identical.
#guard check ((1,bStem)::delta) == (.ancestors,⟨53,4⟩)
#guard check ((1,"[X@".toList)::delta) == (.ancestors,⟨51,2⟩)
-- Boundary 54 is still exactly the same as in the fast example, but the
-- first byte differs. Guessing a 53-token prefix would be unsound.
#guard check ((0,'!' :: ancestorBytes.tail)::delta) == (.full,⟨0,1⟩)
#guard check delta none == (.full,⟨53,54⟩)
#guard check delta (some {link with parent := 10}) == (.full,⟨53,54⟩)
#guard check delta (some {link with binding := 8}) == (.full,⟨53,54⟩)
#guard check delta (some link) {saved with stem := none} == (.ancestors,⟨53,4⟩)
#guard (issue .stem (publish b1 [(1,"[N@v".toList)]) ids0).isNone
#guard (issue .stem (publish b1 [(1,"[X@".toList)]) ids0).isNone
#guard (check [(2,bRest ⟨1,8⟩)]).2 == ⟨72,19⟩
end Witness
end Kontinuum.GraphKvRegionReuse

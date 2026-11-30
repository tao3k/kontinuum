-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import EngineRefinement

namespace Kontinuum.NativePlanHandoff

/-- Authority independently resolves an immutable committed manifest. The
commitment covers the canonical payload, including relation roots and recipe.
A fresh live head (below) is checked separately when using a repaired result. -/
structure Manifest where
  scope : Nat
  generation : Nat
  schema : Nat
  modelGraph : Nat
  weightArtifact : Nat
  tokenizer : Nat
  rulesCatalogCaps : Nat
  targetProfile : Nat
  evaluator : Nat
  commitment : Nat
  deriving DecidableEq, Repr

def readCommitted (digest : A → Nat) (authority file : Manifest) (payload : A) : Option A :=
  if authority = file ∧ digest payload = authority.commitment then some payload else none

theorem anchored_read (digest : A → Nat) (exact : ∀ x y, digest x = digest y → x = y)
    (authority file : Manifest) (original payload : A)
    (committed : authority.commitment = digest original) :
    readCommitted digest authority file payload = some payload ↔ file = authority ∧ payload = original := by
  by_cases eq : authority = file <;> by_cases ok : digest payload = authority.commitment <;>
    simp_all [readCommitted] <;> grind

/-- Treat digest equality as a collision-free commitment over admitted
artifacts. The issuer must separately be qualified for the claimed semantics. -/
theorem anchored_sound (digest : A → Nat) (exact : ∀ x y, digest x = digest y → x = y)
    (auth file : Manifest) (original payload : A) (valid : A → Prop)
    (commit : auth.commitment = digest original) (qualified : valid original)
    (ok : readCommitted digest auth file payload = some payload) : valid payload := by
  rw [((anchored_read digest exact auth file original payload commit).mp ok).2]; exact qualified

/-- A cell can be a source fact, complete membership query, admission row,
whole recursive stratum, ordered cover, recipe or binding descriptor. Body and
read list jointly contain all dependencies, including negative observations. -/
structure Program (K V : Type) where
  reads : K → List K
  run : K → List V → V
  level : K → Nat
  prior : ∀ i j, j ∈ reads i → level j < level i

def inputs (p : Program K V) (values : K → V) (i : K) := (p.reads i).map values
def evaluates (p : Program K V) (values : K → V) :=
  ∀ i, values i = p.run i (inputs p values i)

/-- The checker's independent domain includes every queryable key. The
canonical decoder rejects duplicate keys and represents absence as a value.
For a recursive component run must implement its qualified fixed-point law. -/
def checkClosure [DecidableEq V] (p : Program K V) (domain : List K) (claim : K → V) :=
  domain.all fun i => decide (claim i = p.run i (inputs p claim i))

private theorem map_inputs (p : Program K V) (x y : K → V) (i : K)
    (agree : ∀ j ∈ p.reads i, x j = y j) : inputs p x i = inputs p y i := by
  exact List.map_congr_left agree

theorem unique_evaluation (p : Program K V) (x y : K → V) (hx : evaluates p x) (hy : evaluates p y) :
    x = y := by
  have h (bound : Nat) : ∀ i, p.level i < bound → x i = y i := by
    induction bound with
    | zero => intro i hi; omega
    | succ d ih =>
      intro i hi
      rw [hx i,hy i,map_inputs p x y i (fun j mem => ih j (by have := p.prior i j mem; omega))]
  funext i; exact h (p.level i + 1) i (by omega)

theorem independently_checked [DecidableEq V] (p : Program K V) (domain : List K)
    (complete : ∀ i, i ∈ domain) (authoritative claim : K → V) (correct : evaluates p authoritative) :
    checkClosure p domain claim = true ↔ claim = authoritative := by
  constructor
  · intro h; apply unique_evaluation p _ _ _ correct
    intro i; exact of_decide_eq_true ((List.all_eq_true.mp h) i (complete i))
  · rintro rfl; exact List.all_eq_true.mpr (fun i _ => decide_eq_true (correct i))

/-- same is evidence from independent rule definitions/versions or checked
equivalence, not a bit sent by the cache. Unknown equivalence sets it false.
Seat all changed source facts and new producer memberships in the new program. -/
def reuseCell [DecidableEq V] (before after : Program K V) (saved : K → V)
    (same : K → Bool) (i : K) (newInputs : List V) :=
  if same i && decide (inputs before saved i = newInputs) then saved i else after.run i newInputs

theorem local_repair [DecidableEq V] (before after : Program K V) (saved : K → V)
    (base : evaluates before saved) (same : K → Bool)
    (bodyOK : ∀ i, same i = true → before.run i = after.run i) (i : K) (xs : List V) :
    reuseCell before after saved same i xs = after.run i xs := by
  unfold reuseCell; split
  · rename_i h; obtain ⟨hs,hx⟩ := Bool.and_eq_true_iff.mp h
    rw [base i,bodyOK i hs,of_decide_eq_true hx]
  · rfl

/-- Denotation of a topologically ordered repair. Fuel bounds the mathematical
unfolding; this does not prescribe repeated passes over the executable graph. -/
def repairAt [DecidableEq V] (before after : Program K V) (saved : K → V) (same : K → Bool) :
    Nat → K → V
  | 0 => saved
  | n+1 => fun i => reuseCell before after saved same i (inputs after (repairAt before after saved same n) i)

theorem repair_eq_cold [DecidableEq V] (before after : Program K V) (saved fresh : K → V)
    (base : evaluates before saved) (cold : evaluates after fresh) (same : K → Bool)
    (bodyOK : ∀ i, same i = true → before.run i = after.run i) :
    ∀ depth i, after.level i < depth → repairAt before after saved same depth i = fresh i := by
  intro depth
  induction depth with
  | zero => intro i hi; omega
  | succ d ih =>
    intro i hi
    simp only [repairAt,local_repair before after saved base same bodyOK]
    rw [cold i]
    rw [map_inputs after _ fresh i (fun j mem => ih j (by have := after.prior i j mem; omega))]

open Kontinuum.EngineRefinement in
/-- The actual ordered regions selected from the repaired table refine the
source model on every compatible weight image and related starting state.
Selection may observe any relation in the table. -/
theorem repaired_source_execution [DecidableEq V] [DecidableEq O]
    (old live : Program K V) (saved fresh : K → V)
    (base : evaluates old saved) (cold : evaluates live fresh) (same : K → Bool)
    (bodyOK : ∀ i, same i = true → old.run i = live.run i)
    (db : Registry W O E R N) (adapter : SourceAdapter Node db)
    (b : Binding) (nodes : List Node) (ops : List O)
    (expanded : adapter.normalize b nodes = some ops)
    (select : (K → V) → List (Region O E))
    (admitted : admit db ⟨b,ops⟩ (select fresh) = some ⟨⟨b,ops⟩,select fresh⟩) :
    let repaired := fun i => repairAt old live saved same (live.level i + 1) i
    ∀ w r n, db.loaded b w → db.related b w r n →
      db.observeReference b w (nodes.foldl (adapter.evaluate b w) r) =
        db.observeNative b w ((select repaired).foldl (fun s region => db.execute b w s region.entry) n) := by
  dsimp only
  have sameTable : (fun i => repairAt old live saved same (live.level i + 1) i) = fresh :=
    funext fun i => repair_eq_cold old live saved fresh base cold same bodyOK _ i (Nat.lt_succ_self _)
  rw [sameTable]
  intro w r n loaded initial
  exact from_model_spec db ⟨b,ops⟩ (select fresh) ⟨⟨b,ops⟩,select fresh⟩ admitted
    (fun weights state => nodes.foldl (adapter.evaluate b weights) state)
    (adapter.normalize_preserves b nodes ops expanded) w loaded r n initial

#print axioms repaired_source_execution

/-- A coarse index may conservatively nominate a larger set. A cut of the
graph can ignore entire cells if unchanged body/reads and certified stable
incoming values imply identical output. Changed read IDs must be accounted
for when the operator interprets input positions or identity. -/
theorem no_revisit (p q : Program K V) (x y : K → V) (hx : evaluates p x) (hy : evaluates q y)
    (i : K) (body : p.run i = q.run i) (ordered : inputs p x i = inputs q y i) :
    x i = y i := by rw [hx i,hy i,body,ordered]

/-- Substituting any number of model-specific facts preserves a cell whose
operator and ordered read keys stay fixed and whose observed values agree.
The two loads may differ arbitrarily everywhere else. -/
theorem substitute_unobserved (p q : Program K V) (x y : K → V)
    (hx : evaluates p x) (hy : evaluates q y) (i : K)
    (body : p.run i = q.run i) (keys : p.reads i = q.reads i)
    (stable : ∀ j ∈ p.reads i, x j = y j) : x i = y i := by
  apply no_revisit p q x y hx hy i body
  unfold inputs
  rw [← keys]
  exact List.map_congr_left stable

/-- Without a more specific operator law, unequal ordered observations can
be distinguished. An index of positive supports alone cannot certify reuse. -/
theorem distinguish_inputs [DecidableEq V] (xs ys : List V) (different : xs ≠ ys) :
    ∃ f : List V → Bool, f xs ≠ f ys := by
  exact ⟨fun v => decide (v = xs), by simp [Ne.symm different]⟩

/-- Exact minimum of materialized cells that must be replaced. Lookup and
proof costs for finding that set are outside this extensional lower bound. -/
theorem exact_write_set [DecidableEq V] (old fresh : I → V) (write : I → Bool) :
    (∀ i, (if write i then fresh i else old i) = fresh i) ↔
    ∀ i, old i ≠ fresh i → write i = true := by
  constructor
  · intro h i ne; have hi := h i; cases b : write i <;> simp_all
  · intro h i; by_cases eq : old i = fresh i <;> simp_all

/-- Live lookup by the resource owner resolves a handle only while its
lifetime/parent leases remain valid. K includes all ABI facets actually
consumed by this resource, including parent binding generations. -/
structure LocalStamp (I K : Type) where
  processIncarnation : I
  qualifiedKey : K
  deriving DecidableEq

def rebindNeeded [DecidableEq I] [DecidableEq K] (held : R → Option (LocalStamp I K))
    (want : R → LocalStamp I K) (r : R) := decide (held r ≠ some (want r))

theorem exact_rebind [DecidableEq I] [DecidableEq K] (held : R → Option (LocalStamp I K))
    (want : R → LocalStamp I K) (chosen : R → Bool) :
    (∀ r, (if chosen r then some (want r) else held r) = some (want r)) ↔
      ∀ r, rebindNeeded held want r = true → chosen r = true := by
  simpa [rebindNeeded] using exact_write_set held (fun r => some (want r)) chosen

theorem foreign_process [DecidableEq I] [DecidableEq K] (held : R → Option (LocalStamp I K))
    (want : R → LocalStamp I K) (r : R) (old : LocalStamp I K) (atKey : held r = some old)
    (foreign : old.processIncarnation ≠ (want r).processIncarnation) : rebindNeeded held want r = true := by
  simp only [rebindNeeded,atKey,decide_eq_true_eq,ne_eq,Option.some.injEq]
  intro eq; exact foreign (congrArg LocalStamp.processIncarnation eq)

/-- Linearize installation against the independently current manifest. Even
if the payload repeats, a different generation is a different authority head. -/
def install (checkedAt live : Manifest) (hasCover hasBindings : Bool) :=
  checkedAt == live && hasCover && hasBindings
theorem install_exact (checkedAt live : Manifest) (cover bindings : Bool) :
    install checkedAt live cover bindings = true ↔
      checkedAt = live ∧ cover = true ∧ bindings = true := by simp [install,and_assoc]

end Kontinuum.NativePlanHandoff

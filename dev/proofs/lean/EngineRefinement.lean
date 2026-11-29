-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import RopeScatter
import PlanStartup

namespace Kontinuum.EngineRefinement

/-- Immutable identities resolved by the loader. A changed weight artifact
    can use the same operator laws but needs its own bound execution. -/
structure Binding where
  weights : Nat
  tokenizer : Nat
  graph : Nat
  stateLayout : Nat
  numericProfile : Nat
  backend : Nat
  targetABI : Nat
  deriving DecidableEq

structure ModelSpec (Op : Type) where
  binding : Binding
  schedule : List Op    -- ordered reference operations with dependencies satisfied
  deriving DecidableEq

structure Region (Op Entry : Type) where
  source : List Op
  entry : Entry

/-- The backend can use a different state representation. Observations
    (outputs as well as updated state) belong in the simulation relation.
    Each rule supplies a local refinement for all admissible weight values. -/
structure Registry (Weights Op Entry Reference Native : Type) where
  loaded : Binding → Weights → Prop
  reference : Binding → Weights → Reference → Op → Reference
  execute : Binding → Weights → Native → Entry → Native
  related : Binding → Weights → Reference → Native → Prop
  Observation : Type
  observeReference : Binding → Weights → Reference → Observation
  observeNative : Binding → Weights → Native → Observation
  observeLaw : ∀ b w r n, related b w r n → observeReference b w r = observeNative b w n
  qualifies : Binding → Region Op Entry → Bool
  localLaw : ∀ b w region r n, loaded b w → qualifies b region = true → related b w r n →
    related b w (region.source.foldl (reference b w) r) (execute b w n region.entry)

structure Plan (Op Entry : Type) where
  spec : ModelSpec Op
  regions : List (Region Op Entry)

variable {W O E R N : Type}

def admit [DecidableEq O] (db : Registry W O E R N) (spec : ModelSpec O)
    (regions : List (Region O E)) : Option (Plan O E) :=
  if regions.flatMap Region.source = spec.schedule ∧
     regions.all (fun r => !r.source.isEmpty && db.qualifies spec.binding r) then
    some ⟨spec,regions⟩ else none

/-- For a proposed partition of this load's normalized graph, admission is
    equivalent to local coverage of its nonempty blocks in source order.
    Each block may select a different entry. No previously admitted plan
    with the same graph, layer count, or choice of fusions is required. -/
theorem admits_partition_iff [DecidableEq O] (db : Registry W O E R N)
    (spec : ModelSpec O) (blocks : List (List O)) :
    (∃ rs : List (Region O E), rs.map Region.source = blocks ∧
      admit db spec rs = some ⟨spec,rs⟩) ↔
    blocks.flatten = spec.schedule ∧ ∀ ops ∈ blocks, ops ≠ [] ∧
      ∃ entry, db.qualifies spec.binding ⟨ops,entry⟩ = true := by
  constructor
  · rintro ⟨rs,rfl,accepted⟩
    unfold admit at accepted
    split at accepted
    · rename_i ok
      refine ⟨ok.1,?_⟩
      intro ops mem
      obtain ⟨r,hr,rfl⟩ := List.mem_map.mp mem
      have h := Bool.and_eq_true_iff.mp (List.all_eq_true.mp ok.2 r hr)
      exact ⟨by simpa using h.1, r.entry, h.2⟩
    · contradiction
  · rintro ⟨order,covered⟩
    have build (xs : List (List O)) (inside : ∀ x ∈ xs, x ∈ blocks) :
        ∃ rs : List (Region O E), rs.map Region.source = xs ∧
          rs.all (fun r => !r.source.isEmpty && db.qualifies spec.binding r) = true := by
      induction xs with
      | nil => exact ⟨[],rfl,rfl⟩
      | cons x rest ih =>
        obtain ⟨nonempty,entry,qualified⟩ := covered x (inside x (by simp))
        obtain ⟨rs,orderRest,allRest⟩ := ih (fun y hy => inside y (by simp [hy]))
        exact ⟨⟨x,entry⟩ :: rs, by simp [orderRest], by simp [nonempty,qualified,allRest]⟩
    obtain ⟨rs,parts,allCovered⟩ := build blocks (fun _ h => h)
    have exactOrder : rs.flatMap Region.source = spec.schedule := by
      exact (congrArg List.flatten parts).trans order
    exact ⟨rs,parts,by simp [admit,exactOrder,allCovered]⟩

private theorem compose (db : Registry W O E R N) (b w) (loaded : db.loaded b w)
    (rs : List (Region O E)) (ok : ∀ r ∈ rs, db.qualifies b r = true)
    {r n} (related : db.related b w r n) :
    db.related b w ((rs.flatMap Region.source).foldl (db.reference b w) r)
      (rs.foldl (fun state region => db.execute b w state region.entry) n) := by
  induction rs generalizing r n with
  | nil => exact related
  | cons x xs ih =>
    simp only [List.flatMap_cons,List.foldl_append,List.foldl_cons]
    exact ih (fun y hy => ok y (by simp [hy])) (db.localLaw _ _ _ _ _ loaded (ok x (by simp)) related)

/-- One proof for every model binding, sequence of regions, compatible
    weights, and pair of related starting states. No model-name dispatch. -/
theorem accepted_plan_refines [DecidableEq O] (db : Registry W O E R N) (spec : ModelSpec O)
    (regions : List (Region O E)) (p : Plan O E) (accepted : admit db spec regions = some p)
    (w : W) (loaded : db.loaded spec.binding w) (r : R) (n : N) (initial : db.related spec.binding w r n) :
    p.spec = spec ∧ db.related spec.binding w (spec.schedule.foldl (db.reference spec.binding w) r)
      (p.regions.foldl (fun state region => db.execute spec.binding w state region.entry) n) := by
  unfold admit at accepted
  split at accepted
  · rename_i guards
    cases accepted
    refine ⟨rfl,?_⟩
    rw [← guards.1]
    apply compose db _ _ loaded _ _ initial
    intro x hx
    have h := List.all_eq_true.mp guards.2 x hx
    cases q : db.qualifies spec.binding x <;> simp [q] at h ⊢
  · contradiction

/-- Reuse the ordered regions of an admitted plan for a new load. Only
    these regions need coverage under the new binding. The returned plan
    carries the new artifact identity, even if only weight values changed. -/
theorem rebind_plan [DecidableEq O] (db : Registry W O E R N) (old current : ModelSpec O)
    (regions : List (Region O E)) (p : Plan O E) (accepted : admit db old regions = some p)
    (schedule : old.schedule = current.schedule)
    (covered : ∀ region ∈ regions, db.qualifies old.binding region = true →
      db.qualifies current.binding region = true) :
    admit db current regions = some ⟨current,regions⟩ := by
  unfold admit at accepted ⊢
  split at accepted
  · rename_i ok
    apply ite_eq_left
    refine ⟨ok.1.trans schedule,List.all_eq_true.mpr ?_⟩
    intro region mem
    have h := Bool.and_eq_true_iff.mp (List.all_eq_true.mp ok.2 region mem)
    exact Bool.and_eq_true_iff.mpr ⟨h.1,covered region mem h.2⟩
  · contradiction

/-- A format/architecture adapter must preserve the source evaluator on
    the loaded weights and related initial state. Compose that evidence with
    every accepted region of this plan. -/
theorem from_model_spec [DecidableEq O] (db : Registry W O E R N) (ir : ModelSpec O)
    (regions : List (Region O E)) (p : Plan O E) (accepted : admit db ir regions = some p)
    (sourceEval : W → R → R)
    (lowering : ∀ w r, db.loaded ir.binding w →
      sourceEval w r = ir.schedule.foldl (db.reference ir.binding w) r)
    (w : W) (loaded : db.loaded ir.binding w) (r : R) (n : N) (initial : db.related ir.binding w r n) :
    db.observeReference ir.binding w (sourceEval w r) =
      db.observeNative ir.binding w (p.regions.foldl (fun s region => db.execute ir.binding w s region.entry) n) := by
  apply db.observeLaw
  rw [lowering w r loaded]
  exact (accepted_plan_refines db ir regions p accepted w loaded r n initial).2

/-- Choose the entries for a covered graph once. The resulting plan refines
    the source on every weight image compatible with this binding and every
    related starting state. The graph need not have a previously loaded peer. -/
theorem covered_graph_refines [DecidableEq O] (db : Registry W O E R N) (ir : ModelSpec O)
    (blocks : List (List O)) (order : blocks.flatten = ir.schedule)
    (coverage : ∀ ops ∈ blocks, ops ≠ [] ∧ ∃ entry, db.qualifies ir.binding ⟨ops,entry⟩ = true)
    (sourceEval : W → R → R)
    (lowering : ∀ w r, db.loaded ir.binding w →
      sourceEval w r = ir.schedule.foldl (db.reference ir.binding w) r) :
    ∃ rs : List (Region O E), rs.map Region.source = blocks ∧
      admit db ir rs = some ⟨ir,rs⟩ ∧
      ∀ w r n, db.loaded ir.binding w → db.related ir.binding w r n →
        db.observeReference ir.binding w (sourceEval w r) =
        db.observeNative ir.binding w (rs.foldl (fun s region => db.execute ir.binding w s region.entry) n) := by
  obtain ⟨rs, partition, admitted⟩ := (admits_partition_iff db ir blocks).2 ⟨order, coverage⟩
  refine ⟨rs, partition, admitted, ?_⟩
  intro w r n loaded related
  exact from_model_spec db ir rs ⟨ir,rs⟩ admitted sourceEval lowering w loaded r n related

/-- A ModelSpec adapter for an already dependency-ordered source graph.
    An occurrence includes its operands and attributes. Returning instructions
    certifies their effect on the entire reference state for this load. -/
structure SourceAdapter (Node : Type) (db : Registry W O E R N) where
  evaluate : Binding → W → R → Node → R
  expand : Binding → Node → Option (List O)
  rule : ∀ b node ops, expand b node = some ops → ∀ w s, db.loaded b w →
    evaluate b w s node = ops.foldl (db.reference b w) s

namespace SourceAdapter

variable {Node : Type} {db : Registry W O E R N}

def normalize (a : SourceAdapter Node db) (b : Binding) : List Node → Option (List O)
  | [] => some []
  | node :: rest => do
    let ops ← a.expand b node
    let tail ← a.normalize b rest
    return ops ++ tail

theorem refuses_iff (a : SourceAdapter Node db) (b : Binding) (nodes : List Node) :
    a.normalize b nodes = none ↔ ∃ node ∈ nodes, a.expand b node = none := by
  induction nodes with
  | nil => simp [normalize]
  | cons node rest ih =>
    cases head : a.expand b node with
    | none => simp [normalize,head]
    | some ops =>
      cases tail : a.normalize b rest <;> simp_all [normalize]

theorem normalize_preserves (a : SourceAdapter Node db) (b : Binding) (nodes : List Node)
    (ir : List O) (ok : a.normalize b nodes = some ir) (w : W) (s : R) (loaded : db.loaded b w) :
    nodes.foldl (a.evaluate b w) s = ir.foldl (db.reference b w) s := by
  induction nodes generalizing ir s with
  | nil =>
    cases Option.some.inj ok
    rfl
  | cons node rest ih =>
    cases head : a.expand b node with
    | none => simp [normalize,head] at ok
    | some ops =>
      cases tail : a.normalize b rest with
      | none => simp [normalize,head,tail] at ok
      | some out =>
        simp [normalize,head,tail] at ok
        subst ir
        rw [List.foldl_cons, a.rule b node ops head w s loaded, List.foldl_append]
        exact ih out tail _

/-- The front-end obligation of covered_graph_refines follows from the
    registered source rules. The region partition may cross node boundaries. -/
theorem admitted_source_graph [DecidableEq O] (a : SourceAdapter Node db) (b : Binding)
    (nodes : List Node) (ops : List O) (expanded : a.normalize b nodes = some ops)
    (blocks : List (List O)) (order : blocks.flatten = ops)
    (coverage : ∀ block ∈ blocks, block ≠ [] ∧ ∃ entry, db.qualifies b ⟨block,entry⟩ = true) :
    ∃ rs : List (Region O E), rs.map Region.source = blocks ∧
      admit db ⟨b,ops⟩ rs = some ⟨⟨b,ops⟩,rs⟩ ∧
      ∀ w r n, db.loaded b w → db.related b w r n →
        db.observeReference b w (nodes.foldl (a.evaluate b w) r) =
        db.observeNative b w (rs.foldl (fun s region => db.execute b w s region.entry) n) :=
  covered_graph_refines db ⟨b,ops⟩ blocks order coverage
    (fun w s => nodes.foldl (a.evaluate b w) s) (a.normalize_preserves b nodes ops expanded)

end SourceAdapter

#print axioms SourceAdapter.admitted_source_graph

/-- A registry declares which binding fields its static admission reads for
    each region. The equation must hold for every binding, including rejected
    ones. Operand and dispatch checks carried by `loaded` remain per load. -/
structure QualificationView (db : Registry W O E R N) (Key : Type) where
  inputs : Binding → Region O E → Key
  check : Region O E → Key → Bool
  exactCheck : ∀ b region, db.qualifies b region = check region (inputs b region)

namespace EmbeddedOperands

/-- Ports refer to the registered region's formal operands. The loader and IR
    resolve each live port at this occurrence into the current weight image. -/
def operands [DecidableEq Port] (ports : List Port) (baked live : Port → Value) (p : Port) :=
  if p ∈ ports then baked p else live p

/-- Ordered comparison of the embedded operands is necessary and sufficient
    for exact operand substitution. An empty list describes a dynamic entry. -/
theorem exact [DecidableEq Port] (ports : List Port) (baked live : Port → Value) :
    ports.map baked = ports.map live ↔ operands ports baked live = live := by
  constructor
  · intro eq
    funext p
    by_cases used : p ∈ ports
    · simpa [operands, used] using (List.map_inj_left.mp eq p used)
    · simp [operands, used]
  · intro eq
    apply List.map_inj_left.mpr
    intro p used
    simpa [operands, used] using congrFun eq p

/-- The observation may contain both the result and the complete updated
    state. Other live operands can vary independently between occurrences. -/
theorem run_current [DecidableEq Port] (ports : List Port) (baked live : Port → Value)
    (run : (Port → Value) → State → Observation) (s : State)
    (matched : ports.map baked = ports.map live) :
    run (operands ports baked live) s = run live s := by
  rw [(exact ports baked live).mp matched]

end EmbeddedOperands

namespace BatchOperands

/-- Scope in the qualified binary ABI for each weight port read by the
    region. Inputs, masks and writable state have separate row contracts. -/
inductive Scope | embedded | command | row

def read (scope : Port → Scope) (baked command : Port → Value)
    (table : Row → Port → Value) (i : Row) (p : Port) : Value :=
  match scope p with
  | .embedded => baked p
  | .command => command p
  | .row => table i p

/-- For a nonempty cohort, choose a single broadcast tuple exactly when
    every row agrees on command ports. Embedded and row-indexed ports retain
    their own obligations. 'need' follows the original physical row map. -/
theorem common_binding (scope : Port → Scope) (baked : Port → Value)
    (table need : Row → Port → Value) (firstRow : Row) :
    (∃ command, ∀ i, read scope baked command table i = need i) ↔
      (∀ i p, scope p = .embedded → baked p = need i p) ∧
      (∀ i p, scope p = .command → need firstRow p = need i p) ∧
      (∀ i p, scope p = .row → table i p = need i p) := by
  constructor
  · rintro ⟨command, fits⟩
    refine ⟨fun i p h => ?_, fun i p h => ?_, fun i p h => ?_⟩
    · simpa [read,h] using congrFun (fits i) p
    · have base := congrFun (fits firstRow) p
      have row := congrFun (fits i) p
      simp only [read,h] at base row
      exact base.symm.trans row
    · simpa [read,h] using congrFun (fits i) p
  · rintro ⟨constant,shared,localRow⟩
    refine ⟨need firstRow, fun i => ?_⟩
    funext p
    cases h : scope p with
    | embedded => simpa [read,h] using constant i p h
    | command => simpa [read,h] using shared i p h
    | row => simpa [read,h] using localRow i p h

/-- Apply the compiler law to the actual operands of a physical row.
    The packed backend must refine these individual executions with isolated
    state and return ordinal i to the owner frozen at submission. -/
theorem bound_row {Port Value Row : Type} [DecidableEq O] (db : Registry (Port → Value) O E R N)
    (scope : Port → Scope) (baked command : Port → Value) (table need : Row → Port → Value)
    (i : Row) (fits : read scope baked command table i = need i)
    (ir : ModelSpec O) (rs : List (Region O E)) (p : Plan O E) (ok : admit db ir rs = some p)
    (reference : (Port → Value) → R → R)
    (lowering : ∀ w r, db.loaded ir.binding w → reference w r = ir.schedule.foldl (db.reference ir.binding w) r)
    (loaded : db.loaded ir.binding (need i)) (r : R) (n : N) (start : db.related ir.binding (need i) r n) :
    db.observeReference ir.binding (need i) (reference (need i) r) =
      db.observeNative ir.binding (need i) (p.regions.foldl
        (fun s region => db.execute ir.binding (read scope baked command table i) s region.entry) n) := by
  rw [fits]
  exact from_model_spec db ir rs p ok reference lowering _ loaded r n start

end BatchOperands

/-- Any other load can reuse this ordered recipe when the used regions see
    the same qualification inputs. It executes on the new load's weights and
    starting state and refines that load's own source evaluation. -/
theorem from_rebound_recipe [DecidableEq O] (db : Registry W O E R N)
    (view : QualificationView db Key) (original current : ModelSpec O)
    (regions : List (Region O E)) (p : Plan O E) (accepted : admit db original regions = some p)
    (schedule : original.schedule = current.schedule)
    (inputs : ∀ region ∈ regions, view.inputs original.binding region = view.inputs current.binding region)
    (sourceEval : W → R → R) (lowering : ∀ w r, db.loaded current.binding w →
      sourceEval w r = current.schedule.foldl (db.reference current.binding w) r)
    (w : W) (loaded : db.loaded current.binding w) (r : R) (n : N)
    (initial : db.related current.binding w r n) :
    admit db current regions = some ⟨current,regions⟩ ∧
      db.observeReference current.binding w (sourceEval w r) =
      db.observeNative current.binding w (regions.foldl (fun s region => db.execute current.binding w s region.entry) n) := by
  have rebound := rebind_plan db original current regions p accepted schedule (by
    intro region used qualified
    rwa [view.exactCheck, ← inputs region used, ← view.exactCheck])
  exact ⟨rebound,from_model_spec db current regions _ rebound sourceEval lowering w loaded r n initial⟩

/-- A sound saved recipe inherits the cold compiler's admission and source
    semantics for this load. The adapter and backend still supply the
    lowering, weight and initial-state evidence for this binding. -/
theorem from_saved_plan [DecidableEq O] (db : Registry W O E R N) (ir : ModelSpec O)
    (stages : PlanStartup.Stages G A (List (Region O E))) (keys : PlanStartup.Keys)
    (image : Option (Subtype (PlanStartup.Sound stages))) (p : Plan O E)
    (accepted : admit db ir (PlanStartup.cold stages keys).recipe = some p)
    (sourceEval : W → R → R) (lowering : ∀ w r, db.loaded ir.binding w →
      sourceEval w r = ir.schedule.foldl (db.reference ir.binding w) r)
    (w : W) (loaded : db.loaded ir.binding w) (r : R) (n : N) (initial : db.related ir.binding w r n) :
    admit db ir (PlanStartup.start stages keys image).recipe = some p ∧
    db.observeReference ir.binding w (sourceEval w r) =
      db.observeNative ir.binding w (p.regions.foldl (fun s region => db.execute ir.binding w s region.entry) n) := by
  rw [PlanStartup.start_eq_cold]
  exact ⟨accepted, from_model_spec db ir _ p accepted sourceEval lowering w loaded r n initial⟩

/-- The concrete dispatch still belongs to the loaded binding. Dropping a
    stale callback cannot be justified by sharing an operator proof. -/
def forCurrent (p : Plan O E) (current : Binding) : Option (List (Region O E)) :=
  if p.spec.binding = current then some p.regions else none

theorem stale_plan_declines (p : Plan O E) (current : Binding) (stale : p.spec.binding ≠ current) :
    forCurrent p current = none := by simp [forCurrent,stale]

namespace Rotary
open Kontinuum.RopeScatter

/-- Discharge a region law using the existing Ascent and backend obligations.
    The two abstract operations expose scratch writes and ordered KV writes
    for this region. Both the projection and the state frame are in Memory. -/
inductive Op | scratchPhase | scatterPhase deriving DecidableEq

def referenceOp (g : IR) (m : Math32) (ls : List Lane) (mem : Memory) : Op → Memory
  | .scratchPhase => execute mem (ls.flatMap fun l => scratch g.spec l (evaluate g.spec m l))
  | .scatterPhase => execute mem (ls.flatMap fun l =>
      let v := evaluate g.spec m l
      scatter g.spec l {v with k := if g.keySource == .rotatedK then v.k else l.k,
                               v := if g.usesOriginalV then v.v else l.k})

theorem registered_region (p issued : RopeScatter.Plan) (g : IR) (m : Math32) (k : Kernel)
    (ls : List Lane) (lease : List Nat) (actual : List Write) (mem : Memory)
    (allowed : RopeScatter.admit p issued g ls lease = true) (backend : Conforms issued.spec m k)
    (coverage : actual.Perm (kernelWrites p.spec k ls)) :
    [Op.scratchPhase,.scatterPhase].foldl (referenceOp g m ls) mem = execute mem actual := by
  have law := (plan_refines p issued g m k ls lease mem actual allowed backend coverage).1.symm
  simpa [referenceOp,execute,irWrites,List.foldl_append] using law
/-- Per-dispatch evidence. A provider binds the weights and graph before
    deriving the address and binary obligations for this invocation. -/
structure Dispatch where
  tokenizerDomain : Nat
  requested : RopeScatter.Plan
  issued : RopeScatter.Plan
  graph : IR
  math : Math32
  kernel : Kernel
  lanes : List Lane
  lease : List Nat
  actual : List Write
  allowed : RopeScatter.admit requested issued graph lanes lease = true
  backend : Conforms issued.spec math kernel
  coverage : actual.Perm (kernelWrites requested.spec kernel lanes)

def Dispatch.binding (d : Dispatch) : Binding :=
  ⟨d.issued.spec.modelRev,d.tokenizerDomain,d.issued.graphRev,d.issued.target.layout,
    d.issued.target.numericProfile,d.issued.target.backend,d.issued.target.binaryABI⟩

def registry (target : Target) : Registry Dispatch Op Unit Memory Memory where
  loaded b d := d.binding = b ∧ d.issued.target = target
  reference _ d := referenceOp d.graph d.math d.lanes
  execute _ d mem _ := Kontinuum.RopeScatter.execute mem d.actual
  related _ _ := Eq
  Observation := Memory
  observeReference _ _ := id
  observeNative _ _ := id
  observeLaw _ _ _ _ h := h
  qualifies b r := decide (r.source = [.scratchPhase,.scatterPhase] ∧ b.backend = target.backend ∧
    b.targetABI = target.binaryABI ∧ b.numericProfile = target.numericProfile ∧ b.stateLayout = target.layout)
  localLaw := by
    intro b d region r n _ ok same
    have shape : region.source = [.scratchPhase,.scatterPhase] := (of_decide_eq_true ok).1
    change r = n at same
    subst n
    rw [shape]
    exact registered_region _ _ _ _ _ _ _ _ _ d.allowed d.backend d.coverage

/-- Per-dispatch bounds, binary arithmetic and the write footprint remain
    in Dispatch. These four fields suffice for this registry's static check. -/
def qualificationView (target : Target) : QualificationView (registry target) Target where
  inputs b _ := ⟨b.backend,b.targetABI,b.numericProfile,b.stateLayout⟩
  check region bound := decide (region.source = [.scratchPhase,.scatterPhase] ∧
    bound.backend = target.backend ∧ bound.binaryABI = target.binaryABI ∧
    bound.numericProfile = target.numericProfile ∧ bound.layout = target.layout)
  exactCheck _ _ := rfl

/-- Instantiation for the certified RoPE/scatter profile. Changing only the
    weight artifact discharges the view comparison by reduction. The loader
    must still bind a valid dispatch for the new artifact. -/
theorem with_new_weights (target : Target) (original : ModelSpec Op) (weightId : Nat)
    (regions : List (Region Op Unit)) (p : EngineRefinement.Plan Op Unit)
    (accepted : EngineRefinement.admit (registry target) original regions = some p)
    (d : Dispatch) (bound : (registry target).loaded {original.binding with weights := weightId} d)
    (mem : Memory) :
    let current := {original with binding := {original.binding with weights := weightId}}
    EngineRefinement.admit (registry target) current regions = some ⟨current,regions⟩ ∧
      original.schedule.foldl (referenceOp d.graph d.math d.lanes) mem =
        regions.foldl (fun m _ => Kontinuum.RopeScatter.execute m d.actual) mem := by
  let current := {original with binding := {original.binding with weights := weightId}}
  exact from_rebound_recipe (registry target) (qualificationView target) original current
    regions p accepted rfl (fun _ _ => rfl)
    (fun dispatch state => original.schedule.foldl (referenceOp dispatch.graph dispatch.math dispatch.lanes) state)
    (fun _ _ _ => rfl) d bound mem mem rfl

end Rotary

namespace Recurrence
/-- Small exact recurrent cell used to exercise the same registry with a
    different state transition. The observation includes the emitted value. -/
inductive Op | scale | addInput deriving DecidableEq
abbrev State := Nat × List Nat
def reference (w : Nat × Nat) (s : State) : Op → State
  | .scale => (s.1*w.1,s.2)
  | .addInput => (s.1+w.2,s.2 ++ [s.1+w.2])
def step (w : Nat × Nat) (s : State) : State :=
  let h := s.1*w.1+w.2
  (h,s.2 ++ [h])
def registry : Registry (Nat × Nat) Op Unit State State where
  loaded b w := b.weights = w.1
  reference _ := reference
  execute _ w s _ := step w s
  related _ _ := Eq
  Observation := State
  observeReference _ _ := id
  observeNative _ _ := id
  observeLaw _ _ _ _ h := h
  qualifies b region := decide (b.stateLayout = 2 ∧ region.source = [.scale,.addInput])
  localLaw := by
    intro b w region r n _ ok same
    have h : b.stateLayout = 2 ∧ region.source = [.scale,.addInput] := of_decide_eq_true ok
    change r = n at same
    subst n
    rw [h.2]
    rfl

def qualificationView : QualificationView registry Nat where
  inputs b _ := b.stateLayout
  check region layout := decide (layout = 2 ∧ region.source = [.scale,.addInput])
  exactCheck _ _ := rfl

/-- Specializing the very same cell on a baked multiplicative weight changes
    the recipe's applicability. Starting from one distinguishes any unequal
    constants in both the new state and the emitted value. -/
theorem embedded_weight_exact (baked current : Nat) :
    (∀ (input : Nat) (s : State), step (baked,input) s = step (current,input) s) ↔
      baked = current := by
  constructor
  · intro allStates
    simpa [step] using congrArg Prod.fst (allStates 0 (1,[]))
  · rintro rfl
    exact fun _ _ => rfl

/-- Changing a weight preserves plan admissibility across any number of
    cells. Each weight still produces its own state and output trace. -/
theorem any_weight (b : Binding) (layout : b.stateLayout = 2) (w input count : Nat) (s : State) :
    let binding := { b with weights := w }
    let region : Region Op Unit := ⟨[.scale,.addInput],()⟩
    let rs := List.replicate count region
    let ir : ModelSpec Op := ⟨binding,rs.flatMap Region.source⟩
    ∃ p, admit registry ir rs = some p ∧
      ir.schedule.foldl (reference (w,input)) s =
        p.regions.foldl (fun state _ => step (w,input) state) s := by
  dsimp only
  let region : Region Op Unit := ⟨[.scale,.addInput],()⟩
  let rs := List.replicate count region
  let ir : ModelSpec Op := ⟨{b with weights := w},rs.flatMap Region.source⟩
  have ok : admit registry ir rs = some ⟨ir,rs⟩ := by
    simp [admit,ir,rs,region,registry,layout]
  exact ⟨_,ok,(accepted_plan_refines registry ir rs _ ok (w,input) rfl s s rfl).2⟩

inductive Node | cell | scale | addInput | reset

/-- Two different source descriptions can use the same backend region. Reset
    has a source meaning but the adapter has no registered lowering for it. -/
def adapter : SourceAdapter Node registry where
  evaluate _ w s
    | .cell => step w s
    | .scale => reference w s .scale
    | .addInput => reference w s .addInput
    | .reset => (0,s.2)
  expand _ node := match node with
    | .cell => some [.scale,.addInput]
    | .scale => some [.scale]
    | .addInput => some [.addInput]
    | .reset => none
  rule := by
    intro b node ops ok w s loaded
    cases node <;> cases ok <;> rfl

/-- One backend partition covers three source nodes, including a region
    spanning the last two. The state and emitted values depend on this load. -/
example (b : Binding) (layout : b.stateLayout = 2) :
    let ops := [Op.scale,.addInput]
    ∃ rs : List (Region Op Unit), admit registry ⟨b,ops ++ ops⟩ rs = some ⟨⟨b,ops ++ ops⟩,rs⟩ ∧
      ∀ weight input s, b.weights = weight →
        rs.foldl (fun st _ => step (weight,input) st) s = step (weight,input) (step (weight,input) s) := by
  let ops := [Op.scale,.addInput]
  obtain ⟨rs,_,accepted,law⟩ := adapter.admitted_source_graph b [.cell,.scale,.addInput]
    (ops ++ ops) rfl [ops,ops] rfl (by
      intro block member
      have eq : block = ops := by simpa using member
      subst block
      exact ⟨by decide, (), by simp [registry,layout,ops]⟩)
  exact ⟨rs,accepted,fun weight input s bound => (law (weight,input) s s bound rfl).symm⟩

example (b : Binding) (before afterReset : List Node) :
    adapter.normalize b (before ++ .reset :: afterReset) = none :=
  (adapter.refuses_iff ..).2 ⟨.reset,by simp,rfl⟩
end Recurrence

end Kontinuum.EngineRefinement

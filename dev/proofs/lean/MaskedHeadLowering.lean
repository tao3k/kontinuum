-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import MetalRowOrder
import EngineRefinement
import StructuredBatchService
import TokenPieceMask

namespace Kontinuum.MaskedHead
open EngineRefinement
open StructuredBatch.Greedy

/-- Versioned projection of the normalized SSA graph. Each node has one
    interned result (multi-output nodes use port IDs during normalization).
    Unknown effects or unenumerated readers have no complete read list. -/
inductive Kind | project | maskedGreedy | maskedMass (policy : Nat) | other deriving DecidableEq
structure Node where
  id : Nat
  kind : Kind
  reads : Option (List Nat)
structure UseGraph where
  revision : Nat
  inputs : List Nat
  before : List Node
  head : Node
  pick : Node
  afterNodes : List Node
  outputs : List Nat  -- includes fetched logits, logging, checkpoint and effect reads

def UseGraph.nodes (g : UseGraph) := g.before ++ [g.head,g.pick] ++ g.afterNodes

def scanUses (headId pickId : Nat) (available : List Nat) : List Node → Bool
  | [] => true
  | n :: ns => match n.reads with
    | none => false
    | some reads =>
      !available.contains n.id && reads.all available.contains &&
      (n.id == pickId || !reads.contains headId) && scanUses headId pickId (n.id::available) ns

def privateConsumer (g : UseGraph) (revision : Nat) (consumer : Kind) (extra : List Nat) : Bool :=
  decide (g.revision = revision ∧ g.inputs.Nodup) &&
  g.head.kind == .project && (g.head.reads.map List.length == some 1) &&
  g.pick.kind == consumer && g.pick.reads == some (g.head.id :: extra) &&
  !g.outputs.contains g.head.id && g.outputs.all (g.inputs ++ g.nodes.map Node.id).contains &&
  scanUses g.head.id g.pick.id g.inputs g.nodes

def privateHead (g : UseGraph) (revision : Nat) := privateConsumer g revision .maskedGreedy []

theorem scan_excludes_observers (headId pickId : Nat) (ns : List Node) (available : List Nat)
    (ok : scanUses headId pickId available ns = true) (n : Node) (member : n ∈ ns)
    (other : n.id ≠ pickId) : ∃ reads, n.reads = some reads ∧ headId ∉ reads := by
  induction ns generalizing available with
  | nil => simp at member
  | cons x xs ih =>
    cases hr : x.reads with
    | none => simp [scanUses,hr] at ok
    | some rs =>
      simp only [scanUses,hr,Bool.and_eq_true] at ok
      rcases List.mem_cons.mp member with eq | tail
      · subst n
        exact ⟨rs,hr,by simpa [other] using ok.1.2⟩
      · exact ih _ ok.2 tail

/-- Ordered expression for a row dot product. Keeping FMA distinct from
    multiply followed by add makes the rounding contract explicit. -/
inductive Reduction (h : Nat)
  | zero
  | product (column : Fin h)
  | add (left right : Reduction h)
  | fma (column : Fin h) (acc : Reduction h)
  deriving DecidableEq
def Reduction.columns {h} : Reduction h → List Nat
  | .zero => []
  | .product i => [i.val]
  | .add l r => l.columns ++ r.columns
  | .fma i a => i.val :: a.columns

abbrev Word := BitVec 32
structure Arithmetic where
  zero : Word
  mul : Word → Word → Word
  add : Word → Word → Word
  fma : Word → Word → Word → Word
  rank : Word → Nat  -- common order on the admitted score domain

def eval {h} (m : Arithmetic) (hidden weights : Fin h → Word) : Reduction h → Word
  | .zero => m.zero
  | .product i => m.mul (hidden i) (weights i)
  | .add l r => m.add (eval m hidden weights l) (eval m hidden weights r)
  | .fma i a => m.fma (hidden i) (weights i) (eval m hidden weights a)

/-- Canonical decoded row-major image, in words. A physical format plugin
    certifies its image agrees on [0,V*H); padding past the extent is free. -/
def pack (h : Nat) (weights : Nat → Nat → Word) (address : Nat) :=
  weights (address / h) (address % h)

theorem packed_cell {h : Nat} (weights : Nat → Nat → Word) (t : Nat) (i : Fin h) :
    pack h weights (t*h+i.val) = weights t i.val := by
  have pos : 0 < h := Nat.zero_lt_of_lt i.isLt
  simp [pack,Nat.mul_comm t h,Nat.mul_add_div pos,Nat.div_eq_of_lt i.isLt,Nat.mod_eq_of_lt i.isLt]

structure Profile (h : Nat) where
  binding : Binding
  graph : UseGraph
  hiddenPort : Nat
  tokenPort : Nat
  rows : Nat
  limit : Nat
  source : Reduction h
  sparse : Reduction h

def legal {h} (p : Profile h) : Bool :=
  privateHead p.graph p.binding.graph &&
  (p.graph.head.reads == some [p.hiddenPort] && p.graph.pick.id == p.tokenPort) &&
  decide (0 < h ∧ 0 < p.rows ∧ p.source.columns.Perm (List.range h) ∧ p.sparse = p.source)

structure Row (h : Nat) where
  binding : Binding
  owner : Nat   -- interned branch, attempt, position, root and mask dependencies
  math : Arithmetic
  logical : Nat → Nat → Word
  physical : Nat → Word
  extent : Nat
  input : Nat → Fin h → Word
  allowed : Nat → Bool       -- frozen tokenizer/domain, LR and POO mask
  candidates : List Nat      -- compact IDs returned by the mask workers

def eligible {h} (p : Profile h) (r : Row h) (t : Nat) := decide (t < p.rows) && r.allowed t

/-- The format property is established at load. The ID property belongs
    to the frozen row; the sharded mask theorem supplies this permutation. -/
structure Loaded {h} (p : Profile h) (r : Row h) : Prop where
  binding : r.binding = p.binding
  extent : p.rows*h ≤ r.extent
  image : ∀ a, a < p.rows*h → r.physical a = pack h r.logical a
  exactIds : r.candidates.Perm ((List.range p.rows).filter (eligible p r))
  nonempty : 0 < r.candidates.length
  bounded : r.candidates.length ≤ p.limit

def operand {h} (p : Profile h) := (p.graph.head.reads.getD []).headD 0

private theorem operand_bound {h} (p : Profile h) (ok : legal p = true) : operand p = p.hiddenPort := by
  have ports := (Bool.and_eq_true_iff.mp (Bool.and_eq_true_iff.mp ok).1).2
  have reads : p.graph.head.reads = some [p.hiddenPort] := by simpa using (Bool.and_eq_true_iff.mp ports).1
  simp [operand,reads]

def logicalWord {h} (p : Profile h) (r : Row h) (t : Nat) :=
  eval r.math (r.input p.hiddenPort) (fun i => r.logical t i.val) p.source
def logicalScore {h} (p : Profile h) (r : Row h) (t : Nat) := r.math.rank (logicalWord p r t)
def irScore {h} (p : Profile h) (r : Row h) (t : Nat) :=
  r.math.rank (eval r.math (r.input (operand p)) (fun i => r.logical t i.val) p.source)
def physicalWord {h} (p : Profile h) (r : Row h) (t : Nat) :=
  eval r.math (r.input (operand p)) (fun i => r.physical (t*h+i.val)) p.sparse
def physicalScore {h} (p : Profile h) (r : Row h) (t : Nat) := r.math.rank (physicalWord p r t)

theorem projection_word {h} (p : Profile h) (r : Row h)
    (port : operand p = p.hiddenPort) (order : p.sparse = p.source)
    (image : ∀ a, a < p.rows*h → r.physical a = pack h r.logical a) {t : Nat} (inside : t < p.rows) :
    physicalWord p r t = logicalWord p r t := by
  have cells : (fun i : Fin h => r.physical (t*h+i.val)) = (fun i : Fin h => r.logical t i.val) := by
    funext i
    have bound := Nat.mul_le_mul_right h (Nat.succ_le_of_lt inside)
    rw [Nat.succ_mul] at bound
    exact (image _ (by have := i.isLt; omega)).trans (packed_cell ..)
  simp [physicalWord,logicalWord,cells,order,port]

theorem same_word {h} (p : Profile h) (r : Row h) (ok : legal p = true)
    (loaded : Loaded p r) {t : Nat} (inside : t < p.rows) :
    physicalWord p r t = logicalWord p r t :=
  projection_word p r (operand_bound p ok)
    (of_decide_eq_true (Bool.and_eq_true_iff.mp ok).2).2.2.2 loaded.image inside

theorem same_score {h} (p : Profile h) (r : Row h) (ok : legal p = true)
    (loaded : Loaded p r) {t : Nat} (inside : t < p.rows) :
    physicalScore p r t = logicalScore p r t :=
  congrArg r.math.rank (same_word p r ok loaded inside)

inductive Op | project | pick deriving DecidableEq
structure Output (Frame : Type) where
  token : Option Nat
  frame : Frame   -- e.g. KV root, RNG and committed stream at region entry
structure IRState (Frame : Type) where
  scores : Nat → Nat
  out : Output Frame

def sourceEval {h F} (p : Profile h) (r : Row h) (s : IRState F) : IRState F :=
  let winner := selected p.rows (laneMax p.rows (eligible p r) (logicalScore p r) (List.range p.rows))
  ⟨fun _ => 0,{s.out with token := winner}⟩

def irStep {h F} (p : Profile h) (r : Row h) (s : IRState F) : Op → IRState F
  | .project => {s with scores := irScore p r}
  | .pick =>
    let winner := selected p.rows (laneMax p.rows (eligible p r) s.scores (List.range p.rows))
    ⟨fun _ => 0,{s.out with token := winner}⟩

theorem lower_source {h F} (p : Profile h) (ok : legal p = true) (r : Row h) (s : IRState F) :
    sourceEval p r s = [Op.project,.pick].foldl (irStep p r) s := by
  have same : irScore p r = logicalScore p r := by
    funext t
    simp [irScore,logicalScore,logicalWord,operand_bound p ok]
  simp [sourceEval,irStep,same]

def gather {h F} (p : Profile h) (r : Row h) (s : Output F) : Output F :=
  {s with token := selected p.rows (laneMax p.rows (fun _ => true) (physicalScore p r) r.candidates)}

def region : Region Op Unit := ⟨[.project,.pick],()⟩
def graphIR {h} (p : Profile h) : ModelSpec Op := ⟨p.binding,[.project,.pick]⟩

def registry {h} (p : Profile h) (F : Type) : Registry (Row h) Op Unit (IRState F) (Output F) where
  loaded b r := b = p.binding ∧ Loaded p r
  reference _ := irStep p
  execute _ r s _ := gather p r s
  related _ _ s n := s.out = n
  Observation := Output F
  observeReference _ _ := IRState.out
  observeNative _ _ := id
  observeLaw _ _ _ _ eq := eq
  qualifies b reg := legal p && decide (b = p.binding ∧ reg.source = region.source)
  localLaw := by
    intro b r reg s n loaded ok same
    obtain ⟨leg,matched⟩ := Bool.and_eq_true_iff.mp ok
    have shape := (of_decide_eq_true matched).2
    change s.out = n at same
    subst n
    rw [shape]
    have exactIds := loaded.2.exactIds
    have winner := sparse_refines p.rows (List.range p.rows) r.candidates (eligible p r)
      (logicalScore p r) (physicalScore p r) exactIds (fun t ht =>
        same_score p r leg loaded.2 (of_decide_eq_true (Bool.and_eq_true_iff.mp ht).1))
    change ([Op.project,.pick].foldl (irStep p r) s).out = gather p r s.out
    rw [← lower_source p leg r s]
    simp [sourceEval,gather,winner]

/-- The public plan gate is inhabited precisely on the supported profile. -/
theorem plan_gate {h} (p : Profile h) (F : Type) :
    admit (registry p F) (graphIR p) [region] =
      if legal p then some ⟨graphIR p,[region]⟩ else none := by
  cases ok : legal p <;> simp [admit,registry,graphIR,region,ok]

/-- The ModelSpec-to-IR premise is discharged for this fusion. The entire
    frame and the claimed token agree for any shape and admissible weights. -/
theorem admitted_refines {h F} (p : Profile h) (r : Row h) (s : IRState F)
    (plan : Plan Op Unit) (ok : admit (registry p F) (graphIR p) [region] = some plan)
    (loaded : Loaded p r) :
    (sourceEval p r s).out =
      plan.regions.foldl (fun out _ => gather p r out) s.out := by
  have checked := ok
  rw [plan_gate] at checked
  have valid : legal p = true := by
    cases eq : legal p <;> simp [eq] at checked ⊢
  exact from_model_spec (registry p F) (graphIR p) [region] plan ok
    (sourceEval p) (fun r s _ => lower_source p valid r s) r ⟨rfl,loaded⟩ s s.out rfl

/-- Cost in decoded weight coordinates for an eager projection of the given
    rows using this reduction. Repeated loads and hardware caches belong to
    backend measurements. -/
def weightReads {h} (tree : Reduction h) (ids : List Nat) :=
  ids.flatMap (fun t => tree.columns.map (fun col => (t,col)))

theorem projection_work {h} (p : Profile h) (ok : legal p = true) (ids : List Nat) :
    (weightReads p.sparse ids).length = ids.length * h := by
  have guards := of_decide_eq_true (Bool.and_eq_true_iff.mp ok).2
  have size := guards.2.2.1.length_eq
  rw [List.length_range] at size
  induction ids with
  | nil => simp [weightReads]
  | cons i ids ih =>
    simp only [weightReads,List.flatMap_cons,List.length_append,List.length_map] at ih ⊢
    rw [ih,guards.2.2.2,size,List.length_cons,Nat.succ_mul,Nat.add_comm]

theorem saved_weight_coordinates {h} (p : Profile h) (r : Row h) (ok : legal p = true)
    (loaded : Loaded p r) :
    r.candidates.length ≤ p.rows ∧
    (weightReads p.source (List.range p.rows)).length - (weightReads p.sparse r.candidates).length =
      (p.rows-r.candidates.length)*h := by
  have exactIds := loaded.exactIds
  have bound := List.length_filter_le (eligible p r) (List.range p.rows)
  have same := (of_decide_eq_true (Bool.and_eq_true_iff.mp ok).2).2.2.2
  constructor
  · simpa [exactIds.length_eq] using bound
  · rw [← same,projection_work p ok,projection_work p ok,List.length_range,Nat.sub_mul]

section WorkerReturn
open StructuredBatch
variable {κ : Type} [DecidableEq κ]
abbrev MaskReceipt (κ : Type) := FrozenRow (Binding × κ)

def parts (f : MaskReceipt κ) :=
  let allIds := List.range f.logitsWidth
  let groups := laneGroups (ownerOf f.width) allIds f.workers
  groups.map (List.filter (fun t => assembled f.logitsWidth f.width t f.bits))

def collect {h} (p : Profile h) (owner : κ) (f : MaskReceipt κ) : Option (List Nat) :=
  let xs := parts f
  let n := cappedCount p.limit xs
  if f.key = (p.binding,owner) ∧ f.logitsWidth = p.rows ∧ 0 < n ∧ n ≤ p.limit then
    some ((xs.map (List.take p.limit)).flatten) else none

/-- The original worker key includes the loaded model and actor-owned
    grammar/attempt/step. Empty, overflow and stale receipts cannot supply
    the candidates consumed by this sparse entry. -/
theorem collect_sound {h} (p : Profile h) (owner : κ) (f : MaskReceipt κ) (ids : List Nat)
    (ok : collect p owner f = some ids) :
    f.key = (p.binding,owner) ∧ f.logitsWidth = p.rows ∧
    ids.Perm ((List.range p.rows).filter f.semantic) ∧ 0 < ids.length ∧ ids.length ≤ p.limit := by
  simp only [collect] at ok
  split at ok
  · rename_i guard
    obtain ⟨key,width,pos,cap⟩ := guard
    have count := capped_count_exact p.limit (parts f)
    have fits : (parts f).flatten.length ≤ p.limit := by omega
    have nonempty : 0 < (parts f).flatten.length := by omega
    have payload := bounded_payload p.limit (parts f)
    rw [ite_eq_left cap,ite_eq_left fits,ok] at payload
    cases Option.some.inj payload
    have cover := worker_candidates f.logitsWidth f.width f.workers f.semantic f.bits f.cover f.correct
    exact ⟨key,width,width ▸ cover,nonempty,fits⟩
  · contradiction

theorem from_worker_to_plan {h F} (p : Profile h) (f : MaskReceipt Nat)
    (r : Row h) (s : IRState F) (ids : List Nat) (plan : Plan Op Unit)
    (admitted : admit (registry p F) (graphIR p) [region] = some plan)
    (collected : collect p r.owner f = some ids)
    (bound : r.binding = p.binding) (extent : p.rows*h ≤ r.extent)
    (image : ∀ a, a < p.rows*h → r.physical a = pack h r.logical a) :
    let row := {r with candidates := ids, allowed := f.semantic}
    (sourceEval p row s).out = plan.regions.foldl (fun out _ => gather p row out) s.out := by
  obtain ⟨_,_,complete,nonempty,cap⟩ := collect_sound p r.owner f ids collected
  apply admitted_refines _ _ _ _ admitted
  refine ⟨bound,extent,image,?_,nonempty,cap⟩
  have bits : (List.range p.rows).filter (eligible p {r with candidates := ids, allowed := f.semantic}) =
        (List.range p.rows).filter f.semantic := by
      apply List.filter_congr
      intro t inside
      simp [eligible,List.mem_range.mp inside]
  rw [bits]
  exact complete
end WorkerReturn

namespace OrderedGather

/-- The immutable expression specialized once for the strict F16 GEMV source
    schedule. The per-token address is supplied only when evaluating a row. -/
def expressionOps (h : Nat) : MetalRowOrder.Ops (Reduction h) :=
  ⟨.zero,.add,fun i => if inside : i < h then .product ⟨i,inside⟩ else .zero⟩

def compiled (h : Nat) := MetalRowOrder.score (expressionOps h) (MetalRowOrder.denseMode h) h
def proposed {h} (p : Profile h) : Profile h := {p with sparse := compiled h}

def words {h} (m : Arithmetic) (hidden weights : Fin h → Word) : MetalRowOrder.Ops Word :=
  ⟨m.zero,m.add,fun col => if inside : col < h then m.mul (hidden ⟨col,inside⟩) (weights ⟨col,inside⟩) else m.zero⟩

theorem evaluate_compiled {h} (m : Arithmetic) (x w : Fin h → Word) :
    eval m x w (compiled h) = MetalRowOrder.score (words m x w) (MetalRowOrder.denseMode h) h := by
  apply MetalRowOrder.map_score
  constructor
  · rfl
  · intros; rfl
  · intro i
    by_cases inside : i < h <;> simp [expressionOps,words,inside,eval]

def gatheredWord {h} (p : Profile h) (r : Row h) (t : Nat) :=
  MetalRowOrder.score (words r.math (r.input (operand p)) (fun i => r.physical (t*h+i.val)))
    (MetalRowOrder.denseMode h) h

/-- The current four-column sparse loop follows the dense expression on
    the single-quad source branch. Other widths need separate evidence. -/
theorem existing_quad_matches {h} (p : Profile h) (r : Row h) (t : Nat)
    (four : h % 4 = 0) (notEight : h % 8 ≠ 0) :
    MetalRowOrder.score (words r.math (r.input (operand p)) (fun i => r.physical (t*h+i.val))) .quad h =
      gatheredWord p r t := by simp [gatheredWord,MetalRowOrder.denseMode,notEight,four]

private theorem gathered_physical {h} (p : Profile h) (r : Row h) (t : Nat) :
    gatheredWord p r t = physicalWord (proposed p) r t :=
  (evaluate_compiled ..).symm

/-- The admitted candidate returns every reference score bit, before rank or
    tie policy is applied. The current packed ordinal is never a weight ID. -/
theorem retained_word {h} (p : Profile h) (r : Row h) (ok : legal (proposed p) = true)
    (loaded : Loaded (proposed p) r) {t : Nat} (inside : t < p.rows) :
    gatheredWord p r t = logicalWord p r t :=
  (gathered_physical p r t).trans (same_word (proposed p) r ok loaded inside)

private def tokenGroups (ids : List Nat) :=
  let ordinalGroups := laneGroups (fun i => i%8) (List.range ids.length) 8
  ordinalGroups.map (List.map (fun i => ids[i]?.getD 0))

private theorem grouped_cover (ids : List Nat) : (tokenGroups ids).flatten.Perm ids := by
  let atOrdinal := fun i : Nat => ids[i]?.getD 0
  have mapped : (List.range ids.length).map atOrdinal = ids := by
    apply List.ext_getElem (by simp)
    intro i lhs rhs
    simp [atOrdinal,rhs]
  have cover := lanes_cover (fun i => i%8) (List.range ids.length) 8 (fun i _ => Nat.mod_lt i (by decide))
  simpa only [tokenGroups,← List.map_flatten,mapped,atOrdinal] using cover.map atOrdinal

def deviceToken {h} (p : Profile h) (r : Row h) :=
  let ranks := fun t => r.math.rank (gatheredWord p r t)
  selected p.rows (maximum ((tokenGroups r.candidates).map (laneMax p.rows (fun _ => true) ranks)))

theorem grouped_token {h} (p : Profile h) (r : Row h) (frame : Output F) :
    deviceToken p r = (gather (proposed p) r frame).token := by
  have perm := (grouped_cover r.candidates).map (offer p.rows (fun _ => true) (physicalScore (proposed p) r))
  simp only [deviceToken,gather,gathered_physical,merge_groups,laneMax]
  exact congrArg (selected p.rows) (reorder perm)

/-- Bind an authentic worker return to this original branch, then compare
    the grouped device winner and the untouched frame with the source. -/
theorem worker_to_output {h} (p : Profile h) (f : MaskReceipt Nat) (r : Row h) (s : IRState F)
    (ids : List Nat) (ok : legal (proposed p) = true)
    (collected : collect (proposed p) r.owner f = some ids)
    (bound : r.binding = p.binding) (extent : p.rows*h ≤ r.extent)
    (image : ∀ a, a < p.rows*h → r.physical a = pack h r.logical a) :
    let row := {r with candidates := ids,allowed := f.semantic}
    {s.out with token := deviceToken p row} = (sourceEval p row s).out := by
  let q := proposed p
  have admitted : admit (registry q F) (graphIR q) [region] = some ⟨graphIR q,[region]⟩ := by
    rw [plan_gate,ite_eq_left ok]
  have law := from_worker_to_plan q f r s ids _ admitted collected bound extent image
  dsimp only
  rw [grouped_token p _ s.out]
  exact law.symm

/-- Join the concrete byte-trie mask to the qualified ordered sparse head.
    A successful physical return identifies the reference cursor of that
    exact token in the original worker's shard. -/
theorem token_piece_return {h : Nat} (p : Profile h) (r : Row h) (s : IRState F)
    (issued : TokenPieceMask.Issued (Binding × Nat) P C) (width : Nat)
    (workers : Nat) (room : issued.rows ≤ workers*width*64) (pos : 0 < width)
    (ok : legal (proposed p) = true) (bound : r.binding = p.binding) (extent : p.rows*h ≤ r.extent)
    (image : ∀ a, a < p.rows*h → r.physical a = pack h r.logical a) :
    let snap := issued.snapshot
    let trees := TokenPieceMask.index snap issued.rows width
    let f := TokenPieceMask.receipt snap trees (TokenPieceMask.index_covers snap issued.rows width) issued.key (logicalScore p r)
      workers room pos [List.range issued.rows] (by simp)
    ∀ ids t, collect (proposed p) r.owner f = some ids →
      deviceToken p {r with candidates := ids, allowed := f.semantic} = some t →
      issued.key = (p.binding,r.owner) ∧ ∃ post, TokenPieceMask.successor snap t = some post ∧
        ∀ q, (t,q) ∈ (TokenPieceMask.visit snap snap.start (trees (StructuredBatch.ownerOf width t))).2 ↔ q = post := by
  intro snap trees f ids t collected won
  have authenticated := collect_sound (proposed p) r.owner f ids collected
  have sameWidth : issued.rows = p.rows := authenticated.2.1
  have eq := congrArg Output.token (worker_to_output p f r s ids ok collected bound extent image)
  have ref := eq.symm.trans won
  have law := winner_spec p.rows (mask := eligible p {r with candidates := ids,allowed := f.semantic})
    (rank := logicalScore p {r with candidates := ids,allowed := f.semantic}) (ids := List.range p.rows) ref
  have bit := (Bool.and_eq_true_iff.mp law.2.2.1).2
  obtain ⟨post,e⟩ := Option.isSome_iff_exists.mp bit
  exact ⟨authenticated.1,post,e,fun q => by
    rw [TokenPieceMask.worker_result snap trees (TokenPieceMask.index_covers snap issued.rows width) t q (sameWidth.symm ▸ law.2.1),e]
    simp [eq_comm]⟩

end OrderedGather

namespace Checks
private def producer : Node := ⟨1,.project,some [0]⟩
private def choice : Node := ⟨2,.maskedGreedy,some [1]⟩
private def graph : UseGraph := ⟨4,[0],[],producer,choice,[],[2]⟩
private def binding : Binding := ⟨9,8,4,5,7,1,11⟩
private def linear : Reduction 4 := .fma 3 (.fma 2 (.fma 1 (.fma 0 .zero)))
private def paired : Reduction 4 := .add (.add (.product 0) (.product 1)) (.add (.product 2) (.product 3))
private def profile : Profile 4 := ⟨binding,graph,0,2,7,3,linear,linear⟩

example : legal profile = true := by decide
private def wrongOperand : UseGraph :=
  {graph with inputs := [0,9], head := {producer with reads := some [9]}}
example : legal {profile with graph := wrongOperand} = false := by decide
example : legal {profile with tokenPort := 9} = false := by decide
example : legal {profile with sparse := paired} = false := by decide
example : legal {profile with source := Reduction.product (0 : Fin 4), sparse := .product 0} = false := by decide
example : privateHead {graph with outputs := [1,2]} 4 = false := by decide
example : privateHead {graph with afterNodes := [⟨3,.other,some [1]⟩]} 4 = false := by decide
example : privateHead {graph with afterNodes := [⟨3,.other,some [2]⟩]} 4 = true := by decide
example : privateHead {graph with afterNodes := [⟨3,.other,none⟩]} 4 = false := by decide
example : privateHead {graph with afterNodes := [⟨2,.other,some [1]⟩]} 4 = false := by decide
example : privateHead {graph with head := {producer with reads := some [2]}} 4 = false := by decide
example : privateHead graph 5 = false := by decide

private def mask (t : Nat) := t == 1 || t == 4
private def receipt (testMask : Nat → Bool) : MaskReceipt Nat where
  logitsWidth := 7
  key := (binding,17)
  semantic := testMask
  bits := fun _ => testMask
  rank := id
  width := 1
  workers := 1
  lanes := [List.range 7]
  ids := by simp
  cover := by
    intro t ht
    simp [StructuredBatch.ownerOf,Nat.div_eq_of_lt (by omega : t < 64)]
  correct := by intros; rfl

private def math : Arithmetic :=
  ⟨0,(· * ·),(· + ·),fun x y a => x*y+a,BitVec.toNat⟩
private def weights (t j : Nat) : Word := BitVec.ofNat 32 (t+j)
private def row : Row 4 :=
  ⟨binding,17,math,weights,pack 4 weights,28,fun port _ => if port = 0 then 1 else 0,mask,[1,4]⟩
private def start : IRState Nat := ⟨fun _ => 0,⟨none,53⟩⟩

example : collect profile row.owner (receipt mask) = some [1,4] := by decide
example : collect profile (row.owner+1) (receipt mask) = none := by decide
example : collect profile row.owner (receipt (fun _ => false)) = none := by decide
example : collect profile row.owner (receipt (fun _ => true)) = none := by decide
example : (sourceEval profile row start).out.token = some 4 ∧
    (gather profile row start.out).token = some 4 ∧ (gather profile row start.out).frame = 53 ∧
    (weightReads linear (List.range 7)).length = 28 ∧ (weightReads linear [1,4]).length = 8 := by decide

/-- Exercise the public plan and worker gates together on the same row. -/
example :
    let p : Plan Op Unit := ⟨graphIR profile,[region]⟩
    (sourceEval profile row start).out = p.regions.foldl (fun out _ => gather profile row out) start.out := by
  apply from_worker_to_plan profile (receipt mask) row start [1,4]
    (⟨graphIR profile,[region]⟩ : Plan Op Unit)
  · rw [plan_gate,ite_eq_left (by decide : legal profile = true)]
  · decide
  · rfl
  · decide
  · intros; rfl

/-- Widths exercise the scalar tail, the single-quad branch, and the
    paired-quad branch with empty lanes. Coverage is checked by the same
    plan gate before an executable can be issued. -/
private def strictProfile (h : Nat) : Profile h :=
  ⟨binding,graph,0,2,7,3,OrderedGather.compiled h,OrderedGather.compiled h⟩
example : legal (OrderedGather.proposed (strictProfile 5)) = true ∧
    legal (OrderedGather.proposed (strictProfile 12)) = true ∧
    legal (OrderedGather.proposed (strictProfile 16)) = true := by decide
set_option maxRecDepth 12000 in
set_option maxHeartbeats 4000000 in
/-- At 264 columns the first lane visits a second pair of float4 blocks.
    Exercise the same public coverage and admission check across that boundary. -/
theorem multipass_plan_admitted : legal (OrderedGather.proposed (strictProfile 264)) = true := by decide
example : legal (OrderedGather.proposed (strictProfile 0)) = false := by decide
example : legal (OrderedGather.proposed profile) = false := by decide

/-- Integer subdomain of round-to-nearest-even binary32 used by this
    witness. All exact sums below are in [-2^25,2^25]. Above 2^24 the
    adjacent integer-valued floats in this range are two units apart. -/
private def nearest (x : Int) : Int :=
  if x.natAbs ≤ 2^24 ∨ x % 2 = 0 then x else if x % 4 = 1 then x-1 else x+1
private def plus (x y : Int) := nearest (x+y)
private def dense8Path (width : Nat) (prod : Nat → Int) :=
  MetalRowOrder.score ⟨0,plus,prod⟩ (MetalRowOrder.denseMode width) width
private def sparse4Path (width : Nat) (prod : Nat → Int) :=
  MetalRowOrder.score ⟨0,plus,prod⟩ .quad width
private def chooseTwo (a b : Int) :=
  selected 2 (laneMax 2 (fun _ => true) (fun t => if t = 0 then a.toNat else b.toNat) [0,1])
private def activation (k : Nat) : Int :=
  if k = 0 ∨ k = 4 then 4096 else if k = 8 then 1 else 0
private def candidateWeight (k : Nat) : Int :=
  if k = 0 then 4096 else if k = 4 then -4096 else if k = 8 then 1 else 0

/-- Both rows are eligible. Every input and product is exactly representable
    before accumulation. The returned ranks in this example are nonnegative.
    This is a source-order witness under the declared RNE operation model. -/
private def differentWinners (width : Nat) : Prop :=
  let prod := fun k => activation k * candidateWeight k
  dense8Path width prod = 1 ∧ sparse4Path width prod = 0 ∧
    chooseTwo (dense8Path width (fun _ => 0)) (dense8Path width prod) = some 1 ∧
    chooseTwo (sparse4Path width (fun _ => 0)) (sparse4Path width prod) = some 0

set_option maxRecDepth 12000 in
set_option maxHeartbeats 4000000 in
theorem f16_source_order_changes_token : differentWinners 16 ∧ differentWinners 4096 := by
  constructor <;> unfold differentWinners <;> decide
private def signed (v : Int) := BitVec.ofInt 32 v
private def witnessMath : Arithmetic :=
  ⟨0,fun a b => signed (a.toInt*b.toInt),fun a b => signed (plus a.toInt b.toInt),
    fun a b c => signed (plus (a.toInt*b.toInt) c.toInt),fun a => a.toInt.toNat⟩
private def witnessRow (h : Nat) : Row h :=
  let w := fun (t j : Nat) => signed (if t = 1 then candidateWeight j else 0)
  ⟨binding,17,witnessMath,w,pack h w,7*h,fun _ j => signed (activation j.val),
    fun t => decide (t < 2),[1,0]⟩

set_option maxRecDepth 12000 in
set_option maxHeartbeats 4000000 in
theorem relocated_counterexample_winner :
    OrderedGather.deviceToken (strictProfile 16) (witnessRow 16) = some 1 ∧
    OrderedGather.deviceToken (strictProfile 4096) (witnessRow 4096) = some 1 := by
  constructor <;> decide

example :
    let prod := fun i => if i = 4 then (1 : Int) else 0
    dense8Path 5 prod = 1 ∧ sparse4Path 5 prod = 0 := by decide
end Checks

#print axioms from_worker_to_plan
#print axioms OrderedGather.worker_to_output
#print axioms OrderedGather.token_piece_return
end Kontinuum.MaskedHead

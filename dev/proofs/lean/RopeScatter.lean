-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.Functional.ComponentPublication

namespace Kontinuum.RopeScatter
open LeanPoo.Functional.ComponentPublication

abbrev Word := BitVec 32
abbrev Pair := Word × Word
abbrev Memory := Nat → Word
abbrev Write := Nat × Word

/-- Observable FP32 bits. Each primitive is the operation of the chosen math
    profile, including its special-value and rounding rules. -/
structure Math32 where
  add : Word → Word → Word
  sub : Word → Word → Word
  mul : Word → Word → Word
  cosineSine : Word → Nat → Nat → Nat → Pair  -- theta, position, pair, head dimension

structure Spec where
  modelRev : Nat
  dim : Nat
  theta : Word
  neox : Bool
  bias : Bool
  deriving DecidableEq

/-- One active Q and KV head per row, FP32 scratch and FP32 dense KV. Frozen
    source words are read before in-place writes. Bases are physical word
    addresses of the row's Q/K vectors and its bound page/layer/token slot. -/
structure Lane where
  row : Nat
  position : Nat
  pairIndex : Nat
  qBase : Nat
  kBase : Nat
  kvBase : Nat
  q : Pair
  k : Pair
  v : Pair
  bq : Pair
  bk : Pair
  bv : Pair
  deriving DecidableEq

def components (s : Spec) (i : Nat) : Nat × Nat :=
  if s.neox then (i,i+s.dim/2) else (2*i,2*i+1)

def biased (m : Math32) (on : Bool) (x bias : Pair) : Pair :=
  (m.add x.1 (if on then bias.1 else 0), m.add x.2 (if on then bias.2 else 0))

def rotate (m : Math32) (x cs : Pair) : Pair :=
  (m.sub (m.mul x.1 cs.1) (m.mul x.2 cs.2), m.add (m.mul x.1 cs.2) (m.mul x.2 cs.1))

structure Values where
  q : Pair
  k : Pair
  v : Pair
  deriving DecidableEq

def evaluate (s : Spec) (m : Math32) (l : Lane) : Values :=
  let cs := m.cosineSine s.theta l.position l.pairIndex s.dim
  ⟨rotate m (biased m s.bias l.q l.bq) cs, rotate m (biased m s.bias l.k l.bk) cs,
   biased m s.bias l.v l.bv⟩

def storePair (base : Nat) (indices : Nat × Nat) (v : Pair) : List Write :=
  [(base+indices.1,v.1),(base+indices.2,v.2)]

def scratch (s : Spec) (l : Lane) (v : Values) :=
  storePair l.qBase (components s l.pairIndex) v.q ++ storePair l.kBase (components s l.pairIndex) v.k
def scatter (s : Spec) (l : Lane) (v : Values) :=
  storePair l.kvBase (components s l.pairIndex) v.k ++ storePair (l.kvBase+s.dim) (components s l.pairIndex) v.v

/-- Declarative row observations and the unfused two-phase SSA execution. -/
def modelWrites (s : Spec) (m : Math32) (ls : List Lane) :=
  ls.flatMap fun l => scratch s l (evaluate s m l) ++ scatter s l (evaluate s m l)

inductive Source | rotatedK | rawK deriving DecidableEq
structure IR where
  graphRev : Nat
  spec : Spec
  keySource : Source
  usesOriginalV : Bool
  hiddenUses : List Nat
  effectGap : List Nat
  useEffectFactsComplete : Bool
  deriving DecidableEq

def lower (s : Spec) (rev : Nat) : IR := ⟨rev,s,.rotatedK,true,[],[],true⟩
def irWrites (g : IR) (m : Math32) (ls : List Lane) :=
  ls.flatMap (fun l => scratch g.spec l (evaluate g.spec m l)) ++ ls.flatMap (fun l =>
    let v := evaluate g.spec m l
    scatter g.spec l {v with k := if g.keySource == .rotatedK then v.k else l.k,
                              v := if g.usesOriginalV then v.v else l.k})

private theorem separatePhases {α β : Type} (a b : α → List β) (ls : List α) :
    (ls.flatMap (fun l => a l ++ b l)).Perm (ls.flatMap a ++ ls.flatMap b) := by
  induction ls with
  | nil => simp
  | cons l ls ih =>
    simp only [List.flatMap_cons,List.append_assoc]
    apply List.Perm.append_left
    exact ((ih.append_left (b l)).trans (List.perm_append_comm_assoc ..))

theorem lower_correct (s : Spec) (rev : Nat) (m : Math32) (ls : List Lane) :
    (modelWrites s m ls).Perm (irWrites (lower s rev) m ls) := by
  simpa [modelWrites,irWrites,lower] using separatePhases
    (fun l => scratch s l (evaluate s m l)) (fun l => scatter s l (evaluate s m l)) ls

structure Target where
  backend : Nat
  binaryABI : Nat        -- kernel binary, entry point and calling convention
  numericProfile : Nat   -- op, dtypes, deterministic math and storage conversion
  layout : Nat
  deriving DecidableEq
structure Plan where
  graphRev : Nat
  spec : Spec
  target : Target
  deriving DecidableEq

def staticRule (s : Spec) (rev : Nat) (g : IR) : Bool :=
  decide (g = lower s rev ∧ 0 < s.dim ∧ s.dim % 2 = 0)

/-- Single-head FP32 candidate after matching the two operator kinds. SSA
    names are local to this graph revision. Registries certify completeness
    before a negative use/effect query can be interpreted as absence. -/
structure CandidateFacts where
  spec : Spec
  graphRev : Nat
  rotatedK : Nat
  scatterK : Nat
  projectedV : Nat
  scatterV : Nat
  hiddenUses : List Nat
  interveningEffects : List Nat
  complete : Bool

def CandidateFacts.region (f : CandidateFacts) : IR :=
  ⟨f.graphRev, f.spec, if f.scatterK = f.rotatedK then .rotatedK else .rawK,
    decide (f.scatterV = f.projectedV), f.hiddenUses, f.interveningEffects, f.complete⟩

theorem legal_from_facts (s : Spec) (rev : Nat) (f : CandidateFacts) :
    staticRule s rev f.region = true ↔
      f.graphRev = rev ∧ f.spec = s ∧ f.scatterK = f.rotatedK ∧ f.scatterV = f.projectedV ∧
      f.hiddenUses = [] ∧ f.interveningEffects = [] ∧ f.complete = true ∧ 0 < s.dim ∧ s.dim % 2 = 0 := by
  by_cases hk : f.scatterK = f.rotatedK <;> simp [staticRule,CandidateFacts.region,lower,hk,and_assoc]

/-- Frozen in-bounds writable destinations. The footprint uses zero words
    because the addressing calculation is independent of numerical output. -/
def addresses (s : Spec) (ls : List Lane) : List Nat :=
  let dummy : Values := ⟨(0,0),(0,0),(0,0)⟩
  (ls.flatMap fun l => scratch s l dummy ++ scatter s l dummy).map Prod.fst

def bindable (s : Spec) (ls : List Lane) (writable : List Nat) : Bool :=
  (ls.all fun l => decide (l.pairIndex < s.dim/2)) &&
  (addresses s ls).all (fun a => writable.contains a) && decide (addresses s ls).Nodup

/-- Local backend proof obligations, factored by arithmetic and addressing.
    Arbitrary thread order is handled separately. No full-state equivalence
    assumption is needed. Missing or extra write events fail trace coverage. -/
structure Kernel where
  words : Lane → Values
  offsets : Lane → Nat × Nat

structure Conforms (s : Spec) (m : Math32) (k : Kernel) : Prop where
  values : ∀ l, k.words l = evaluate s m l
  locations : ∀ l, k.offsets l = components s l.pairIndex

def kernelWrites (s : Spec) (k : Kernel) (ls : List Lane) :=
  ls.flatMap fun l =>
    let d := k.offsets l
    let v := k.words l
    (storePair l.kvBase d v.k ++ storePair (l.kvBase+s.dim) d v.v) ++
      (storePair l.qBase d v.q ++ storePair l.kBase d v.k)

theorem kernel_events (s : Spec) (m : Math32) (k : Kernel) (h : Conforms s m k) (ls : List Lane) :
    (kernelWrites s k ls).Perm (modelWrites s m ls) := by
  induction ls with
  | nil => simp [kernelWrites,modelWrites]
  | cons l ls ih =>
    simp only [kernelWrites,modelWrites,List.flatMap_cons,h.values,h.locations] at *
    exact List.Perm.append List.perm_append_comm ih

/-- Symbolic fused backend that emits KV first and Q/K scratch second.
    It has a constructive witness for every input word and coefficient. -/
def fused (s : Spec) (m : Math32) : Kernel :=
  ⟨fun l =>
    let cs := m.cosineSine s.theta l.position l.pairIndex s.dim
    let rot := fun (x bias : Pair) => rotate m (biased m s.bias x bias) cs
    ⟨rot l.q l.bq,rot l.k l.bk,biased m s.bias l.v l.bv⟩,
   fun l => if s.neox then (l.pairIndex,s.dim/2+l.pairIndex) else (l.pairIndex*2,l.pairIndex*2+1)⟩

theorem fused_conforms (s : Spec) (m : Math32) : Conforms s m (fused s m) := by
  constructor
  · intro l; rfl
  · intro l; simp [fused,components,Nat.add_comm,Nat.mul_comm]

def put (mem : Memory) (w : Write) : Memory := fun a => if a = w.1 then w.2 else mem a
def execute (mem : Memory) (ws : List Write) := ws.foldl put mem

private theorem commute (mem : Memory) (x y : Write) (distinct : x.1 ≠ y.1) :
    put (put mem x) y = put (put mem y) x := by
  funext a
  by_cases hx : a = x.1 <;> by_cases hy : a = y.1 <;> simp_all [put]

theorem order_independent (mem : Memory) {xs ys : List Write} (perm : xs.Perm ys)
    (unique : (xs.map Prod.fst).Nodup) : execute mem xs = execute mem ys := by
  induction perm generalizing mem with
  | nil => rfl
  | cons x _ ih => exact ih (put mem x) (List.nodup_cons.mp unique).2
  | swap x y rest =>
    have sep := (List.nodup_cons.mp unique).1
    have diff : y.1 ≠ x.1 := by intro eq; exact sep (by simp [eq])
    simp only [execute,List.foldl_cons,commute mem y x diff]
  | trans p q ih jh =>
    exact (ih mem unique).trans (jh mem ((p.map Prod.fst).nodup unique))

theorem frame (mem : Memory) (ws : List Write) (a : Nat) (outside : a ∉ ws.map Prod.fst) :
    execute mem ws a = mem a := by
  induction ws generalizing mem with
  | nil => rfl
  | cons w ws ih =>
    simp only [List.map_cons,List.mem_cons,not_or] at outside
    exact (ih (put mem w) outside.2).trans (by simp [put,outside.1])

private theorem modelAddresses (s : Spec) (m : Math32) (ls : List Lane) :
    (modelWrites s m ls).map Prod.fst = addresses s ls := by
  induction ls with
  | nil => rfl
  | cons l ls ih =>
    simp only [modelWrites,addresses,List.flatMap_cons,List.map_append] at *
    simp only [scratch,scatter,storePair,List.map_append,List.map_cons,List.map_nil,List.append_assoc] at *
    rw [ih]

/-- Valid evidence belongs to the exact plan. A native adapter must exhibit
    the actual footprint/trace for its submitted frozen bindings. -/
def admit (requested issued : Plan) (g : IR) (ls : List Lane) (lease : List Nat) :=
  decide (requested = issued) && staticRule requested.spec requested.graphRev g && bindable requested.spec ls lease

theorem plan_refines (p issued : Plan) (g : IR) (m : Math32) (k : Kernel)
    (ls : List Lane) (lease : List Nat) (mem : Memory) (actual : List Write)
    (admitted : admit p issued g ls lease = true) (backend : Conforms issued.spec m k)
    (traceCoverage : actual.Perm (kernelWrites p.spec k ls)) :
    execute mem actual = execute mem (irWrites g m ls) ∧
    execute mem actual = execute mem (modelWrites p.spec m ls) := by
  simp only [admit,staticRule,bindable,Bool.and_eq_true,decide_eq_true_eq] at admitted
  obtain ⟨⟨rfl,shape⟩,binding⟩ := admitted
  obtain ⟨rfl,_,_⟩ := shape
  have ordered := traceCoverage.trans (kernel_events _ _ _ backend ls)
  have unique : ((modelWrites _ m ls).map Prod.fst).Nodup := modelAddresses .. ▸ binding.2
  have eq := (order_independent mem ordered.symm unique).symm
  exact ⟨eq.trans (order_independent mem (lower_correct _ _ _ _) unique),eq⟩

/-- Registration associates local laws with the actual dispatch entry. The
    issuer must establish binary/ABI provenance and exact trace coverage. -/
structure Receipt (p : Plan) (m : Math32) where
  entry : Target → Kernel
  qualified : Conforms p.spec m (entry p.target)

structure Ticket where
  queue : Nat
  slot : Nat
  epoch : Nat
  deriving DecidableEq

structure WaitKey where
  branch : Nat
  incarnation : Nat
  generation : Nat
  cut : Nat
  waitId : Nat
  plan : Plan
  rootVersion : Nat
  deriving DecidableEq

structure Command where
  ticket : Ticket
  owner : WaitKey
  outputSlice : Nat

/-- One original command's slot and one branch actor. Memory is published
    through an exclusive staged destination; it models the new root visible
    to this actor, not tentative writes to another actor's memory. -/
structure Boundary where
  pending : Option Command
  owner : WaitKey
  live : Bool
  published : Memory
  releases : Nat
  adoptions : Nat

structure FrozenMap where
  rootVersion : Nat
  rows : Nat
  tokensPerBlock : Nat
  strideWords : Nat
  layer : Nat
  slabStart : Nat
  qStart : Nat
  kStart : Nat
  position : Nat → Option Nat
  page : Nat → Nat → Option Nat
  projected : Nat → Nat → Values
  biases : Nat → Values
  writable : List Nat

/-- One active head, FP32 word units. Absence of a page declines before any
    address is consumed. The allocator supplies the captured map and lease. -/
def placed (s : Spec) (a : FrozenMap) (l : Lane) : Bool :=
  match a.page l.row (l.position / a.tokensPerBlock) with
  | none => false
  | some page =>
    let perSlot := 2*s.dim
    let perLayer := a.tokensPerBlock*perSlot
    decide (0 < a.tokensPerBlock ∧ (a.layer+1)*perLayer ≤ a.strideWords ∧
      a.position l.row = some l.position ∧
      (⟨l.q,l.k,l.v⟩ : Values) = a.projected l.row l.pairIndex ∧
      (⟨l.bq,l.bk,l.bv⟩ : Values) = a.biases l.pairIndex ∧
      l.qBase = a.qStart + l.row*s.dim ∧ l.kBase = a.kStart + l.row*s.dim ∧
      l.kvBase = a.slabStart + page*a.strideWords + a.layer*perLayer + (l.position%a.tokensPerBlock)*perSlot)

def completePairs (s : Spec) (a : FrozenMap) (ls : List Lane) :=
  decide (0 < a.rows ∧ ls.map (fun l => (l.row,l.pairIndex)) =
    (List.range a.rows).flatMap (fun row => (List.range (s.dim/2)).map (fun i => (row,i))))

def submit (p issued : Plan) {m : Math32} (_cert : Receipt issued m) (g : IR) (ls : List Lane) (a : FrozenMap)
    (ticket : Ticket) (owner : WaitKey) (outputSlice : Nat) : Option Command :=
  if admit p issued g ls a.writable && (completePairs p.spec a ls && ls.all (placed p.spec a)) &&
      decide (owner.plan = p ∧ owner.rootVersion = a.rootVersion) then some ⟨ticket,owner,outputSlice⟩ else none

def launch (s : Boundary) (c : Command) : Boundary :=
  match s.pending with
  | some _ => s
  | none => if s.live && decide (s.owner = c.owner) then {s with pending := some c} else s

/-- A queue-owned fence retires once in FIFO order. A distinct serialized
    actor decision checks the frozen row's wait and root revision. -/
def callback (s : Boundary) (notice : Ticket) (slice : Nat) (ws : List Write) (fifoReady success : Bool) : Boundary :=
  match s.pending with
  | none => s
  | some c =>
    if c.ticket = notice ∧ fifoReady = true then
      let retired := {s with pending := none, releases := s.releases+1}
      let publication := installChecked s.adoptions s.adoptions (s.adoptions+1) c.owner s.owner (success && s.live && decide (slice = c.outputSlice))
      if publication.accepted then
        {retired with published := execute s.published ws, adoptions := publication.head}
      else retired
    else s

theorem submit_to_callback (p issued : Plan) (g : IR) (m : Math32) (cert : Receipt issued m)
    (ls : List Lane) (a : FrozenMap) (s : Boundary) (t : Ticket) (slice : Nat) (ws : List Write) (c : Command)
    (submitted : submit p issued cert g ls a t s.owner slice = some c) (idle : s.pending = none) (live : s.live = true)
    (coverage : ws.Perm (kernelWrites p.spec (cert.entry issued.target) ls)) :
    let after := callback (launch s c) t slice ws true true
    after.published = execute s.published (modelWrites p.spec m ls) ∧
    after.published = execute s.published (irWrites g m ls) ∧
    after.releases = s.releases+1 ∧ after.adoptions = s.adoptions+1 ∧ after.pending = none := by
  unfold submit at submitted
  split at submitted
  · rename_i ok
    cases submitted
    simp only [Bool.and_eq_true] at ok
    obtain ⟨hir,hmodel⟩ := plan_refines p issued g m _ ls a.writable s.published ws ok.1.1 cert.qualified coverage
    simpa [launch,idle,callback,installChecked,install,live] using And.intro hmodel hir
  · contradiction

theorem stale_ticket (s : Boundary) (c : Command) (t : Ticket) (slice : Nat) (ws : List Write) (fifo ok : Bool)
    (different : c.ticket ≠ t) :
    callback {s with pending := some c} t slice ws fifo ok = {s with pending := some c} := by simp [callback,different]

theorem early_fence (s : Boundary) (c : Command) (t : Ticket) (slice : Nat) (ws : List Write) (ok : Bool) :
    callback {s with pending := some c} t slice ws false ok = {s with pending := some c} := by simp [callback]

theorem refused_row (s : Boundary) (c : Command) (slice : Nat) (ws : List Write) (ok : Bool)
    (bad : ok = false ∨ s.live = false ∨ c.owner ≠ s.owner ∨ slice ≠ c.outputSlice) :
    callback {s with pending := some c} c.ticket slice ws true ok =
      {s with pending := none, releases := s.releases+1} := by
  rcases bad with h|h|h|h <;> simp [callback,installChecked,install,h]

theorem duplicate (s : Boundary) (c : Command) (slice : Nat) (ws : List Write) (ok : Bool) :
    let after := callback {s with pending := some c} c.ticket slice ws true ok
    callback after c.ticket slice ws true ok = after := by
  by_cases same : c.owner = s.owner <;> by_cases buf : slice = c.outputSlice <;>
    cases live : s.live <;> cases ok <;> simp_all [callback,installChecked,install]

private def sampleSpec : Spec := ⟨1,2,0,false,false⟩
private def samplePlan : Plan := ⟨4,sampleSpec,⟨1,6,32,7⟩⟩
private def lane : Lane := ⟨0,8,0,0,8,16,(1,2),(3,4),(5,6),(0,0),(0,0),(0,0)⟩

private def frozen : FrozenMap :=
  ⟨1,1,8,32,0,16,0,8,fun _ => some 8,fun _ i => if i = 1 then some 0 else none,
    fun _ _ => ⟨lane.q,lane.k,lane.v⟩, fun _ => ⟨lane.bq,lane.bk,lane.bv⟩,
    addresses sampleSpec [lane]⟩
private def owner : WaitKey := ⟨1,2,3,4,5,samplePlan,1⟩
private def ticket : Ticket := ⟨1,0,2⟩

/-- A deliberately non-IEEE word algebra exercises wiring. cos=0, sin=1
    separates a rotated key from a raw key. V survives unchanged here. -/
private def wiringMath : Math32 := ⟨(·+·),(·-·),(·*·),fun _ _ _ _ => (0,1)⟩

private def receipt : Receipt samplePlan wiringMath :=
  ⟨fun _ => fused sampleSpec wiringMath, fused_conforms sampleSpec wiringMath⟩

theorem bindingControls :
    let issue := fun map => (submit samplePlan samplePlan receipt (lower sampleSpec 4) [lane] map ticket owner 7).isSome
    issue frozen = true ∧ issue {frozen with rootVersion := 2} = false ∧
    issue {frozen with rows := 2} = false ∧
    issue {frozen with projected := fun _ _ => ⟨lane.k,lane.q,lane.v⟩} = false ∧
    issue {frozen with page := fun _ _ => none} = false ∧
    issue {frozen with page := fun _ _ => some 1} = false := by decide

theorem distinctObservations :
    let g := lower sampleSpec 4
    let ref := execute (fun _ => 99) (irWrites g wiringMath [lane])
    let raw := execute (fun _ => 99) (irWrites {g with keySource := .rawK} wiringMath [lane])
    let target := execute (fun _ => 99) (kernelWrites sampleSpec (fused sampleSpec wiringMath) [lane])
    ref 0 = target 0 ∧ ref 16 = target 16 ∧ ref 16 ≠ raw 16 ∧
    ref 18 = 5 ∧ ref 20 = 99 := by decide

theorem pilotCallback :
    let ws := kernelWrites sampleSpec (fused sampleSpec wiringMath) [lane]
    let c : Command := ⟨ticket,owner,7⟩
    let s : Boundary := ⟨none,owner,true,fun _ => 99,0,0⟩
    submit samplePlan samplePlan receipt (lower sampleSpec 4) [lane] frozen ticket owner 7 = some c ∧
    let after := callback (launch s c) ticket 7 ws true true
    after.adoptions = 1 ∧ after.releases = 1 ∧ after.published 18 = 5 ∧ after.published 20 = 99 := by
  constructor
  · rfl
  · decide

theorem legalityControls :
    let g := lower sampleSpec 4
    let lease := addresses sampleSpec [lane]
    admit samplePlan samplePlan g [lane] lease = true ∧
    admit samplePlan samplePlan {g with graphRev := 5} [lane] lease = false ∧
    admit samplePlan samplePlan {g with keySource := .rawK} [lane] lease = false ∧
    admit samplePlan samplePlan {g with usesOriginalV := false} [lane] lease = false ∧
    admit samplePlan samplePlan {g with hiddenUses := [12]} [lane] lease = false ∧
    admit samplePlan samplePlan {g with effectGap := [6]} [lane] lease = false ∧
    admit samplePlan samplePlan {g with useEffectFactsComplete := false} [lane] lease = false ∧
    admit samplePlan {samplePlan with target := ⟨2,6,32,7⟩} g [lane] lease = false ∧
    admit samplePlan samplePlan g [lane,lane] lease = false ∧
    admit samplePlan samplePlan g [lane] [0,1,8,9] = false := by decide

end Kontinuum.RopeScatter

#print axioms Kontinuum.RopeScatter.submit_to_callback

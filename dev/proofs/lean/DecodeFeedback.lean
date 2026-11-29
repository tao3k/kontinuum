-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import PromptAdmission
import TokenPieceMask
import StructuredStreamRenewal

namespace Kontinuum.DecodeFeedback
open EngineRefinement PromptAdmission TokenPieceMask StructuredBatch.Greedy

variable {W O E R N Node C P : Type}

/-- The source operator rules and chosen regions for one input position.
    Operand binding puts the pending ID at this position in each representation. -/
structure Body (Node : Type) (db : Registry W O E R N) [DecidableEq O] (b : Binding) where
  adapter : SourceAdapter Node db
  nodes : Nat → Nat → List Node
  route : Nat → Nat → TokenRoute db b
  expanded : ∀ pos id, adapter.normalize b (nodes pos id) = some (route pos id).schedule
  refArg : Nat → R → Nat → R
  nativeArg : Nat → N → Nat → N
  operand : ∀ w pos r n id, db.loaded b w → db.related b w r n →
    db.related b w (refArg pos r id) (nativeArg pos n id)

variable {db : Registry W O E R N} [DecidableEq O] {b : Binding}

def Body.source (body : Body Node db b) (w : W) (pos : Nat) (r : R) (id : Nat) :=
  (body.nodes pos id).foldl (body.adapter.evaluate b w) (body.refArg pos r id)

def Body.execute (body : Body Node db b) (w : W) (pos : Nat) (n : N) (id : Nat) :=
  (body.route pos id).plan.regions.foldl (fun s region => db.execute b w s region.entry) (body.nativeArg pos n id)

theorem Body.refines (body : Body Node db b) (w : W) (loaded : db.loaded b w)
    (pos id : Nat) (r : R) (n : N) (start : db.related b w r n) :
    db.related b w (body.source w pos r id) (body.execute w pos n id) := by
  unfold Body.source
  rw [body.adapter.normalize_preserves b _ _ (body.expanded pos id) w _ loaded]
  exact (accepted_plan_refines db ⟨b,(body.route pos id).schedule⟩ _ _ (body.route pos id).admitted
    w loaded _ _ (body.operand w pos r n id loaded start)).2

/-- A fresh one-shot wait also binds the grammar/facts image and selector
    chosen for this branch. A carrier or a physical row number cannot name it. -/
structure Wait where
  branch : Nat
  incarnation : Nat
  attempt : Nat
  cut : Nat
  waitId : Nat
  policySnapshot : Nat
  deriving DecidableEq

structure Owner where
  model : Binding
  wait : Wait
  parentRoot : Nat
  position : Nat
  pending : Nat
  deriving DecidableEq

/-- childLease denotes the exact version of all state components written
    for this input. An in-place entry needs an equivalent recovery law. -/
structure Origin where
  ticket : RopeScatter.Ticket
  ordinal : Nat
  owner : Owner
  childLease : Nat
  deriving DecidableEq

structure Lane (State : Type) where
  head : FrozenRow Owner
  childLease : Nat
  child : State

def Lane.origin (r : Lane N) (ticket : RopeScatter.Ticket) (i : Nat) : Origin :=
  ⟨ticket,i,r.head.key,r.childLease⟩

/-- The retirement owner supplies the original table and authentic successful
    state receipts. A receipt identifies a retained child through its last read.
    The actor compares the current wait again before installing the pair. -/
def retain (table : List (Lane N)) (ticket notice : RopeScatter.Ticket) (i : Nat)
    (tokens : List (Option Nat)) (states : List (Origin × N)) (current : Owner)
    (retiredOK livePermit : Bool) : Option (Nat × N) := do
  guard (notice = ticket ∧ retiredOK = true ∧ livePermit = true ∧ states.length = table.length)
  let row ← table[i]?
  guard (row.head.key = current)
  let (_,id) ← retainAt (table.map Lane.head) tokens i
  let (tag,child) ← states[i]?
  guard (tag = row.origin ticket i)
  return (id,child)

/-- Frozen row order drives both projections, even when peers vary at each
    submission. The token names the next input. The child contains the state
    after consuming the previous input. -/
theorem original_pair (table : List (Lane N)) (ticket : RopeScatter.Ticket) (i : Nat)
    (row : Lane N) (placed : table[i]? = some row) :
    retain table ticket ticket i (table.map (fun r => r.head.deviceToken))
      (table.mapIdx (fun j r => (r.origin ticket j,r.child))) row.head.key true true =
      row.head.referenceToken.map (fun id => (id,row.child)) := by
  have token := physical_row_refines (table.map Lane.head) i row.head (by simp [placed])
  simp only [List.map_map] at token
  unfold retain
  simp [placed,List.getElem?_mapIdx,token,guard,Function.comp_def] at *
  cases h : row.head.referenceToken <;> simp [h] at *

theorem foreign_child (table : List (Lane N)) (ticket : RopeScatter.Ticket) (i : Nat)
    (row : Lane N) (placed : table[i]? = some row) (tokens : List (Option Nat))
    (states : List (Origin × N)) (tag : Origin) (child : N) (atState : states[i]? = some (tag,child))
    (wrong : tag ≠ row.origin ticket i) (owner : Owner) (ok live : Bool) :
    retain table ticket ticket i tokens states owner ok live = none := by
  unfold retain
  by_cases ready : ok = true ∧ live = true ∧ states.length = table.length <;>
    by_cases current : row.head.key = owner <;>
    cases tok : retainAt (table.map Lane.head) tokens i <;>
    simp [guard,placed,atState,wrong,ready,current]

/-- A load can share all operator proofs with its predecessor and still have
    no ownership of its outstanding result, for every token and state vector. -/
theorem other_load (table : List (Lane N)) (ticket notice : RopeScatter.Ticket) (i : Nat)
    (row : Lane N) (placed : table[i]? = some row) (tokens : List (Option Nat))
    (states : List (Origin × N)) (current : Owner) (changed : row.head.key.model ≠ current.model)
    (ok live : Bool) : retain table ticket notice i tokens states current ok live = none := by
  have stale : row.head.key ≠ current := fun eq => changed (congrArg Owner.model eq)
  by_cases ready : notice = ticket ∧ ok = true ∧ live = true ∧ states.length = table.length <;>
    simp [retain,guard,ready,placed,stale]

structure Control (Cursor : Type) where
  position : Nat
  pending : Nat
  parser : Cursor
  ids : List Nat
  staged : List UInt8
  cuts : List (List UInt8)
  deriving DecidableEq

structure Resident (State : Type) where
  generation : Nat
  image : State

def Wait.bind (k : Wait) (b : Binding) (h : Control C) (root : Nat) : Owner :=
  ⟨b,k,root,h.position,h.pending⟩

structure Policy (Parser Cursor : Type) where
  rows : Nat
  snapshot : Cursor → Snapshot Parser Cursor
  permitsCut : Cursor → Bool

def Policy.review (p : Policy P C) (h : Control C) (id : Nat) : Option (Control C) := do
  let s := p.snapshot h.parser
  let next ← successor s id
  let piece ← s.bytes id
  let bytes := h.staged ++ piece
  let cut := p.permitsCut next
  return ⟨h.position+1,id,next,h.ids++[id],if cut then [] else bytes,
    if cut then h.cuts++[bytes] else h.cuts⟩

def Policy.choose (p : Policy P C) (c : C) (rank : Nat → Nat) :=
  selected p.rows (laneMax p.rows (fun id => (successor (p.snapshot c) id).isSome) rank (List.range p.rows))

inductive Stop | limit | noCandidate | rejected deriving DecidableEq

/-- Each side uses its own returned ID and child for its next request.
    A refused step cannot install a candidate child or authorize a new cut. -/
def decode (p : Policy P C) (fetch : Control C → S → Option (Nat × S)) :
    Nat → Control C → S → Control C × S × Stop
  | 0,h,s => (h,s,.limit)
  | count+1,h,s =>
    match fetch h s with
    | none => (h,s,.noCandidate)
    | some (id,child) =>
      match p.review h id with
      | none => (h,s,.rejected)
      | some next => decode p fetch count next child

structure Pack (N : Type) where
  before : List (Lane N)
  afterRows : List (Lane N)
  ticket : RopeScatter.Ticket
  childLease : Nat

/-- Geometry of the mask workers and device reduction for this actual row. -/
structure Layout (rows : Nat) where
  width : Nat
  workers : Nat
  room : rows ≤ workers*width*64
  positive : 0 < width
  parts : List (List Nat)
  covers : parts.flatten.Perm (List.range rows)

def layoutRow (p : Policy P C) (h : Control C) (owner : Owner) (rank : Nat → Nat) (layout : Layout p.rows) :=
  let s := p.snapshot h.parser
  receipt s (index s p.rows layout.width) (index_covers s p.rows layout.width) owner rank layout.workers
    layout.room layout.positive layout.parts layout.covers

/-- A full-ticket success supplies an authentic root image. The two maps
    model that provider contract at the ABI. Neither result is obtained by
    reading the scheduler's current batch order. -/
def packedFetch (body : Body Node db b) (w : W) (p : Policy P C) (scores : db.Observation → Nat → Nat)
    (wait : Control C → Wait) (place : Control C → N → Pack N) (layout : Control C → Layout p.rows)
    (h : Control C) (n : Resident N) : Option (Nat × Resident N) :=
  let child := body.execute w h.position n.image h.pending
  let rank := scores (db.observeNative b w child)
  let pack := place h n.image
  let owner := (wait h).bind b h n.generation
  let row := Lane.mk (layoutRow p h owner rank (layout h)) pack.childLease child
  let table := pack.before ++ row :: pack.afterRows
  (retain table pack.ticket pack.ticket pack.before.length (table.map (fun r => r.head.deviceToken))
    (table.mapIdx (fun i r => (r.origin pack.ticket i,r.child))) owner true true).map
      (fun pair => (pair.1,⟨pack.childLease,pair.2⟩))

def serialFetch (body : Body Node db b) (w : W) (p : Policy P C) (scores : db.Observation → Nat → Nat)
    (h : Control C) (r : R) :=
  let child := body.source w h.position r h.pending
  (p.choose h.parser (scores (db.observeReference b w child))).map (fun id => (id,child))

def Agrees (rel : R → N → Prop) (ref : Control C × R × Stop) (exe : Control C × N × Stop) : Prop :=
  exe.1 = ref.1 ∧ rel ref.2.1 exe.2.1 ∧ exe.2.2 = ref.2.2

theorem feedback_refines (body : Body Node db b) (w : W) (loaded : db.loaded b w)
    (p : Policy P C) (scores : db.Observation → Nat → Nat)
    (wait : Control C → Wait) (place : Control C → N → Pack N) (layout : Control C → Layout p.rows)
    (fuel : Nat) (h : Control C) (r : R) (n : Resident N) (start : db.related b w r n.image) :
    let ref := decode p (serialFetch body w p scores) fuel h r
    let exe := decode p (packedFetch body w p scores wait place layout) fuel h n
    Agrees (fun ref root => db.related b w ref root.image) ref exe := by
  unfold Agrees
  induction fuel generalizing h r n with
  | zero => exact ⟨rfl,start,rfl⟩
  | succ k ih =>
    let rc := body.source w h.position r h.pending
    let nc := body.execute w h.position n.image h.pending
    have linked : db.related b w rc nc := body.refines w loaded _ _ _ _ start
    have ranks := congrArg scores (db.observeLaw b w rc nc linked)
    let rank := scores (db.observeNative b w nc)
    let pk := place h n.image
    let child : Resident N := ⟨pk.childLease,nc⟩
    let lane := Lane.mk (layoutRow p h ((wait h).bind b h n.generation) rank (layout h)) pk.childLease nc
    have found := original_pair (pk.before ++ lane :: pk.afterRows) pk.ticket pk.before.length lane (by simp)
    have device : packedFetch body w p scores wait place layout h n =
        (p.choose h.parser rank).map (fun id => (id,child)) := by
      have tag := congrArg (Option.map (fun pair : Nat × N =>
        (pair.1,Resident.mk pk.childLease pair.2))) found
      simp only [Option.map_map,Function.comp_def] at tag
      exact tag
    have source : serialFetch body w p scores h r =
        (p.choose h.parser rank).map (fun id => (id,rc)) := by
      unfold serialFetch
      change (p.choose h.parser (scores (db.observeReference b w rc))).map _ = _
      rw [ranks]
    cases chosen : p.choose h.parser rank with
    | none => simp [decode,device,source,chosen,start]
    | some id =>
      cases accept : p.review h id with
      | none => simp [decode,device,source,chosen,accept,start]
      | some next => simpa [decode,device,source,chosen,accept] using ih next rc child linked

def initial (prompt : Prompt) (parser : C) : Control C :=
  ⟨prompt.prefill.length,prompt.last,parser,[],[],[]⟩

/-- Start each evaluator from the observed input bytes. Only the execution
    side skips the certified resident prefix. Both then feed their own outputs. -/
theorem from_prompt (tokenizer : Provider) (j : Job) (s : Head)
    (ok : (adopt tokenizer j s).accepted = true) (body : Body Node db j.model)
    (w : W) (loaded : db.loaded j.model w) (p : Policy P C) (parser : C)
    (scores : db.Observation → Nat → Nat) (wait : Control C → Wait)
    (place : Control C → N → Pack N) (layout : Control C → Layout p.rows) :
    ∃ prompt, (adopt tokenizer j s).head = .ready j prompt ∧
      tokenizer.reference j.model j.policy j.input = some prompt.ids ∧
      ∀ fuel cached todo r n prefillVersion, prompt.prefill = cached ++ todo →
        db.related j.model w (run (body.source w) 0 r cached) n →
        Agrees (fun ref (root : Resident N) => db.related j.model w ref root.image)
          (decode p (serialFetch body w p scores) fuel (initial prompt parser)
            (run (body.source w) 0 r prompt.prefill))
          (decode p (packedFetch body w p scores wait place layout) fuel (initial prompt parser)
            ⟨prefillVersion,run (body.execute w) cached.length n todo⟩) := by
  obtain ⟨prompt,_,current,canonical⟩ := accepted_prompt tokenizer j s ok
  refine ⟨prompt,current,canonical,?_⟩
  intro fuel cached todo r n prefillVersion splitPrefix resident
  apply feedback_refines _ _ loaded
  rw [splitPrefix,run_append,Nat.zero_add]
  exact run_related _ _ _ (fun pos r n id => body.refines w loaded pos id r n)
    todo _ _ _ resident

open StructuredStreamRenewal StructuredBatch.Delivery

/-- The writer for this stream and seal uses its frozen serialized payload.
    Fits is the local service assumption for the same writer. -/
theorem delivered_cut {rel : R → N → Prop} {ref : Control C × R × Stop} {exe : Control C × N × Stop}
    (accepted : Agrees rel ref exe) (k : Nat) (payload : List UInt8) (atCut : exe.1.cuts[k]? = some payload)
    (frame : List UInt8 → List UInt8) (writer : Writer) (frozen : writer.frame = frame payload)
    (budget : WriterBudget) (clock : ActorServiceClock.Clock) (sealed : Nat) (fits : writer.Fits budget) :
    ref.1.cuts[k]? = some payload ∧ ∃ i, writer.firstFlush budget = some i ∧
      writerEnd clock sealed i ≤ sealed + budget.wall clock ∧
      (trace writer.frame writer.bytes i).accepted = frame payload := by
  obtain ⟨i,first,bounded,bytes,_⟩ := writer_deadline writer budget clock sealed fits
  exact ⟨accepted.1 ▸ atCut,i,first,bounded,bytes.trans frozen⟩

#print axioms original_pair
#print axioms other_load
#print axioms feedback_refines
#print axioms from_prompt
#print axioms delivered_cut
end Kontinuum.DecodeFeedback

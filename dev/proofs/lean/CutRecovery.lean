-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import DecodeFeedback

namespace Kontinuum.CutRecovery
open DecodeFeedback StructuredBatch.Delivery

/-- Per-connection history for proof. The running writer needs its single
    retained image and offset. Flushed frames are observable history. -/
structure Wire where
  flushed : List (List UInt8)
  active : Option Bytes

def Wire.frames (w : Wire) :=
  w.flushed ++ w.active.toList.map (fun a => a.accepted ++ a.remaining)

def Wire.sink (w : Wire) :=
  w.flushed.flatten ++ (w.active.map Bytes.accepted).getD []

def Wire.write (w : Wire) (q : Nat) : Wire :=
  {w with active := w.active.map (fun a => offer a q)}

def Wire.flush (w : Wire) : Wire :=
  match w.active with
  | some ⟨bytes,[]⟩ => ⟨w.flushed ++ [bytes],none⟩
  | _ => w

def Wire.seal (w : Wire) (frame : List UInt8) : Wire :=
  {w with active := some ⟨[],frame⟩}

theorem Wire.write_frames (w : Wire) (q : Nat) : (w.write q).frames = w.frames := by
  cases w with | mk done a => cases a <;> simp [write,frames,offer,List.append_assoc]

theorem Wire.write_sink (w : Wire) (q : Nat) :
    (w.write q).sink = w.sink ++ (w.active.map (fun a => a.remaining.take q)).getD [] := by
  cases w with | mk done a => cases a <;> simp [write,sink,offer,List.append_assoc]

theorem Wire.close_range (w : Wire) (a : Bytes) (active : w.active = some a) (offered total : Nat) :
    (∃ hidden, (w.write (min offered hidden)).sink.length = total) ↔
      w.sink.length ≤ total ∧ total ≤ w.sink.length + min offered a.remaining.length := by
  constructor
  · rintro ⟨hidden,eq⟩
    simp [write_sink,active] at eq
    omega
  · rintro ⟨lo,hi⟩
    refine ⟨total-w.sink.length,?_⟩
    simp [write_sink,active]
    omega

theorem Wire.flush_exact (w : Wire) :
    w.flush.frames = w.frames ∧ w.flush.sink = w.sink := by
  cases w with
  | mk done a =>
    cases a with
    | none => exact ⟨rfl,rfl⟩
    | some a => cases a with | mk bytes rest =>
        cases rest <;> simp [flush,frames,sink]

theorem Wire.seal_exact (w : Wire) (frame : List UInt8) (free : w.active = none) :
    (w.seal frame).frames = w.frames ++ [frame] ∧ (w.seal frame).sink = w.sink := by
  simp [Wire.seal,frames,sink,free]

structure Mark (C S : Type) where
  control : Control C
  model : S

structure Branch (C S : Type) where
  saved : Mark C S
  work : Mark C S
  wait : Nat
  closed : Bool
  recovering : Bool
  wire : Wire

def beginAt (m : Mark C S) : Branch C S := ⟨m,m,0,false,false,⟨[],none⟩⟩

/-- Last semantic seal, including the pending token and exact model image.
    Its abstract value requires a retained version or a qualified restore.
    Revoking a wait and returning to this anchor does not rewind the sink. -/
def restore (s : Branch C S) : Branch C S := {s with work := s.saved, wait := s.wait+1, recovering := false}

inductive Event where
  | result (wait : Nat)
  | reject (wait : Nat)
  | restored (wait : Nat) (qualifiedMark : Bool)
  | count (n : Nat)
  | flush
  | close (offered possiblyAccepted : Nat)

abbrev Encode := List UInt8 → List UInt8

/-- One actor turn after an authentic row and worker disposition. Seal only
    at a permitted successor. The single credit excludes another open cut
    until the prior local flush. Close summarizes quiescence of the original
    write; its unknown extra progress is quantified over the remaining suffix. -/
def accept (p : Policy P C) (encode : Encode) (s : Branch C S) (out : Control C × S × Stop) : Branch C S :=
  match out with
  | (h,n,.limit) =>
    let m := Mark.mk h n
    if p.permitsCut h.parser then
      {s with saved := m, work := m, wait := s.wait+1, wire := s.wire.seal (encode (h.cuts.getLast?.getD []))}
    else {s with work := m, wait := s.wait+1}
  | _ => {restore s with closed := true}

def turn (p : Policy P C) (encode : Encode) (fetch : Control C → S → Option (Nat × S))
    (s : Branch C S) (e : Event) : Branch C S :=
  if s.closed then s else
  match e with
  | .count n => {s with wire := s.wire.write n}
  | .flush => {s with wire := s.wire.flush}
  | .close offered n => {restore s with closed := true, wire := s.wire.write (min offered n)}
  | .reject k => if k = s.wait ∧ s.wire.active.isNone ∧ !s.recovering then
      {s with recovering := true, wait := s.wait+1} else s
  | .restored k valid => if k = s.wait ∧ s.recovering ∧ valid then restore s else s
  | .result k => if k = s.wait ∧ s.wire.active.isNone ∧ !s.recovering then
      accept p encode s (decode p fetch 1 s.work.control s.work.model) else s

def Coherent (encode : Encode) (s : Branch C S) : Prop :=
  s.wire.frames = s.saved.control.cuts.map encode ∧ s.work.control.cuts = s.saved.control.cuts ∧
    s.saved.control.staged = []

theorem review_seal (p : Policy P C) (h next : Control C) (id : Nat)
    (ok : p.review h id = some next) :
    if p.permitsCut next.parser then
      ∃ bytes, next.cuts = h.cuts ++ [bytes] ∧ next.staged = []
    else next.cuts = h.cuts := by
  unfold Policy.review at ok
  cases q : TokenPieceMask.successor (p.snapshot h.parser) id <;>
    cases b : (p.snapshot h.parser).bytes id <;> simp [q,b] at ok
  cases ok
  split <;> simp_all

theorem accept_sound (p : Policy P C) (encode : Encode) (s : Branch C S)
    (fetch : Control C → S → Option (Nat × S)) (good : Coherent encode s) (free : s.wire.active = none) :
    let t := accept p encode s (decode p fetch 1 s.work.control s.work.model)
    Coherent encode t ∧ t.wire.sink = s.wire.sink := by
  obtain ⟨frames,cuts,empty⟩ := good
  cases f : fetch s.work.control s.work.model with
  | none => exact (by simp [decode,f,accept,restore,Coherent,frames,empty])
  | some pair =>
    obtain ⟨id,n⟩ := pair
    cases r : p.review s.work.control id with
    | none => simp [decode,f,r,accept,restore,Coherent,frames,empty]
    | some h =>
      have shape := review_seal p s.work.control h id r
      cases cut : p.permitsCut h.parser <;> simp only [cut,Bool.false_eq_true,ite_false,ite_true] at shape
      · simp [decode,f,r,accept,cut,Coherent,frames,shape,cuts,empty]
      · obtain ⟨bytes,more,clear⟩ := shape
        have published := s.wire.seal_exact (encode bytes) free
        simp [decode,f,r,accept,cut,Coherent,more,clear,cuts,← frames,published]

theorem turn_sound (p : Policy P C) (encode : Encode) (fetch : Control C → S → Option (Nat × S))
    (s : Branch C S) (e : Event) (good : Coherent encode s) :
    let t := turn p encode fetch s e
    Coherent encode t ∧ ∃ extra, t.wire.sink = s.wire.sink ++ extra := by
  have same : ∃ extra, s.wire.sink = s.wire.sink ++ extra := ⟨[],by simp⟩
  by_cases closed : s.closed = true
  · simpa [turn,closed] using And.intro good same
  cases e with
  | result k =>
    by_cases gate : k = s.wait ∧ s.wire.active = none ∧ s.recovering = false
    · obtain ⟨coh,bytes⟩ := accept_sound p encode s fetch good gate.2.1
      simp [turn,closed,gate,coh,bytes]
    · simpa [turn,closed,gate] using And.intro good same
  | restored k valid =>
    obtain ⟨frames,cuts,empty⟩ := good
    by_cases gate : k = s.wait ∧ s.recovering = true ∧ valid = true <;>
      simp [turn,closed,gate,Coherent,restore,frames,cuts,empty]
  | reject k =>
    by_cases gate : k = s.wait ∧ s.wire.active = none ∧ s.recovering = false <;>
      simpa [turn,closed,gate,Coherent] using good
  | count n =>
    obtain ⟨frames,cuts,empty⟩ := good
    simp [turn,closed,Coherent,Wire.write_frames,Wire.write_sink,frames,cuts,empty]
  | close offered n =>
    obtain ⟨frames,cuts,empty⟩ := good
    simp [turn,closed,Coherent,restore,Wire.write_frames,Wire.write_sink,frames,empty]
  | flush =>
    obtain ⟨frames,cuts,empty⟩ := good
    simp [turn,closed,Coherent,s.wire.flush_exact.1,s.wire.flush_exact.2,frames,cuts,empty]

theorem history_sound (p : Policy P C) (encode : Encode) (fetch : Control C → S → Option (Nat × S))
    (s : Branch C S) (events : List Event) (good : Coherent encode s) :
    let t := events.foldl (turn p encode fetch) s
    Coherent encode t ∧ ∃ extra, t.wire.sink = s.wire.sink ++ extra := by
  induction events generalizing s with
  | nil => exact ⟨good,[],by simp⟩
  | cons e es ih =>
    obtain ⟨coh,a,ha⟩ := turn_sound p encode fetch s e good
    obtain ⟨last,b,hb⟩ := ih _ coh
    exact ⟨last,a++b,by simpa [ha,List.append_assoc] using hb⟩

/-- The receiver can observe at most these reference bytes. An ambiguous
    close permits even a complete frame without a successful flush receipt. -/
theorem sink_prefix (s : Branch C S) (encode : Encode) (ok : Coherent encode s) :
    ∃ rest, s.wire.sink ++ rest = (s.saved.control.cuts.map encode).flatten := by
  rw [← ok.1]
  cases a : s.wire.active with
  | none => exact ⟨[],by simp [Wire.sink,Wire.frames,a]⟩
  | some bytes => exact ⟨bytes.remaining,by simp [Wire.sink,Wire.frames,a,List.append_assoc]⟩

def Matches (rel : R → N → Prop) (r : Branch C R) (n : Branch C N) : Prop :=
  r.saved.control = n.saved.control ∧ r.work.control = n.work.control ∧
  r.wait = n.wait ∧ r.closed = n.closed ∧ r.recovering = n.recovering ∧ r.wire = n.wire ∧
  rel r.saved.model n.saved.model ∧ rel r.work.model n.work.model

private theorem accept_matches (rel : R → N → Prop) (p : Policy P C) (encode : Encode)
    (r : Branch C R) (n : Branch C N) (aligned : Matches rel r n)
    (a : Control C × R × Stop) (b : Control C × N × Stop) (computed : Agrees rel a b) :
    Matches rel (accept p encode r a) (accept p encode n b) := by
  obtain ⟨ha,ra,sa⟩ := a
  obtain ⟨hb,nb,sb⟩ := b
  obtain ⟨eqH,relates,eqS⟩ := computed
  change hb = ha at eqH
  change sb = sa at eqS
  subst hb
  subst sb
  obtain ⟨anchor,work,wait,closed,recovering,wire,saved,_⟩ := aligned
  cases sa <;> cases cut : p.permitsCut ha.parser <;>
    simp [accept,restore,Matches,cut,anchor,wait,wire,closed,recovering,saved,relates]

theorem history_matches (rel : R → N → Prop) (p : Policy P C) (encode : Encode)
    (rf : Control C → R → Option (Nat × R)) (nf : Control C → N → Option (Nat × N))
    (rowLaw : ∀ h r n, rel r n → Agrees rel (decode p rf 1 h r) (decode p nf 1 h n))
    (s : Branch C R) (t : Branch C N) (aligned : Matches rel s t) (events : List Event) :
    Matches rel (events.foldl (turn p encode rf) s) (events.foldl (turn p encode nf) t) := by
  induction events generalizing s t with
  | nil => exact aligned
  | cons e es ih =>
    apply ih
    obtain ⟨anchor,work,wait,closed,recovering,wire,saved,live⟩ := aligned
    cases e <;> simp only [turn,wait,closed,recovering,wire] <;> split
    all_goals try exact ⟨anchor,work,wait,closed,recovering,wire,saved,live⟩
    case result.isFalse =>
      split
      · apply accept_matches _ _ _ _ _ ⟨anchor,work,wait,closed,recovering,wire,saved,live⟩
        rw [work]
        exact rowLaw _ _ _ live
      · exact ⟨anchor,work,wait,closed,recovering,wire,saved,live⟩
    case reject.isFalse =>
      split <;> simp [Matches,anchor,work,wait,closed,recovering,wire,saved,live]
    case restored.isFalse =>
      split <;> simp [Matches,restore,anchor,work,wait,closed,recovering,wire,saved,live]
    all_goals simp [Matches,restore,anchor,work,wait,closed,wire,saved,live]

open EngineRefinement

/-- A serial source and packed admitted backend see the same external
    events. At any finite cut/IO interleaving their current and saved model
    states correspond and the observed local bytes prefix the serial cuts. -/
theorem packed_history {db : Registry W O E R N} [DecidableEq O] {b : Binding}
    (body : Body Node db b) (w : W) (loaded : db.loaded b w) (p : Policy P C) (encode : Encode)
    (scores : db.Observation → Nat → Nat) (owner : Control C → Wait)
    (place : Control C → N → Pack N) (layout : Control C → Layout p.rows)
    (h : Control C) (empty : h.cuts = []) (clean : h.staged = [])
    (r : R) (n : Resident N) (related : db.related b w r n.image) (events : List Event) :
    let ref := events.foldl (turn p encode (serialFetch body w p scores)) (beginAt ⟨h,r⟩)
    let exe := events.foldl (turn p encode (packedFetch body w p scores owner place layout)) (beginAt ⟨h,n⟩)
    Matches (fun v root => db.related b w v root.image) ref exe ∧
      ∃ rest, exe.wire.sink ++ rest = (ref.saved.control.cuts.map encode).flatten := by
  intro ref exe
  have aligned : Matches (fun v (root : Resident N) => db.related b w v root.image) ref exe :=
    history_matches _ _ _ _ _ (fun c st root => feedback_refines body w loaded p scores owner place layout 1 c st root)
      _ _ ⟨rfl,rfl,rfl,rfl,rfl,rfl,related,related⟩ events
  have init : Coherent encode (beginAt ⟨h,r⟩) := by simp [Coherent,beginAt,Wire.frames,empty,clean]
  obtain ⟨rest,bytes⟩ := sink_prefix ref encode (history_sound _ _ _ _ events init).1
  exact ⟨aligned,rest,aligned.2.2.2.2.2.1 ▸ bytes⟩

/-- A logical anchor already contains the last selected ID. The next body
    consumes that pending operand. The recorded selection becomes pending. -/
structure Driver (S : Type) where
  position : Nat
  pending : Nat
  state : S

def Mark.driver (m : Mark C S) : Driver S := ⟨m.control.position,m.control.pending,m.model⟩

def feed (step : Nat → S → Nat → S) (d : Driver S) (selected : Nat) : Driver S :=
  ⟨d.position+1,selected,step d.position d.state d.pending⟩

def Replayable (step : Nat → S → Nat → S) (anchor m : Mark C S) : Prop :=
  ∃ ids, m.control.ids = anchor.control.ids ++ ids ∧ ids.foldl (feed step) anchor.driver = m.driver

private theorem review_position (p : Policy P C) (h next : Control C) (id : Nat) (ok : p.review h id = some next) :
    next.position = h.position+1 ∧ next.pending = id ∧ next.ids = h.ids ++ [id] := by
  unfold Policy.review at ok
  cases q : TokenPieceMask.successor (p.snapshot h.parser) id <;>
    cases b : (p.snapshot h.parser).bytes id <;> simp [q,b] at ok
  cases ok
  exact ⟨rfl,rfl,rfl⟩

private theorem accept_replay (step : Nat → S → Nat → S) (p : Policy P C) (encode : Encode)
    (fetch : Control C → S → Option (Nat × S))
    (law : ∀ h v id child, fetch h v = some (id,child) → child = step h.position v h.pending)
    (anchor : Mark C S) (s : Branch C S) (saved : Replayable step anchor s.saved)
    (live : Replayable step anchor s.work) :
    let t := accept p encode s (decode p fetch 1 s.work.control s.work.model)
    Replayable step anchor t.saved ∧ Replayable step anchor t.work := by
  cases f : fetch s.work.control s.work.model with
  | none => simpa [decode,f,accept,restore] using saved
  | some pair =>
    obtain ⟨id,n⟩ := pair
    cases r : p.review s.work.control id with
    | none => simpa [decode,f,r,accept,restore] using saved
    | some h =>
      obtain ⟨position,pending,selected⟩ := review_position p s.work.control h id r
      obtain ⟨ids,log,replay⟩ := live
      have nextMark : Replayable step anchor ⟨h,n⟩ := by
        refine ⟨ids++[id],by simp [selected,log],?_⟩
        rw [List.foldl_append,replay]
        simp [feed,Mark.driver,position,pending,law _ _ _ _ f]
      cases cut : p.permitsCut h.parser <;> simp [decode,f,r,accept,cut,saved,nextMark]

theorem replay_history (step : Nat → S → Nat → S) (p : Policy P C) (encode : Encode)
    (fetch : Control C → S → Option (Nat × S))
    (law : ∀ h v id child, fetch h v = some (id,child) → child = step h.position v h.pending)
    (anchor : Mark C S) (s : Branch C S) (saved : Replayable step anchor s.saved)
    (live : Replayable step anchor s.work) (events : List Event) :
    let t := events.foldl (turn p encode fetch) s
    Replayable step anchor t.saved ∧ Replayable step anchor t.work := by
  induction events generalizing s with
  | nil => exact ⟨saved,live⟩
  | cons e es ih =>
    suffices afterTurn :
        let t := turn p encode fetch s e
        Replayable step anchor t.saved ∧ Replayable step anchor t.work from ih _ afterTurn.1 afterTurn.2
    by_cases closed : s.closed = true
    · simpa [turn,closed] using And.intro saved live
    cases e <;> simp [turn,closed,restore,saved,live] <;> split
    all_goals first | exact accept_replay step p encode fetch law anchor s saved live | simp [saved,live]

private theorem replay_refines {db : Registry W O E R N} [DecidableEq O] {b : Binding}
    (body : Body Node db b) (w : W) (loaded : db.loaded b w) (ids : List Nat)
    (pos pending : Nat) (r : R) (n : N) (input : db.related b w r n) :
    let x := ids.foldl (feed (body.source w)) ⟨pos,pending,r⟩
    let y := ids.foldl (feed (body.execute w)) ⟨pos,pending,n⟩
    x.position = y.position ∧ x.pending = y.pending ∧ db.related b w x.state y.state := by
  induction ids generalizing pos pending r n with
  | nil => exact ⟨rfl,rfl,input⟩
  | cons id tail ih => exact ih _ _ _ _ (body.refines w loaded _ _ _ _ input)

/-- Reconstruct the latest actual semantic seal from a qualified earlier
    model anchor and the selected ID log. No staged candidate, wire prefix
    or newly sampled decision participates in this computation. -/
theorem rebuild_seal {db : Registry W O E R N} [DecidableEq O] {b : Binding}
    (body : Body Node db b) (w : W) (loaded : db.loaded b w) (p : Policy P C) (encode : Encode)
    (scores : db.Observation → Nat → Nat) (anchor : Mark C R) (resident : N)
    (input : db.related b w anchor.model resident) (events : List Event) :
    let saved := (events.foldl (turn p encode (serialFetch body w p scores)) (beginAt anchor)).saved
    let ids := saved.control.ids.drop anchor.control.ids.length
    let rebuilt := ids.foldl (feed (body.execute w)) ⟨anchor.control.position,anchor.control.pending,resident⟩
    saved.control.ids = anchor.control.ids ++ ids ∧ rebuilt.position = saved.control.position ∧
      rebuilt.pending = saved.control.pending ∧ db.related b w saved.model rebuilt.state := by
  intro saved
  have single : ∀ h v id child, serialFetch body w p scores h v = some (id,child) →
        child = body.source w h.position v h.pending := by
    intro h v id child result
    cases chosen : p.choose h.parser (scores (db.observeReference b w (body.source w h.position v h.pending))) <;>
      simp [serialFetch,chosen] at result
    exact result.2.symm
  have start : Replayable (body.source w) anchor anchor := ⟨[],by simp,rfl⟩
  obtain ⟨ids,log,actual⟩ := (replay_history _ p encode _ single anchor (beginAt anchor) start start events).1
  have eqs := replay_refines body w loaded ids anchor.control.position anchor.control.pending anchor.model resident input
  change ids.foldl _ anchor.driver = saved.driver at actual
  change (ids.foldl _ anchor.driver).position = _ ∧ (ids.foldl _ anchor.driver).pending = _ ∧
    db.related b w (ids.foldl _ anchor.driver).state _ at eqs
  rw [actual] at eqs
  have suffix : saved.control.ids.drop anchor.control.ids.length = ids := by rw [log]; simp
  dsimp only
  rw [suffix]
  exact ⟨log,eqs.1.symm,eqs.2.1.symm,eqs.2.2⟩

open PromptAdmission

/-- From the bytes of the accepted invocation, prefill either the complete
    canonical prefix or its remaining suffix after a certified cache hit.
    Decode, recovery and IO then share the same externally supplied events. -/
theorem request_history {db : Registry W O E R N} [DecidableEq O]
    (tokenizer : Provider) (job : Job) (head : Head) (ok : (adopt tokenizer job head).accepted = true)
    (body : Body Node db job.model) (w : W) (loaded : db.loaded job.model w)
    (p : Policy P C) (parser : C) (encode : Encode) (scores : db.Observation → Nat → Nat)
    (owner : Control C → Wait) (place : Control C → N → Pack N) (layout : Control C → Layout p.rows) :
    ∃ prompt, (adopt tokenizer job head).head = .ready job prompt ∧
      tokenizer.reference job.model job.policy job.input = some prompt.ids ∧
      ∀ cached todo r n root (events : List Event), prompt.prefill = cached ++ todo →
        db.related job.model w (run (body.source w) 0 r cached) n →
        let h := initial prompt parser
        let ref := events.foldl (turn p encode (serialFetch body w p scores))
          (beginAt ⟨h,run (body.source w) 0 r prompt.prefill⟩)
        let exe := events.foldl (turn p encode (packedFetch body w p scores owner place layout))
          (beginAt ⟨h,⟨root,run (body.execute w) cached.length n todo⟩⟩)
        Matches (fun v img => db.related job.model w v img.image) ref exe ∧
          ∃ rest, exe.wire.sink ++ rest = (ref.saved.control.cuts.map encode).flatten := by
  obtain ⟨prompt,_,current,canonical⟩ := accepted_prompt tokenizer job head ok
  refine ⟨prompt,current,canonical,?_⟩
  intro cached todo r n root events splitPrompt resident
  apply packed_history body w loaded p encode scores owner place layout (initial prompt parser) rfl rfl
  rw [splitPrompt,run_append,Nat.zero_add]
  exact run_related _ _ _ (fun pos a v id => body.refines w loaded pos id a v) todo _ _ _ resident

#print axioms packed_history
#print axioms history_sound
#print axioms rebuild_seal
#print axioms request_history

theorem recovery_races (p : Policy P C) (encode : Encode) (fetch : Control C → S → Option (Nat × S))
    (s : Branch C S) (live : s.closed = false) (ready : s.recovering = false) (free : s.wire.active = none) :
    let step := turn p encode fetch
    let pending := step s (.reject s.wait)
    let resumed := step pending (.restored pending.wait true)
    let closed := step pending (.close 0 0)
    pending.wait = s.wait+1 ∧ step pending (.result pending.wait) = pending ∧
      step pending (.restored s.wait true) = pending ∧ step pending (.restored pending.wait false) = pending ∧
      resumed.work = s.saved ∧ resumed.wire = s.wire ∧ step resumed (.restored pending.wait true) = resumed ∧
      step closed (.restored pending.wait true) = closed := by
  simp [turn,restore,live,ready,free]

#print axioms recovery_races

end Kontinuum.CutRecovery

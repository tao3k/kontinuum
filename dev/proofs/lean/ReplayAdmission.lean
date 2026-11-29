-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CutRecovery

namespace Kontinuum.ReplayAdmission
open ActorServiceClock MaskWorkerCrew StructuredStreamRenewal
open LineageAttention.Admission (Route Gates finish finish_bounds)

/-- A already owns one submit-ready slot. Describe the *other* slot at the
    reservation instant. A parked CPU writer may hold it outside the FIFO. -/
inductive OtherSlot
  | host (available : Option Nat)
  | older (command : Prior)

structure Before where
  other : Option Nat
  device : Nat
  head : Nat

def before (reap : Nat → Nat → Nat) (grant : Nat) : OtherSlot → Before
  | .host t => ⟨t,grant,grant⟩
  | .older p =>
    let board := frontierUsing reap grant (.one p)
    ⟨some board.olderRetired,board.deviceFree,board.olderRetired⟩

/-- Delay through A's packing/submission and release of the submit turn.
    GPU service runs after all older device work. Callback delay runs from
    A's GPU completion to durable notice, even if its branch has cancelled. -/
structure Command where
  handoff : Nat
  gpu : Nat
  notice : Nat

def slotTime (other : Option Nat) (retired : Nat) := other.elim retired (min retired)

def afterReplay (reap : Nat → Nat → Nat) (grant : Nat) (q : Before) (a : Command) : Frontier :=
  let submit := grant+a.handoff
  let device := max submit q.device+a.gpu
  let retired := reap (device+a.notice) q.head
  ⟨max submit (slotTime q.other retired),device,retired⟩

def Command.Within (a b : Command) := a.handoff ≤ b.handoff ∧ a.gpu ≤ b.gpu ∧ a.notice ≤ b.notice

def OtherSlot.Within : OtherSlot → OtherSlot → Prop
  | .host a,.host b => ∀ t, b = some t → ∃ u ≤ t, a = some u
  | .older a,.older b => a.Within b
  | _,_ => False

private theorem slot_mono {a b : Option Nat} {x y : Nat}
    (known : ∀ t, b = some t → ∃ u ≤ t, a = some u) (time : x ≤ y) :
    slotTime a x ≤ slotTime b y := by
  cases b with
  | none => cases a <;> simp [slotTime] <;> omega
  | some t =>
    obtain ⟨u,hu,rfl⟩ := known t rfl
    simp [slotTime]; omega

/-- Construct the B frontier from A's actual place in the two-slot FIFO.
    The future actor calendar needs only its qualified inter-turn bound. -/
theorem frontier_bound (c : Clock) (grant : Nat) (a b : Command) (cmd : a.Within b)
    (actual limit : OtherSlot) (covers : actual.Within limit) :
    let live := before (retireAt c) grant actual
    let cap := before (retirementLimit c.gap) grant limit
    (afterReplay (retireAt c) grant live a).Within (afterReplay (retirementLimit c.gap) grant cap b) := by
  intro live cap
  have bounds : live.device ≤ cap.device ∧ live.head ≤ cap.head ∧
      ∀ t, cap.other = some t → ∃ u ≤ t, live.other = some u := by
    cases actual <;> cases limit <;> simp_all [OtherSlot.Within,before,frontierUsing,live,cap]
    case older.older p q =>
      obtain ⟨gpu,notice⟩ := covers
      have cb := callback_budget c (grant+p.gpu+p.notice) (Nat.le_refl grant)
      unfold retirementLimit at *
      omega
  obtain ⟨dev,head,other⟩ := bounds
  obtain ⟨submit,gpu,notice⟩ := cmd
  have callback : max (grant+a.handoff) live.device+a.gpu+a.notice ≤
      max (grant+b.handoff) cap.device+b.gpu+b.notice := by omega
  have time := callback_budget c (max (grant+a.handoff) live.device+a.gpu+a.notice) head
  have retired : retireAt c (max (grant+a.handoff) live.device+a.gpu+a.notice) live.head ≤
      retirementLimit c.gap (max (grant+b.handoff) cap.device+b.gpu+b.notice) cap.head := by
    unfold retirementLimit at *; omega
  have slot := slot_mono other retired
  dsimp only [afterReplay,Frontier.Within]
  exact ⟨by omega,by omega,retired⟩

/-- Invert the existing adoption envelope for the GPU time left for A.
    A late independent slot means B must be able to *reuse A's slot* before
    packing itself. Option distinguishes an unfundable zero from zero slack. -/
def gpuRoom (gap grant wake deadline lag : Nat) (r : Route) (q : Before) (handoff notice : Nat) : Option Nat :=
  let start := max (grant+handoff) q.device
  let throughSlot := lag+r.pack+r.device+r.adopt
  let tail := if q.other.any (fun t => decide (t+throughSlot ≤ deadline)) then r.adopt else throughSlot
  let deviceBase := start+r.device+r.adopt
  let fenceBase := start+notice+18*gap+tail
  if wake+throughSlot ≤ deadline ∧ grant+handoff+throughSlot ≤ deadline ∧
      q.head+9*gap+tail ≤ deadline ∧ deviceBase ≤ deadline ∧ fenceBase ≤ deadline then
    some (min (deadline-deviceBase) (deadline-fenceBase))
  else none

theorem room_exact (gap grant wake deadline lag : Nat) (r : Route) (q : Before) (a : Command) :
    let board := afterReplay (retirementLimit gap) grant q a
    finish ⟨lag,board.slotFree,board.deviceFree,board.olderRetired⟩ r wake ≤ deadline ↔
      ∃ cap, gpuRoom gap grant wake deadline lag r q a.handoff a.notice = some cap ∧ a.gpu ≤ cap := by
  dsimp only
  rw [finish_bounds]
  cases q with | mk other dev prev =>
    cases other <;> simp [gpuRoom,afterReplay,slotTime,retirementLimit]
    all_goals repeat' split
    all_goals simp_all [and_assoc] <;> omega

structure Shape where
  count : Nat
  crew : Nat
  command : Command

/-- The catalogue is already filtered for the exact load, anchor, cursor,
    input suffix and backend shape. The coalescer owns one ready replay slot,
    the next B submission and both private state/result grants. -/
def peerWindow (w : Window) (other : OtherSlot) (s : Shape) : Window :=
  let q := before (retirementLimit w.clock.gap) w.grant other
  let board := afterReplay (retirementLimit w.clock.gap) w.grant q s.command
  {w with charged := w.charged+s.crew, gpu := board.deviceFree, older := board.olderRetired, slot := some board.slotFree}

def viable (w : Window) (other : OtherSlot) (dispatch : Nat → Nat) (jobs : Nat → List Nat)
    (left : Nat) (s : Shape) :=
  decide (0 < s.count ∧ s.count ≤ left) && (selectHelpers (peerWindow w other s) dispatch jobs).isSome

/-- Keep an actual qualified entry, including its own costs. Fusion costs
    need not be monotone in prefix length. An empty choice releases B to its
    ordinary singleton admission. -/
def longest (ok : Shape → Bool) : List Shape → Option Shape
  | [] => none
  | a::xs =>
    let old := longest ok xs
    if ok a && old.all (fun p => decide (p.count ≤ a.count)) then some a else old

theorem longest_spec (ok : Shape → Bool) (xs : List Shape) :
    match longest ok xs with
    | none => ∀ s ∈ xs, ok s = false
    | some p => p ∈ xs ∧ ok p = true ∧ ∀ s ∈ xs, ok s = true → s.count ≤ p.count := by
  induction xs with
  | nil => simp [longest]
  | cons a xs ih =>
    cases eq : longest ok xs with
    | none => cases h : ok a <;> simp_all [longest]
    | some p =>
      cases h : ok a <;> by_cases size : p.count ≤ a.count <;> simp_all [longest]
      all_goals grind

/-- Reuse B's complete worker, device and actor deadline proof. Both device
    finish and FIFO release are derived; neither is a free post-replay input. -/
theorem admitted_row (w : Window) (other actual : OtherSlot) (s : Shape) (cmd : Command)
    (covered : actual.Within other) (cost : cmd.Within s.command)
    (dispatch : Nat → Nat) (jobs : Nat → List Nat) (h : Nat)
    (picked : selectHelpers (peerWindow w other s) dispatch jobs = some h)
    (lanes : Times h) (supply : Within lanes (uniform (dispatch (h+1)) h)) (times : List Nat)
    (limits : CostsFit times (jobs (h+1))) (last joined drain : Nat)
    (published : ∃ e ∈ shardEnds lanes times, last ≤ w.grant+e) (join : joined ≤ last+drain)
    (base : Costs) (work : base.Within w.service)
    (exit : ∀ cap, w.charged+s.crew+(h+1) = 7 → w.joinDelay = some cap → joined ≤ last+cap) :
    let board := afterReplay (retireAt w.clock) w.grant (before (retireAt w.clock) w.grant actual) cmd
    let wake := doneBy w.clock (last+w.visibility) .scan
    let retired := rowRetiredAt w.clock board base wake
    ∃ d, reviewWait (w.charged+s.crew) (h+1) retired (some joined) = some d ∧
      (RowEnd.mk (sealedAt w.clock board {base with workerCredit := base.workerCredit+d} wake) joined).Within
        w.grant (w.deadline-w.grant) (lastTime (schedule (uniform (dispatch (h+1)) h) (jobs (h+1)))+drain) := by
  exact selected_row (peerWindow w other s) dispatch jobs picked lanes supply times limits last joined drain _
    published join rfl _ base (frontier_bound _ _ _ _ cost _ _ covered) work exit

open CutRecovery (Driver feed)

structure Cursor (S : Type) where
  driver : Driver S
  remaining : List Nat

def Cursor.target (s : Cursor S) (body : Nat → S → Nat → S) :=
  s.remaining.foldl (feed body) s.driver

/-- Transfer at original successful FIFO retirement. Only the private
    replay cursor advances; the actor installs the complete seal separately. -/
def Cursor.retired (s : Cursor S) (body : Nat → S → Nat → S) (count : Nat) : Cursor S :=
  ⟨(s.remaining.take count).foldl (feed body) s.driver,s.remaining.drop count⟩

theorem retire_preserves_target (s : Cursor S) (body : Nat → S → Nat → S) (count : Nat) :
    (s.retired body count).target body = s.target body := by
  simp only [Cursor.retired,Cursor.target,← List.foldl_append,List.take_append_drop]

/-- Successful transfers in chronological order. A grant with no progress
    contributes zero. The resource scheduler only sees sizes and costs. -/
def transfers (body : Nat → S → Nat → S) (s : Cursor S) (counts : List Nat) :=
  counts.foldl (fun c n => c.retired body n) s

theorem transfer_extent (body : Nat → S → Nat → S) (counts : List Nat) (s : Cursor S) :
    let t := transfers body s counts
    t.target body = s.target body ∧ t.remaining.length = s.remaining.length-counts.sum := by
  induction counts generalizing s with
  | nil => exact ⟨rfl,by simp [transfers]⟩
  | cons n ns ih =>
    obtain ⟨same,extent⟩ := ih (s.retired body n)
    refine ⟨same.trans (retire_preserves_target ..),?_⟩
    simpa [Cursor.retired,transfers,List.foldl_cons,Nat.sub_sub] using extent

open EngineRefinement DecodeFeedback CutRecovery

/-- Any qualified graph, weight image, state relation and legal segmentation
    of the original seal's selected-ID suffix. Each physical replay is assumed
    to implement the admitted body for its exact inputs. -/
theorem transferred_seal {db : Registry W O E R N} [DecidableEq O] {b : Binding}
    (body : Body Node db b) (w : W) (loaded : db.loaded b w) (p : Policy P C) (encode : Encode)
    (scores : db.Observation → Nat → Nat) (anchor : Mark C R) (resident : N)
    (input : db.related b w anchor.model resident) (events : List Event) (counts : List Nat) :
    let saved := (events.foldl (turn p encode (serialFetch body w p scores)) (beginAt anchor)).saved
    let ids := saved.control.ids.drop anchor.control.ids.length
    let start : Cursor N := ⟨⟨anchor.control.position,anchor.control.pending,resident⟩,ids⟩
    let t := transfers (body.execute w) start counts
    (t.remaining = [] ∧ t.driver.position = saved.control.position ∧
      t.driver.pending = saved.control.pending ∧ db.related b w saved.model t.driver.state) ↔
      ids.length ≤ counts.sum := by
  intro saved ids start t
  obtain ⟨same,extent⟩ := transfer_extent (body.execute w) counts start
  change t.target _ = start.target _ at same
  change t.remaining.length = ids.length-counts.sum at extent
  constructor
  · rintro ⟨done,_⟩
    rw [done] at extent
    simp at extent
    omega
  · intro enough
    have done : t.remaining = [] := List.length_eq_zero_iff.mp (extent.trans (Nat.sub_eq_zero_of_le enough))
    have eqDriver : t.driver = start.target (body.execute w) := by simpa [Cursor.target,done] using same
    obtain ⟨_,pos,pending,related⟩ := rebuild_seal body w loaded p encode scores anchor resident input events
    rw [eqDriver]
    exact ⟨done,pos,pending,related⟩

namespace TwoSlots
open DirectMaskReservation

def peerCost : Costs := {bCost with pack := 4}
def window (g : Nat) : Window := ⟨unit,3,g,g+89,g,g,some g,some 3,0,peerCost⟩
def chunk (n : Nat) : Shape := ⟨n,2,⟨2,3+3*n,4⟩⟩
def dispatch (_ : Nat) := 0
def jobs (_ : Nat) := [5,5,5]
def other (g : Nat) : OtherSlot := .host (some g)

theorem available_gpu (g : Nat) :
    gpuRoom 1 g (g+19) (g+89) 8 (route unit peerCost)
      (before (retirementLimit 1) g (other g)) 2 4 = some 9 := by
  simp [gpuRoom,before,other,route,unit,ActorServiceClock.uniform,peerCost,bCost]

private theorem picks (g n : Nat) (small : n ≤ 2) :
    selectHelpers (peerWindow (window g) (other g) (chunk n)) dispatch jobs = some 1 := by
  apply (selected_crew ..).2
  refine ⟨by decide,?_,?_⟩
  · simp [eligible,peerWindow,window,other,chunk,before,afterReplay,slotTime,retirementLimit,
      reviewWait,dispatch,jobs,choose,firstSlot,ceiling,LineageAttention.Admission.finish,gates,route,
      maskReady,staged,peerCost,bCost,unit,ActorServiceClock.uniform,schedule,MaskWorkerCrew.uniform,
      claim,insertTime,lastTime]
    omega
  · intro i hi
    have zero : i = 0 := by omega
    subst i
    simp [eligible,peerWindow,window,other,chunk,before,afterReplay,slotTime,retirementLimit,
      reviewWait,dispatch,jobs,choose,firstSlot,ceiling,LineageAttention.Admission.finish,gates,route,
      maskReady,staged,peerCost,bCost,unit,ActorServiceClock.uniform,schedule,MaskWorkerCrew.uniform,claim,lastTime]
    omega

def pick (g left : Nat) := longest (viable (window g) (other g) dispatch jobs left) [chunk 1,chunk 2]

theorem chosen (g left : Nat) : (pick g left).elim 0 Shape.count = min left 2 := by
  unfold pick
  simp only [longest,viable,picks g 1 (by decide),picks g 2 (by decide)]
  cases left with
  | zero => rfl
  | succ n => cases n <;> simp [chunk]

def grants (body : Nat → S → Nat → S) (atGrant : Nat → Nat) (s : Cursor S) : Nat → Cursor S
  | 0 => s
  | k+1 =>
    let previous := grants body atGrant s k
    previous.retired body ((pick (atGrant k) previous.remaining.length).elim 0 Shape.count)

/-- For any logged ID sequence and any absolute grant times in this
    profile, the exact number of remaining IDs follows from the offers. -/
theorem recovery_progress (body : Nat → S → Nat → S) (atGrant : Nat → Nat) (s : Cursor S) (k : Nat) :
    let t := grants body atGrant s k
    t.target body = s.target body ∧ t.remaining.length = s.remaining.length-2*k := by
  induction k with
  | zero => exact ⟨rfl,by simp [grants]⟩
  | succ k ih =>
    constructor
    · exact (retire_preserves_target ..).trans ih.1
    · simp only [grants,Cursor.retired,List.length_drop,chosen,ih.2,Nat.mul_succ]
      omega

theorem complete_iff (body : Nat → S → Nat → S) (atGrant : Nat → Nat) (s : Cursor S) (k : Nat) :
    let t := grants body atGrant s k
    (t.remaining = [] ∧ t.driver = s.target body) ↔ s.remaining.length ≤ 2*k := by
  intro t
  have prop := recovery_progress body atGrant s k
  change t.target body = s.target body ∧ t.remaining.length = _ at prop
  constructor
  · rintro ⟨done,_⟩
    rw [done] at prop; simp at prop; omega
  · intro enough
    have done : t.remaining = [] := List.length_eq_zero_iff.mp (prop.2.trans (Nat.sub_eq_zero_of_le enough))
    exact ⟨done,by simpa [Cursor.target,done] using prop.1⟩

def board (g n : Nat) := afterReplay (retireAt unit) g (before (retireAt unit) g (other g)) (chunk n).command
def rowEnd (g n : Nat) : RowEnd := ⟨sealedAt unit (board g n) peerCost (doneBy unit (g+10) .scan),g+13⟩

theorem protected_row (g n : Nat) (small : n ≤ 2) :
    (rowEnd g n).Within g 89 13 ∧ (board g n).olderRetired < (rowEnd g n).adopted := by
  let lanes := MaskWorkerCrew.uniform 0 1
  have supply : Within lanes lanes := .more (by decide) (.one (by decide))
  have budget : CostsFit (jobs 2) (jobs 2) := .cons (by decide) (.cons (by decide) (.cons (by decide) .nil))
  have publish : ∃ e ∈ shardEnds lanes (jobs 2), g+10 ≤ g+e := ⟨10,by decide,by omega⟩
  obtain ⟨d,residual,limit⟩ := admitted_row (window g) (other g) (other g) (chunk n) (chunk n).command
    (by simp [other,OtherSlot.Within]) (by simp [Command.Within]) dispatch jobs 1 (picks g n small)
    lanes supply _ budget (g+10) (g+13) 3 publish (by omega) peerCost (by simp [window,Costs.Within])
    (by intro cap _ eq; have bound : 3 = cap := Option.some.inj eq; omega)
  have age := publish_to_retirement unit (board g n) peerCost (g+10) 0
  change some ((g+13)-rowRetiredAt unit (board g n) peerCost (doneBy unit (g+10+0) .scan)) = some d at residual
  have zero : d = 0 := by have := Option.some.inj residual; omega
  subst d
  constructor
  · simpa [rowEnd,board,window,dispatch,jobs,schedule,MaskWorkerCrew.uniform,claim,insertTime,lastTime,peerCost,bCost]
      using limit
  · let f := board g n
    let wake := doneBy unit (g+10) .scan
    let t := rowRetiredAt unit f peerCost wake
    have prev : f.olderRetired < t := (retirement_waits_for_both unit _ f.olderRetired).2
    have a := (not_before_ready unit (t+peerCost.workerCredit) .workerBudget).2
    have b := (not_before_ready unit (doneBy unit (t+peerCost.workerCredit) .workerBudget+peerCost.check) .worker).2
    have e := (not_before_ready unit (doneBy unit (doneBy unit (t+peerCost.workerCredit) .workerBudget+peerCost.check) .worker) .owner).2
    exact Nat.lt_trans prev (Nat.lt_trans (Nat.lt_of_le_of_lt (Nat.le_add_right ..) a)
      (Nat.lt_trans (Nat.lt_of_le_of_lt (Nat.le_add_right ..) b) e))

-- Even B's actual owner turn can miss 89 on the unit calendar. The second
-- slot is immediately free, the replay uses the same two worker leases,
-- and its GPU service costs only six ticks. Only its callback is slow.
set_option maxRecDepth 6000 in
example : let a : Command := ⟨2,6,95⟩
    let f := afterReplay (retireAt unit) 0 (before (retireAt unit) 0 (other 0)) a
    89 < sealedAt unit f peerCost (doneBy unit 10 .scan) := by decide

end TwoSlots

namespace JointService
open DirectMaskReservation
open ReservedExample (profile)

structure TokenEnd (S : Type) where
  cursor : Cursor S
  row : RowEnd

inductive Outcome
  | deferred        -- no command entered the FIFO
  | transferred     -- original command retired and the private cursor accepted its result
  | discarded       -- command retired but yielded no usable result
  deriving DecidableEq

/-- Charge every issued command through retirement. The actor's transfer
    decision determines how much of the private replay survives that charge. -/
def token (outcome : Outcome) (body : Nat → S → Nat → S) (s : Cursor S) (g : Nat) : TokenEnd S :=
  let n := (TwoSlots.pick g s.remaining.length).elim 0 Shape.count
  if outcome = .deferred ∨ n = 0 then ⟨s,ReservedExample.endOfRow g⟩ else
    ⟨if outcome = .transferred then s.retired body n else s,TwoSlots.rowEnd g n⟩

def capacity (outcome : Outcome) : Nat := if outcome = .transferred then 2 else 0

private theorem token_bound (outcome : Outcome) (body : Nat → S → Nat → S) (s : Cursor S) (g : Nat) :
    let r := token outcome body s g
    r.cursor.target body = s.target body ∧ r.cursor.remaining.length = s.remaining.length-capacity outcome ∧
      r.row.Within g profile.ownerBudget profile.joinBudget := by
  cases outcome with
  | deferred => exact ⟨rfl,by simp [token,capacity],ReservedExample.within g⟩
  | discarded =>
    simp [token,capacity,TwoSlots.chosen]
    split
    · exact ⟨rfl,rfl,ReservedExample.within g⟩
    · exact ⟨rfl,rfl,(TwoSlots.protected_row g _ (Nat.min_le_right ..)).1⟩
  | transferred =>
    simp only [token,TwoSlots.chosen,capacity,reduceCtorEq,false_or,ite_true]
    split
    · exact ⟨rfl,by change s.remaining.length = s.remaining.length-2; omega,ReservedExample.within g⟩
    · exact ⟨retire_preserves_target ..,by simp [Cursor.retired]; omega,
        (TwoSlots.protected_row g _ (Nat.min_le_right ..)).1⟩

structure CutEnd (S : Type) where
  cursor : Cursor S
  grant : Nat
  flushed : Nat
  bytes : List UInt8

/-- B's next token waits for its actor and worker join. Its next *cut*
    additionally needs the original writer's positive local flush. -/
def cut (p q : Outcome) (body : Nat → S → Nat → S) (s : Cursor S) (g : Nat) (frame : List UInt8) : Option (CutEnd S) := do
  let a := token p body s g
  let b := token q body a.cursor (regrant unit a.row.adopted a.row.joined)
  let w := ReservedExample.writer frame
  let i ← w.firstFlush profile.io
  let flushed := writerEnd unit b.row.adopted i
  return ⟨b.cursor,regrant unit flushed b.row.joined,flushed,(StructuredBatch.Delivery.trace frame w.bytes i).accepted⟩

theorem cut_bound (p q : Outcome) (body : Nat → S → Nat → S) (s : Cursor S) (g : Nat)
    (frame : List UInt8) (size : frame.length ≤ 12) :
    ∃ e, cut p q body s g frame = some e ∧ e.cursor.target body = s.target body ∧
      e.cursor.remaining.length = s.remaining.length-(capacity p+capacity q) ∧ e.bytes = frame ∧
      e.flushed ≤ g+236 ∧ e.flushed < e.grant ∧ e.grant ≤ g+245 := by
  let a := token p body s g
  let mid := regrant unit a.row.adopted a.row.joined
  let b := token q body a.cursor mid
  obtain ⟨ta,na,ra⟩ := token_bound p body s g
  obtain ⟨tb,nb,rb⟩ := token_bound q body a.cursor mid
  have m := (regrant_window profile unit a.row g a.row.adopted 0 ra (by omega)).2
  change mid ≤ g+98 at m
  have owner : b.row.adopted ≤ mid+89 := rb.1
  let w := ReservedExample.writer frame
  obtain ⟨i,hit,wall,bytes,_⟩ := writer_deadline w profile.io unit b.row.adopted
    (ReservedExample.writer_fits frame size)
  let seen := writerEnd unit b.row.adopted i
  have renewed := regrant_window profile unit b.row mid seen (profile.io.wall unit) rb wall
  change seen ≤ b.row.adopted+49 at wall
  change _ < regrant unit seen b.row.joined ∧ regrant unit seen b.row.joined ≤ mid+147 at renewed
  have flushed : seen ≤ g+236 := by omega
  have again : regrant unit seen b.row.joined ≤ g+245 := by omega
  refine ⟨⟨b.cursor,regrant unit seen b.row.joined,seen,_⟩,?_,tb.trans ta,?_,bytes,flushed,
    Nat.lt_of_le_of_lt (Nat.le_max_left ..) renewed.1,again⟩
  · unfold cut
    dsimp only
    rw [show (ReservedExample.writer frame).firstFlush profile.io = some i from hit]
    rfl
  · change b.cursor.remaining.length = _
    change b.cursor.remaining.length = a.cursor.remaining.length-capacity q at nb
    change a.cursor.remaining.length = s.remaining.length-capacity p at na
    rw [nb,na,Nat.sub_sub]

/-- Successful admission opportunities at reachable protected turns. A
    deferred recovery leaves B its solo service. An issued failure incurs its FIFO cost. -/
def offered (outcomes : Nat → Outcome) : Nat → Nat
  | 0 => 0
  | k+1 => offered outcomes k + (capacity (outcomes (2*k)) + capacity (outcomes (2*k+1)))

def serve (outcomes : Nat → Outcome) (body : Nat → S → Nat → S) (frames : Nat → List UInt8) (s : Cursor S)
    (initial : Nat) : Nat → Option (CutEnd S)
  | 0 => some ⟨s,initial,initial,[]⟩
  | k+1 => do
    let e ← serve outcomes body frames s initial k
    cut (outcomes (2*k)) (outcomes (2*k+1)) body e.cursor e.grant (frames k)

/-- Both services advance on the same calendar, including when replay
    finishes partway through a two-token cut. All times are fixture ticks. -/
theorem each_cut (outcomes : Nat → Outcome) (body : Nat → S → Nat → S) (frames : Nat → List UInt8) (s : Cursor S)
    (initial k : Nat) (sizes : ∀ j ≤ k, (frames j).length ≤ 12) :
    ∃ e, serve outcomes body frames s initial (k+1) = some e ∧ e.cursor.target body = s.target body ∧
      e.cursor.remaining.length = s.remaining.length-offered outcomes (k+1) ∧ e.bytes = frames k ∧
      e.flushed ≤ initial+245*k+236 ∧ e.flushed < e.grant ∧ e.grant ≤ initial+245*(k+1) := by
  induction k with
  | zero => simpa [serve,offered] using cut_bound (outcomes 0) (outcomes 1) body s initial (frames 0) (sizes 0 (by omega))
  | succ k ih =>
    obtain ⟨old,ok,target,extent,_,_,_,next⟩ := ih (fun j hj => sizes j (by omega))
    obtain ⟨e,step,same,left,bytes,wall,future,bound⟩ :=
      cut_bound (outcomes (2*(k+1))) (outcomes (2*(k+1)+1)) body old.cursor old.grant (frames (k+1)) (sizes _ (by omega))
    refine ⟨e,by rw [serve,ok]; exact step,same.trans target,?_,bytes,
      Nat.le_trans wall (Nat.add_le_add_right next _),future,?_⟩
    · rw [left,extent,Nat.sub_sub] <;> rfl
    · rw [Nat.mul_succ 245 (k+1),← Nat.add_assoc]
      exact Nat.le_trans bound (Nat.add_le_add_right next _)

theorem continuous_offers (k : Nat) : offered (fun _ => .transferred) k = 4*k ∧ offered (fun _ => .discarded) k = 0 := by
  induction k with
  | zero => exact ⟨rfl,rfl⟩
  | succ k ih => simp [offered,capacity,ih,Nat.mul_succ]

/-- A's selected-ID suffix comes from a semantic seal of its own loaded
    reference plan. B has the qualified live rows and framed bytes of this
    service profile. Both observations refer to the same elapsed cut. -/
theorem loaded_seal_at_flush {db : Registry W O E R N} [DecidableEq O] {b : Binding}
    (body : Body Node db b) (w : W) (loaded : db.loaded b w) (p : Policy P C) (encode : Encode)
    (scores : db.Observation → Nat → Nat) (anchor : Mark C R) (resident : N)
    (input : db.related b w anchor.model resident) (events : List Event)
    (outcomes : Nat → Outcome) (frames : Nat → List UInt8) (initial k : Nat)
    (sizes : ∀ j ≤ k, (frames j).length ≤ 12) :
    let saved := (events.foldl (turn p encode (serialFetch body w p scores)) (beginAt anchor)).saved
    let ids := saved.control.ids.drop anchor.control.ids.length
    let start : Cursor N := ⟨⟨anchor.control.position,anchor.control.pending,resident⟩,ids⟩
    ∃ e, serve outcomes (body.execute w) frames start initial (k+1) = some e ∧
      e.bytes = frames k ∧ e.flushed ≤ initial+245*k+236 ∧
      ((e.cursor.remaining = [] ∧ e.cursor.driver.position = saved.control.position ∧
        e.cursor.driver.pending = saved.control.pending ∧ db.related b w saved.model e.cursor.driver.state) ↔
        ids.length ≤ offered outcomes (k+1)) := by
  intro saved ids start
  obtain ⟨e,run,same,extent,bytes,wall,_,_⟩ := each_cut outcomes (body.execute w) frames start initial k sizes
  change e.cursor.remaining.length = ids.length-offered outcomes (k+1) at extent
  refine ⟨e,run,bytes,wall,?_⟩
  constructor
  · rintro ⟨done,_⟩
    rw [done] at extent
    exact Nat.le_of_sub_eq_zero extent.symm
  · intro enough
    have done := List.length_eq_zero_iff.mp (extent.trans (Nat.sub_eq_zero_of_le enough))
    have driver : e.cursor.driver = start.target (body.execute w) := by simp_all only [Cursor.target,List.foldl_nil]
    obtain ⟨_,pos,pending,related⟩ := rebuild_seal body w loaded p encode scores anchor resident input events
    rw [driver]
    exact ⟨done,pos,pending,related⟩

/-- Observe the legal two-token cut at its own row ordinals. Each prefix
    starts at the same request state. The tentative row keeps the prior
    cut list and the second row must append exactly one new payload. -/
def frameAt (encode : Encode) (run : Nat → Control C × S × Stop) (j : Nat) : Option (List UInt8) := do
  let before := run (2*j)
  let mid := run (2*j+1)
  let last := run (2*j+2)
  guard (before.2.2 = .limit ∧ mid.2.2 = .limit ∧ last.2.2 = .limit ∧
    before.1.cuts.length = j ∧ mid.1.cuts = before.1.cuts)
  let payload ← last.1.cuts[j]?
  guard (last.1.cuts = mid.1.cuts ++ [payload])
  return encode payload

private theorem same_frame (encode : Encode)
    (ref : Nat → Control C × R × Stop) (exe : Nat → Control C × N × Stop)
    (law : ∀ n, Agrees rel (ref n) (exe n)) (j : Nat) :
    frameAt encode exe j = frameAt encode ref j := by
  simp only [frameAt,(law _).1,(law _).2.2]

/-- Both branches use the admitted model with their own inputs and state.
    B's frame contents and cut positions come from its packed decoder. A's
    replay uses only the IDs from A's own seal. No equal-output assumption. -/
theorem both_branches {db : Registry W O E R N} [DecidableEq O] {b : Binding}
    (body : Body Node db b) (w : W) (loaded : db.loaded b w)
    (pa : Policy P C) (pb : Policy PB CB) (encodeA encodeB : Encode) (scores : db.Observation → Nat → Nat)
    (anchor : Mark C R) (aState : N) (aRelated : db.related b w anchor.model aState) (events : List Event)
    (hb : Control CB) (br : R) (bn : Resident N) (bRelated : db.related b w br bn.image)
    (wait : Control CB → Wait) (place : Control CB → N → Pack N) (layout : Control CB → Layout pb.rows)
    (outcomes : Nat → Outcome) (initial k : Nat) :
    let ref n := decode pb (serialFetch body w pb scores) n hb br
    let exe n := decode pb (packedFetch body w pb scores wait place layout) n hb bn
    let saved := (events.foldl (turn pa encodeA (serialFetch body w pa scores)) (beginAt anchor)).saved
    let ids := saved.control.ids.drop anchor.control.ids.length
    let a : Cursor N := ⟨⟨anchor.control.position,anchor.control.pending,aState⟩,ids⟩
    (∀ j ≤ k, ∃ f, frameAt encodeB ref j = some f ∧ f.length ≤ 12) →
    ∃ frames e, (∀ j ≤ k, frameAt encodeB exe j = some (frames j) ∧ frameAt encodeB ref j = some (frames j)) ∧
      serve outcomes (body.execute w) frames a initial (k+1) = some e ∧ e.bytes = frames k ∧
      e.flushed ≤ initial+245*k+236 ∧
      ((e.cursor.remaining = [] ∧ e.cursor.driver.position = saved.control.position ∧
        e.cursor.driver.pending = saved.control.pending ∧ db.related b w saved.model e.cursor.driver.state) ↔
        ids.length ≤ offered outcomes (k+1)) := by
  intro ref exe saved ids a qualified
  have agree := same_frame encodeB ref exe
    (fun n => feedback_refines body w loaded pb scores wait place layout n hb br bn bRelated)
  let frames j := (frameAt encodeB exe j).getD []
  have bound (j : Nat) (hj : j ≤ k) :
      frameAt encodeB exe j = some (frames j) ∧ frameAt encodeB ref j = some (frames j) ∧ (frames j).length ≤ 12 := by
    obtain ⟨f,ok,size⟩ := qualified j hj
    simp [frames,agree j,ok,size]
  obtain ⟨e,run,bytes,wall,material⟩ := loaded_seal_at_flush body w loaded pa encodeA scores anchor aState
    aRelated events outcomes frames initial k (fun j hj => (bound j hj).2.2)
  exact ⟨frames,e,fun j hj => ⟨(bound j hj).1,(bound j hj).2.1⟩,run,bytes,wall,material⟩
end JointService

#print axioms room_exact
#print axioms admitted_row
#print axioms transferred_seal
#print axioms TwoSlots.protected_row
#print axioms TwoSlots.complete_iff
#print axioms JointService.each_cut
#print axioms JointService.loaded_seal_at_flush
#print axioms JointService.both_branches
end Kontinuum.ReplayAdmission

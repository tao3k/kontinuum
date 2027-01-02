-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import SampledHeadLowering
import ActorServiceClock.CohortCoverageAndDeadlineSafety

namespace Kontinuum.ForcedDecodeSpan
open MaskedHead SampledHead BranchSampling

/-- The parser key includes the frozen tokenizer and semantic state. The
    operand is the previous output (or the actor's initial decode input). -/
structure Cursor where
  position : Nat
  parser : Nat
  operand : Nat
  deriving DecidableEq

structure Frame where
  before : Cursor
  id : Nat
  afterParser : Nat
  atCut : Bool
  stopAfter : Bool
  deriving DecidableEq

def Frame.next (f : Frame) : Cursor := ⟨f.before.position+1,f.afterParser,f.id⟩
abbrev MaskKey := Nat × Nat × Nat × Cursor

structure Source (h : Nat) where
  profile : Profile h
  policy : TablePolicy
  origin : Nat
  root : Nat
  maskPort : Nat
  snapshot : Cursor → TokenPieceMask.Snapshot Nat Nat
  mask : Cursor → MaskReceipt MaskKey
  faithful : ∀ c t, (mask c).semantic t = (TokenPieceMask.successor (snapshot c) t).isSome
  pureAt : Cursor → Bool
  cut : Cursor → Nat → Nat → Bool
  boundary : Cursor → Nat → Nat → Bool

def Source.key (s : Source h) (c : Cursor) : MaskKey := (s.origin,s.maskPort,s.root,c)

def predict (s : Source h) (c : Cursor) : Option Frame := if !s.pureAt c then none else do
  let [id] ← collect s.profile (s.key c) (s.mask c) | none
  let post ← TokenPieceMask.successor (s.snapshot c) id
  let cutHere := s.cut c id post
  return ⟨c,id,post,cutHere,cutHere || s.boundary c id post⟩

def preview (s : Source h) : Nat → Cursor → List Frame
  | 0,_ => []
  | n+1,c => match predict s c with
    | none => []
    | some f => f :: (if f.stopAfter then [] else preview s n f.next)

private theorem prediction {s : Source h} {c : Cursor} {f : Frame} (got : predict s c = some f) :
    f.before = c ∧ collect s.profile (s.key c) (s.mask c) = some [f.id] ∧
    TokenPieceMask.successor (s.snapshot c) f.id = some f.afterParser ∧
    f.atCut = s.cut c f.id f.afterParser ∧
    f.stopAfter = (s.cut c f.id f.afterParser || s.boundary c f.id f.afterParser) := by
  cases pureAt : s.pureAt c <;> simp [predict,pureAt] at got
  generalize hc : collect s.profile (s.key c) (s.mask c) = xs at got
  cases xs with
  | none => contradiction
  | some xs =>
    cases xs with
    | nil => contradiction
    | cons id rest =>
      cases rest with
      | cons => contradiction
      | nil =>
        cases hs : TokenPieceMask.successor (s.snapshot c) id <;> simp [hs] at got
        subst f
        exact ⟨rfl,rfl,hs,rfl,rfl⟩

/-- Each entry has its own original receipt, a unique valid ID in the
    whole vocabulary, and the byte parser successor for that very ID. -/
theorem certified {s : Source h} (fuel : Nat) (c : Cursor) (f : Frame) (member : f ∈ preview s fuel c) :
    collect s.profile (s.key f.before) (s.mask f.before) = some [f.id] ∧
    TokenPieceMask.successor (s.snapshot f.before) f.id = some f.afterParser ∧
    ∀ t, t < s.profile.rows → ((TokenPieceMask.successor (s.snapshot f.before) t).isSome = true ↔ t = f.id) := by
  induction fuel generalizing c with
  | zero => simp [preview] at member
  | succ n ih =>
    cases got : predict s c with
    | none => simp [preview,got] at member
    | some first =>
      simp only [preview,got,List.mem_cons] at member
      rcases member with eq | tail
      · subst first
        obtain ⟨before,ok,post,_⟩ := prediction got
        rw [before]
        obtain ⟨_,_,cover,_,_⟩ := collect_sound _ _ _ _ ok
        refine ⟨ok,post,fun t inRange => ?_⟩
        have mem : t ∈ [f.id] ↔ t ∈ (List.range s.profile.rows).filter (s.mask c).semantic := cover.mem_iff
        simpa only [List.mem_filter,List.mem_range,inRange,true_and,s.faithful,
          List.mem_singleton] using mem.symm
      · cases cut : first.stopAfter <;> simp [cut] at tail
        exact ih _ tail

def endCursor (initial : Cursor) : List Frame → Cursor
  | [] => initial
  | f::fs => endCursor f.next fs

/-- This identity catches sending the emitted token as its own body input.
    A cut ends the physical span even if the next token is also forced. -/
theorem operands (s : Source h) (budget : Nat) (start : Cursor) :
    let fs := preview s budget start
    fs.map (fun f => f.before.operand) ++ [(endCursor start fs).operand] = start.operand :: fs.map Frame.id ∧
    fs.map (fun f => f.before.position) = List.range' start.position fs.length ∧
    ∀ f ∈ fs.dropLast, f.stopAfter = false := by
  induction budget generalizing start with
  | zero => simp [preview,endCursor]
  | succ n ih =>
    cases got : predict s start with
    | none => simp [preview,got,endCursor]
    | some f =>
      have before := (prediction got).1
      cases cut : f.stopAfter with
      | true => simp [preview,got,cut,endCursor,Frame.next,before]
      | false =>
        obtain ⟨ids,positions,cuts⟩ := ih f.next
        simp only [preview,got,cut,Bool.false_eq_true,ite_false,List.map_cons,List.cons_append,
          endCursor,List.length_cons,List.range'_succ]
        refine ⟨by simpa [Frame.next,before] using congrArg (List.cons start.operand) ids,
          by simpa [Frame.next,before] using congrArg (List.cons start.position) positions,?_⟩
        cases tail : preview s n f.next with
        | nil => simp
        | cons a more => simpa [tail,cut] using cuts

/-- After retirement, replay each offset on the serialized owner turn.
    The review can reject and the worker can yield with a partial draw.
    A response is observable only on its declared cut. -/
def replay (fetch : Branch → Frame → Outcome) (approve : Branch → Frame → Bool) :
    List Frame → Branch → Branch × Stop
  | [],b => (b,.horizon)
  | f::fs,b =>
    if b.live.parser ≠ f.before.parser then (b,.unavailable) else
    match fetch b f with
    | .unsupported => (b,.unsupported)
    | .pending c => (b,.suspended c)
    | .chosen t finish =>
      if t ≠ f.id then (b,.unavailable) else
      if approve b f then
        replay fetch approve fs (publish b b t (b.wait+1) f.afterParser finish f.atCut true).head
      else (rollback b (b.wait+1),.rejected)

private theorem replay_on (fs : List Frame) (left right : Branch → Frame → Outcome)
    (agree : ∀ f ∈ fs, ∀ b, left b f = right b f) (approve : Branch → Frame → Bool) (b : Branch) :
    replay left approve fs b = replay right approve fs b := by
  induction fs generalizing b with
  | nil => rfl
  | cons f fs ih =>
    simp only [replay,agree f (by simp) b]
    split <;> first | rfl | skip
    split <;> first | rfl | skip
    split <;> first | rfl | skip
    split <;> first | rfl | exact ih (fun x m => agree x (by simp [m])) _

theorem serial_draws (s : Source h) (budget : Nat) (c : Cursor) (b : Branch)
    (R : Nat) (words : Nat → Nat → Fin R) (work : Branch → Frame → Nat)
    (lut : PackedTable) (tableOK : LoadedTable lut s.policy.masses)
    (row : Branch → Frame → Row h) (approve : Branch → Frame → Bool) :
    replay (fun head f => evaluate (pick [(f.id,lut.read 0)]) (lut.read 0) R words
      (retained head [] (work head f))) approve (preview s budget c) b =
    replay (fun head f =>
      let bins := dense s.profile (row head f) s.policy (s.mask f.before).semantic
      evaluate (pick bins) (total bins) R words (retained head [] (work head f)))
      approve (preview s budget c) b := by
  apply replay_on
  intro f member head
  have ok := (certified budget c f member).1
  simp [singleton_mass s.profile s.policy _ f.id _ ok lut tableOK (row head f),total]

/-- The ordinary driver reads a dense head on its actual predecessor, draws
    from the live stream, parses the returned ID, and feeds it into the next
    body. It has no access to the preview or the gathered masks. -/
def online (s : Source h) (R : Nat) (words : Nat → Nat → Fin R)
    (row : Branch → Cursor → Row h) (work : Branch → Cursor → Nat) (approve : Branch → Frame → Bool) :
    Nat → Cursor → Branch → Branch × Stop
  | 0,_,b => (b,.horizon)
  | n+1,c,b =>
    if b.live.parser ≠ c.parser then (b,.unavailable) else
    let step := TokenPieceMask.successor (s.snapshot c)
    let bins := dense s.profile (row b c) s.policy (fun id => (step id).isSome)
    match evaluate (pick bins) (total bins) R words (retained b [] (work b c)) with
    | .unsupported => (b,.unsupported)
    | .pending offset => (b,.suspended offset)
    | .chosen id finish =>
      match step id with
      | none => (b,.unavailable)
      | some parser =>
        let cutHere := s.cut c id parser
        let f : Frame := ⟨c,id,parser,cutHere,cutHere || s.boundary c id parser⟩
        if approve b f then online s R words row work approve n f.next
          (publish b b id (b.wait+1) parser finish f.atCut true).head
        else (rollback b (b.wait+1),.rejected)

private theorem chosen_single (id m R : Nat) (words : Nat → Nat → Fin R) (r : Frozen)
    {t finish : Nat} (ok : evaluate (pick [(id,m)]) m R words r = .chosen t finish) : id = t := by
  unfold evaluate at ok
  split at ok <;> first | contradiction | skip
  split at ok <;> first | contradiction | skip
  rename_i u endAt drawn
  have bound := (ready_bounds _ _ _ _ _ _ _ drawn).2.2
  simp [pick,bound] at ok
  exact ok.1

/-- All admitted offsets refine an independent online reference, including
    its first rejection or yield. After the preview ends, the next ordinary
    invocation starts from the same adopted token, parser and random offset. -/
theorem span_refines_online (s : Source h) (budget : Nat) (c : Cursor) (b : Branch)
    (R : Nat) (words : Nat → Nat → Fin R) (row : Branch → Cursor → Row h)
    (work : Branch → Cursor → Nat) (approve : Branch → Frame → Bool)
    (lut : PackedTable) (tableOK : LoadedTable lut s.policy.masses) :
    replay (fun head f => evaluate (pick [(f.id,lut.read 0)]) (lut.read 0) R words
      (retained head [] (work head f.before))) approve (preview s budget c) b =
    online s R words row work approve (preview s budget c).length c b := by
  induction budget generalizing c b with
  | zero => rfl
  | succ n ih =>
    cases got : predict s c with
    | none => simp [preview,got,replay,online]
    | some f =>
      obtain ⟨before,ids,post,atCut,stop⟩ := prediction got
      have allow : (fun id => (TokenPieceMask.successor (s.snapshot c) id).isSome) = (s.mask c).semantic :=
        funext fun t => (s.faithful c t).symm
      have bins := singleton_mass s.profile s.policy _ f.id _ ids lut tableOK (row b c)
      have shape : Frame.mk c f.id f.afterParser (s.cut c f.id f.afterParser)
          (s.cut c f.id f.afterParser || s.boundary c f.id f.afterParser) = f := by
        cases f; simp_all
      simp only [preview,got,List.length_cons,replay,online,before,allow,bins,total,Nat.add_zero]
      split <;> first | rfl | skip
      cases draw : evaluate (pick [(f.id,lut.read 0)]) (lut.read 0) R words (retained b [] (work b c)) with
      | pending | unsupported => rfl
      | chosen id finish =>
        have identity := chosen_single _ _ _ _ _ draw
        subst id
        simp only [ne_eq,not_true_eq_false,ite_false,post,shape]
        split <;> first | rfl | skip
        cases cut : f.stopAfter with
        | true => simp [replay,online,← atCut]
        | false => simpa [← atCut] using ih f.next _

section Body
open CausalChunk

private def atCell (layers : List (Layer H K)) (key : Cell) := layers.map fun l => l.mem key

private theorem token_frame (ls : List (Layer H K)) (r : CausalChunk.Row H) (key : Cell)
    (outside : key ≠ r.1) : atCell (token ls r).1 key = atCell ls key := by
  induction ls generalizing r with
  | nil => rfl
  | cons l ls ih =>
    simp only [token,atCell,List.map_cons,serialOne,putKV,ite_eq_right outside]
    exact congrArg (List.cons (l.mem key)) (ih _ outside)

private theorem scan_frame (ls : List (Layer H K)) (rs : List (CausalChunk.Row H)) (key : Cell)
    (outside : ∀ r ∈ rs, key ≠ r.1) : atCell (scan token ls rs).1 key = atCell ls key := by
  induction rs generalizing ls with
  | nil => rfl
  | cons r rs ih =>
    change atCell (scan token (token ls r).1 rs).1 key = _
    rw [ih _ (fun x m => outside x (by simp [m]))]
    exact token_frame ls r key (outside r (by simp))

private theorem scan_split (ls : List (Layer H K)) (xs ys : List (CausalChunk.Row H)) :
    (scan token ls (xs++ys)).1 = (scan token (scan token ls xs).1 ys).1 := by
  induction xs generalizing ls with
  | nil => rfl
  | cons r rs ih => exact ih _

private theorem embed_split (emb : Nat → H) (root pos : Nat) (xs ys : List Nat) :
    embedRows emb root pos (xs++ys) =
      embedRows emb root pos xs ++ embedRows emb root (pos+xs.length) ys := by
  induction xs generalizing pos with
  | nil => simp [embedRows]
  | cons x xs ih => simp [embedRows,ih,Nat.add_left_comm,Nat.add_comm]

private theorem outside_future (emb : Nat → H) (root pos : Nat) (xs : List Nat) (key : Cell)
    (visibleAt : key.1 ≠ root ∨ key.2 < pos) :
    ∀ r ∈ embedRows emb root pos xs, key ≠ r.1 := by
  induction xs generalizing pos with
  | nil => simp [embedRows]
  | cons x xs ih =>
    intro r hr
    rcases List.mem_cons.mp hr with eq | tail
    · subst r
      intro same
      simp [same] at visibleAt
    · exact ih (pos+1) (by omega) r tail

/-- A full private append-KV span can expose *any* adopted prefix by its
    cursor. In every layer, all addresses visible at that cut (and all other
    roots) equal the serial execution truncated there. The independent peer
    keeps its demanded hidden even when A needs none. -/
theorem packed_prefix (s : Source h) (budget : Nat) (c : Cursor) (emb : Nat → H)
    (ls : List (Layer H K)) (peer : CausalChunk.Row H) (different : s.root ≠ peer.1.1)
    (pre tail : List Frame) (split : preview s budget c = pre ++ tail) :
    let ids := (preview s budget c).map (fun f => f.before.operand)
    let all := peer :: embedRows emb s.root c.position ids
    let before := peer :: embedRows emb s.root c.position (pre.map (fun f => f.before.operand))
    let device := packed (fun key => key.1 != s.root) ls all
    device.2 = (scan token ls all).2.filter (fun r => r.1.1 != s.root) ∧
    ∀ key : Cell, (key.1 ≠ s.root ∨ key.2 < c.position+pre.length) →
      atCell device.1 key = atCell (scan token ls before).1 key := by
  intro ids all before device
  let cursor := fun k => if k = s.root then c.position else peer.1.2
  have cont : Contiguous cursor (all.map Prod.fst) := by
    constructor
    · simp [cursor,Ne.symm different]
    · apply embed_contiguous
      simp [advance,cursor,different]
  have full := packed_refines ls all (fun key => key.1 != s.root) (ordered_by_actor cont)
  dsimp only [device]
  rw [full]
  refine ⟨rfl,fun key visibleAt => ?_⟩
  dsimp [all,ids,before]
  simp only [split,List.map_append,embed_split,List.length_map,← List.cons_append]
  rw [scan_split]
  exact scan_frame _ _ key (outside_future _ _ _ _ key visibleAt)

end Body

/-- Zero is the independently qualified B-only shape. A larger shape may
    qualify even if an intermediate shape has no catalog entry. -/
def choose (fits : Nat → Bool) : Nat → Option Nat
  | 0 => if fits 0 then some 0 else none
  | n+1 => if fits (n+1) then some (n+1) else choose fits n

theorem largest_grant (fits : Nat → Bool) (cap : Nat) :
    match choose fits cap with
    | none => ∀ j ≤ cap, fits j = false
    | some k => k ≤ cap ∧ fits k = true ∧ ∀ j ≤ cap, fits j = true → j ≤ k := by
  induction cap with
  | zero => cases ok : fits 0 <;> simp [choose,ok]
  | succ n ih =>
    by_cases yes : fits (n+1) = true
    · rw [choose,ite_eq_left yes]
      exact ⟨Nat.le_refl _,yes,fun _ le _ => le⟩
    · rw [choose,ite_eq_right yes]
      cases picked : choose fits n <;> simp only [picked] at ih
      · intro j le
        by_cases last : j = n+1
        · simpa [last] using Bool.eq_false_iff.mpr yes
        · exact ih j (by omega)
      · obtain ⟨within,ok,maximal⟩ := ih
        refine ⟨by omega,ok,fun j le valid => ?_⟩
        by_cases last : j = n+1
        · subst j; contradiction
        · exact maximal j (by omega) valid

open ActorServiceClock in
theorem protected_peer (clock : Clock) (reserved actual : Frontier) (cost : Nat → Costs)
    (qualified : Nat → Bool) (wake deadline cap k : Nat) (spent : Costs) (actualWake : Nat)
    (granted : choose (fun n => qualified n && decide (sealedAt clock reserved (cost n) wake ≤ deadline)) cap = some k)
    (frontier : actual.Within reserved) (charged : spent.Within (cost k)) (serviced : actualWake ≤ wake) :
    qualified k = true ∧ sealedAt clock actual spent actualWake ≤ deadline := by
  have law := largest_grant (fun n => qualified n && decide (sealedAt clock reserved (cost n) wake ≤ deadline)) cap
  rw [granted] at law
  obtain ⟨ok,timely⟩ := Bool.and_eq_true_iff.mp law.2.1
  exact ⟨ok,Nat.le_trans (actual_seals_by_budget clock frontier charged serviced) (of_decide_eq_true timely)⟩

end Kontinuum.ForcedDecodeSpan

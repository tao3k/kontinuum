-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import ContinuationRegionDemand

namespace Kontinuum.PhaseShardAdmission
open ContinuationRegionDemand GambitActorHandoff
open Gambit.VMResizeTransaction

/-- Consumables within a committed carrier slice and device service interval.
    The issuing authority has already excluded live reservations. -/
structure Stock where
  host : Nat
  device : Nat
  slots : Nat
  pages : Nat
  deriving DecidableEq, Repr

def Stock.fits (need free : Stock) : Bool :=
  need.host ≤ free.host && need.device ≤ free.device &&
  need.slots ≤ free.slots && need.pages ≤ free.pages

def Stock.debit (free need : Stock) : Stock :=
  ⟨free.host-need.host, free.device-need.device, free.slots-need.slots, free.pages-need.pages⟩

theorem debit_conserves (free need : Stock) (ok : need.fits free = true) :
    let r := free.debit need
    r.host + need.host = free.host ∧ r.device + need.device = free.device ∧
      r.slots + need.slots = free.slots ∧ r.pages + need.pages = free.pages := by
  simp [Stock.fits] at ok
  dsimp [Stock.debit]
  omega

/-- Independent capacity counters from the same fenced reading. Booked KV is
    the union of resident pages and reserved new pages, including pinned tails.
    Retired tickets or a later window can change these readings. -/
def residual (capacity booked : Stock) := capacity.debit booked

/-- Pages in one uniform KV pool (or one jointly reserved page bundle).
    width = widthPred+1, cursor counts committed tokens. The original tail
    remains charged when a COW writer takes its own copy. -/
structure Append where
  widthPred : Nat
  cursor : Nat
  sharedTail : Bool
  deriving Repr

def Append.extra (a : Append) (n : Nat) : Nat :=
  let w := a.widthPred+1
  let used := a.cursor % w
  let room := if used = 0 then 0 else w-used
  (n-room+w-1)/w + (if n > 0 ∧ used ≠ 0 ∧ a.sharedTail then 1 else 0)

inductive Stage where
  | delivery
  | prefill (chunkPred : Nat) -- a legal nonempty chunk fixed by the plan
  | decode

structure Quote where
  stage : Stage
  kv : Append
  hostPred : Nat
  deviceBound : Nat

def Quote.need (q : Quote) : Stock :=
  match q.stage with
  | .delivery => ⟨q.hostPred+1,0,0,0⟩
  | .prefill n => ⟨q.hostPred+1,q.deviceBound,1,q.kv.extra (n+1)⟩
  | .decode => ⟨q.hostPred+1,q.deviceBound,1,q.kv.extra 1⟩

/-- next supplies each current qualified head with its input and reply backing.
    onRoute checks THIS committed carrier slice against the home service route.
    Successive observations can have different stages and backing. -/
structure Observation where
  next : Nat → Option Quote
  onRoute : Nat → Bool
  arrivals : List Nat -- newly ready homes at end of this decision
  stillReady : Nat → Bool -- winning home has another independent ready head

def eligible (o : Observation) (free : Stock) (home : Nat) : Bool :=
  o.onRoute home && (o.next home).any fun q => q.need.fits free

/-- Scan in seniority order. Skipped homes retain their positions. -/
def pick (can : Nat → Bool) : List Nat → Option (Nat × List Nat)
  | [] => none
  | h :: rest => if can h then some (h,rest)
      else (pick can rest).map fun (won,others) => (won,h :: others)

theorem pick_eligible (can : Nat → Bool) (queue : List Nat) (h : Nat) (rest : List Nat)
    (hit : pick can queue = some (h,rest)) : can h = true := by
  induction queue generalizing rest with
  | nil => simp [pick] at hit
  | cons x xs ih =>
    cases e : can x <;> simp [pick,e] at hit
    · obtain ⟨y,ys,found,rfl,_⟩ := hit
      exact ih ys found
    · exact hit.1 ▸ e

private theorem pick_split (can : Nat → Bool) (ahead tail : List Nat) :
    pick can (ahead ++ tail) =
      match pick can ahead with
      | some (h,rest) => some (h,rest ++ tail)
      | none => (pick can tail).map fun (h,rest) => (h,ahead ++ rest) := by
  induction ahead with
  | nil => simp [pick]
  | cons x xs ih =>
    cases e : can x <;> simp [pick,e,ih]
    cases pick can xs with
    | some p => cases p; rfl
    | none => cases pick can tail <;> rfl

private theorem pick_shorter (can : Nat → Bool) (q : List Nat) (h : Nat) (rest : List Nat)
    (hit : pick can q = some (h,rest)) : rest.length + 1 = q.length := by
  induction q generalizing rest with
  | nil => simp [pick] at hit
  | cons x xs ih =>
    cases e : can x <;> simp [pick,e] at hit
    · obtain ⟨y,ys,found,rfl,rfl⟩ := hit
      have := ih ys found
      simp_all
    · simp [← hit.2]

private theorem pick_sublist (can : Nat → Bool) (q : List Nat) (h : Nat) (rest : List Nat)
    (hit : pick can q = some (h,rest)) : rest.Sublist q := by
  induction q generalizing rest with
  | nil => simp [pick] at hit
  | cons x xs ih =>
    cases e : can x <;> simp [pick,e] at hit
    · obtain ⟨y,ys,found,rfl,rfl⟩ := hit
      exact (ih ys found).cons_cons x
    · rw [← hit.2]
      exact (List.Sublist.refl xs).cons x

/-- Only distinct new homes enter at the tail. Hot subscribers are folded by
    the existing directory, and an already queued home stays in place. -/
def enqueue (queue newHomes : List Nat) : List Nat :=
  queue ++ firstVisits (Std.HashSet.ofList queue) newHomes

theorem enqueue_unique (q news : List Nat) (unique : q.Nodup) : (enqueue q news).Nodup := by
  simp only [enqueue,List.nodup_append]
  refine ⟨unique,firstVisits_nodup ..,?_⟩
  intro x hx y hm eq
  subst y
  have fresh := ((firstVisits_mem _ _ _).mp hm).2
  simp_all

structure Dispatch where
  winner : Option Nat
  pending : List Nat
  free : Stock

def dispatch (o : Observation) (free : Stock) (queue : List Nat) : Dispatch :=
  match pick (eligible o free) queue with
  | none => ⟨none,enqueue queue o.arrivals,free⟩
  | some (h,rest) =>
    let cost := ((o.next h).map Quote.need).getD ⟨0,0,0,0⟩
    let tail := (if o.stillReady h then [h] else []) ++ o.arrivals
    ⟨some h,enqueue rest tail,free.debit cost⟩

theorem dispatch_preserves_unique (o : Observation) (b : Stock) (q : List Nat) (ok : q.Nodup) :
    (dispatch o b q).pending.Nodup := by
  unfold dispatch
  split
  · exact enqueue_unique _ _ ok
  · rename_i h rest hit
    exact enqueue_unique _ _ (ok.sublist (pick_sublist _ _ h rest hit))

theorem winner_has_backing (o : Observation) (free : Stock) (q : List Nat) (h : Nat)
    (hit : (dispatch o free q).winner = some h) :
    ∃ quote, o.next h = some quote ∧ quote.need.fits free = true ∧
      (dispatch o free q).free = free.debit quote.need := by
  unfold dispatch at *
  split at hit <;> simp_all
  rename_i home rest chosen
  subst h
  have ok := pick_eligible _ _ _ _ chosen
  cases observed : o.next home <;> simp_all [eligible]

/-- Reserve as many presently free pages as the oldest certified head needs.
    Its claim is recomputed from the current head, even on a remote carrier.
    Younger jobs can still deliver, write private slack, or use excess pages. -/
def pageFloor (queue : List Nat) (o : Observation) (free : Stock) : Nat :=
  min free.pages (((queue.head?.bind o.next).map (fun q => q.need.pages)).getD 0)

def protect (queue : List Nat) (o : Observation) (free : Stock) : Observation :=
  {o with next := fun h =>
    if queue.head? = some h then o.next h else
      (o.next h).filter fun q => q.need.pages ≤ free.pages - pageFloor queue o free}

theorem younger_preserves_floor (q : List Nat) (o : Observation) (b : Stock) (h : Nat)
    (young : q.head? ≠ some h) (hit : (dispatch (protect q o b) b q).winner = some h) :
    pageFloor q o b ≤ (dispatch (protect q o b) b q).free.pages := by
  obtain ⟨price,quoted,_,spent⟩ := winner_has_backing _ _ _ _ hit
  simp [protect,young] at quoted
  have cap : pageFloor q o b ≤ b.pages := Nat.min_le_left _ _
  rw [spent]
  dsimp [Stock.debit]
  omega

theorem oldest_wins (h : Nat) (tail : List Nat) (o : Observation) (b : Stock)
    (ready : eligible o b h = true) :
    (dispatch (protect (h::tail) o b) b (h::tail)).winner = some h := by
  have eq : eligible (protect (h::tail) o b) b h = true := by
    simpa [protect,eligible] using ready
  simp [dispatch,pick,eq]

/-- An arbitrary number of younger grants and physical returns while the
    oldest page claim is stable. Second component is newly available pages. -/
def pageBalance (goal free : Nat) : List (Nat × Nat) → Nat
  | [] => free
  | (asked,returned) :: steps =>
    pageBalance goal (free - min asked (free - min free goal) + returned) steps

theorem returned_pages_accumulate (goal free : Nat) (steps : List (Nat × Nat)) :
    min goal (pageBalance goal free steps) = min goal (free + (steps.map Prod.snd).sum) := by
  induction steps generalizing free with
  | nil => simp [pageBalance]
  | cons p rest ih =>
    obtain ⟨asked,returned⟩ := p
    simp [pageBalance,ih]
    omega

/-- No per-home time period occurs in this criterion. Stable compatible page
    returns suffice once the same decision also has a real carrier and device
    slack. Earlier hot debits can have any size allowed by the floor. -/
theorem oldest_after_returns (h : Nat) (tail : List Nat) (o : Observation) (q : Quote)
    (free : Nat) (steps : List (Nat × Nat)) (b : Stock)
    (head : o.next h = some q) (route : o.onRoute h = true)
    (host : q.need.host ≤ b.host) (gpu : q.need.device ≤ b.device)
    (slot : q.need.slots ≤ b.slots)
    (pages : b.pages = pageBalance q.need.pages free steps)
    (enough : q.need.pages ≤ free + (steps.map Prod.snd).sum) :
    (dispatch (protect (h::tail) o b) b (h::tail)).winner = some h := by
  have havePages := returned_pages_accumulate q.need.pages free steps
  have funded : q.need.pages ≤ b.pages := by omega
  apply oldest_wins
  simp [eligible,head,route,Stock.fits,host,gpu,slot,funded]

/-- Pack ready heads while carrying the residual physical stock. Each offer
    is a dispatch opportunity in the same window, even when its queue is idle. -/
def pack (queue : List Nat) (free : Stock) : List Observation → List (Option Nat × Stock)
  | [] => []
  | o :: os =>
    let d := dispatch (protect queue o free) free queue
    (d.winner,d.free) :: pack d.pending d.free os

/-- Count new concurrent producer tickets for one shard in a packing interval.
    A local delivery consumes host time and contributes zero tickets. -/
def issuedBy (home : Nat) (free : Stock) : List (Option Nat × Stock) → Nat
  | [] => 0
  | (winner,b) :: rest =>
    (if winner = some home then free.slots - b.slots else 0) + issuedBy home b rest

theorem issued_within_slots (home : Nat) (q : List Nat) (free : Stock) (os : List Observation) :
    issuedBy home free (pack q free os) ≤ free.slots := by
  induction os generalizing q free with
  | nil => simp [issuedBy,pack]
  | cons o os ih =>
    let d := dispatch (protect q o free) free q
    have bound : d.free.slots ≤ free.slots := by
      dsimp [d,dispatch]
      split <;> simp [Stock.debit]
    have next := ih d.pending d.free
    change (if d.winner = some home then free.slots - d.free.slots else 0) +
      issuedBy home d.free (pack d.pending d.free os) ≤ free.slots
    split <;> omega

abbrev Epoch := Observation × Stock

def wonBy (cold : Nat) (q : List Nat) : List Epoch → Bool
  | [] => false
  | (o,b) :: es =>
    let d := dispatch o b q
    d.winner == some cold || wonBy cold d.pending es

def chances (cold : Nat) (es : List Epoch) :=
  es.countP fun (o,b) => eligible o b cold

/-- Even when an ineligible home is bypassed, its rank cannot grow. At a
    joint fit it wins or a strictly older home loses its place ahead of it. -/
theorem cold_progress (cold : Nat) (es : List Epoch) (ahead behind : List Nat)
    (funded : ahead.length < chances cold es) :
    wonBy cold (ahead ++ cold :: behind) es = true := by
  induction es generalizing ahead behind with
  | nil => simp [chances] at funded
  | cons e es ih =>
    obtain ⟨o,b⟩ := e
    simp only [chances,List.countP_cons] at funded
    change ahead.length < chances cold es + (if eligible o b cold then 1 else 0) at funded
    simp only [wonBy,Bool.or_eq_true]
    cases before : pick (eligible o b) ahead with
    | some pair =>
      obtain ⟨h,rest⟩ := pair
      have chosen := pick_split (eligible o b) ahead (cold :: behind)
      simp [before] at chosen
      have size := pick_shorter _ _ _ _ before
      right
      simp only [dispatch,chosen,enqueue,List.append_assoc,List.cons_append]
      apply ih
      split at funded <;> omega
    | none =>
      have chosen := pick_split (eligible o b) ahead (cold :: behind)
      cases fit : eligible o b cold with
      | true =>
        left
        simp [before,pick,fit] at chosen
        simp [dispatch,chosen]
      | false =>
        have nextBudget : ahead.length < chances cold es := by simpa [fit] using funded
        right
        cases later : pick (eligible o b) behind with
        | none =>
          simp [before,pick,fit,later] at chosen
          simp only [dispatch,chosen,enqueue,List.append_assoc,List.cons_append]
          exact ih _ _ nextBudget
        | some pair =>
          obtain ⟨h,rest⟩ := pair
          simp [before,pick,fit,later] at chosen
          simp only [dispatch,chosen,enqueue,List.append_assoc,List.cons_append]
          exact ih _ _ nextBudget

/-- Each reading is fresh physical slack (the residual after earlier admissions
    in the same interval). Price the whole trace with the actual evolving FIFO. -/
def pricedTrace (q : List Nat) : List Epoch → List Epoch
  | [] => []
  | (o,b) :: es =>
    let selected := protect q o b
    (selected,b) :: pricedTrace (dispatch selected b q).pending es

theorem priced_cold_progress (cold : Nat) (es : List Epoch) (ahead behind : List Nat)
    (opportunities : ahead.length < chances cold (pricedTrace (ahead ++ cold :: behind) es)) :
    wonBy cold (ahead ++ cold :: behind) (pricedTrace (ahead ++ cold :: behind) es) = true :=
  cold_progress cold _ ahead behind opportunities

/-- In one packed interval, derive every reading from the previous debit.
    No independently supplied service calendar is needed for this projection. -/
def packedReadings (q : List Nat) (b : Stock) (os : List Observation) : List Epoch :=
  os.zip (b :: (pack q b os).map Prod.snd)

theorem packed_winners (cold : Nat) (q : List Nat) (b : Stock) (os : List Observation) :
    wonBy cold q (pricedTrace q (packedReadings q b os)) = true ↔
      some cold ∈ (pack q b os).map Prod.fst := by
  induction os generalizing q b with
  | nil => simp [packedReadings,pricedTrace,wonBy,pack]
  | cons o os ih =>
    let d := dispatch (protect q o b) b q
    change (d.winner == some cold || wonBy cold d.pending
        (pricedTrace d.pending (packedReadings d.pending d.free os))) = true ↔
      some cold ∈ d.winner :: (pack d.pending d.free os).map Prod.fst
    rw [Bool.or_eq_true,beq_iff_eq,ih,List.mem_cons]
    exact or_congr eq_comm Iff.rfl

theorem funded_pack_serves (cold : Nat) (ahead behind : List Nat) (b : Stock) (os : List Observation)
    (funded : ahead.length < chances cold (pricedTrace (ahead ++ cold::behind)
      (packedReadings (ahead ++ cold::behind) b os))) :
    some cold ∈ (pack (ahead ++ cold::behind) b os).map Prod.fst :=
  (packed_winners ..).mp (priced_cold_progress cold _ ahead behind funded)

/-- The drain fence closes new registrations against the retiring service
    route. Roots span parked, notified and winding waits until owner landing
    or authorized cancellation cleanup. Withdraw tests the POST-shrink route. -/
structure Root where
  home : Nat
  binding : Binding
  deriving DecidableEq

structure Drain where
  sealed : Bool
  roots : List Root

def registerRoot (d : Drain) (r : Root) : Option Drain :=
  if d.sealed then none else some {d with roots := r :: d.roots}

def beginDrain (d : Drain) : Drain := {d with sealed := true}

theorem fence_keeps_all_registrations (d : Drain) (r : Root) :
    (beginDrain d).roots = d.roots ∧ registerRoot (beginDrain d) r = none := by
  simp [beginDrain,registerRoot]

def releaseRoot (roots : List Root) (settled : Root) := roots.filter (· != settled)

def mayWithdraw (fenced : Bool) (roots : List Root) (servedAfter : Nat → Bool) : Bool :=
  fenced && roots.all fun r => servedAfter r.home

/-- Only published, initialized, created and rooted members are candidates.
    drives certifies the existing scheduler route of this exact home. -/
def survivingRoute (members : List Nat) (ini cre roots remove : Nat → Bool)
    (drives : Nat → Nat → Bool) (home : Nat) :=
  (committedRoster members ini cre roots).any fun i => !remove i && drives i home

theorem surviving_route_witness (members : List Nat) (ini cre roots remove : Nat → Bool)
    (drives : Nat → Nat → Bool) (home : Nat) :
    survivingRoute members ini cre roots remove drives home = true ↔
      ∃ i, (i ∈ members ∧ ini i = true ∧ cre i = true ∧ roots i = true) ∧
        remove i = false ∧ drives i home = true := by
  simp [survivingRoute,roster_exact]

theorem last_route_blocks (fenced : Bool) (inventory : List Root) (wait : Root)
    (held : wait ∈ inventory) (members : List Nat) (ini cre roots remove : Nat → Bool)
    (drives : Nat → Nat → Bool)
    (last : ∀ i ∈ committedRoster members ini cre roots, drives i wait.home = true → remove i = true) :
    mayWithdraw fenced inventory (survivingRoute members ini cre roots remove drives) = false := by
  cases ok : mayWithdraw fenced inventory (survivingRoute members ini cre roots remove drives)
  · rfl
  · have reach := ((Bool.and_eq_true_iff.mp ok).2)
    have alive := List.all_eq_true.mp reach wait held
    obtain ⟨i,member,kept,drivesHome⟩ := (surviving_route_witness ..).mp alive
    have removed := last i ((roster_exact ..).mpr member) drivesHome
    simp_all

theorem queued_wait_survives_shrink (fenced : Bool) (roots : List Root) (after : Nat → Bool)
    (ok : mayWithdraw fenced roots after = true) (p : Parked)
    (stillHeld : (⟨p.home,p.current⟩ : Root) ∈ roots) (order carrier) :
    after p.home = true ∧ (notice order carrier p).map noticeTarget = some p.home := by
  simp [mayWithdraw] at ok
  exact ⟨ok.2 _ stillHeld,notice_reaches_home order carrier p⟩

theorem other_landing_preserves_root (roots : List Root) (old live : Root)
    (present : live ∈ roots) (different : live ≠ old) :
    live ∈ releaseRoot roots old := by simp [releaseRoot,present,different]

theorem retirement_refund_requires_join (fenced unknown : Bool) (roots : List Root)
    (after : Nat → Bool) (created joined : Nat → Prop)
    (ok : mayWithdraw fenced roots after = true ∧ RefundAllowed unknown created joined) :
    unknown = false ∧ Complete created joined := ⟨ok.2.1,refundRequiresQuiescence _ _ _ ok.2⟩

/-- A cold delivery that fits on its original route at queue head gets an
    owner turn even during drain. Winning a turn and successful dynamic entry
    remain separate conditions. The returned row and wait are authenticated. -/
theorem deliver_during_drain (p : Parked) (s : Subscription) (r : Returned)
    (roots : List Root) (after : Nat → Bool) (fenced : Bool)
    (accepted : mayWithdraw fenced roots after = true) (held : ⟨p.home,p.current⟩ ∈ roots)
    (offer : Observation) (bank : Stock) (tail : List Nat) (price : Quote)
    (backed : offer.next p.home = some price) (readyRow : price.stage = .delivery)
    (cpu : price.hostPred+1 ≤ bank.host) (route : offer.onRoute p.home = after p.home)
    (order carrier ctx delta wind) (live : p.cell.st = .live) (active : p.revoked = false)
    (key : s.key = r.key) (binding : s.reply = p.current) (origin : s.reply.row = r.original) :
    (dispatch (protect (p.home::tail) offer bank) bank (p.home::tail)).winner = some p.home ∧
    (consume s r r.key p p p.current.key.actor s.path order carrier ctx delta wind false).2 =
      some r.value := by
  have reachable := (queued_wait_survives_shrink _ _ _ accepted p held order carrier).1
  refine ⟨oldest_wins _ _ _ _ ?_,live_owner_can_adopt s r p order carrier ctx delta wind
    live active key binding origin⟩
  simp [eligible,backed,route,reachable,Quote.need,readyRow,Stock.fits,cpu]

namespace Controls

private def chunk : Quote := ⟨.prefill 7,⟨7,7,true⟩,1,5⟩
private def decodeSlack : Quote := ⟨.decode,⟨7,7,false⟩,0,2⟩
private def decodeOpen : Quote := {decodeSlack with kv := ⟨7,8,false⟩}
private def deliver : Quote := {decodeSlack with stage := .delivery}
private def view (hot cold : Quote) : Observation :=
  ⟨fun h => if h = 10 then some hot else if h = 20 then some cold else none,
   fun _ => true, [], (· == 10)⟩
private def bank (used : Nat) := residual ⟨6,10,3,7⟩ ⟨0,0,0,used⟩
private def winners (q : List Nat) (b : Stock) (os : List Observation) :=
  (pack q b os).map Prod.fst

-- Three distinct runnable entries of one shard. Each admitted row keeps its
-- slot for this whole window. The plan/cursor is quoted afresh for each entry.
#guard [chunk,decodeSlack,decodeOpen,deliver].map (·.need.pages) == [2,0,1,0]
#guard winners [10] (bank 5) (List.replicate 3 (view chunk deliver)) ==
  [some 10,none,none]
#guard winners [10] (bank 5) [view chunk deliver,view decodeSlack deliver,view decodeSlack deliver] ==
  [some 10,some 10,some 10]
#guard winners [10] (bank 6) (List.replicate 3 (view decodeOpen deliver)) ==
  [some 10,none,none]
#guard winners [10,20] ⟨2,0,0,0⟩ [view decodeOpen deliver] == [some 20]

#guard issuedBy 10 (bank 5) (pack [10,20] (bank 5)
  [view chunk deliver,view decodeSlack deliver,view decodeSlack deliver]) == 2
#guard issuedBy 20 (bank 5) (pack [10,20] (bank 5)
  [view chunk deliver,view decodeSlack deliver,view decodeSlack deliver]) == 0

-- Arbitrarily many hot subscriptions leave only one queued appearance.
example (n : Nat) : enqueue [10,20] (List.replicate n 10) = [10,20] := by
  have noNew : firstVisits (Std.HashSet.ofList [10,20]) (List.replicate n 10) = [] := by
    apply List.eq_nil_iff_forall_not_mem.mpr
    intro h mem
    obtain ⟨present,excluded⟩ := (firstVisits_mem _ _ _).mp mem
    have := List.eq_of_mem_replicate present
    subst h
    simp at excluded
  simp [enqueue,noNew]

-- Bypassing an old two-page prefill with a one-page hot write can consume
-- every return. Protection blocks that write but admits a private-tail decode.
#guard (dispatch (view decodeOpen chunk) (bank 6) [20,10]).winner == some 10
example (n : Nat) :
    wonBy 20 [20,10] (List.replicate n (view decodeOpen chunk,bank 6)) = false := by
  induction n with
  | zero => rfl
  | succ n ih =>
    have winner : (dispatch (view decodeOpen chunk) (bank 6) [20,10]).winner = some 10 := by decide
    have queue : (dispatch (view decodeOpen chunk) (bank 6) [20,10]).pending = [20,10] := by
      simp [dispatch,pick,eligible,view,decodeOpen,decodeSlack,chunk,Quote.need,Append.extra,
        Stock.fits,bank,residual,Stock.debit,enqueue,firstVisits]
    simpa [List.replicate_succ,wonBy,winner,queue] using ih
#guard winners [20,10] (bank 6) [view decodeOpen chunk] == [none]
#guard winners [20,10] (bank 6) [view decodeSlack chunk] == [some 10]
#guard pageBalance 2 0 [(1,1),(1,1)] == 2
#guard winners [20,10] (bank 5) [view decodeOpen chunk] == [some 20]

-- Even when hot arrivals keep the queue nonempty, returning pages never
-- creates CPU time or a service route for a cold owner.
private def wrongRoute := {(view deliver deliver) with onRoute := (· == 10)}
example (n : Nat) : wonBy 20 [20,10] (List.replicate n (wrongRoute,bank 5)) = false := by
  induction n with
  | zero => rfl
  | succ n ih => simpa [List.replicate_succ,wonBy,dispatch,pick,eligible,wrongRoute,view,
      enqueue,firstVisits,bank,residual,Stock.debit,deliver,decodeSlack,Quote.need,Stock.fits] using ih

private def old : Root := ⟨20,⟨⟨61,1,9,1,1,0,1,0⟩,⟨0,1,12,0,0,0⟩⟩⟩
private def fresh : Root := {old with binding :=
  {old.binding with key := {old.binding.key with incarnation := 2}}}
-- Removing carrier 1 keeps home 20 only if a surviving carrier is
-- already certified to drive that same scheduler. An announced-only 2 fails.
private def survives (created : Nat → Bool) (drive : Nat → Nat → Bool) :=
  survivingRoute [1,2] (fun _ => true) created (fun _ => true) (· == 1) drive
#guard !(mayWithdraw true [old] (survives (fun _ => true) (fun i _ => i == 1)))
#guard !(mayWithdraw true [old] (survives (· == 1) (fun _ _ => true)))
#guard mayWithdraw true [old] (survives (fun _ => true) (fun _ h => h == 20))
#guard !(mayWithdraw false [] (fun _ => true))
#guard !(mayWithdraw true (releaseRoot [old,fresh] old) (· != 20))
#guard mayWithdraw true (releaseRoot [old,fresh] old) (· == 20)
#guard releaseRoot (releaseRoot [old,fresh] old) old == [fresh]
#guard mayWithdraw true (releaseRoot (releaseRoot [old,fresh] old) fresh) (· != 20)

end Controls
end Kontinuum.PhaseShardAdmission

-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import StructuredStreamRenewal

namespace Kontinuum.FifoHeadObservation

/-- A full issue identity names one immutable, acquired terminal outcome.
    None includes running work and success whose result bytes are not yet
    host-readable. An original failure is a terminal value of R. -/
abbrev View (K R : Type) := K → Option R
def Extends (old new : View K R) := ∀ k v, old k = some v → new k = some v

def inspect (q : List K) (s : View K R) : List K × List (K × R) :=
  match q with
  | [] => ([],[])
  | k::rest => match s k with
    | none => (k::rest,[])
    | some v => (rest,[(k,v)])

def sweep [DecidableEq K] (q : List K) (now saved : View K R) : View K R :=
  fun k => if k ∈ q then (saved k).orElse (fun _ => now k) else saved k

private theorem read_here [DecidableEq K] (q : List K) (now saved : View K R)
    (sound : Extends saved now) (k : K) (live : k ∈ q) : sweep q now saved k = now k := by
  cases h : saved k with
  | none => simp [sweep,live,h]
  | some v => simp [sweep,live,h,sound k v h]

private theorem sweep_sound [DecidableEq K] (q : List K) (now saved : View K R)
    (sound : Extends saved now) : Extends (sweep q now saved) now := by
  intro k v h
  by_cases live : k ∈ q
  · rwa [read_here q now saved sound k live] at h
  · exact sound k v (by simpa [sweep,live] using h)

/-- One FIFO retire opportunity and then fresh admissions on this turn.
    An unchanged pending head may be visited again. -/
def heads (sample : Nat → View K R) (add : Nat → List K) : Nat → Nat → List K → List (K × R) × List K
  | 0,_,q => ([],q)
  | n+1,i,q =>
    let (rest,out) := inspect q (sample i)
    let (later,last) := heads sample add n (i+1) (rest ++ add i)
    (out ++ later,last)

def eager [DecidableEq K] (sample : Nat → View K R) (add : Nat → List K) :
    Nat → Nat → List K → View K R → List (K × R) × List K
  | 0,_,q,_ => ([],q)
  | n+1,i,q,old =>
    let saved := sweep q (sample i) old
    let (rest,out) := inspect q saved
    let (later,last) := eager sample add n (i+1) (rest ++ add i) saved
    (out ++ later,last)

/-- For arbitrary arrivals, stalls, errors and calendar lengths the same
    ticket and outcome retire in the same round. A full sweep can inspect
    both slots at a fence visit; the head route inspects at most one. -/
theorem same_rounds [DecidableEq K] (sample : Nat → View K R) (add : Nat → List K)
    (stable : ∀ i, Extends (sample i) (sample (i+1))) (n i : Nat) (q : List K)
    (old : View K R) (sound : Extends old (sample i)) :
    eager sample add n i q old = heads sample add n i q := by
  induction n generalizing i q old with
  | zero => rfl
  | succ n ih =>
    let saved := sweep q (sample i) old
    have same : inspect q saved = inspect q (sample i) := by
      cases q with
      | nil => rfl
      | cons k ks => simp [inspect,saved,read_here _ _ _ sound k List.mem_cons_self]
    have valid : Extends saved (sample (i+1)) :=
      fun k v h => stable i k v (sweep_sound q (sample i) old sound k v h)
    simp only [eager,heads]
    rw [same,ih _ _ saved valid]

/-- Without a callback bound, take first round with original acquired
    evidence as the worst-case availability for each of the two tickets.
    Retirement consumes one turn per command, including failures. -/
def secondRound (start a b : Nat) := max ((max start a)+1) b

theorem two_before (start a b deadline : Nat) : secondRound start a b ≤ deadline ↔
    start+1 ≤ deadline ∧ a+1 ≤ deadline ∧ b ≤ deadline := by unfold secondRound; omega

theorem last_start (a b d : Nat) (okA : a+1≤d) (okB : b≤d) :
    secondRound (d-1) a b ≤ d ∧ ∀ later, d-1<later → d < secondRound later a b := by
  unfold secondRound
  constructor
  · omega
  · intro later h; omega

/-- Two concrete full tickets sampled on every visit from start. No earlier
    observation can retire a ticket before its own status is visible. -/
def pairSample (a b : Nat) (i : Nat) : View Bool Bool :=
  fun k => if (if k then b else a) ≤ i then some k else none

private theorem pending (s : Nat → View K R) (q : List K) (i n : Nat)
    (stalled : ∀ j<n, inspect q (s (i+j))=(q,[])) :
    heads s (fun _ => []) n i q = ([],q) := by
  induction n generalizing i with
  | zero => rfl
  | succ n ih =>
    have h := stalled 0 (by omega)
    simp only [Nat.add_zero] at h
    simp only [heads,h,List.append_nil,List.nil_append]
    apply ih
    intro j hj
    simpa [Nat.add_assoc,Nat.add_comm,Nat.add_left_comm] using stalled (j+1) (by omega)

private theorem concatenate (s : Nat → View K R) (i n m : Nat) (q : List K) :
    heads s (fun _ => []) (n+m) i q =
      let (out,rest) := heads s (fun _ => []) n i q
      let (late,last) := heads s (fun _ => []) m (i+n) rest
      (out++late,last) := by
  induction n generalizing i q with
  | zero => simp [heads]
  | succ n ih =>
    rw [Nat.succ_add]
    simp only [heads,List.append_nil,ih,Nat.succ_add,Nat.add_succ,List.append_assoc]

theorem pair_trace (start a b : Nat) :
    heads (pairSample a b) (fun _ => []) (secondRound start a b+1-start) start [false,true] =
      ([(false,false),(true,true)],[]) := by
  let atA := max start a
  let atB := secondRound start a b
  let s := pairSample a b
  have beforeA : heads s (fun _ => []) (atA-start) start [false,true] = ([],[false,true]) := by
    apply pending
    intro j hj
    have early : ¬a≤start+j := by dsimp [atA] at hj; omega
    simp [inspect,s,pairSample,early]
  have beforeB : heads s (fun _ => []) (atB-(atA+1)) (atA+1) [true] = ([],[true]) := by
    apply pending
    intro j hj
    have early : ¬b≤atA+1+j := by dsimp [atB,secondRound,atA] at *; omega
    simp [inspect,s,pairSample,early]
  have x : start+(atA-start)=atA := by dsimp [atA]; omega
  have y : atA+1+(atB-(atA+1))=atB := by dsimp [atB,secondRound,atA]; omega
  have len : secondRound start a b+1-start=(atA-start)+((atB-(atA+1)+1)+1) := by
    dsimp [atA,atB,secondRound]; omega
  have serveA (n : Nat) : heads s (fun _ => []) (n+1) atA [false,true] =
      let tail := heads s (fun _ => []) n (atA+1) [true]
      ([(false,false)]++tail.1,tail.2) := by
    simp [heads,s,inspect,pairSample,show a≤atA by apply Nat.le_max_right]
  have serveB : heads s (fun _ => []) 1 atB [true] = ([(true,true)],[]) := by
    simp [heads,s,inspect,pairSample,show b≤atB by apply Nat.le_max_right]
  rw [len,concatenate,beforeA]
  simp only [List.nil_append,x]
  rw [serveA,concatenate,beforeB]
  simp only [List.nil_append,y,serveB]
  rfl

open ActorServiceClock StructuredStreamRenewal
open StructuredStreamRenewal.ReservedExample (profile endOfRow writer)

/-- One fence observation and one FIFO release per cycle of the eight-permit
    calendar. B's first row is already on device. Its second row has a real
    dependency on the first adoption and uses the existing solo reservation. -/
def firstRow (round : Nat) : RowEnd :=
  let retired := 8*round+6
  let checked := doneBy unit (doneBy unit retired .workerBudget+2) .worker
  ⟨doneBy unit checked .owner, checked⟩

def cutService (round : Nat) (bytes : List UInt8) : Service :=
  ⟨fun i grant => if i=0 then some (firstRow round).receipt else some (endOfRow grant).receipt,
    fun _ _ => writer bytes⟩

def cutTime (round : Nat) (bytes : List UInt8) :=
  ((cutService round bytes).frame profile unit 0 0).map FrameEnd.flushed

/-- The branch byte image for the second SSE frame in the two-layer
    tool-return fixture. The first token is tentative until the next row. -/
def frameBytes : List UInt8 := [100,97,116,97,58,32,44,49,50,93,10,10]

private theorem adopt_mono {i j : Nat} (h : i≤j) : (firstRow i).adopted ≤ (firstRow j).adopted := by
  have retire : 8*i+6 ≤ 8*j+6 := by omega
  have permit := (visits_monotone unit .workerBudget retire).2
  have work := (visits_monotone unit .worker (Nat.add_le_add_right permit 2)).2
  exact (visits_monotone unit .owner work).2

set_option maxRecDepth 16384 in
/-- Derive the last safe B retirement visit from the actual first adoption
    and the dependent second decode, byte offers and local flush in this calendar. -/
theorem cut_deadline (r : Nat) :
    ((firstRow r).adopted≤47 ∧ ∃ t≤128, cutTime r frameBytes=some t) ↔ r≤3 := by
  constructor
  · rintro ⟨early,_⟩
    by_cases high : 4≤r
    · have lower := adopt_mono high
      have late : (firstRow 4).adopted=63 := by decide
      omega
    · omega
  · intro h
    have cases' : r=0 ∨ r=1 ∨ r=2 ∨ r=3 := by omega
    rcases cases' with rfl|rfl|rfl|rfl
    · exact ⟨by decide,112,by decide,by decide⟩
    · exact ⟨by decide,112,by decide,by decide⟩
    · exact ⟨by decide,128,by decide,by decide⟩
    · exact ⟨by decide,128,by decide,by decide⟩

theorem rescue_cut (start a b : Nat) :
    let r := secondRound start a b
    ((firstRow r).adopted≤47 ∧ ∃ t≤128, cutTime r frameBytes=some t) ↔
      start+1≤3 ∧ a+1≤3 ∧ b≤3 :=
  (cut_deadline _).trans (two_before ..)

set_option maxRecDepth 16384 in
example :
    ((firstRow (secondRound 2 1 2)).adopted, cutTime (secondRound 2 1 2) frameBytes) = (47,some 128) ∧
    ((firstRow (secondRound 3 1 2)).adopted, cutTime (secondRound 3 1 2) frameBytes) = (63,some 144) ∧
    ((firstRow (secondRound 0 8 2)).adopted, cutTime (secondRound 0 8 2) frameBytes) = (95,some 176) := by decide

/-- Identical delivered callbacks, different real head outcomes. A planner
    required to retire either result on this turn needs another observation. -/
theorem silent_head (k : K) (a b : R) (different : a≠b) (fromCallback : Option R → Option R) :
    ¬ (fromCallback none=some a ∧ fromCallback none=some b) ∧
      inspect [k] (fun _ => some a) ≠ inspect [k] (fun _ => some b) := by
  simp [inspect,different]
  intro h eq
  exact different (Option.some.inj (h.symm.trans eq))

structure Split where
  priorFree : Nat
  aSubmit : Nat
  aDevice : Nat
  aVisibility : Nat
  bSubmit : Nat
  bDevice : Nat
  bVisibility : Nat

def Split.aDone (s : Split) := max s.priorFree s.aSubmit+s.aDevice
def Split.aReadable (s : Split) := s.aDone+s.aVisibility
def Split.bReadable (s : Split) := max s.aDone s.bSubmit+s.bDevice+s.bVisibility

/-- Fence visit starts at 8*i+4 under the reserved unit calendar. -/
def firstProbe (readable : Nat) := (readable+3)/8

theorem phase_bound (readable i : Nat) : firstProbe readable ≤ i ↔ readable ≤ 8*i+4 := by
  unfold firstProbe
  omega

theorem split_deadline (s : Split) (start : Nat) :
    let r := secondRound start (firstProbe s.aReadable) (firstProbe s.bReadable)
    ((firstRow r).adopted≤47 ∧ ∃ t≤128, cutTime r frameBytes=some t) ↔
      start≤2 ∧ s.aReadable≤20 ∧ s.bReadable≤28 := by
  dsimp only
  apply (rescue_cut start (firstProbe s.aReadable) (firstProbe s.bReadable)).trans
  have a := phase_bound s.aReadable 2
  have b := phase_bound s.bReadable 3
  omega

example : let s := Split.mk 0 0 6 2 3 8 1
    (s.aReadable,s.bReadable,firstProbe s.aReadable,firstProbe s.bReadable)=(8,15,1,2) := by decide

/-- Authenticated callbacks stay eligible before the rescue reservation.
    Every successful source describes the original ticket and reply. -/
def threshold (start ready : Nat) (notice : Option Nat) :=
  notice.elim (max start ready) (min (max start ready))

theorem eligible (start ready round : Nat) (notice : Option Nat) :
    threshold start ready notice ≤ round ↔
      (start≤round ∧ ready≤round) ∨ ∃ c, notice=some c ∧ c≤round := by
  cases notice <;> simp [threshold] <;> omega

def admissibleNotice (ready : Nat) (notice : Option Nat) := ∀ c, notice=some c → ready≤c

/-- Reserve the penultimate visit for the older original, the last visit for
    the younger. Each native read of an unresolved original is then terminal
    on its first attempt. Earlier authenticated notices still take effect. -/
theorem last_two_visits (d a b : Nat) (positive : 0<d) (older : a<d) (younger : b≤d)
    (ca cb : Option Nat) :
    a≤d-1 ∧ b≤d ∧
    secondRound 0 (threshold (d-1) a ca) (threshold d b cb) ≤ d := by
  have low (due r : Nat) (ok : r≤due) (c : Option Nat) : threshold due r c ≤ due := by
    cases c <;> simp [threshold, Nat.max_eq_left ok] <;> omega
  have x := low (d-1) a (by omega) ca
  have y := low d b younger cb
  unfold secondRound
  omega

theorem single_inspection_turn (dispatch cost body : Nat) (costly : 0<cost) :
    let budget := TurnBudget.mk dispatch 1 cost body
    budget.covers ⟨dispatch,[cost],body⟩ ∧ ¬budget.covers ⟨dispatch,[cost,cost],body⟩ := by
  simp [TurnBudget.covers,TurnWork.duration]
  omega

def meetsCut (r : Nat) := (firstRow r).adopted≤47 ∧ ∃ t≤128, cutTime r frameBytes=some t

/-- Under independently deliverable notices there is no need to posit an
    upper bound on their delay. Both can remain absent. The physical terminal
    bounds, control turn capacity and successful B service remain necessary. -/
theorem all_delivery_orders (s : Split) (start : Nat) :
    (∀ a≤s.aReadable, ∀ b≤s.bReadable, ∀ ca cb,
      admissibleNotice (firstProbe a) ca → admissibleNotice (firstProbe b) cb →
      meetsCut (secondRound 0 (threshold start (firstProbe a) ca) (threshold start (firstProbe b) cb))) ↔
    start≤2 ∧ s.aReadable≤20 ∧ s.bReadable≤28 := by
  constructor
  · intro all
    have endCut := all s.aReadable (Nat.le_refl _) s.bReadable (Nat.le_refl _) none none
      (by simp [admissibleNotice]) (by simp [admissibleNotice])
    have r := (cut_deadline _).mp endCut
    simp [secondRound,threshold] at r
    have a := phase_bound s.aReadable 2
    have b := phase_bound s.bReadable 3
    omega
  · rintro ⟨S,A,B⟩ a ha b hb ca cb _ _
    apply (cut_deadline _).mpr
    have left := (phase_bound a 2).mpr (Nat.le_trans ha A)
    have right := (phase_bound b 3).mpr (Nat.le_trans hb B)
    have early (r : Nat) (c : Option Nat) : threshold start r c ≤ max start r := by
      cases c <;> simp [threshold] <;> omega
    have x := early (firstProbe a) ca
    have y := early (firstProbe b) cb
    unfold secondRound
    omega

#print axioms same_rounds
#print axioms pair_trace
#print axioms rescue_cut
#print axioms split_deadline
#print axioms last_two_visits
#print axioms single_inspection_turn
#print axioms all_delivery_orders
#print axioms silent_head
end Kontinuum.FifoHeadObservation

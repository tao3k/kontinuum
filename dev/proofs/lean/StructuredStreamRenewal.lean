-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import MaskWorkerCrew

namespace Kontinuum.StructuredStreamRenewal
open ActorServiceClock MaskWorkerCrew StructuredBatch.Delivery

/-- Boundaries of one successful row. Adoption may precede the final CPU
    join when a separate review credit was protected. -/
structure RowEnd where
  adopted : Nat
  joined : Nat

def RowEnd.Within (row : RowEnd) (grant ownerBudget joinBudget : Nat) :=
  row.adopted ≤ grant+ownerBudget ∧ row.joined ≤ grant+joinBudget

/-- Obtain both envelopes from one admitted crew, the actual board and the
    receipt of its original scope. The admitted review bound is needed only
    at full occupancy. Continued service also needs a join at spare width. -/
theorem selected_row (w : Window) (dispatch : Nat → Nat) (jobs : Nat → List Nat)
    (picked : selectHelpers w dispatch jobs = some h)
    (s : Times h) (supply : Within s (uniform (dispatch (h+1)) h)) (actual : List Nat)
    (costs : CostsFit actual (jobs (h+1))) (last joined drain slot : Nat)
    (published : ∃ e ∈ shardEnds s actual, last ≤ w.grant+e)
    (joinBound : joined ≤ last+drain) (slotBound : w.slot = some slot)
    (board : Frontier) (base : Costs) (withinBoard : board.Within ⟨slot,w.gpu,w.older⟩)
    (withinWork : base.Within w.service)
    (reviewDrain : ∀ cap, w.charged+(h+1) = 7 → w.joinDelay = some cap → joined ≤ last+cap) :
    let wake := doneBy w.clock (last+w.visibility) .scan
    let retired := rowRetiredAt w.clock board base wake
    ∃ d, reviewWait w.charged (h+1) retired (some joined) = some d ∧
      (RowEnd.mk (sealedAt w.clock board {base with workerCredit := base.workerCredit+d} wake) joined).Within
        w.grant (w.deadline-w.grant) (lastTime (schedule (uniform (dispatch (h+1)) h) (jobs (h+1)))+drain) := by
  obtain ⟨slot',found,_,serve⟩ := selected_seals w dispatch jobs picked s supply actual costs last published
  have eq := Option.some.inj (found.symm.trans slotBound)
  subst slot'
  obtain ⟨d,delay,onTime,_⟩ := serve board base (some joined) withinBoard withinWork
    (fun cap full bound => ⟨joined,rfl,reviewDrain cap full bound⟩)
  have work := publication_in_budget supply costs w.grant last published
  exact ⟨d,delay,by unfold RowEnd.Within; dsimp only; constructor <;> omega⟩

/-- Successful local offers for B's original operation, indexed by visits
    to B. At visit i there have been i earlier byte offers. A successful
    flush consumes its own visit after all outstanding bytes were accepted. -/
structure Writer where
  frame : List UInt8
  bytes : Nat → Nat
  flush : Nat → Bool

def blocks : Nat → Nat → Nat
  | 0, _ => 0
  | n+1, quantum => n/quantum+1

theorem blocks_suffice (n q : Nat) (positive : 0 < q) : n ≤ blocks n q*q := by
  cases n with
  | zero => simp
  | succ n => exact (Nat.div_lt_iff_lt_mul positive).mp (Nat.lt_succ_self (n/q))

structure WriterBudget where
  maxBytes : Nat
  visitsPerBlock : Nat
  quantum : Nat
  flushVisits : Nat

def WriterBudget.visits (b : WriterBudget) := blocks b.maxBytes b.quantum*b.visitsPerBlock+b.flushVisits

/-- While bytes are owed, each K-visit block retires at least Q of them
    or finishes the image. From exhaustion a live flush succeeds within L
    visits. K includes issue, would-block retries and physical write reaping. -/
structure Writer.Fits (w : Writer) (b : WriterBudget) : Prop where
  size : w.frame.length ≤ b.maxBytes
  usableBlock : 0 < b.visitsPerBlock
  positive : 0 < b.quantum
  bytesProgress : ∀ i < blocks b.maxBytes b.quantum,
    min w.frame.length (capacity w.bytes (i*b.visitsPerBlock)+b.quantum) ≤
      capacity w.bytes ((i+1)*b.visitsPerBlock)
  flushProgress : ∀ i, w.frame.length ≤ capacity w.bytes i →
    (∀ j < i, capacity w.bytes j < w.frame.length) →
    ∃ d < b.flushVisits, w.flush (i+d) = true

def Writer.success (w : Writer) (i : Nat) :=
  decide (w.frame.length ≤ capacity w.bytes i) && w.flush i

def Writer.firstFlush (w : Writer) (b : WriterBudget) := (List.range b.visits).find? w.success

theorem first_flush (w : Writer) (b : WriterBudget) (fits : w.Fits b) :
    ∃ i, w.firstFlush b = some i ∧ i < b.visits ∧
      (trace w.frame w.bytes i).accepted = w.frame ∧
      ∀ n, settle n (trace w.frame w.bytes i) (w.flush i) = StructuredBatch.advance ⟨n,.write⟩ := by
  let count := blocks b.maxBytes b.quantum
  have progress (j : Nat) (hj : j ≤ count) :
      min w.frame.length (j*b.quantum) ≤ capacity w.bytes (j*b.visitsPerBlock) := by
    induction j with
    | zero => simp
    | succ j ih =>
      have before := ih (by omega)
      have next := fits.bytesProgress j (by omega)
      rw [Nat.succ_mul]
      omega
  let endBytes := count*b.visitsPerBlock
  have full : w.frame.length ≤ capacity w.bytes endBytes := by
    have enough := Nat.le_trans fits.size (blocks_suffice b.maxBytes b.quantum fits.positive)
    simpa only [Nat.min_eq_left enough,count,endBytes] using progress count (Nat.le_refl _)
  let complete := fun i => decide (w.frame.length ≤ capacity w.bytes i)
  have earliest : ∃ i ≤ endBytes, w.frame.length ≤ capacity w.bytes i ∧
      ∀ j < i, capacity w.bytes j < w.frame.length := by
    cases candidate : (List.range (endBytes+1)).find? complete with
    | none =>
      have missed := List.find?_range_eq_none.mp candidate endBytes (by omega)
      simp [complete,full] at missed
    | some i =>
      obtain ⟨enough,member,earlier⟩ := List.find?_range_eq_some.mp candidate
      exact ⟨i,Nat.le_of_lt_succ (List.mem_range.mp member),of_decide_eq_true enough,
        fun j hj => by simpa [complete] using earlier j hj⟩
  obtain ⟨i,byEnd,enough,firstComplete⟩ := earliest
  obtain ⟨d,lim,ok⟩ := fits.flushProgress i enough firstComplete
  have later (k : Nat) : capacity w.bytes i ≤ capacity w.bytes (i+k) := by
    induction k with
    | zero => simp
    | succ k ih => exact Nat.le_trans ih (Nat.le_add_right ..)
  have hit : w.success (i+d) = true := by simp [Writer.success,Nat.le_trans enough (later d),ok]
  cases found : w.firstFlush b with
  | none =>
    have no := List.find?_range_eq_none.mp found (i+d) (by
      change i+d < endBytes+b.flushVisits
      omega)
    simp [hit] at no
  | some i =>
    obtain ⟨success,mem,_⟩ := List.find?_range_eq_some.mp found
    obtain ⟨space,flushed⟩ := Bool.and_eq_true_iff.mp success
    have size := of_decide_eq_true space
    exact ⟨i,rfl,List.mem_range.mp mem,by rw [accepted_prefix,List.take_of_length_le size],
      fun n => by simp [settle,residual,List.drop_eq_nil_of_le size,flushed]⟩

/-- Wall time at the end of B's i-th writer visit (zero based). -/
def writerEnd (c : Clock) (sealed i : Nat) := c.stamp (turn (first c sealed) .writer+1+16*i)

theorem writer_turn (c : Clock) (sealed i : Nat) :
    (turn (first c sealed) .writer+16*i)%16 = 15 ∧
    writerEnd c sealed i ≤ sealed+(16*(i+1)+1)*c.gap := by
  have phaseOk := (first_gate (first c sealed) .writer).2.1
  change turn (first c sealed) .writer %16 = 15 at phaseOk
  have head := (visit_bounds c sealed .writer).2
  change c.stamp (turn (first c sealed) .writer+1) ≤ sealed+17*c.gap at head
  have tail := elapsed c (turn (first c sealed) .writer+1) (16*i)
  constructor
  · omega
  · unfold writerEnd
    calc
      _ ≤ sealed + 17*c.gap + 16*i*c.gap := Nat.le_trans tail (Nat.add_le_add_right head _)
      _ = _ := by simp only [Nat.mul_succ,Nat.add_mul,Nat.one_mul]; omega

def WriterBudget.wall (b : WriterBudget) (c : Clock) := (16*b.visits+1)*c.gap

theorem writer_deadline (w : Writer) (b : WriterBudget) (c : Clock) (sealed : Nat) (fits : w.Fits b) :
    ∃ i, w.firstFlush b = some i ∧ writerEnd c sealed i ≤ sealed+b.wall c ∧
      (trace w.frame w.bytes i).accepted = w.frame ∧
      ∀ n, settle n (trace w.frame w.bytes i) (w.flush i) = StructuredBatch.advance ⟨n,.write⟩ := by
  obtain ⟨i,found,small,ordered,done⟩ := first_flush w b fits
  exact ⟨i,found,Nat.le_trans (writer_turn c sealed i).2 (Nat.add_le_add_left
    (Nat.mul_le_mul_right _ (by omega : 16*(i+1)+1 ≤ 16*b.visits+1)) sealed),ordered,done⟩

/-- Even with a byte at every visit, eventual successful flushes admit
    arbitrarily long waits after payload exhaustion. -/
theorem no_uniform_flush (limit : Nat) :
    let w : Writer := ⟨[0],fun _ => 1,fun i => decide (limit < i)⟩
    (∀ t, ∃ d, w.flush (t+d) = true) ∧ (List.range (limit+1)).find? w.success = none := by
  dsimp only
  refine ⟨fun t => ⟨limit+1,by simp; omega⟩,List.find?_range_eq_none.mpr ?_⟩
  intro i before
  simp [Writer.success,show ¬ limit < i by omega]

structure Profile where
  ownerBudget : Nat
  joinBudget : Nat
  io : WriterBudget

/-- First protected worker grant after both durable receipts are present. -/
def regrant (c : Clock) (credit joined : Nat) := doneBy c (max credit joined) .workerBudget

def Profile.interval (p : Profile) (c : Clock) (extra : Nat) :=
  max (p.ownerBudget+extra) p.joinBudget+9*c.gap

def Profile.pairBudget (p : Profile) (c : Clock) := p.interval c 0 + p.interval c (p.io.wall c)

theorem regrant_window (p : Profile) (c : Clock) (row : RowEnd) (grant credit extra : Nat)
    (ready : row.Within grant p.ownerBudget p.joinBudget) (released : credit ≤ row.adopted+extra) :
    max credit row.joined < regrant c credit row.joined ∧
    regrant c credit row.joined ≤ grant+p.interval c extra := by
  have next := (visit_bounds c (max credit row.joined) .workerBudget).2
  change regrant c credit row.joined ≤ max credit row.joined+9*c.gap at next
  obtain ⟨owner,joined⟩ := ready
  exact ⟨(not_before_ready c _ .workerBudget).2,by unfold Profile.interval; omega⟩

structure AdoptedRow where
  adopted : Nat
  joined : Option Nat

def RowEnd.receipt (r : RowEnd) : AdoptedRow := ⟨r.adopted,some r.joined⟩

/-- A missing route may prevent adoption. A missing join can leave an
    already adopted row with a physical crew still outstanding. -/
structure Service where
  rowAt : Nat → Nat → Option AdoptedRow
  writerAt : Nat → Nat → Writer   -- cut ordinal and actual sealing time

structure FrameEnd where
  flushed : Nat
  nextGrant : Option Nat
  deriving DecidableEq

/-- A tentative position keeps the existing cut credit across adoption.
    The next token reads the adopted state at its own ordinal. -/
def Service.tentative (s : Service) (c : Clock) (first grant : Nat) : Nat → Option Nat
  | 0 => some grant
  | n+1 => do
    let t ← s.tentative c first grant n
    let row ← s.rowAt (first+n) t
    let joined ← row.joined
    return regrant c row.adopted joined

def Service.authorizedCut (s : Service) (p : Profile) (c : Clock)
    (k first tentativeCount grant : Nat) : Option FrameEnd := do
  let t ← s.tentative c first grant tentativeCount
  let row ← s.rowAt (first+tentativeCount) t
  let i ← (s.writerAt k row.adopted).firstFlush p.io
  let seen := writerEnd c row.adopted i
  return ⟨seen,row.joined.map (regrant c seen)⟩

/-- The two-position contract of the finite actor fixture. -/
def Service.frame (s : Service) (p : Profile) (c : Clock) (k grant : Nat) :=
  s.authorizedCut p c k (2*k) 1 grant

/-- For any nonempty legal cut, only its last token incurs a writer wait.
    The application's cut decision and successful row supplies are inputs. -/
theorem any_cut (s : Service) (p : Profile) (c : Clock) (k first m grant : Nat)
    (rows : ∀ j ≤ m, ∀ t, s.tentative c first grant j = some t →
      ∃ r : RowEnd, s.rowAt (first+j) t = some r.receipt ∧ r.Within t p.ownerBudget p.joinBudget)
    (sink : ∀ t (r : RowEnd), s.tentative c first grant m = some t →
      s.rowAt (first+m) t = some r.receipt → (s.writerAt k r.adopted).Fits p.io) :
    ∃ seen next, s.authorizedCut p c k first m grant = some ⟨seen,some next⟩ ∧
      seen ≤ grant+m*p.interval c 0+p.ownerBudget+p.io.wall c ∧
      next ≤ grant+m*p.interval c 0+p.interval c (p.io.wall c) := by
  have step (j : Nat) (hj : j ≤ m) : ∃ t, s.tentative c first grant j = some t ∧
      t ≤ grant+j*p.interval c 0 := by
    induction j with
    | zero => exact ⟨grant,rfl,by simp⟩
    | succ j ih =>
      obtain ⟨t,atTime,bound⟩ := ih (by omega)
      obtain ⟨r,row,fit⟩ := rows j (by omega) t atTime
      have renewed := (regrant_window p c r t r.adopted 0 fit (by omega)).2
      exact ⟨regrant c r.adopted r.joined,by simp [Service.tentative,atTime,row,RowEnd.receipt],
        by rw [Nat.succ_mul]; omega⟩
  obtain ⟨t,atTime,mid⟩ := step m (Nat.le_refl _)
  obtain ⟨r,row,fit⟩ := rows m (Nat.le_refl _) t atTime
  obtain ⟨i,hit,flushBound,_,_⟩ := writer_deadline _ _ c r.adopted (sink t r atTime row)
  have ceiling := (regrant_window p c r t _ _ fit flushBound).2
  have owner := fit.1
  exact ⟨writerEnd c r.adopted i,regrant c (writerEnd c r.adopted i) r.joined,
    by simp [Service.authorizedCut,atTime,row,RowEnd.receipt,hit],by omega,by omega⟩

def Service.grantAt (s : Service) (p : Profile) (c : Clock) (initial : Nat) : Nat → Option Nat
  | 0 => some initial
  | k+1 => do
    let t ← s.grantAt p c initial k
    let e ← s.frame p c k t
    e.nextGrant

theorem flush_before_join (s : Service) (p : Profile) (c : Clock) (k t sealed : Nat)
    (a : RowEnd) (firstRow : s.rowAt (2*k) t = some a.receipt)
    (secondRow : s.rowAt (2*k+1) (regrant c a.adopted a.joined) = some ⟨sealed,none⟩)
    (io : (s.writerAt k sealed).Fits p.io) :
    ∃ seen, s.frame p c k t = some ⟨seen,none⟩ ∧ seen ≤ sealed+p.io.wall c := by
  obtain ⟨i,hit,inTime,_,_⟩ := writer_deadline _ _ c sealed io
  exact ⟨_,by simp [Service.frame,Service.authorizedCut,Service.tentative,firstRow,RowEnd.receipt,secondRow,hit],inTime⟩

/-- Only the two row responses at their actual grant times, and service
    of the resulting frame, are needed. The two join/credit waits overlap. -/
theorem frame_progress (s : Service) (p : Profile) (c : Clock) (k grant : Nat)
    (a b : RowEnd) (firstRow : s.rowAt (2*k) grant = some a.receipt)
    (firstFits : a.Within grant p.ownerBudget p.joinBudget)
    (secondRow : s.rowAt (2*k+1) (regrant c a.adopted a.joined) = some b.receipt)
    (secondFits : b.Within (regrant c a.adopted a.joined) p.ownerBudget p.joinBudget)
    (io : (s.writerAt k b.adopted).Fits p.io) :
    ∃ seen renewed, s.frame p c k grant = some ⟨seen,some renewed⟩ ∧
      seen ≤ grant+p.interval c 0+p.ownerBudget+p.io.wall c ∧
      max seen b.joined < renewed ∧ renewed ≤ grant+p.pairBudget c := by
  obtain ⟨i,first,ioTime,_,_⟩ := writer_deadline _ _ c b.adopted io
  let seen := writerEnd c b.adopted i
  have mid := (regrant_window p c a grant a.adopted 0 firstFits (by omega)).2
  have next := regrant_window p c b _ seen (p.io.wall c) secondFits ioTime
  have owner := secondFits.1
  refine ⟨seen,regrant c seen b.joined,by simp [Service.frame,Service.authorizedCut,Service.tentative,
    firstRow,RowEnd.receipt,secondRow,first,seen],?_,next.1,?_⟩
  · change seen ≤ _
    change seen ≤ _ at ioTime
    omega
  · unfold Profile.pairBudget
    exact Nat.le_trans next.2 (by omega)

/-- Quantification is restricted to reachable grant instants over the
    requested horizon. The second row and writer owe service only after
    their own upstream events. No bound on the peer's writer or join. -/
theorem horizon (s : Service) (p : Profile) (c : Clock) (initial count : Nat)
    (supply : ∀ k < count, ∀ t, s.grantAt p c initial k = some t →
      ∃ a b : RowEnd, s.rowAt (2*k) t = some a.receipt ∧ a.Within t p.ownerBudget p.joinBudget ∧
        s.rowAt (2*k+1) (regrant c a.adopted a.joined) = some b.receipt ∧
        b.Within (regrant c a.adopted a.joined) p.ownerBudget p.joinBudget ∧
        (s.writerAt k b.adopted).Fits p.io) :
    (∀ k ≤ count, ∃ t, s.grantAt p c initial k = some t ∧ t ≤ initial+k*p.pairBudget c) ∧
    ∀ k < count, ∃ t e, s.grantAt p c initial k = some t ∧ s.frame p c k t = some e ∧
      e.flushed ≤ initial+k*p.pairBudget c+p.interval c 0+p.ownerBudget+p.io.wall c := by
  have recur (k t : Nat) (hk : k < count) (atGrant : s.grantAt p c initial k = some t) :
      ∃ seen renewed, s.frame p c k t = some ⟨seen,some renewed⟩ ∧
        seen ≤ t+p.interval c 0+p.ownerBudget+p.io.wall c ∧ renewed ≤ t+p.pairBudget c := by
    obtain ⟨a,b,one,w1,two,w2,io⟩ := supply k hk t atGrant
    obtain ⟨seen,renewed,result,flushed,_,next⟩ := frame_progress s p c k t a b one w1 two w2 io
    exact ⟨seen,renewed,result,flushed,next⟩
  have grants (k : Nat) (hk : k ≤ count) :
      ∃ t, s.grantAt p c initial k = some t ∧ t ≤ initial+k*p.pairBudget c := by
    induction k with
    | zero => exact ⟨initial,rfl,by simp⟩
    | succ k ih =>
      obtain ⟨t,atGrant,bound⟩ := ih (by omega)
      obtain ⟨seen,renewed,result,_,next⟩ := recur k t (by omega) atGrant
      exact ⟨renewed,by simp [Service.grantAt,atGrant,result],by rw [Nat.succ_mul]; omega⟩
  refine ⟨grants,?_⟩
  intro k hk
  obtain ⟨t,atGrant,bound⟩ := grants k (by omega)
  obtain ⟨seen,renewed,result,observed,_⟩ := recur k t hk atGrant
  exact ⟨t,⟨seen,some renewed⟩,atGrant,result,by dsimp only; omega⟩

namespace ReservedExample
open DirectMaskReservation

def profile : Profile := ⟨89,13,⟨12,1,6,1⟩⟩
private def work : Costs := {bCost with pack := 4}
private def window (g : Nat) : Window := ⟨unit,5,g,g+89,g,g,some g,some 3,0,work⟩
private def dispatch (_ : Nat) := 0
private def jobs (_ : Nat) := [5,5,5]

/-- On every absolute grant the same solo reservation fits. Both the slot
    and the previously submitted GPU/FIFO work are available by this grant. -/
private theorem picks_two (g : Nat) : selectHelpers (window g) dispatch jobs = some 1 := by
  apply (selected_crew ..).2
  refine ⟨by decide,?_,?_⟩
  · simp [eligible,window,reviewWait,dispatch,jobs,choose,firstSlot,ceiling,
      LineageAttention.Admission.finish,gates,route,maskReady,staged,work,bCost,unit,ActorServiceClock.uniform,
      schedule,MaskWorkerCrew.uniform,claim,insertTime,lastTime]
    omega
  · intro i small
    have z : i = 0 := by omega
    subst i
    simp [eligible,window,reviewWait,dispatch,jobs,choose,firstSlot,ceiling,
      LineageAttention.Admission.finish,gates,route,maskReady,staged,work,bCost,unit,ActorServiceClock.uniform,
      schedule,MaskWorkerCrew.uniform,claim,lastTime]
    omega

def endOfRow (g : Nat) : RowEnd :=
  ⟨sealedAt unit ⟨g,g,g⟩ work (doneBy unit (g+10) .scan),g+13⟩

theorem within (g : Nat) : (endOfRow g).Within g profile.ownerBudget profile.joinBudget := by
  let w := window g
  let lanes := MaskWorkerCrew.uniform 0 1
  have supply : Within lanes lanes := .more (by decide) (.one (by decide))
  have budget : CostsFit (jobs 2) (jobs 2) := .cons (by decide) (.cons (by decide) (.cons (by decide) .nil))
  have publish : ∃ e ∈ shardEnds lanes (jobs 2), g+10 ≤ g+e := ⟨10,by decide,by omega⟩
  obtain ⟨d,residual,limit⟩ := selected_row w dispatch jobs (picks_two g) lanes supply _ budget
    (g+10) (g+13) 3 g publish (by omega) rfl ⟨g,g,g⟩ work (by simp [Frontier.Within,w,window])
    (by simp [Costs.Within,w,window]) (by intro cap _ h; have : cap = 3 := Option.some.inj h.symm; omega)
  have age := publish_to_retirement unit ⟨g,g,g⟩ work (g+10) 0
  change (some ((g+13)-rowRetiredAt unit ⟨g,g,g⟩ work (doneBy unit (g+10+0) .scan))) = some d at residual
  have zero : d = 0 := by have := Option.some.inj residual; omega
  subst d
  simpa [endOfRow,profile,window,w,dispatch,jobs,schedule,MaskWorkerCrew.uniform,claim,insertTime,lastTime] using limit

def writer (bytes : List UInt8) : Writer :=
  ⟨bytes,fun _ => 6,fun i => decide (bytes.length ≤ 6*i)⟩

theorem writer_fits (f : List UInt8) (size : f.length ≤ 12) : (writer f).Fits profile.io := by
  have cap (i : Nat) : capacity (writer f).bytes i = 6*i := by
    induction i with
    | zero => rfl
    | succ i ih => rw [capacity,ih,Nat.mul_succ]; rfl
  refine ⟨size,by decide,by decide,?_,?_⟩
  · intro i _
    change min f.length (capacity (writer f).bytes (i*1)+6) ≤ capacity (writer f).bytes ((i+1)*1)
    simp only [cap,Nat.mul_succ]
    exact Nat.min_le_right ..
  · intro i enough _
    rw [cap] at enough
    change f.length ≤ 6*i at enough
    exact ⟨0,by decide,by simp [writer,enough]⟩

def service (frames : Nat → List UInt8) : Service :=
  ⟨fun _ t => some (endOfRow t).receipt,fun k _ => writer (frames k)⟩

/-- Non-vacuous recurring scenario from the selected crew all the way
    through the framed byte trace, for any horizon of admitted live cuts. -/
theorem every_cut (frames : Nat → List UInt8) (initial count : Nat)
    (fits : ∀ k < count, (frames k).length ≤ 12) :
    ∀ k < count, ∃ t e, (service frames).grantAt profile unit initial k = some t ∧
      (service frames).frame profile unit k t = some e ∧ e.flushed ≤ initial+k*245+236 := by
  have guarantee := (horizon (service frames) profile unit initial count (by
    intro k hk t _
    let a := endOfRow t
    let mid := regrant unit a.adopted a.joined
    exact ⟨a,endOfRow mid,rfl,within t,rfl,within mid,writer_fits _ (fits k hk)⟩)).2
  exact fun k hk => by
    obtain ⟨t,e,atGrant,result,bound⟩ := guarantee k hk
    exact ⟨t,e,atGrant,result,by
      change e.flushed ≤ initial+k*245+98+89+49 at bound
      omega⟩

example : profile.io.visits = 3 ∧ profile.io.wall unit = 49 ∧ profile.interval unit 0 = 98 ∧
    profile.interval unit (profile.io.wall unit) = 147 ∧ profile.pairBudget unit = 245 := by decide

end ReservedExample

namespace Terminal

/-- Step C appends an event to the end of a Scheme list while holding the
    request mutex. Count traversed old cons cells over a burst with no pops. -/
def traversed (backlog : Nat) : Nat → Nat
  | 0 => 0
  | n+1 => traversed backlog n + (backlog+n)

theorem append_cost (backlog n : Nat) :
    traversed backlog n = n*backlog + (List.range n).sum := by
  induction n with
  | zero => simp [traversed]
  | succ n ih => simp [traversed,ih,Nat.succ_mul,List.range_succ]; omega

/-- Space conservation while one scheduler publishes a burst and the worker
    removes entries. Actual wakeup also needs a scheduled producer turn. -/
theorem space_for_posts (occupied burst capacity takes : Nat) :
    occupied + burst ≤ capacity + takes ↔ occupied + burst - capacity ≤ takes := by omega

example : 4096 + 1 - 4096 = (1 : Nat) := by decide

def doneFrame : List UInt8 := "data: [DONE]\n\n".toUTF8.data.toList
example : doneFrame.length = 14 := by decide

def frames (metadata : Option (List UInt8)) := metadata.toList ++ [doneFrame]

/-- The connection writer starts each image after the previous local flush.
    The supplied adapter reports byte progress relative to that start time. -/
def drain (clock : Clock) (provider : Nat → List UInt8 → Writer)
    (budget : List UInt8 → WriterBudget) (start : Nat) :
    List (List UInt8) → Option (Nat × List UInt8)
  | [] => some (start,[])
  | image :: rest => do
    let w := provider start image
    guard (w.frame = image)
    let i ← w.firstFlush (budget image)
    let (finish,tail) ← drain clock provider budget (writerEnd clock start i) rest
    return (finish,(trace image w.bytes i).accepted ++ tail)

theorem drain_exact (clock : Clock) (provider : Nat → List UInt8 → Writer)
    (budget : List UInt8 → WriterBudget) (start : Nat) (images : List (List UInt8))
    (supply : ∀ image ∈ images, ∀ t, (provider t image).frame = image ∧
      (provider t image).Fits (budget image)) :
    ∃ finish, drain clock provider budget start images = some (finish,images.flatten) ∧
      finish ≤ start + (images.map (fun f => (budget f).wall clock)).sum := by
  induction images generalizing start with
  | nil => exact ⟨start,rfl,by simp⟩
  | cons f fs ih =>
    obtain ⟨same,fits⟩ := supply f (by simp) start
    obtain ⟨i,found,within,bytes,_⟩ := writer_deadline _ _ clock start fits
    obtain ⟨finish,tail,bound⟩ := ih (writerEnd clock start i) (fun g mem => supply g (by simp [mem]))
    rw [same] at bytes
    exact ⟨finish,by simp [drain,guard,same,found,tail,bytes],by simp only [List.map_cons,List.sum_cons]; omega⟩

/-- Compose real row grants and data flush with an already reserved end
    record. The final-data watermark and publication of the end record may
    arrive in either order. No new decode is granted after this final cut. -/
theorem after_last_cut (dataFrames : Nat → List UInt8) (initial last published : Nat)
    (fitData : ∀ k < last+1, (dataFrames k).length ≤ 12)
    (metadata : Option (List UInt8)) (provider : Nat → List UInt8 → Writer)
    (budget : List UInt8 → WriterBudget)
    (supply : ∀ f ∈ frames metadata, ∀ t, (provider t f).frame = f ∧ (provider t f).Fits (budget f)) :
    ∃ grant receipt finish,
      (ReservedExample.service dataFrames).grantAt ReservedExample.profile unit initial last = some grant ∧
      (ReservedExample.service dataFrames).frame ReservedExample.profile unit last grant = some receipt ∧
      drain unit provider budget (max receipt.flushed published) (frames metadata) =
        some (finish,(frames metadata).flatten) ∧
      finish ≤ max (initial+last*245+236) published + ((frames metadata).map (fun f => (budget f).wall unit)).sum := by
  obtain ⟨g,r,gr,fr,byTime⟩ := ReservedExample.every_cut dataFrames initial (last+1) fitData last (by omega)
  obtain ⟨fin,out,bound⟩ := drain_exact unit provider budget (max r.flushed published) (frames metadata) supply
  exact ⟨g,r,fin,gr,fr,out,by omega⟩

end Terminal

#print axioms Terminal.after_last_cut

#print axioms selected_row
#print axioms writer_deadline
#print axioms any_cut
#print axioms horizon
#print axioms ReservedExample.every_cut
end Kontinuum.StructuredStreamRenewal

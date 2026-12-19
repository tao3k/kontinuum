-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import CowTimerCasInbox

namespace Kontinuum.CowTimerWatch
open CowWakeHelp
open Slice3B2AtomicsChaseLev (AtomicBoxState atomicCas atomicExchange)

/-- The shard establishes this immutable binding before the owner can park.
    tag denotes a fresh pinned object identity for this physical slot lease. -/
structure Watch where
  epoch : Nat
  index : Nat
  tag : Nat
  offer : Offer
  consumed : Nat
  deadline : Nat
  deriving DecidableEq

def armed (w : Watch) := 2*w.tag + 1
def ready (w : Watch) := 2*w.tag + 2

/-- Scoped seal-log length and retained row-receipt component, as in the
    parked-join work revision. Reading only the log would miss the last wake. -/
def observe (w : Watch) (epoch pos now : Nat) (d : CowSealDiscovery.Root) (rowPaid : Bool) :=
  if w.epoch = epoch ∧ w.index = pos ∧ w.offer.wait.scope = d.scope ∧
      w.consumed < d.log.size + rowPaid.toNat ∧ w.deadline ≤ now then
    some (⟨w.offer,timerNode w.deadline⟩ : Alarm)
  else none

theorem seal_supplies_alarm (w : Watch) (d : CowSealDiscovery.Root) (im : SealedCowOutbox.Image)
    (scope : w.offer.wait.scope = d.scope) (same : im.key.scope = d.scope)
    (fresh : d.position im.key.producer = none) (atTail : w.consumed = d.log.size)
    (dueNow : w.deadline ≤ now) :
    observe w w.epoch w.index now (CowSealDiscovery.publish d im) false =
      some ⟨w.offer,timerNode w.deadline⟩ := by
  simp [observe,CowSealDiscovery.publish,same,fresh,scope,atTail,dueNow]

theorem row_supplies_alarm (w : Watch) (d : CowSealDiscovery.Root)
    (scope : w.offer.wait.scope = d.scope) (atTail : w.consumed = d.log.size)
    (dueNow : w.deadline ≤ now) :
    observe w w.epoch w.index now d false = none ∧
    observe w w.epoch w.index now d true = some ⟨w.offer,timerNode w.deadline⟩ := by
  simp [observe,scope,atTail,dueNow]

/-- The target can be read after other seals have arrived. The pinned
    ordinal still names the original image at the acquired cut. -/
theorem retained_seal_supplies_alarm (w : Watch) (d : CowSealDiscovery.Root)
    (record : CowSealDiscovery.recorded d i im) (unconsumed : w.consumed ≤ i)
    (scope : w.offer.wait.scope = d.scope) (dueNow : w.deadline ≤ now) (paid : Bool) :
    observe w w.epoch w.index now d paid = some ⟨w.offer,timerNode w.deadline⟩ := by
  have below := (Array.getElem?_eq_some_iff.mp record.2).1
  have newer : w.consumed < d.log.size + paid.toNat := by omega
  simp [observe,scope,newer,dueNow]

/-- The monotone per-wait cell is shared by hint and audit. The ready value
    identifies the very same immutable descriptor, including its alarm. -/
def adopt (s : AtomicBoxState) (w : Watch) := (atomicCas s (armed w) (ready w)).1

theorem adopt_or_join (w : Watch) (s : AtomicBoxState)
    (current : s.slot = armed w ∨ s.slot = ready w) :
    (adopt s w).slot = ready w ∧ adopt (adopt s w) w = adopt s w := by
  have ne : ready w ≠ armed w := by simp [ready,armed]
  have finish : (adopt s w).slot = ready w := by
    rcases current with h | h <;> simp [adopt,atomicCas,h,beq_false_of_ne ne]
  refine ⟨finish,?_⟩
  have miss : (adopt s w).slot ≠ armed w := finish ▸ ne
  change (atomicCas (adopt s w) (armed w) (ready w)).1 = adopt s w
  rw [Slice3B2AtomicsChaseLev.srfi230_cas_failure_preserves_state _ _ _ miss]

theorem stale_after_rebind (old new : Watch) (different : old.tag ≠ new.tag)
    (fresh : s.slot = armed new ∨ s.slot = ready new) : adopt s old = s := by
  have ne : s.slot ≠ armed old := by rcases fresh with h | h <;> simp_all [armed,ready] <;> omega
  exact congrArg Prod.fst (Slice3B2AtomicsChaseLev.srfi230_cas_failure_preserves_state s _ _ ne)

/-- Once the pre-acknowledged watch covers the exact activation, the optional
    push is single-attempt. Losing it releases the producer from this retry
    loop. Normal producer exit still needs the original home receipt. -/
def retryHint (admission : Option Watch) (original : Watch) (expected returned : Nat) :=
  expected != returned && !(admission.any (fun w => w == original))

theorem admitted_sender_never_retries (w : Watch) (expected returned : Nat) :
    retryHint (some w) w expected returned = false := by simp [retryHint]

/-- An adopter stopped after the seat CAS contributes no home steps. Once
    reservation resolves the original ordinal, any qualified helper suffices. -/
theorem service_after_adoption (w : Watch) (s : AtomicBoxState)
    (live : s.slot = armed w ∨ s.slot = ready w) (k : Ticket) (xs : List Turn)
    (enough : 3 ≤ visits xs) (same : w.offer = (⟨k.wait,k.node⟩ : Offer)) :
    let last := if (adopt s w).slot = ready w ∧ w.offer = (⟨k.wait,k.node⟩ : Offer)
        then xs.foldl (runTurn k) {} else ({} : Slot)
    last.ack = true ∧ last.links = 1 := by
  have done := independent_completion k xs {} (by simp [Valid]) (by simpa [remaining] using enough)
  simpa [(adopt_or_join w s live).1,same] using And.intro done.1 done.2.1

/-- Each qualified quantum serves at most one bounded unit of hot work or
    issues one indexed probe. Even a retry/arrival cannot reset remaining. -/
def following (size pos : Nat) := if pos+1 < size then pos+1 else 0
def ahead (size pos target : Nat) := if pos ≤ target then target-pos else size-pos+target
def rank (size quota pos target left : Nat) := ahead size pos target * (quota+1) + left+1

def probes (size quota pos left : Nat) : List Bool → List Nat
  | [] => []
  | hot :: rest =>
    if hot && left > 0 then probes size quota pos (left-1) rest
    else pos :: probes size quota (following size pos) quota rest

theorem visits_by_rank (schedule : List Bool) (hp : pos < size) (ht : target < size)
    (budget : rank size quota pos target left ≤ schedule.length) :
    target ∈ probes size quota pos left schedule := by
  induction schedule generalizing pos left with
  | nil => simp [rank] at budget
  | cons hot rest ih =>
    simp only [List.length_cons] at budget
    rw [probes]
    split
    next b =>
      have l : 0 < left := by simpa using (Bool.and_eq_true_iff.mp b).2
      apply ih hp
      simp only [rank] at budget ⊢
      omega
    next =>
      by_cases eq : pos = target
      · simp [eq]
      · apply List.mem_cons_of_mem
        have nextOk : following size pos < size := by unfold following; split <;> omega
        have shrink : ahead size (following size pos) target + 1 = ahead size pos target := by
          simp only [following,ahead]; split <;> split <;> split <;> omega
        apply ih nextOk
        simp only [rank] at budget ⊢
        rw [← shrink,Nat.add_mul] at budget
        simp only [Nat.one_mul] at budget
        omega

theorem full_lap_bound (hp : pos < size) (ht : target < size) (hl : left ≤ quota) :
    rank size quota pos target left ≤ size * (quota+1) := by
  have steps : ahead size pos target + 1 ≤ size := by unfold ahead; split <;> omega
  have h := Nat.mul_le_mul_right (quota+1) steps
  rw [Nat.add_mul,Nat.one_mul] at h
  unfold rank
  omega

/-- Use the addressed bank, actual scoped root and terminal publication.
    Probing hot seats cannot stop the cursor from reaching the cold seat. -/
def readAt (bank : Nat → Option Watch) (epoch now : Nat)
    (evidence : Nat → CowSealDiscovery.Root × Bool) (pos : Nat) := do
  let w ← bank pos
  let (d,paid) := evidence pos
  observe w epoch pos now d paid

/-- Concurrent seal commits between the two acquires cannot hide an earlier
    ordinal or change which attempt is being inspected. -/
private theorem laterCuts (d : CowSealDiscovery.Root) (xs : List SealedCowOutbox.Image)
    (h : CowSealDiscovery.recorded d i im) :
    (xs.foldl CowSealDiscovery.publish d).scope = d.scope ∧
      CowSealDiscovery.recorded (xs.foldl CowSealDiscovery.publish d) i im := by
  induction xs generalizing d with
  | nil => exact ⟨rfl,h⟩
  | cons x rest ih =>
    have next := ih _ (CowSealDiscovery.survives_publication h x)
    have scope : (CowSealDiscovery.publish d x).scope = d.scope := by
      unfold CowSealDiscovery.publish; split <;> rfl
    exact ⟨next.1.trans scope,next.2⟩

theorem cold_found (bank : Nat → Option Watch) (w : Watch) (d : CowSealDiscovery.Root)
    (im : SealedCowOutbox.Image) (evidence : Nat → CowSealDiscovery.Root × Bool)
    (intervening : List SealedCowOutbox.Image) (paid : Bool)
    (registered : bank w.index = some w)
    (acquired : evidence w.index = (intervening.foldl CowSealDiscovery.publish (CowSealDiscovery.publish d im),paid))
    (scope : w.offer.wait.scope = d.scope) (same : im.key.scope = d.scope)
    (fresh : d.position im.key.producer = none) (atTail : w.consumed = d.log.size)
    (ripe : w.deadline ≤ now) (schedule : List Bool) (hp : pos < size) (hw : w.index < size)
    (enough : rank size quota pos w.index left ≤ schedule.length) :
    (⟨w.offer,timerNode w.deadline⟩ : Alarm) ∈
      (probes size quota pos left schedule).filterMap (readAt bank w.epoch now evidence) := by
  apply List.mem_filterMap.mpr
  refine ⟨w.index,visits_by_rank schedule hp hw enough,?_⟩
  have keep := laterCuts _ intervening (CowSealDiscovery.publishes_before_exit same fresh)
  have owner : (CowSealDiscovery.publish d im).scope = d.scope := by simp [CowSealDiscovery.publish,same,fresh]
  simpa [readAt,registered,acquired] using
    retained_seal_supplies_alarm w _ keep.2 (Nat.le_of_eq atTail) (scope.trans (keep.1.trans owner).symm) ripe paid

/-- Root-only counterexecution. Each round the hot CAS wins, cold compares
    against its saved old head and loses, then a serviced shard takes hot. -/
def losingRound (b : AtomicBoxState) :=
  let hot := (atomicCas b b.slot (b.slot+1)).1
  let cold := atomicCas hot b.slot (b.slot+2)
  let cut := atomicExchange cold.1 (b.slot+3)
  (cut.1, cold.2 == b.slot || cut.2 == b.slot+2)

def anyColdInCuts (b : AtomicBoxState) : Nat → Bool
  | 0 => false
  | n+1 => let (next,seen) := losingRound b; seen || anyColdInCuts next n

theorem root_only_starves (b : AtomicBoxState) (n : Nat) : anyColdInCuts b n = false := by
  induction n generalizing b with
  | zero => rfl
  | succ n ih => simp [anyColdInCuts,losingRound,atomicCas,atomicExchange,ih]

/-- All three parked generations use the protected route through an entirely
    hot schedule. The retained row receipt is the sole new evidence on turn 3. -/
private def serve (t : Ticket) (consumed : Nat) (evidence : CowSealDiscovery.Root) (row : Bool) : Bool := Id.run do
  let w : Watch := ⟨4,2,t.ordinal,⟨t.wait,t.node⟩,consumed,10⟩
  let bank := fun i => if i = w.index then some w else none
  let reads := (probes 3 2 0 2 (List.replicate 9 true)).filterMap
    (readAt bank w.epoch 16 (fun _ => (evidence,row)))
  let some a := reads.head? | return false
  let box : AtomicBoxState := ⟨armed w,false,true,[]⟩
  let cell := adopt box w
  if cell.slot != ready w then return false
  let home : Directory := ⟨t.ordinal,fun _ => none⟩
  let some k := (tryReserve home home.tail w.offer a.who true true).atWait w.offer.wait | return false
  let linked := ([.helper,.helper,.helper] : List Turn).foldl (runTurn k) {}
  let worker : PoolAdmissionWake.Ready Slot := ⟨PoolAdmissionWake.phase 31,[],[],false,linked⟩
  let done := PoolAdmissionWake.boundary (fun s => act k t s .take) [] worker
  return done.ran && done.engine.ack && done.engine.links == 1 && done.engine.takes == 1 &&
    (act k t done.engine .link).links == done.engine.links

set_option maxRecDepth 8192 in
set_option maxHeartbeats 3000000 in
theorem hot_root_42 : paused42WithEvidence false serve = none ∧ paused42WithEvidence true serve = some true := by
  constructor <;> cbv

end Kontinuum.CowTimerWatch

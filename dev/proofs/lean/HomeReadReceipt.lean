-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import HomeEntryRead
import MetalReceiptCustody

namespace Kontinuum.HomeReadReceipt
open ShardTicketPublication (Ticket)
open GambitActorHandoff (RowOrigin)
open MetalReceiptCustody (Receipt)
open HomeEntryRead (Entry Address)

structure Key where
  entry : Entry
  pageGen : Nat
  ticket : Ticket
  row : RowOrigin
  destinationGen : Nat
  deriving DecidableEq

inductive Result | word (value : Nat) | failed deriving DecidableEq
inductive Storage | reserved | sealed (out : Result) | collected deriving DecidableEq
structure State where
  storage : Storage := .reserved
  adopted : Option Result := none
  drained : Bool := false
  deriving DecidableEq

/-- Only a queue-owner acquisition of the retained destination supplies an image.
    A carrier notice carries no payload or authority. -/
structure Image where
  owner : Key
  read : HomeEntryRead.S
  hostReadable : Bool

def decode (k : Key) (r : Receipt) (buf : Image) : Option Result := do
  if r.original != k.ticket || r.native != k.row then none
  else if r.status == 2 then some .failed
  else if r.status == 1 && buf.owner == k && buf.hostReadable then
    match buf.read.phase with
    | .executed g v => if g == k.pageGen then some (.word v) else none
    | _ => none
  else none

def sealResult (k addressed : Key) (terminal : Option Receipt) (buf : Image) (s : State) :=
  if addressed ≠ k then s else
  match s.storage, terminal.bind (decode k · buf) with
  | .reserved, some out => {s with storage := .sealed out}
  | _, _ => s

/-- Draining and adopting can happen in either order after sealing. Each turn
    addresses a pinned keyed record. Reuse of a native slot never rebinds it. -/
inductive Op | adopt | drain (fifoEpoch : Nat) | collect | notice
def visit (k candidate : Key) (s : State) (op : Op) : State :=
  if candidate ≠ k then s else
    match s.storage with
    | .sealed out =>
      match op with
      | .adopt => {s with adopted := some out}
      | .drain epoch => if epoch = k.row.epoch then {s with drained := true} else s
      | .collect => if s.drained && s.adopted == some out then {s with storage := .collected} else s
      | .notice => s
    | _ => s

def originalTerminal (k : Key) (x : MetalReceiptCustody.Exit) :=
  (MetalReceiptCustody.submit (MetalReceiptCustody.reserved k.ticket k.row) >>=
    MetalReceiptCustody.observe x >>= MetalReceiptCustody.capture) >>= MetalReceiptCustody.hint

/-- Native FIFO service is downstream of payload custody. Derive the drain
    acknowledgement from the original supplier row, including its status. -/
def retireOriginal (k : Key) (s : State) (r : MetalReceiptCustody.Record) (fifo : Nat) :
    Option (MetalReceiptCustody.Record × State) := do
  let .sealed out := s.storage | none
  let receipt ← MetalReceiptCustody.hint r
  let expected : Int := match out with | .word _ => 1 | .failed => 2
  if receipt ≠ ⟨k.ticket,k.row,expected⟩ then none else
    let retired ← MetalReceiptCustody.drain fifo r
    return (retired,visit k k s (.drain fifo))

theorem native_release_needs_result (k : Key) (r : MetalReceiptCustody.Record) (fifo : Nat) :
    retireOriginal k {} r fifo = none := rfl

theorem original_drain_composes (k : Key) (out : Result) (x : MetalReceiptCustody.Exit)
    (agrees : (match out with | .word _ => (1:Int) | .failed => 2) =
        (match x with | .success => (1:Int) | .failed => 2)) :
    ∃ r, (MetalReceiptCustody.submit (MetalReceiptCustody.reserved k.ticket k.row) >>=
        MetalReceiptCustody.observe x >>= MetalReceiptCustody.capture) = some r ∧
      retireOriginal k ⟨.sealed out,none,false⟩ r k.row.epoch =
        some ({r with drained := true},⟨.sealed out,none,true⟩) := by
  obtain ⟨built,observed,drain⟩ := MetalReceiptCustody.recorded_before_hint k.ticket k.row x
  refine ⟨_,built,?_⟩
  cases x with
  | success =>
    change MetalReceiptCustody.hint _ = some ⟨k.ticket,k.row,1⟩ at observed
    cases out <;> simp at agrees <;> simp [retireOriginal,observed,drain,visit]
  | failed =>
    change MetalReceiptCustody.hint _ = some ⟨k.ticket,k.row,2⟩ at observed
    cases out <;> simp at agrees <;> simp [retireOriginal,observed,drain,visit]

private theorem terminal (k : Key) (x : MetalReceiptCustody.Exit) :
    originalTerminal k x = some ⟨k.ticket,k.row,match x with | .success => 1 | .failed => 2⟩ := by
  obtain ⟨producer,observed,_⟩ := MetalReceiptCustody.recorded_before_hint k.ticket k.row x
  unfold originalTerminal
  rw [producer]
  cases x <;> exact observed

def executed (k : Key) (kv : Nat → Address → Nat) : Image :=
  ⟨k,HomeEntryRead.transition k.entry kv ⟨.issued k.pageGen,1,0⟩ .perform,true⟩

theorem seal_from_original (k : Key) (kv : Nat → Address → Nat) (badBytes : Image) :
    let img := executed k kv
    let out := Result.word (kv k.pageGen k.entry.addr)
    img.read.reads = 1 ∧
    sealResult k k (originalTerminal k .success) img {} = ⟨.sealed out,none,false⟩ ∧
    sealResult k k (originalTerminal k .success) {img with hostReadable := false} {} = {} ∧
    sealResult k k (originalTerminal k .failed) badBytes {} = ⟨.sealed .failed,none,false⟩ := by
  simp [terminal,sealResult,decode,executed,HomeEntryRead.transition]

theorem reject_other_destination (k other : Key) (kv : Nat → Address → Nat) (h : other ≠ k) :
    sealResult k k (originalTerminal k .success) (executed other kv) {} = {} := by
  simp [terminal,sealResult,decode,executed,h]

theorem value_agrees (k : Key) (r : Receipt) (buf : Image) (v : Nat) (kv : Nat → Address → Nat)
    (ok : HomeEntryRead.Valid buf.owner.entry kv buf.read)
    (accepted : decode k r buf = some (.word v)) : v = kv k.pageGen k.entry.addr := by
  unfold decode at accepted
  split at accepted
  · simp at accepted
  split at accepted
  · simp at accepted
  split at accepted
  next h =>
    simp only [Bool.and_eq_true_iff,beq_iff_eq] at h
    obtain ⟨⟨_,same⟩,_⟩ := h
    cases ph : buf.read.phase <;> simp [ph] at accepted
    rename_i g val
    simp only [HomeEntryRead.Valid,ph] at ok
    simpa [same,accepted.1,accepted.2] using ok.2.2
  next => contradiction

def consistent (out : Result) (s : State) : Prop :=
  (s.storage = .sealed out ∨ (s.storage = .collected ∧ s.adopted = some out ∧ s.drained = true)) ∧
  (s.adopted = none ∨ s.adopted = some out)

private theorem keep (k c : Key) (out : Result) (s : State) (op : Op)
    (ok : consistent out s) : consistent out (visit k c s op) := by
  by_cases key : c = k
  · obtain ⟨storage,home⟩ := ok
    rcases storage with kept | ⟨gone,adopted,drained⟩
    · cases op <;> simp_all [visit,consistent] <;> split <;> simp_all
    · simp_all [visit,consistent]
  · simpa [visit,key] using ok

theorem interleavings_after_seal (k : Key) (out : Result) (events : List (Key × Op)) :
    consistent out (events.foldl (fun s x => visit k x.1 s x.2) ⟨.sealed out,none,false⟩) := by
  suffices ∀ s, consistent out s → consistent out (events.foldl (fun a x => visit k x.1 a x.2) s) from
    this _ (by simp [consistent])
  induction events with
  | nil => exact fun _ ok => ok
  | cons x xs ih => exact fun s ok => ih _ (keep k x.1 out s x.2 ok)

theorem recovery_from_any_cut (k : Key) (out : Result) (s : State) (ok : consistent out s) :
    visit k k (visit k k (visit k k s (.drain k.row.epoch)) .adopt) .collect =
      ⟨.collected,some out,true⟩ := by
  obtain ⟨storage,_⟩ := ok
  rcases storage with held | ⟨gone,a,d⟩
  · simp [visit,held]
  · cases s; simp_all [visit]

/-- Any further attempts to publish from a callback, even with later bytes,
    leave the original sealed or collected value untouched. -/
theorem no_late_replace (k addressed : Key) (s : State) (closed : s.storage ≠ .reserved)
    (r : Option Receipt) (buf : Image) : sealResult k addressed r buf s = s := by
  by_cases same : addressed = k <;> cases h : s.storage <;> simp_all [sealResult]

theorem stale_cannot_seal_reused_credit (k old : Key) (stale : old ≠ k) (r : Option Receipt)
    (buf : Image) (s : State) : sealResult k old r buf s = s := by simp [sealResult,stale]

/-- A retained success bit does not determine the payload once the original
    destination is gone. Both runs have identical original ticket and status. -/
theorem status_only_insufficient (k : Key) (recover : Option Receipt → Nat) (a b : Nat) (diff : a ≠ b) :
    ¬ (recover (originalTerminal k .success) = a ∧ recover (originalTerminal k .success) = b) :=
  fun h => diff (h.1.symm.trans h.2)

/-- With all ephemeral slots overwritten, any retained representation from
    which all n independent words can still be recovered is injective. -/
theorem outstanding_results_require_information {n alphabet : Nat} {Archive : Type}
    (save : (Fin n → Fin alphabet) → Archive) (getWord : Archive → Fin n → Fin alphabet)
    (exactRead : ∀ words i, getWord (save words) i = words i) :
    ∀ a b, save a = save b → a = b := by
  intro a b eq
  funext i
  rw [← exactRead a i,eq,exactRead]

end Kontinuum.HomeReadReceipt

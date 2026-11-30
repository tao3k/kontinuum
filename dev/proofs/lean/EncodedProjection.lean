-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import HiddenScratch

namespace Kontinuum.EncodedProjection
open HiddenScratch

/-- Resolved dispatch binding. Queue and resource identify actual Metal objects.
    Commit/pass/call are encoded order on this queue, independent of actor epochs. -/
structure Dispatch where
  queue : Nat
  commit : Nat
  pass : Nat
  call : Nat
  resource : Nat
  serial : Bool
  trackedDirect : Bool
  deriving DecidableEq

def serialOrder (a b : Dispatch) : Bool :=
  a.queue == b.queue && a.commit == b.commit && a.pass == b.pass &&
  a.serial && b.serial && decide (a.call < b.call)

def trackedOrder (a b : Dispatch) : Bool :=
  a.queue == b.queue && a.resource == b.resource && a.trackedDirect && b.trackedDirect &&
  decide (a.commit < b.commit ∨ a.commit = b.commit ∧ a.pass < b.pass)

def ordered (a b : Dispatch) := serialOrder a b || trackedOrder a b

/-- The first conflicting write can precede this version's producer, e.g.
    when a subsequent forward pass reuses its scratch in the first layer.
    The head bounds the last read for the selected sparse dispatch path. -/
structure Use where
  span : Span
  firstWrite : Dispatch
  producer : Dispatch
  head : Dispatch

def cross (a b : Use) : Bool :=
  a.span.backing != b.span.backing || decide (a.span.base + a.span.count ≤ b.span.base) ||
  decide (b.span.base + b.span.count ≤ a.span.base) || ordered a.head b.firstWrite

/-- Slots of an immutable directory in submission order. Admission checks
    every ordered pair, including overlapping ranges with different handles. -/
def check (uses : Fin n → Use) : Prop :=
  (∀ i, ordered (uses i).producer (uses i).head = true) ∧
  ∀ i j, i < j → cross (uses i) (uses j) = true

def edge (uses : Fin n → Use) (a b : Fin n × Phase) : Prop :=
  match a.2, b.2 with
  | .storesDone, .firstLoad => a.1 = b.1 ∧ ordered (uses a.1).producer (uses b.1).head = true
  | .loadsDone, .firstStore => ordered (uses a.1).head (uses b.1).firstWrite = true
  | _, _ => False

private theorem cross_sound (a b : Use) (yes : cross a b = true) :
    disjoint a.span b.span ∨ ordered a.head b.firstWrite = true := by
  simpa [cross,disjoint,or_assoc] using yes

def recipe (uses : Fin n → Use) (ok : check uses) : Recipe (Fin n) where
  span := fun i => (uses i).span
  edge := edge uses
  produces := fun i => .direct ⟨rfl,ok.1 i⟩
  placements := by
    intro i j different
    by_cases lt : i < j
    · rcases cross_sound _ _ (ok.2 i j lt) with d | hb
      · exact Or.inl d
      · exact Or.inr (Or.inl (.direct hb))
    · have gt : j < i := by omega
      rcases cross_sound _ _ (ok.2 j i gt) with d | hb
      · rcases d with back | left | right
        · exact Or.inl (Or.inl (Ne.symm back))
        · exact Or.inl (Or.inr (Or.inr left))
        · exact Or.inl (Or.inr (Or.inl right))
      · exact Or.inr (Or.inr (.direct hb))

/-- These two target laws are scoped to a qualifying serial compute pass or
    to directly bound tracked resource conflicts on a legacy Metal queue.
    Their timestamps bound all accesses of the dispatch, through visibility. -/
structure Target where
  start : Dispatch → Nat
  finish : Dispatch → Nat
  serialLaw : ∀ a b, serialOrder a b = true → finish a ≤ start b
  trackedLaw : ∀ a b, trackedOrder a b = true → finish a ≤ start b

def window (target : Target) (u : Use) : Window :=
  ⟨target.start u.firstWrite,target.finish u.producer,target.start u.head,target.finish u.head⟩

private theorem completion (target : Target) (a b : Dispatch) (ok : ordered a b = true) :
    target.finish a ≤ target.start b := by
  rcases Bool.or_eq_true_iff.mp ok with s | t
  · exact target.serialLaw _ _ s
  · exact target.trackedLaw _ _ t

/-- Discharge Schedule.honors from the bound encoder evidence for the whole
    admitted directory. No separate workload-specific happens-before axiom. -/
theorem honors (target : Target) (uses : Fin n → Use) (ok : check uses) (a b : Fin n × Phase)
    (hb : (recipe uses ok).edge a b) :
    atPhase (window target (uses a.1)) a.2 ≤ atPhase (window target (uses b.1)) b.2 := by
  obtain ⟨i,pa⟩ := a
  obtain ⟨j,pb⟩ := b
  cases pa <;> cases pb <;> simp [recipe,edge] at hb
  · exact completion _ _ _ hb.2
  · exact completion _ _ _ hb

/-- A packed head reads ordinal * hidden width + lane. The cohort proposal
    uses a single physical hidden row for the union of score IDs. -/
inductive Head | packed | broadcast | unionScores deriving DecidableEq

def rowIndex (mode : Head) (row : Nat) := if mode = .packed then row else 0

def laneOffset (mode : Head) (h row i : Nat) := rowIndex mode row * h + i

/-- Native coverage obligations on the emitted stores. Device order is
    supplied by checking the encoded directory, independently of these facts. -/
structure Trace (target : Target) (uses : Fin n → Use) where
  events : Stores (Fin n)
  stored : Fin n → Nat → Nat
  emit : ∀ t i, i < (uses t).span.count → events (stored t i) = some (t,i)
  scope : ∀ k t i, events k = some (t,i) → i < (uses t).span.count ∧
    k ≤ stored t i ∧ target.start (uses t).firstWrite ≤ k ∧ k < target.finish (uses t).producer
  extent : ∀ t, target.start (uses t).head < target.finish (uses t).head

def schedule {uses : Fin n → Use} (ok : check uses) (trace : Trace target uses) : Schedule (Fin n) where
  toRecipe := recipe uses ok
  window := fun t => window target (uses t)
  events := trace.events
  stored := trace.stored
  emit := trace.emit
  scope := trace.scope
  honors := honors target uses ok
  readExtent := trace.extent

theorem one_row_iff (mode : Head) (rows h : Nat) (positive : 0 < h) :
    (∀ b < rows, ∀ i < h, laneOffset mode h b i = i) ↔ rows ≤ 1 ∨ mode ≠ .packed := by
  constructor
  · intro all
    by_cases small : rows ≤ 1
    · exact Or.inl small
    · apply Or.inr
      rintro rfl
      have atOne := all 1 (by omega) 0 positive
      simp [laneOffset,rowIndex] at atOne
      omega
  · rintro (small | compressed) b hb i _
    · have : b = 0 := by omega
      simp [laneOffset,rowIndex,this]
    · simp [laneOffset,rowIndex,compressed]

/-- A larger allocation may contain stale bytes in the second row. This
    property is about the value actually read at each physical address. -/
theorem encoded_lane (uses : Fin n → Use) (ok : check uses) (trace : Trace target uses)
    (data : Nat → Fin n → Nat → V) (initial : Nat × Nat → V)
    (t : Fin n) (mode : Head) (rows h b i r : Nat) (positive : 0 < h)
    (shape : rows ≤ 1 ∨ mode ≠ .packed) (row : b < rows) (lane : i < h)
    (size : h ≤ (uses t).span.count)
    (time : target.start (uses t).head ≤ r ∧ r < target.finish (uses t).head) :
    memoryAt (fun j => (uses j).span) data trace.events initial r
      (address (uses t).span (laneOffset mode h b i)) = data (trace.stored t i) t i := by
  rw [(one_row_iff mode rows h positive).2 shape b row i lane]
  exact reads_latest (schedule ok trace) data initial t i r (Nat.lt_of_lt_of_le lane size) time

/-- The score image consumed by the signed row selector can now be
    substituted directly into ProducerSlice.shared_row for this load. -/
theorem encoded_words (uses : Fin n → Use) (ok : check uses) (trace : Trace target uses)
    (data : Nat → Fin n → Nat → MaskedHead.Word) (initial : Nat × Nat → MaskedHead.Word)
    (t : Fin n) (mode : Head) (rows b : Nat) (p : MaskedHead.Profile h) (producer : MaskedHead.Row h)
    (positive : 0 < h) (shape : rows ≤ 1 ∨ mode ≠ .packed) (row : b < rows)
    (size : h ≤ (uses t).span.count) (atLoad : Nat → Fin h → Nat)
    (loads : ∀ id i, target.start (uses t).head ≤ atLoad id i ∧ atLoad id i < target.finish (uses t).head)
    (stored : ∀ i : Fin h, data (trace.stored t i.val) t i.val = producer.input (MaskedHead.operand p) i) :
    (fun id => MaskedHead.eval producer.math (fun i : Fin h =>
        memoryAt (fun j => (uses j).span) data trace.events initial (atLoad id i)
          (address (uses t).span (laneOffset mode h b i.val)))
        (fun i => producer.physical (id*h+i.val)) p.sparse) = MaskedHead.physicalWord p producer := by
  funext id
  have same : (fun i : Fin h => memoryAt (fun j => (uses j).span) data trace.events initial (atLoad id i)
      (address (uses t).span (laneOffset mode h b i.val))) = producer.input (MaskedHead.operand p) := by
    funext i
    exact (encoded_lane uses ok trace data initial t mode rows h b i.val _ positive shape row i.isLt size (loads id i)).trans (stored i)
  simp only [same,MaskedHead.physicalWord]

/-- The sparse F16 and Q4 entries visit complete groups of respectively
    four and thirty-two columns. Qualification must cover the logical tail. -/
theorem complete_groups (h group : Nat) :
    h / group * group = h ↔ h % group = 0 := by
  have partition := Nat.mod_add_div h group
  rw [Nat.mul_comm group (h/group)] at partition
  omega

/-- The source RMS writer uses a uint row base and uint offset. Each
    column is assigned to exactly one of the 256 lanes, and the terminating
    increment is representable for every active lane at the stated limit. -/
theorem rms_store (rows h b i : Nat) (row : b < rows) (lane : i < h)
    (allocation : rows*h ≤ 2^32) (loopBound : h ≤ 2^32-256) :
    ((b*h) % (2^32) + i) % (2^32) = b*h+i ∧ i+256 < 2^32 ∧
    i%256 < 256 ∧ i%256 + 256*(i/256) = i ∧
    ∀ tid iteration, tid < 256 → tid + 256*iteration = i → tid = i%256 ∧ iteration = i/256 := by
  have next := Nat.mul_le_mul_right h (Nat.succ_le_of_lt row)
  rw [Nat.succ_mul] at next
  have base : b*h < 2^32 := by omega
  have cell : b*h+i < 2^32 := by omega
  refine ⟨by rw [Nat.mod_eq_of_lt base,Nat.mod_eq_of_lt cell], by omega, by omega, Nat.mod_add_div .., ?_⟩
  intro tid iteration small eq
  omega

#print axioms honors
#print axioms one_row_iff
#print axioms encoded_lane
#print axioms encoded_words
#print axioms rms_store
end Kontinuum.EncodedProjection

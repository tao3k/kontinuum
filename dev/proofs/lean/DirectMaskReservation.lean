-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import DenseMaskHandoff

namespace Kontinuum.DirectMaskReservation
open DenseMaskHandoff StructuredBatch.Greedy ActorServiceClock
open LineageAttention.Admission (finish)

/-- A nursery task owns whole consecutive words in one frozen physical row.
    Final stores include zero words, so a reused slot needs no prior clear. -/
abbrev Slice := Nat × Nat  -- (ordinal, shard)
def writer (w span addr : Nat) : Slice := (addr/w,(addr%w)/span)

theorem payload_stores (order : List Slice) (rows w span workers : Nat)
    (uniqueGrants : order.Nodup) (hw : 0 < w) (hs : 0 < span) (room : w ≤ workers*span)
    (granted : ∀ b i, b < rows → i < workers → (b,i) ∈ order) :
    ((List.range (rows*w)).map (fun a => order.count (writer w span a))).sum = rows*w := by
  have eq : (List.range (rows*w)).map (fun a => order.count (writer w span a)) =
      (List.range (rows*w)).map (fun _ => 1) := by
    apply List.map_congr_left
    intro a mem
    exact uniqueGrants.count_of_mem (granted _ _ ((Nat.div_lt_iff_lt_mul hw).mpr (List.mem_range.mp mem))
      ((Nat.div_lt_iff_lt_mul hs).mpr (Nat.lt_of_lt_of_le (Nat.mod_lt a hw) room)))
  have ones (xs : List Nat) : (xs.map (fun _ => 1)).sum = xs.length := by
    induction xs with
    | nil => rfl
    | cons a rest ih => simp [ih,Nat.add_comm]
  rw [eq,ones,List.length_range]

def fill (held rows w span : Nat) (table : Nat → K) (src : K → Nat → Word)
    (mem : Heap) (task : Slice) : Heap := fun s addr =>
  if s = held ∧ addr < rows*w ∧ writer w span addr = task then
    src (table (addr/w)) (addr%w) else mem s addr

theorem after_workers (order : List Slice) (held rows w span : Nat)
    (table : Nat → K) (src : K → Nat → Word) (old : Heap) (s addr : Nat) :
    order.foldl (fill held rows w span table src) old s addr =
      if s = held ∧ addr < rows*w ∧ writer w span addr ∈ order then
        src (table (addr/w)) (addr%w) else old s addr := by
  induction order generalizing old with
  | nil => simp
  | cons i rest ih =>
    rw [List.foldl_cons,ih]
    by_cases inSlot : s = held ∧ addr < rows*w
    · rcases inSlot with ⟨rfl,bound⟩
      by_cases here : writer w span addr = i <;> simp [bound,here,fill]
    · simp only [fill,List.mem_cons]; split <;> split <;> simp_all

/-- Equality of the *whole* image, including preservation of bytes outside
    the live wave, for any ordering of the granted shard completions. -/
theorem same_image (order : List Slice) (held rows w span workers : Nat)
    (hw : 0 < w) (hs : 0 < span) (room : w ≤ workers*span)
    (allIssued : ∀ b i, b < rows → i < workers → (b,i) ∈ order)
    (table : Nat → K) (src : K → Nat → Word) (old : Heap) :
    order.foldl (fill held rows w span table src) old = stage old held rows w table src := by
  funext s addr
  rw [after_workers]
  by_cases inside : addr < rows*w
  · have b := (Nat.div_lt_iff_lt_mul hw).mpr inside
    have i := (Nat.div_lt_iff_lt_mul hs).mpr (Nat.lt_of_lt_of_le (Nat.mod_lt addr hw) room)
    have mem := allIssued _ _ b i
    simp [stage,inside,writer,mem]
  · simp [stage,inside]

theorem direct_winner (order : List Slice) (held n v span workers b : Nat)
    (hw : 0 < stride v) (hs : 0 < span) (room : stride v ≤ workers*span)
    (finished : ∀ r i, r < n → i < workers → (r,i) ∈ order)
    (old observed : Heap) (table : Nat → K) (bit : K → Nat → Bool)
    (row : b < n) (baseFits : b*stride v < 2^32) (writes : List CpuWrite)
    (rank : Nat → Nat) (ref : Nat → Bool) (acquired : ∀ t, t < v → bit (table b) t = ref t)
    (visible : ∀ a, a < n*stride v → observed held a =
      whileHeld held (order.foldl (fill held n (stride v) span table
        (fun k => packWord (bit k))) old) writes held a) :
    selected v (maximum ((laneGroups (· % 256) (List.range v) 256).map
        (laneMax v (deviceBit observed held b (stride v)) rank))) =
      selected v (laneMax v ref rank (List.range v)) := by
  rw [same_image _ _ _ _ _ _ hw hs room finished] at visible
  exact device_winner old observed table bit held n v b row baseFits writes true rfl rank ref acquired visible

/-- Slot offers are absolute bounds. An undrained CPU preparation can be
    absent from the GPU FIFO for an unbounded time. -/
def firstSlot : Option Nat → Option Nat → Option Nat
  | none,b => b
  | a,none => a
  | some a,some b => some (min a b)

theorem slot_by (a b : Option Nat) (bound : Nat) :
    (∃ t, firstSlot a b = some t ∧ t ≤ bound) ↔
    (∃ t, a = some t ∧ t ≤ bound) ∨ (∃ t, b = some t ∧ t ≤ bound) := by
  cases a <;> cases b <;> simp [firstSlot] <;> omega

inductive Placement | staged | direct deriving DecidableEq

/-- ready is the first bounded grant for inputs and the required workers.
    build includes grant-to-last-word work, propagation and the actor scan.
    The direct grant also needs its final slot at the start of that work. -/
def maskReady (placement : Placement) (ready slot build : Nat) :=
  match placement with
  | .staged => ready+build
  | .direct => max ready slot+build

/-- At equal build and control bounds the two routes differ at GPU issue by
    exactly the part of mask building that staging could hide behind slot wait.
    The inequality compares issue bounds, before any device/FIFO bottleneck. -/
theorem direct_issue_le_iff (ready slot build directTail copyTail : Nat) :
    max ready slot+build+directTail ≤ max (ready+build) slot+copyTail ↔
      min build (slot-ready)+directTail ≤ copyTail := by omega

structure Offer where
  build : Nat
  service : Costs

/-- Arrival skew/dispatch, the frozen trie and decoder work, complete word
    stores, and final publication all contribute to a particular shard. -/
structure ShardCost where
  dispatch : Nat
  traverse : Nat
  words : Nat
  perWord : Nat
  publish : Nat

def ShardCost.ticks (s : ShardCost) := s.dispatch+s.traverse+s.words*s.perWord+s.publish
def slowest : List ShardCost → Nat
  | [] => 0
  | s :: ss => max s.ticks (slowest ss)

theorem slowest_covers (ss : List ShardCost) (s : ShardCost) (member : s ∈ ss) :
    s.ticks ≤ slowest ss := by
  induction ss with
  | nil => contradiction
  | cons hd rest ih =>
    rcases List.mem_cons.mp member with rfl|tail
    · exact Nat.le_max_left ..
    · exact Nat.le_trans (ih tail) (Nat.le_max_right ..)

def buildBudget (c : Clock) (ss : List ShardCost) (propagation : Nat) :=
  slowest ss+propagation+9*c.gap

/-- The scan calendar and per-shard bounds make the offer's build field
    checkable. The release/acquire memory premise is in acquired_by_scan. -/
theorem scan_in_budget (c : Clock) (ss : List ShardCost) (start propagation last : Nat)
    (s : ShardCost) (member : s ∈ ss) (lastWorker : last ≤ start+s.ticks) :
    doneBy c (last+propagation) .scan ≤ start+buildBudget c ss propagation := by
  have upper := (visit_bounds c (last+propagation) .scan).2
  have h := slowest_covers ss s member
  simp only [period] at upper
  unfold buildBudget
  omega

def ceiling (c : Clock) (board : Frontier) (mode : Placement) (ready : Nat) (o : Offer) :=
  finish (gates c board) (route c o.service) (maskReady mode ready board.slotFree o.build)

/-- Admission prefers eliminating the payload copy among routes independently
    certified for B. A missing physical slot offer blocks both routes at submit. -/
def choose (c : Clock) (gpu older ready deadline charged need : Nat) (a b : Option Nat)
    (directQualified : Bool) (d s : Offer) : Option Placement :=
  match firstSlot a b with
  | none => none
  | some slot =>
    let board : Frontier := ⟨slot,gpu,older⟩
    if need = 0 ∨ 7 < charged+need then none
    else if directQualified ∧ ceiling c board .direct ready d ≤ deadline then some .direct
    else if ceiling c board .staged ready s ≤ deadline then some .staged else none

theorem accepted_seals (c : Clock) (gpu older ready deadline charged need : Nat)
    (a b : Option Nat) (qualified : Bool) (d s : Offer) (mode : Placement)
    (accepted : choose c gpu older ready deadline charged need a b qualified d s = some mode) :
    ∃ slot, firstSlot a b = some slot ∧ 0 < need ∧ charged+need ≤ 7 ∧
      (mode = .direct → qualified = true) ∧
      let board : Frontier := ⟨slot,gpu,older⟩
      let offer := if mode = .direct then d else s
      ∀ (actual : Frontier) (work : Costs) (wake : Nat), actual.Within board →
        work.Within offer.service → wake ≤ maskReady mode ready slot offer.build →
        sealedAt c actual work wake ≤ deadline := by
  cases res : firstSlot a b with
  | none => simp [choose,res] at accepted
  | some slot =>
    simp only [choose,res] at accepted
    split at accepted
    · contradiction
    · rename_i credits
      refine ⟨slot,rfl,by omega,by omega,?_⟩
      split at accepted
      · rename_i cert
        cases accepted
        refine ⟨fun _ => cert.1,?_⟩
        dsimp only
        intro actual work wake prior costs bounded
        exact Nat.le_trans (actual_seals_by_budget c prior costs bounded)
          (Nat.le_trans (calendar_refines_admission ..) cert.2)
      · split at accepted
        · rename_i cert
          cases accepted
          refine ⟨(by intro h; cases h),?_⟩
          dsimp only
          intro actual work wake prior costs bounded
          exact Nat.le_trans (actual_seals_by_budget c prior costs bounded)
            (Nat.le_trans (calendar_refines_admission ..) cert)
        · contradiction

/-- Charge every peer grant as potentially parked. Remove the whole
    resource it prepares from B's independent board. The coalescer protects
    B's next commit position so no new command changes gpu/older meantime. -/
def peerFallback (c : Clock) (gpu older ready deadline foreign peer need : Nat)
    (otherSlot : Option Nat) (qualified : Bool) (d s : Offer) :=
  choose c gpu older ready deadline (foreign+peer) need none otherSlot qualified d s

theorem peer_keeps_service (c : Clock) (gpu older ready deadline foreign peer need : Nat)
    (otherSlot : Option Nat) (qualified : Bool) (d s : Offer) (mode : Placement)
    (pass : peerFallback c gpu older ready deadline foreign peer need otherSlot qualified d s = some mode) :
    ∃ bound, otherSlot = some bound ∧ foreign+peer+need ≤ 7 ∧
      let board : Frontier := ⟨bound,gpu,older⟩
      let offer := if mode = .direct then d else s
      ∀ (actual : Frontier) (work : Costs) (wake : Nat), actual.Within board →
        work.Within offer.service → wake ≤ maskReady mode ready bound offer.build →
        sealedAt c actual work wake ≤ deadline := by
  obtain ⟨slot,available,_,credits,_,timely⟩ := accepted_seals c gpu older ready deadline
    (foreign+peer) need none otherSlot qualified d s mode pass
  exact ⟨slot,available,credits,timely⟩

def directExample : Offer := ⟨12,bCost⟩
def stagedExample : Offer := ⟨12,{ bCost with pack := 4 }⟩

example : ceiling unit ⟨0,0,0⟩ .direct 0 directExample = 79 ∧
    ceiling unit ⟨10,0,0⟩ .direct 0 directExample = 89 ∧
    ceiling unit ⟨10,0,0⟩ .staged 0 stagedExample = 82 := by decide
example : choose unit 0 0 0 82 4 3 none (some 0) true directExample stagedExample = some .direct ∧
    choose unit 0 0 0 82 4 3 none (some 10) true directExample stagedExample = some .staged ∧
    choose unit 0 0 0 81 4 3 none (some 10) true directExample stagedExample = none ∧
    choose unit 0 0 0 82 5 3 none (some 0) true directExample stagedExample = none ∧
    choose unit 0 0 0 82 4 3 none none true directExample stagedExample = none := by decide

#print axioms direct_winner
#print axioms payload_stores
#print axioms accepted_seals
#print axioms peer_keeps_service
end Kontinuum.DirectMaskReservation

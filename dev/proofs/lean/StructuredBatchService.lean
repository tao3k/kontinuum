-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import Std

namespace Kontinuum.StructuredBatch

/- Logit indices are masked using 64-bit words. This proof concerns
    a frozen, qualified tokenizer/LR/POO predicate, including special IDs.
    Each worker reads the same snapshot, and owns whole contiguous words. -/
variable (logitsWidth : Nat)

def ownerOf (width token : Nat) := (token / 64) / width
def assembled (width token : Nat) (workerBit : Nat → Nat → Bool) :=
  decide (token < logitsWidth) && workerBit (ownerOf width token) token

theorem shard_cover (width workers token : Nat) (pos : 0 < width)
    (capacity : logitsWidth ≤ workers*width*64) (valid : token < logitsWidth) :
    ownerOf width token < workers := by
  apply (Nat.div_lt_iff_lt_mul pos).2
  apply (Nat.div_lt_iff_lt_mul (by decide : 0 < 64)).2
  omega

theorem same_word_owner (width x y : Nat) (same : x / 64 = y / 64) :
    ownerOf width x = ownerOf width y := by simp [ownerOf,same]

theorem mask_matches (width workers : Nat) (ref : Nat → Bool) (workerBit : Nat → Nat → Bool)
    (cover : ∀ t, t < logitsWidth → ownerOf width t < workers)
    (bitCorrect : ∀ k t, k < workers → t < logitsWidth → ownerOf width t = k → workerBit k t = ref t)
    (t : Nat) : assembled logitsWidth width t workerBit = (decide (t < logitsWidth) && ref t) := by
  by_cases h : t < logitsWidth
  · simp [assembled,h,bitCorrect _ _ (cover t h) h rfl]
  · simp [assembled,h]

namespace Greedy

/-- Rank is an order-preserving representation of admitted finite logits.
    Equal scores (including both signed zeroes) receive equal ranks. Zero
    encodes an absent candidate. All eligible tokens, including ID 0 and
    the lowest score, have positive priority. This is a specification key. -/
def priority (rank id : Nat) := rank * logitsWidth + (logitsWidth - 1 - id) + 1
def selected (p : Nat) : Option Nat :=
  if p = 0 then none else some (logitsWidth - 1 - (p - 1) % logitsWidth)

theorem order (rx x ry y : Nat) (hx : x < logitsWidth) (hy : y < logitsWidth) :
    priority logitsWidth rx x > priority logitsWidth ry y ↔ rx > ry ∨ (rx = ry ∧ x < y) := by
  have stride {a b : Nat} (h : a < b) : a*logitsWidth + logitsWidth ≤ b*logitsWidth := by
    simpa [Nat.succ_mul] using Nat.mul_le_mul_right logitsWidth (Nat.succ_le_of_lt h)
  unfold priority
  rcases Nat.lt_trichotomy rx ry with h | h | h
  · have := stride h; omega
  · subst ry; omega
  · have := stride h; omega

theorem recover (rank id : Nat) (h : id < logitsWidth) : selected logitsWidth (priority logitsWidth rank id) = some id := by
  have small : logitsWidth-1-id < logitsWidth := by omega
  simp [selected,priority,Nat.add_mod,Nat.mod_eq_of_lt small]
  omega

def maximum : List Nat → Nat
  | [] => 0
  | h :: t => max h (maximum t)

theorem max_append (xs ys : List Nat) : maximum (xs ++ ys) = max (maximum xs) (maximum ys) := by
  induction xs with
  | nil => simp [maximum]
  | cons x xs ih => simp [maximum,ih,Nat.max_assoc]

theorem reorder {xs ys : List Nat} (perm : xs.Perm ys) : maximum xs = maximum ys := by
  induction perm with
  | nil => rfl
  | cons _ _ ih => simpa only [maximum] using congrArg _ ih
  | swap => simp only [maximum]; omega
  | trans _ _ h j => exact h.trans j

def offer (mask : Nat → Bool) (rank : Nat → Nat) (id : Nat) :=
  if id < logitsWidth ∧ mask id = true then priority logitsWidth (rank id) id else 0

def laneMax (mask : Nat → Bool) (rank : Nat → Nat) (ids : List Nat) := maximum (ids.map (offer logitsWidth mask rank))

private theorem le_maximum {x : Nat} {xs : List Nat} (h : x ∈ xs) : x ≤ maximum xs := by
  induction xs with
  | nil => simp at h
  | cons v vs ih =>
    rcases List.mem_cons.mp h with eq|tail
    · subst x; exact Nat.le_max_left ..
    · exact Nat.le_trans (ih tail) (Nat.le_max_right ..)

private theorem maximum_mem {xs : List Nat} (pos : 0 < maximum xs) : maximum xs ∈ xs := by
  induction xs with
  | nil => contradiction
  | cons v vs ih =>
    simp only [maximum] at *
    by_cases h : maximum vs ≤ v
    · simp [Nat.max_eq_left h]
    · rw [Nat.max_eq_right (by omega : v ≤ maximum vs)] at *
      exact List.mem_cons_of_mem v (ih pos)

theorem winner_spec {mask : Nat → Bool} {rank : Nat → Nat} {ids : List Nat} {t : Nat}
    (won : selected logitsWidth (laneMax logitsWidth mask rank ids) = some t) :
    t ∈ ids ∧ t < logitsWidth ∧ mask t = true ∧
    ∀ u ∈ ids, u < logitsWidth → mask u = true → rank u < rank t ∨ (rank u = rank t ∧ t ≤ u) := by
  have pos : 0 < laneMax logitsWidth mask rank ids := by
    by_cases z : laneMax logitsWidth mask rank ids = 0
    · simp [z,selected] at won
    · omega
  obtain ⟨x,member,eq⟩ := List.mem_map.mp (maximum_mem pos)
  change offer logitsWidth mask rank x = laneMax logitsWidth mask rank ids at eq
  by_cases allowed : x < logitsWidth ∧ mask x = true
  · have eqx : priority logitsWidth (rank x) x = laneMax logitsWidth mask rank ids := by simpa [offer,allowed] using eq
    rw [← eqx,recover logitsWidth _ _ allowed.1] at won
    cases won
    refine ⟨member,allowed.1,allowed.2,?_⟩
    intro u hu valid bit
    have bound := le_maximum (List.mem_map.mpr ⟨u,hu,rfl⟩ : offer logitsWidth mask rank u ∈ ids.map (offer logitsWidth mask rank))
    change offer logitsWidth mask rank u ≤ laneMax logitsWidth mask rank ids at bound
    rw [← eqx] at bound
    simp [offer,valid,bit] at bound
    have comparison := order logitsWidth (rank u) u (rank t) t valid allowed.1
    omega
  · have zero : laneMax logitsWidth mask rank ids = 0 := by simpa [offer,allowed] using eq.symm
    omega

/-- Mapped IDs may contain holes. The provider also supplies the control
    policy and frozen grammatical predicate for this content-selection step. -/
theorem winner_in_domain (mapped enabled grammar : Nat → Bool) (rank : Nat → Nat)
    (ids : List Nat) (t : Nat)
    (won : selected logitsWidth (laneMax logitsWidth (fun i => mapped i && enabled i && grammar i) rank ids) = some t) :
    t < logitsWidth ∧ mapped t = true ∧ enabled t = true ∧ grammar t = true := by
  have h := winner_spec logitsWidth won
  have bits := h.2.2.1
  simp only [Bool.and_eq_true] at bits
  exact ⟨h.2.1,bits.1.1,bits.1.2,bits.2⟩

theorem merge_groups (groups : List (List Nat)) (mask : Nat → Bool) (rank : Nat → Nat) :
    maximum (groups.map (laneMax logitsWidth mask rank)) = laneMax logitsWidth mask rank groups.flatten := by
  induction groups with
  | nil => rfl
  | cons xs rest ih =>
    simp [laneMax,List.map_append,maximum,max_append] at *
    rw [ih]

def laneGroups (owner : Nat → Nat) (ids : List Nat) (n : Nat) :=
  (List.range n).map (fun lane => ids.filter (fun id => decide (owner id = lane)))

private theorem next_lane (owner : Nat → Nat) (ids : List Nat) (n : Nat) :
    ((ids.filter (fun t => decide (owner t < n))) ++
      ids.filter (fun t => decide (owner t = n))).Perm (ids.filter (fun t => decide (owner t < n+1))) := by
  induction ids with
  | nil => simp
  | cons t ts ih =>
    by_cases lower : owner t < n
    · have ne : owner t ≠ n := by omega
      have inside : owner t < n+1 := by omega
      simpa [lower,ne,inside] using ih.cons t
    · by_cases equal : owner t = n
      · simp [equal]
        exact List.perm_middle.trans (ih.cons t)
      · have outside : ¬owner t < n+1 := by omega
        simpa [lower,equal,outside] using ih

theorem lanes_cover (owner : Nat → Nat) (ids : List Nat) (n : Nat)
    (bound : ∀ t ∈ ids, owner t < n) : (laneGroups owner ids n).flatten.Perm ids := by
  have partialCover (n : Nat) :
      (laneGroups owner ids n).flatten.Perm (ids.filter (fun t => decide (owner t < n))) := by
    induction n with
    | zero => simp [laneGroups]
    | succ n ih =>
      have add := (ih.append_right (ids.filter (fun t => decide (owner t = n)))).trans (next_lane owner ids n)
      simpa [laneGroups,List.range_succ,List.map_append] using add
  have full := partialCover n
  rwa [List.filter_eq_self.mpr (fun t h => decide_eq_true (bound t h))] at full

/-- Strided scans visit exactly the ids congruent to the thread index. -/
theorem metal_covers (ids : List Nat) : (laneGroups (· % 256) ids 256).flatten.Perm ids :=
  lanes_cover _ ids 256 (fun t _ => Nat.mod_lt t (by decide))

/-- Each worker can emit permitted IDs as it produces its mask words.
    The lists under these qualified shards already cover the exact sparse
    candidate list, even when individual shard lists are empty. -/
theorem worker_candidates (width workers : Nat) (semantic : Nat → Bool) (bits : Nat → Nat → Bool)
    (cover : ∀ t, t < logitsWidth → ownerOf width t < workers)
    (correct : ∀ k t, k < workers → t < logitsWidth → ownerOf width t = k → bits k t = semantic t) :
    let ids := List.range logitsWidth
    let parts := laneGroups (ownerOf width) ids workers
    (parts.map (List.filter (fun t => assembled logitsWidth width t bits))).flatten.Perm (ids.filter semantic) := by
  dsimp only
  rw [← List.filter_flatten]
  have allIds := lanes_cover (ownerOf width) (List.range logitsWidth) workers
    (fun t h => cover t (List.mem_range.mp h))
  have same : (List.range logitsWidth).filter (fun t => assembled logitsWidth width t bits) =
      (List.range logitsWidth).filter semantic := by
    apply List.filter_congr
    intro t ht
    simp [mask_matches logitsWidth width workers semantic bits cover correct, List.mem_range.mp ht]
  rw [← same]
  exact allIds.filter _

/-- A worker keeps at most limit IDs and a saturating count. Merging these
    summaries must distinguish exactly-limit from overflow in any shard. -/
def cappedCount (limit : Nat) : List (List Nat) → Nat
  | [] => 0
  | part :: rest => min (limit+1) (min (limit+1) part.length + cappedCount limit rest)

theorem capped_count_exact (limit : Nat) (parts : List (List Nat)) :
    cappedCount limit parts = min (limit+1) parts.flatten.length := by
  induction parts with
  | nil => simp [cappedCount]
  | cons part rest ih => simp only [cappedCount,ih,List.flatten_cons,List.length_append]; omega

theorem bounded_payload (limit : Nat) (parts : List (List Nat)) :
    (if cappedCount limit parts ≤ limit then some ((parts.map (List.take limit)).flatten) else none) =
      (if parts.flatten.length ≤ limit then some parts.flatten else none) := by
  rw [capped_count_exact]
  by_cases fits : parts.flatten.length ≤ limit
  · have allFit (xs : List (List Nat)) (h : xs.flatten.length ≤ limit) :
        (xs.map (List.take limit)).flatten = xs.flatten := by
      induction xs with
      | nil => rfl
      | cons p ps ih =>
        simp only [List.flatten_cons,List.length_append] at h
        simp [List.take_of_length_le (by omega : p.length ≤ limit),ih (by omega)]
    rw [ite_eq_left (by omega : min (limit+1) parts.flatten.length ≤ limit), ite_eq_left fits, allFit parts fits]
  · have overflow : ¬ min (limit+1) parts.flatten.length ≤ limit := by omega
    rw [ite_eq_right overflow,ite_eq_right fits]

/-- At a fixed row, gather any partition of the vocabulary (including the
    backend's 256 strided lanes). Ties and an empty set have the same result
    as an ordered scalar scan on the reference mask. -/
theorem packed_refines (groups : List (List Nat)) (coverIds : groups.flatten.Perm (List.range logitsWidth))
    (width workers : Nat) (semantic : Nat → Bool) (bits : Nat → Nat → Bool) (rank : Nat → Nat)
    (cover : ∀ t, t < logitsWidth → ownerOf width t < workers)
    (correct : ∀ k t, k < workers → t < logitsWidth → ownerOf width t = k → bits k t = semantic t) :
    selected logitsWidth (maximum (groups.map (laneMax logitsWidth (fun t => assembled logitsWidth width t bits) rank))) =
    selected logitsWidth (laneMax logitsWidth semantic rank (List.range logitsWidth)) := by
  have agree : offer logitsWidth (fun t => assembled logitsWidth width t bits) rank = offer logitsWidth semantic rank := by
    funext t
    by_cases valid : t < logitsWidth <;> simp [offer,mask_matches logitsWidth width workers semantic bits cover correct,valid]
  rw [merge_groups]
  unfold laneMax
  rw [agree, reorder (coverIds.map _)]

theorem empty_choice (ids : List Nat) (rank : Nat → Nat) :
    selected logitsWidth (laneMax logitsWidth (fun _ => false) rank ids) = none := by
  have zero : laneMax logitsWidth (fun _ => false) rank ids = 0 := by
    induction ids with
    | nil => rfl
    | cons x xs ih => simpa [laneMax,offer,maximum] using ih
  rw [zero]
  rfl

/-- The sparse LM head may omit every disallowed dot product. The actual
    adapter must show that each retained score has the dense reference rank. -/
theorem sparse_refines (allIds candidates : List Nat) (mask : Nat → Bool) (dense sparse : Nat → Nat)
    (exactIds : candidates.Perm (allIds.filter mask))
    (scores : ∀ t, mask t = true → sparse t = dense t) :
    selected logitsWidth (laneMax logitsWidth (fun _ => true) sparse candidates) = selected logitsWidth (laneMax logitsWidth mask dense allIds) := by
  have project (xs : List Nat) :
      laneMax logitsWidth (fun _ => true) sparse (xs.filter mask) = laneMax logitsWidth mask dense xs := by
    induction xs with
    | nil => rfl
    | cons t xs ih =>
      cases h : mask t <;> simp [laneMax] at ih <;>
        simp [laneMax,h,offer,maximum,ih,scores t]
  unfold laneMax
  rw [reorder (exactIds.map _)]
  exact congrArg (selected logitsWidth) (project allIds)

structure FrozenRow (κ : Type) where
  logitsWidth : Nat
  key : κ
  semantic : Nat → Bool
  bits : Nat → Nat → Bool
  rank : Nat → Nat
  width : Nat
  workers : Nat
  lanes : List (List Nat)
  ids : lanes.flatten.Perm (List.range logitsWidth)
  cover : ∀ t, t < logitsWidth → ownerOf width t < workers
  correct : ∀ k t, k < workers → t < logitsWidth → ownerOf width t = k → bits k t = semantic t

def FrozenRow.deviceToken {κ} (r : FrozenRow κ) :=
  selected r.logitsWidth (maximum (r.lanes.map (laneMax r.logitsWidth (fun t => assembled r.logitsWidth r.width t r.bits) r.rank)))

def FrozenRow.referenceToken {κ} (r : FrozenRow κ) :=
  selected r.logitsWidth (laneMax r.logitsWidth r.semantic r.rank (List.range r.logitsWidth))

/-- Device payloads contain token values in physical order. The original
    frozen table supplies the owner. Reject a partial buffer before indexing. -/
def retainAt {κ} (frozen : List (FrozenRow κ)) (output : List (Option Nat)) (ordinal : Nat) :
    Option (κ × Nat) := do
  guard (output.length = frozen.length)
  let row ← frozen[ordinal]?
  let value ← output[ordinal]?
  let token ← value
  return (row.key, token)

theorem physical_row_refines {κ} (table : List (FrozenRow κ)) (i : Nat) (r : FrozenRow κ)
    (bound : table[i]? = some r) :
    retainAt table (table.map FrozenRow.deviceToken) i =
    r.referenceToken.map (fun token => (r.key,token)) := by
  have eq : r.deviceToken = r.referenceToken :=
    packed_refines r.logitsWidth r.lanes r.ids r.width r.workers r.semantic r.bits r.rank r.cover r.correct
  cases v : r.referenceToken <;> simp [retainAt,guard,List.getElem?_map,bound,eq,v]

end Greedy

/-- Quotient of B's reachable service window while A holds its single
    sealed outbox cell. Only the count of B's distinct returned shards
    affects scheduling. A parked writer consumes no worker or GPU slot. -/
inductive Stage
  | reserve | shards0 | shards1 | shards2 | shards3 | ready | submitted | signaled | review | checking | verdict
  deriving DecidableEq
inductive Cursor | decode (second : Bool) (stage : Stage) | write deriving DecidableEq
structure Stream where
  writtenCuts : Nat
  cursor : Cursor
  deriving DecidableEq

inductive Gate | workerBudget | worker | scan | submit | fence | retire | owner | writer
  deriving DecidableEq

def needed : Cursor → Gate
  | .decode _ .reserve => .workerBudget
  | .decode _ .shards0 | .decode _ .shards1 | .decode _ .shards2 => .worker
  | .decode _ .shards3 => .scan
  | .decode _ .ready => .submit
  | .decode _ .submitted => .fence
  | .decode _ .signaled => .retire
  | .decode _ .review => .workerBudget
  | .decode _ .checking => .worker
  | .decode _ .verdict => .owner
  | .write => .writer

def advance (s : Stream) : Stream := match s.cursor with
  | .write => ⟨s.writtenCuts+1,.decode false .reserve⟩
  | .decode second stage =>
    let atStage := fun k => {s with cursor := .decode second k}
    match stage with
    | .reserve => atStage .shards0
    | .shards0 => atStage .shards1
    | .shards1 => atStage .shards2
    | .shards2 => atStage .shards3
    | .shards3 => atStage .ready
    | .ready => atStage .submitted
    | .submitted => atStage .signaled
    | .signaled => atStage .review
    | .review => atStage .checking
    | .checking => atStage .verdict
    | .verdict => {s with cursor := if second then .write else .decode true .reserve}

def stageIndex : Stage → Nat
  | .reserve => 0 | .shards0 => 1 | .shards1 => 2 | .shards2 => 3 | .shards3 => 4
  | .ready => 5 | .submitted => 6 | .signaled => 7 | .review => 8 | .checking => 9 | .verdict => 10

def offset : Cursor → Nat
  | .write => 22
  | .decode second stage => (if second then 11 else 0) + stageIndex stage

def score (s : Stream) := 23*s.writtenCuts + offset s.cursor

theorem offset_bound (c : Cursor) : offset c ≤ 22 := by
  cases c with
  | write => decide
  | decode second k => cases second <;> cases k <;> decide

theorem advance_score (s : Stream) : score (advance s) = score s + 1 := by
  obtain ⟨n,c⟩ := s
  cases c with
  | write => simp [score,advance,offset,stageIndex]; omega
  | decode second k => cases second <;> cases k <;> simp [score,advance,offset,stageIndex] <;> omega

/-- A grant includes runnable work and actual service by the owner of that
    gate. Ticks spent on other branches, partial socket writes, or duplicate
    events can stutter for arbitrary finite periods. -/
abbrev Grants := Nat → Gate → Bool
def run (start : Stream) (g : Grants) : Nat → Stream
  | 0 => start
  | n+1 =>
    let s := run start g n
    if g n (needed s.cursor) then advance s else s

/-- Sufficient recurring service of the underlying resource classes. -/
def Recurrent (g : Grants) := ∀ gate t, ∃ delay, g (t+delay) gate = true

private theorem wait_or_gain (s : Stream) (g : Grants) (t d : Nat) :
    run s g (t+d) = run s g t ∨ score (run s g t) < score (run s g (t+d)) := by
  induction d with
  | zero => exact Or.inl rfl
  | succ d ih =>
    rw [Nat.add_succ,run]
    split
    · right
      rw [advance_score]
      rcases ih with eq|lt
      · rw [eq]; omega
      · omega
    · exact ih

theorem eventual_gain (s : Stream) (g : Grants) (fair : Recurrent g) (t : Nat) :
    ∃ u, t < u ∧ score (run s g t) < score (run s g u) := by
  obtain ⟨d, grant⟩ := fair (needed (run s g t).cursor) t
  rcases wait_or_gain s g t d with eq|lt
  · refine ⟨t+d+1, by omega, ?_⟩
    simp only [run,eq,grant,ite_true,advance_score]
    omega
  · cases d with
    | zero => simp at lt
    | succ d => exact ⟨t+(d+1),by omega,lt⟩

private theorem written_of_gain (s : Stream) (g : Grants)
    (gain : ∀ t, ∃ u, t < u ∧ score (run s g t) < score (run s g u)) (cuts : Nat) :
    ∃ t, cuts ≤ (run s g t).writtenCuts := by
  have grows : ∀ n : Nat, ∃ t, n ≤ score (run s g t) := by
    intro n
    induction n with
    | zero => exact ⟨0,Nat.zero_le _⟩
    | succ n ih =>
      obtain ⟨t,bound⟩ := ih
      obtain ⟨u,_,more⟩ := gain t
      exact ⟨u,by omega⟩
  obtain ⟨t,h⟩ := grows (23*cuts)
  have lim := offset_bound (run s g t).cursor
  unfold score at h
  exact ⟨t,by omega⟩

theorem eventually_written (s : Stream) (g : Grants) (fair : Recurrent g) (cuts : Nat) :
    ∃ t, cuts ≤ (run s g t).writtenCuts := written_of_gain s g (eventual_gain s g fair) cuts

/-- An attainable control policy visits each ready-work class once per
    rotation. A visit dispatches/reaps available work and immediately yields.
    The seven workers, device and sockets can complete independently. -/
def visitIndex : Gate → Nat
  | .workerBudget => 0 | .worker => 1 | .scan => 2 | .submit => 3
  | .fence => 4 | .retire => 5 | .owner => 6 | .writer => 7

def rotating (ready : Grants) : Grants := fun t k =>
  decide (t % 8 = visitIndex k) && ready t k

theorem next_visit (t : Nat) (k : Gate) : ∃ d < 8, (t+d) % 8 = visitIndex k := by
  refine ⟨(visitIndex k + 8 - t%8)%8, Nat.mod_lt _ (by decide), ?_⟩
  cases k <;> simp only [visitIndex] <;> omega

/-- A pending stage eventually has a usable resource or completed result
    which stays available until consumed. This allows arbitrary finite IO
    and device delays. The control policy itself supplies the visits. -/
def LatchedReadiness (s : Stream) (ready : Grants) :=
  ∀ t, ∃ d, ∀ u, t+d ≤ u → run s (rotating ready) u = run s (rotating ready) t →
    ready u (needed (run s (rotating ready) t).cursor) = true

theorem written_with_rotation (s : Stream) (ready : Grants) (latches : LatchedReadiness s ready)
    (cuts : Nat) : ∃ t, cuts ≤ (run s (rotating ready) t).writtenCuts := by
  apply written_of_gain
  intro t
  obtain ⟨d,latch⟩ := latches t
  obtain ⟨w,_,visit⟩ := next_visit (t+d) (needed (run s (rotating ready) t).cursor)
  rcases wait_or_gain s (rotating ready) t (d+w) with eq|lt
  · rw [← Nat.add_assoc] at eq
    have available := latch (t+d+w) (by omega) eq
    refine ⟨t+d+w+1,by omega,?_⟩
    simp [run,eq,rotating,visit,available,advance_score]
  · have nonzero : d+w ≠ 0 := by intro z; simp [z] at lt
    exact ⟨t+(d+w),by omega,lt⟩

theorem stalled_writer (n : Nat) (g : Grants) (stopped : ∀ t, g t .writer = false) (t : Nat) :
    run ⟨n,.write⟩ g t = ⟨n,.write⟩ := by
  induction t with
  | zero => rfl
  | succ t ih => simp [run,ih,needed,stopped]

namespace PackedDecode

/-- Each native push either declines without appending or returns its
    zero-based index in the reset batch. An unexpected index invalidates
    this preparation before submit. -/
def freezeFrom (next : Nat) : List (α × Option Nat) → Option (List α)
  | [] => some []
  | (_,none) :: rest => freezeFrom next rest
  | (row,some i) :: rest =>
      if i = next then (row :: ·) <$> freezeFrom (next+1) rest else none

def appended (reports : List (α × Option Nat)) : List α :=
  reports.filterMap (fun (row,idx) => idx.map (fun _ => row))

theorem frozen_table (reports : List (α × Option Nat)) (next : Nat)
    (ok : freezeFrom next reports = some table) : table = appended reports := by
  induction reports generalizing next table with
  | nil => simpa [freezeFrom,appended] using ok.symm
  | cons head rest ih =>
    obtain ⟨row,idx⟩ := head
    cases idx with
    | none => exact ih next ok
    | some i =>
      cases built : freezeFrom (next+1) rest <;>
        by_cases pos : i = next <;> simp [freezeFrom,pos,built] at ok
      subst table
      exact congrArg (row :: ·) (ih _ built)

/-- Receipts record an irrevocable loss of authority for this particular
    wait. The transport authenticates the owner before inserting a receipt. -/
structure Revocation (T K : Type) where
  ticket : T
  ordinal : Nat
  owner : K
  deriving DecidableEq

def allRevoked [DecidableEq T] [DecidableEq K] (ticket : T) (owners : List K)
    (reports : List (Revocation T K)) : Bool :=
  (List.range owners.length).all fun i =>
    (owners[i]?).any fun owner => reports.contains ⟨ticket,i,owner⟩

theorem coverage_iff [DecidableEq T] [DecidableEq K] (ticket : T) (owners : List K)
    (reports : List (Revocation T K)) : allRevoked ticket owners reports = true ↔
      ∀ i owner, owners[i]? = some owner → Revocation.mk ticket i owner ∈ reports := by
  rw [allRevoked,List.all_eq_true]
  constructor
  · intro h i owner atRow
    have bound : i < owners.length := List.getElem?_eq_some_iff.mp atRow |>.choose
    simpa [atRow] using h i (List.mem_range.mpr bound)
  · intro covered i mem
    have bound := List.mem_range.mp mem
    simpa [List.getElem?_eq_getElem bound] using
      covered i owners[i] (List.getElem?_eq_getElem bound)

/-- The actor's live wait preserves the row's original position. Row can be
    any admitted model's payload; only ticket and owner identity are compared. -/
theorem live_ordinal {Row T K : Type} [DecidableEq T] [DecidableEq K] {i : Nat} {q : Row} (owner : Row → K)
    (ticket : T) (pushes : List (Row × Option Nat)) (table : List Row)
    (built : freezeFrom 0 pushes = some table) (atRow : (appended pushes)[i]? = some q)
    (reports : List (Revocation T K)) (live : Revocation T K → Prop)
    (sound : ∀ ack ∈ reports, ¬ live ack) (current : live ⟨ticket,i,owner q⟩) :
    allRevoked ticket (table.map owner) reports = false ∧ table[i]? = some q := by
  have physical : table[i]? = some q := by rwa [frozen_table pushes 0 built]
  refine ⟨?_,physical⟩
  cases covered : allRevoked ticket (table.map owner) reports with
  | false => rfl
  | true =>
    have ownerAt : (table.map owner)[i]? = some (owner q) := by simp [List.getElem?_map,physical]
    exact False.elim (sound _ ((coverage_iff ..).mp covered i (owner q) ownerAt) current)

end PackedDecode

#print axioms PackedDecode.live_ordinal

end Kontinuum.StructuredBatch

namespace Kontinuum.StructuredBatch.Delivery

/-- One immutable serialized cut, possibly containing several ordered SSE
    events. "accepted" is known acceptance by the local writer. The local
    flush fence and remote observation are separate events. -/
structure Bytes where
  accepted : List UInt8
  remaining : List UInt8

/-- A service offer can accept up to q bytes. EAGAIN offers zero; take/drop
    clip an offer to the pending suffix. A fatal/ambiguous result leaves this
    success trace and follows structured_writer's abandonment path. -/
def offer (s : Bytes) (q : Nat) : Bytes :=
  ⟨s.accepted ++ s.remaining.take q, s.remaining.drop q⟩

def trace (frame : List UInt8) (q : Nat → Nat) : Nat → Bytes
  | 0 => ⟨[], frame⟩
  | n + 1 => offer (trace frame q n) (q n)

def capacity (q : Nat → Nat) : Nat → Nat
  | 0 => 0
  | n + 1 => capacity q n + q n

theorem ordered (frame : List UInt8) (q : Nat → Nat) (t : Nat) :
    (trace frame q t).accepted ++ (trace frame q t).remaining = frame := by
  induction t with
  | zero => simp [trace]
  | succ t ih => simpa [trace, offer, List.append_assoc] using ih

theorem residual (frame : List UInt8) (q : Nat → Nat) (t : Nat) :
    (trace frame q t).remaining = frame.drop (capacity q t) := by
  induction t with
  | zero => simp [trace, capacity]
  | succ t ih => simp [trace, offer, capacity, ih]

theorem accepted_prefix (frame : List UInt8) (q : Nat → Nat) (t : Nat) :
    (trace frame q t).accepted = frame.take (capacity q t) := by
  have parts := ordered frame q t
  rw [residual frame q t] at parts
  apply (List.append_left_inj (frame.drop (capacity q t))).mp
  exact parts.trans (List.take_append_drop _ _).symm

/-- A single invocation by the live owner of this cut. Quint models the
    one-shot operation identity and the race with disconnect. -/
def settle (n : Nat) (s : Bytes) (flushOK : Bool) : Stream :=
  if s.remaining = [] ∧ flushOK = true then advance ⟨n,.write⟩ else ⟨n,.write⟩

theorem credit_iff (n : Nat) (frame : List UInt8) (q : Nat → Nat) (t : Nat) (ok : Bool) :
    (settle n (trace frame q t) ok).writtenCuts = n+1 ↔
      frame.length ≤ capacity q t ∧ ok = true := by
  unfold settle
  split <;> rename_i h <;> simp_all [advance, residual, List.drop_eq_nil_iff]

private theorem capacity_mono (q : Nat → Nat) (t d : Nat) :
    capacity q t ≤ capacity q (t+d) := by
  induction d with
  | zero => simp
  | succ d ih => exact Nat.le_trans ih (Nat.le_add_right _ _)

/-- Progress uses opportunities actually offered to this pending writer by
    the nonblocking service policy. It permits arbitrarily many zero offers. -/
theorem sufficient_service (q : Nat → Nat) (again : ∀ t, ∃ d, 0 < q (t+d)) (need : Nat) :
    ∃ t, need ≤ capacity q t := by
  induction need with
  | zero => exact ⟨0,Nat.zero_le _⟩
  | succ need ih =>
    obtain ⟨t,h⟩ := ih
    obtain ⟨d,positive⟩ := again t
    have mono := capacity_mono q t d
    exact ⟨t+d+1,by simp only [capacity]; omega⟩

theorem eventual_local_write (n : Nat) (frame : List UInt8) (q : Nat → Nat)
    (again : ∀ t, ∃ d, 0 < q (t+d)) (flush : Nat → Bool)
    (flushService : ∀ t, frame.length ≤ capacity q t → ∃ d, flush (t+d) = true) :
    ∃ u, (trace frame q u).accepted = frame ∧
      settle n (trace frame q u) (flush u) = advance ⟨n,.write⟩ := by
  obtain ⟨t,h⟩ := sufficient_service q again frame.length
  obtain ⟨d,f⟩ := flushService t h
  have enough := Nat.le_trans h (capacity_mono q t d)
  exact ⟨t+d,by rw [accepted_prefix, List.take_of_length_le enough],
    by simp [settle, residual, List.drop_eq_nil_of_le enough, f]⟩

/-- One reserved control turn in eight serves writers. Alternating its two
    row visits assigns A turn 7 and B turn 15 in each 16-turn period.
    A visit tries or reaps IO and yields, even when no bytes move. -/
def bVisit (supply : Nat → Nat) (t : Nat) : Nat :=
  if t % 16 = 15 then supply t else 0

/-- Sufficient environmental condition: from every start there is a window
    covering a full writer rotation during which service would succeed.
    Repeated brief readiness observations can miss every scheduled visit. -/
def ServiceWindows (supply : Nat → Nat) : Prop :=
  ∀ t, ∃ d, ∀ j < 16, 0 < supply (t+d+j)

theorem served_in_rotation (supply : Nat → Nat) (windows : ServiceWindows supply) (t : Nat) :
    ∃ d, 0 < bVisit supply (t+d) := by
  obtain ⟨d,openWindow⟩ := windows t
  let j := 15 - (t+d)%16
  have fits : j < 16 := by dsimp [j]; omega
  have turn : (t+d+j)%16 = 15 := by dsimp [j]; omega
  exact ⟨d+j,by rw [← Nat.add_assoc]; simpa [bVisit, turn] using openWindow j fits⟩

theorem rotation_delivers (n : Nat) (frame : List UInt8) (bytes flushes : Nat → Nat)
    (bw : ServiceWindows bytes) (fw : ServiceWindows flushes) :
    ∃ u, (trace frame (bVisit bytes) u).accepted = frame ∧
      settle n (trace frame (bVisit bytes) u) (decide (0 < bVisit flushes u)) = advance ⟨n,.write⟩ := by
  apply eventual_local_write _ _ _ (served_in_rotation bytes bw)
  intro t _
  obtain ⟨d,h⟩ := served_in_rotation flushes fw t
  exact ⟨d,by simpa using h⟩

theorem missed_readiness (t : Nat) :
    bVisit (fun u => if u % 16 = 7 then 1 else 0) t = 0 := by
  unfold bVisit
  split <;> simp_all

end Kontinuum.StructuredBatch.Delivery

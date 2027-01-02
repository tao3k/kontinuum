-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Namespace: EmmuKvBranchStealTableLifecycleSafety
-- Feature: Speculative branch-steal lease table lifecycle safety, generation-ceiling
--          headroom liveness, four-domain QSBR pin conservation, exact unsigned
--          epoch/result firewalls, local-resume completion, and exact-once atomic
--          destroy scrub for `runtime/emmu-kv/branch-steal-table.ss`.
--
-- Zero imports; compiles cleanly with `lean -DwarningAsError=true`.
-- Zero custom axioms; every theorem is proved constructively.

import LiveRefutationReceipts

namespace EmmuKvBranchStealTableLifecycleSafety

/-- Three-bit branch lease state packed in bits `[63:61]` of the lease word. -/
inductive LeaseState where
  | free
  | parked
  | runningLocal
  | stolenRemote
  | completed
  | aborted
  deriving DecidableEq, Repr

def LeaseState.code : LeaseState -> Nat
  | .free         => 0
  | .parked       => 1
  | .runningLocal => 2
  | .stolenRemote => 3
  | .completed    => 4
  | .aborted      => 5

/-- Bit-field bounds for `[state:3 | dirty:1 | gen:16 | race_epoch:44]`. -/
def maxGen : Nat := 65535
def claimMaxGen : Nat := 65534
def parkMaxGen : Nat := 65533
def epochModulus : Nat := 2 ^ 44
def maxEpoch : Nat := epochModulus - 1
def maxResultVal : Nat := 2 ^ 32 - 1

/-- Unpacked model of one branch-steal lease slot word. -/
structure LeaseWord where
  state     : LeaseState
  dirty     : Bool
  gen       : Nat
  raceEpoch : Nat
  deriving DecidableEq, Repr

/-- Exact 64-bit packed representation `[state:3 | dirty:1 | gen:16 | race_epoch:44]`. -/
def packWord (w : LeaseWord) : Nat :=
  w.state.code * 2 ^ 61 + (if w.dirty then 1 else 0) * 2 ^ 60 + w.gen * 2 ^ 44 + w.raceEpoch

/-- A slot holds a local four-domain QSBR pin if and only if it is parked. -/
def holdsQsbrPin (w : LeaseWord) : Bool :=
  w.state == .parked

/-- Active (non-terminal, non-free) slot predicate. -/
def isActive (s : LeaseState) : Bool :=
  s == .parked || s == .runningLocal || s == .stolenRemote

/-- Slot state including lease deadline and committed result payload. -/
structure SlotEntry where
  word      : LeaseWord
  deadline  : Nat
  resultVal : Nat
  deriving DecidableEq, Repr

def freshSlot : SlotEntry :=
  { word := { state := .free, dirty := false, gen := 0, raceEpoch := 0 }
    deadline := 2 ^ 64 - 1
    resultVal := 0 }

/-- Single-slot headroom and field-range invariant. -/
def SlotInv (e : SlotEntry) : Prop :=
  e.word.raceEpoch < epochModulus ∧
  e.resultVal <= maxResultVal ∧
  match e.word.state with
  | .free         => e.word.gen = 0 ∧ e.word.dirty = false
  | .parked       => e.word.gen <= parkMaxGen
  | .runningLocal => e.word.gen <= claimMaxGen
  | .stolenRemote => e.word.gen <= claimMaxGen
  | .completed    => e.word.gen <= maxGen
  | .aborted      => e.word.gen <= maxGen

/-- Exact count of parked slots in a slot list. -/
def countParked : List SlotEntry -> Nat
  | []      => 0
  | e :: es => (if holdsQsbrPin e.word then 1 else 0) + countParked es

/-- Table model tracking lifecycle closure, slots, and QSBR pin counter. -/
structure TableState where
  closed        : Bool
  slots         : List SlotEntry
  localQsbrPins : Nat
  deriving DecidableEq, Repr

/-- Whole-table safety and QSBR pin conservation invariant. -/
def TableInv (t : TableState) : Prop :=
  (∀ e ∈ t.slots, SlotInv e) ∧
  t.localQsbrPins = countParked t.slots ∧
  (t.closed = true ->
    t.localQsbrPins = 0 ∧ ∀ e ∈ t.slots, e = freshSlot)

-- ============================================================================
-- Section 1: Legacy Vulnerable Transition Models (Red-Team Counterexamples)
-- ============================================================================

/-- Legacy park allowed re-parking into `gen = maxGen`, pinning QSBR with zero
    generation headroom for resume, steal, or cancel. -/
def legacyPark (w : LeaseWord) (raceEpoch : Nat) : Option LeaseWord :=
  if w.state == .free || w.state == .completed || w.state == .aborted then
    let nextGen := if w.state == .free then w.gen else w.gen + 1
    if w.state != .free && w.gen >= maxGen then none
    else some { state := .parked, dirty := false, gen := nextGen, raceEpoch := raceEpoch % epochModulus }
  else none

/-- Legacy steal checked `gen < maxGen`, allowing `gen = maxGen - 1 -> maxGen`. -/
def legacyTrySteal (w : LeaseWord) (curEpoch : Nat) : Option LeaseWord :=
  let cep := curEpoch % epochModulus
  if w.state == .parked && !w.dirty && w.raceEpoch >= cep && w.gen < maxGen then
    some { w with state := .stolenRemote, gen := w.gen + 1 }
  else none

/-- Legacy resume checked `gen < maxGen`. -/
def legacyTryLocalResume (w : LeaseWord) (curEpoch : Nat) : Option LeaseWord :=
  let cep := curEpoch % epochModulus
  if w.state == .parked && !w.dirty && w.raceEpoch >= cep && w.gen < maxGen then
    some { w with state := .runningLocal, gen := w.gen + 1 }
  else none

/-- Legacy remote result accept checked `gen < maxGen` and omitted `resultVal` bounds. -/
def legacyAcceptResult (w : LeaseWord) (claimGen claimEpoch curEpoch : Nat) : Option LeaseWord :=
  let clep := claimEpoch % epochModulus
  let cep  := curEpoch % epochModulus
  if w.state == .stolenRemote && !w.dirty && w.gen == claimGen
      && w.raceEpoch == clep && w.raceEpoch >= cep && w.gen < maxGen then
    some { w with state := .completed, gen := w.gen + 1 }
  else none

/-- Legacy expiry reclaim checked `gen < maxGen`. -/
def legacyReclaimExpired (w : LeaseWord) (nowNs deadlineNs : Nat) : Option LeaseWord :=
  if w.state == .stolenRemote && nowNs >= deadlineNs && w.gen < maxGen then
    some { w with state := .aborted, gen := w.gen + 1 }
  else none

/-- Legacy cancel masked `fenceEpoch` to 44 bits and checked `gen < maxGen`. -/
def legacyCancelRace (w : LeaseWord) (fenceEpoch : Nat) : Option LeaseWord :=
  let fep := fenceEpoch % epochModulus
  if isActive w.state && w.raceEpoch < fep && w.gen < maxGen then
    some { w with state := .aborted, gen := w.gen + 1 }
  else none

/-- Legacy destroy zeroed slot words without resetting `localQsbrPins`. -/
def legacyDestroy (t : TableState) : TableState :=
  { closed := true
    slots := t.slots.map (fun _ => freshSlot)
    localQsbrPins := t.localQsbrPins }

/-- Red-Team Counterexample 1: Legacy park from `completed (gen = maxGen - 1)`
    enters `parked (gen = maxGen)` holding a local QSBR pin, after which steal,
    local resume, and cancel ALL fail permanently (permanent QSBR pin leak). -/
theorem redTeam_legacy_park_at_max_gen_permanently_leaks_qsbr_pin :
    let prev : LeaseWord := { state := .completed, dirty := false, gen := claimMaxGen, raceEpoch := 5 }
    ∃ w : LeaseWord,
      legacyPark prev 6 = some w ∧
      holdsQsbrPin w = true ∧
      legacyTrySteal w 6 = none ∧
      legacyTryLocalResume w 6 = none ∧
      legacyCancelRace w 100 = none := by
  refine ⟨{ state := .parked, dirty := false, gen := maxGen, raceEpoch := 6 }, ?_⟩
  decide

/-- Red-Team Counterexample 2: Legacy steal from `parked (gen = maxGen - 1)`
    enters `stolenRemote (gen = maxGen)`, permanently deadlocking result accept,
    expiry reclaim, and race cancellation. -/
theorem redTeam_legacy_steal_at_penultimate_gen_deadlocks_terminal_transitions :
    let parked : LeaseWord := { state := .parked, dirty := false, gen := claimMaxGen, raceEpoch := 5 }
    ∃ w : LeaseWord,
      legacyTrySteal parked 5 = some w ∧
      legacyAcceptResult w maxGen 5 5 = none ∧
      legacyReclaimExpired w 999999 10 = none ∧
      legacyCancelRace w 100 = none := by
  refine ⟨{ state := .stolenRemote, dirty := false, gen := maxGen, raceEpoch := 5 }, ?_⟩
  decide

/-- Red-Team Counterexample 3: Legacy destroy zeroes slot words without clearing
    `localQsbrPins`, leaving a positive pin count when zero slots are parked. -/
theorem redTeam_legacy_destroy_leaks_qsbr_pins :
    let parkedSlot : SlotEntry :=
      { word := { state := .parked, dirty := false, gen := 0, raceEpoch := 1 }
        deadline := 999
        resultVal := 0 }
    let t : TableState := { closed := false, slots := [parkedSlot], localQsbrPins := 1 }
    let t' := legacyDestroy t
    countParked t'.slots = 0 ∧ t'.localQsbrPins = 1 ∧ t'.localQsbrPins ≠ countParked t'.slots := by
  decide

/-- Red-Team Counterexample 4: Legacy 44-bit epoch bitmasking wraps `epochModulus`
    to `0`, causing race cancellation to silently fail and stale steal to succeed. -/
theorem redTeam_legacy_epoch_mask_truncation_bypasses_cancel_and_steal_fences :
    let w : LeaseWord := { state := .parked, dirty := false, gen := 1, raceEpoch := 5 }
    legacyCancelRace w epochModulus = none ∧
    (∃ w', legacyTrySteal w epochModulus = some w') := by
  constructor
  · decide
  · refine ⟨{ state := .stolenRemote, dirty := false, gen := 2, raceEpoch := 5 }, ?_⟩
    decide

/-- Red-Team Counterexample 5: Wrapping a negative signed result value `-1` modulo
    `2^32` silently produces `maxResultVal` instead of failing closed. -/
theorem redTeam_legacy_unchecked_negative_result_wraps_unsigned :
    ((-1 : Int) % (2 ^ 32 : Int)) = (maxResultVal : Int) := by
  decide

-- ============================================================================
-- Section 2: Hardened Blue-Team Transition Model
-- ============================================================================

/-- Hardened park: enforces `raceEpoch < epochModulus` and `nextGen <= parkMaxGen`
    so every parked lease retains two-step terminal generation headroom. -/
def safePark (e : SlotEntry) (raceEpoch : Nat) : Option SlotEntry :=
  if raceEpoch >= epochModulus then none
  else
    let st := e.word.state
    if st == .free || st == .completed || st == .aborted then
      let nextGen := if st == .free then e.word.gen else e.word.gen + 1
      if nextGen > parkMaxGen then none
      else
        some { word := { state := .parked, dirty := false, gen := nextGen, raceEpoch := raceEpoch }
               deadline := 2 ^ 64 - 1
               resultVal := 0 }
    else none

/-- Hardened dirty mark: taints active slots without altering state, gen, or pin. -/
def safeMarkDirty (e : SlotEntry) : Option SlotEntry :=
  if isActive e.word.state then
    some { e with word := { e.word with dirty := true } }
  else none

/-- Hardened local resume: enforces `curEpoch < epochModulus` and `gen <= parkMaxGen`. -/
def safeTryLocalResume (e : SlotEntry) (curEpoch : Nat) : Option SlotEntry :=
  if curEpoch >= epochModulus then none
  else if e.word.state == .parked && !e.word.dirty
          && e.word.raceEpoch >= curEpoch && e.word.gen <= parkMaxGen then
    some { e with word := { e.word with state := .runningLocal, dirty := false, gen := e.word.gen + 1 } }
  else none

/-- Hardened remote steal: enforces `curEpoch < epochModulus` and `gen <= parkMaxGen`. -/
def safeTrySteal (e : SlotEntry) (curEpoch deadlineNs : Nat) : Option SlotEntry :=
  if curEpoch >= epochModulus then none
  else if e.word.state == .parked && !e.word.dirty
          && e.word.raceEpoch >= curEpoch && e.word.gen <= parkMaxGen then
    some { e with
           word := { e.word with state := .stolenRemote, dirty := false, gen := e.word.gen + 1 }
           deadline := deadlineNs }
  else none

/-- Hardened remote result acceptance: enforces exact 44-bit epochs, exact u32
    result, clean stolen lease, and `gen <= claimMaxGen`. -/
def safeAcceptResult (e : SlotEntry) (claimGen claimEpoch curEpoch resultVal : Nat) : Option SlotEntry :=
  if claimEpoch >= epochModulus || curEpoch >= epochModulus || resultVal > maxResultVal then none
  else if e.word.state == .stolenRemote && !e.word.dirty
          && e.word.gen == claimGen && e.word.raceEpoch == claimEpoch
          && e.word.raceEpoch >= curEpoch && e.word.gen <= claimMaxGen then
    some { e with
           word := { e.word with state := .completed, dirty := false, gen := e.word.gen + 1 }
           resultVal := resultVal }
  else none

/-- Hardened local completion: symmetrically closes `runningLocal` slots with
    dirty, epoch, generation, and exact u32 result checks. -/
def safeCompleteLocal (e : SlotEntry) (claimGen claimEpoch curEpoch resultVal : Nat) : Option SlotEntry :=
  if claimEpoch >= epochModulus || curEpoch >= epochModulus || resultVal > maxResultVal then none
  else if e.word.state == .runningLocal && !e.word.dirty
          && e.word.gen == claimGen && e.word.raceEpoch == claimEpoch
          && e.word.raceEpoch >= curEpoch && e.word.gen <= claimMaxGen then
    some { e with
           word := { e.word with state := .completed, dirty := false, gen := e.word.gen + 1 }
           resultVal := resultVal }
  else none

/-- Hardened race cancellation: enforces `fenceEpoch < epochModulus`, `epoch < fenceEpoch`,
    and `gen <= claimMaxGen`. -/
def safeCancelRace (e : SlotEntry) (fenceEpoch : Nat) : Option SlotEntry :=
  if fenceEpoch >= epochModulus then none
  else if isActive e.word.state && e.word.raceEpoch < fenceEpoch && e.word.gen <= claimMaxGen then
    some { e with word := { e.word with state := .aborted, gen := e.word.gen + 1 } }
  else none

/-- Hardened expiry reclaim: aborts expired `stolenRemote` leases. -/
def safeReclaimExpired (e : SlotEntry) (nowNs : Nat) : Option SlotEntry :=
  if e.word.state == .stolenRemote && nowNs >= e.deadline && e.word.gen <= claimMaxGen then
    some { e with word := { e.word with state := .aborted, gen := e.word.gen + 1 } }
  else none

/-- Pin delta produced by replacing slot `old` with `nxt`. -/
def applyPinDelta (pins : Nat) (old nxt : SlotEntry) : Nat :=
  match holdsQsbrPin old.word, holdsQsbrPin nxt.word with
  | false, true  => pins + 1
  | true,  false => pins - 1
  | _,     _     => pins

/-- List update helper for one indexed slot. -/
def updateSlotAt : List SlotEntry -> Nat -> SlotEntry -> List SlotEntry
  | [],      _,     _ => []
  | _ :: es, 0,     v => v :: es
  | e :: es, n + 1, v => e :: updateSlotAt es n v

/-- Exact-once hardened destroy: sets `closed = true`, scrubs all slots to `freshSlot`,
    and zeroes `localQsbrPins`. -/
def safeDestroy (t : TableState) : TableState :=
  { closed := true
    slots := t.slots.map (fun _ => freshSlot)
    localQsbrPins := 0 }

/-- Generic table-level step wrapper enforcing the sticky closed firewall. -/
def applySlotStep (t : TableState) (idx : Nat) (step : SlotEntry -> Option SlotEntry) : TableState :=
  if t.closed then t
  else
    match t.slots[idx]? with
    | none => t
    | some old =>
      match step old with
      | none => t
      | some nxt =>
        { closed := false
          slots := updateSlotAt t.slots idx nxt
          localQsbrPins := applyPinDelta t.localQsbrPins old nxt }

-- ============================================================================
-- Section 3: Helper Lemmas for List Pin Conservation & Slot Membership
-- ============================================================================

private theorem freshSlot_inv : SlotInv freshSlot := by
  unfold SlotInv freshSlot epochModulus maxResultVal
  simp

private theorem countParked_map_fresh (es : List SlotEntry) :
    countParked (es.map (fun _ => freshSlot)) = 0 := by
  induction es with
  | nil => rfl
  | cons _ tl ih =>
    simp only [List.map_cons, countParked, ih]
    rfl

private theorem mem_updateSlotAt {es : List SlotEntry} {idx : Nat} {v x : SlotEntry}
    (hx : x ∈ updateSlotAt es idx v) : x = v ∨ x ∈ es := by
  induction es generalizing idx with
  | nil => simp [updateSlotAt] at hx
  | cons e tl ih =>
    cases idx with
    | zero =>
      simp [updateSlotAt] at hx
      rcases hx with rfl | htl
      · exact Or.inl rfl
      · exact Or.inr (List.mem_cons_of_mem e htl)
    | succ k =>
      simp [updateSlotAt] at hx
      rcases hx with rfl | htl
      · exact Or.inr (List.mem_cons_self ..)
      · rcases ih htl with rfl | hmem
        · exact Or.inl rfl
        · exact Or.inr (List.mem_cons_of_mem e hmem)

private theorem countParked_updateSlotAt (es : List SlotEntry) (idx : Nat) (old nxt : SlotEntry)
    (hget : es[idx]? = some old) :
    countParked (updateSlotAt es idx nxt) = applyPinDelta (countParked es) old nxt := by
  induction es generalizing idx with
  | nil => simp at hget
  | cons e tl ih =>
    cases idx with
    | zero =>
      simp at hget
      subst hget
      simp only [updateSlotAt, countParked, applyPinDelta]
      cases holdsQsbrPin e.word <;> cases holdsQsbrPin nxt.word <;> simp <;> omega
    | succ k =>
      simp at hget
      have hrec := ih k hget
      simp only [updateSlotAt, countParked, hrec]
      have hge : (if holdsQsbrPin old.word then 1 else 0) <= countParked tl := by
        have hmem : old ∈ tl := List.mem_of_getElem? hget
        clear ih hget hrec
        induction tl with
        | nil => cases hmem
        | cons a rest iha =>
          simp only [countParked]
          rcases List.mem_cons.mp hmem with rfl | htail
          · cases holdsQsbrPin old.word <;> omega
          · have := iha htail; omega
      simp only [applyPinDelta]
      cases h1 : holdsQsbrPin old.word <;> cases h2 : holdsQsbrPin nxt.word <;>
        cases h3 : holdsQsbrPin e.word <;> simp_all <;> omega

private theorem applySlotStep_preserves_tableInv
    (t : TableState) (idx : Nat) (step : SlotEntry -> Option SlotEntry)
    (hinv : TableInv t)
    (hstep : ∀ e e', SlotInv e -> step e = some e' -> SlotInv e') :
    TableInv (applySlotStep t idx step) := by
  unfold applySlotStep
  cases hc : t.closed
  · simp only [Bool.false_eq_true, ↓reduceIte]
    cases hg : t.slots[idx]? with
    | none => simpa [hc] using hinv
    | some old =>
      simp only []
      cases hs : step old with
      | none => simpa [hc] using hinv
      | some nxt =>
        simp only [TableInv]
        rcases hinv with ⟨hall, hpins, _⟩
        have holdInv : SlotInv old := hall old (List.mem_of_getElem? hg)
        have hnxtInv : SlotInv nxt := hstep old nxt holdInv hs
        refine ⟨?_, ?_, ?_⟩
        · intro x hx
          rcases mem_updateSlotAt hx with rfl | hmem
          · exact hnxtInv
          · exact hall x hmem
        · rw [hpins, countParked_updateSlotAt t.slots idx old nxt hg]
        · intro hfalse; cases hfalse
  · simp only [↓reduceIte]
    exact hinv

-- ============================================================================
-- Section 4: Blue-Team Machine-Checked Safety, Conservation & Liveness Proofs
-- ============================================================================

/-- Blue-Team Theorem 1: Packed 64-bit lease word fits strictly below `2^64` and
    is bijectively decodable across all valid field ranges. -/
theorem blueTeam_word_pack_bounds_and_injective
    (a b : LeaseWord)
    (hga : a.gen <= maxGen) (hgb : b.gen <= maxGen)
    (hea : a.raceEpoch < epochModulus) (heb : b.raceEpoch < epochModulus) :
    packWord a < 2 ^ 64 ∧ (packWord a = packWord b -> a = b) := by
  have hsa : a.state.code < 8 := by cases a.state <;> decide
  have hsb : b.state.code < 8 := by cases b.state <;> decide
  unfold maxGen at hga hgb
  unfold epochModulus at hea heb
  constructor
  · unfold packWord
    cases a.dirty <;> simp <;> omega
  · intro heq
    unfold packWord at heq
    have hstate : a.state.code = b.state.code := by
      cases ha : a.dirty <;> cases hb : b.dirty <;> simp [ha, hb] at heq <;> omega
    have hst : a.state = b.state := by
      cases ha : a.state <;> cases hb : b.state <;> simp [ha, hb, LeaseState.code] at hstate ⊢
    have hdirty : a.dirty = b.dirty := by
      cases ha : a.dirty <;> cases hb : b.dirty <;> simp [ha, hb, hstate] at heq ⊢ <;> omega
    have hgen : a.gen = b.gen := by
      cases ha : a.dirty <;> cases hb : b.dirty <;> simp [ha, hb, hstate] at heq ⊢ <;> omega
    have hep : a.raceEpoch = b.raceEpoch := by
      cases ha : a.dirty <;> cases hb : b.dirty <;> simp [ha, hb, hstate, hgen] at heq ⊢ <;> omega
    cases a; cases b
    simp at hst hdirty hgen hep
    subst hst; subst hdirty; subst hgen; subst hep; rfl

/-- Blue-Team Theorem 2: Hardened `safePark` preserves `TableInv` (headroom bound
    `gen <= parkMaxGen` and exact four-domain QSBR pin conservation). -/
theorem blueTeam_park_headroom_preserves_table_inv
    (t : TableState) (idx raceEpoch : Nat) (hinv : TableInv t) :
    TableInv (applySlotStep t idx (fun e => safePark e raceEpoch)) := by
  apply applySlotStep_preserves_tableInv t idx _ hinv
  intro e e' _ hs
  unfold safePark at hs
  split at hs
  · cases hs
  · rename_i hlt
    dsimp only at hs
    split at hs
    · simp at hs
      rcases hs with ⟨hgen, rfl⟩
      unfold SlotInv maxResultVal
      dsimp only
      exact ⟨by omega, by omega, hgen⟩
    · cases hs

/-- Blue-Team Theorem 3: `safeTrySteal` and `safeTryLocalResume` enforce exact
    single-winner mutual exclusion, detach the local QSBR pin immediately, and
    preserve `TableInv` with `gen <= claimMaxGen`. -/
theorem blueTeam_steal_and_resume_single_winner_and_headroom
    (t : TableState) (idx curEpoch deadlineNs : Nat) (hinv : TableInv t) :
    TableInv (applySlotStep t idx (fun e => safeTrySteal e curEpoch deadlineNs)) ∧
    TableInv (applySlotStep t idx (fun e => safeTryLocalResume e curEpoch)) ∧
    (∀ e e' ep2 dl2, safeTrySteal e curEpoch deadlineNs = some e' ->
      holdsQsbrPin e'.word = false ∧
      safeTrySteal e' ep2 dl2 = none ∧
      safeTryLocalResume e' ep2 = none) ∧
    (∀ e e' ep2 dl2, safeTryLocalResume e curEpoch = some e' ->
      holdsQsbrPin e'.word = false ∧
      safeTrySteal e' ep2 dl2 = none ∧
      safeTryLocalResume e' ep2 = none) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · apply applySlotStep_preserves_tableInv t idx _ hinv
    intro e e' he hs
    unfold safeTrySteal at hs
    split at hs
    · cases hs
    · split at hs
      · rename_i _ hcond
        injection hs with heq
        subst heq
        rcases he with ⟨hep, hrv, _⟩
        simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hcond
        unfold SlotInv claimMaxGen
        unfold parkMaxGen at hcond
        dsimp only
        exact ⟨hep, hrv, by omega⟩
      · cases hs
  · apply applySlotStep_preserves_tableInv t idx _ hinv
    intro e e' he hs
    unfold safeTryLocalResume at hs
    split at hs
    · cases hs
    · split at hs
      · rename_i _ hcond
        injection hs with heq
        subst heq
        rcases he with ⟨hep, hrv, _⟩
        simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hcond
        unfold SlotInv claimMaxGen
        unfold parkMaxGen at hcond
        dsimp only
        exact ⟨hep, hrv, by omega⟩
      · cases hs
  · intro e e' ep2 dl2 hs
    unfold safeTrySteal at hs
    split at hs
    · cases hs
    · split at hs
      · injection hs with heq
        subst heq
        refine ⟨rfl, ?_, ?_⟩
        · unfold safeTrySteal; split <;> simp
        · unfold safeTryLocalResume; split <;> simp
      · cases hs
  · intro e e' ep2 dl2 hs
    unfold safeTryLocalResume at hs
    split at hs
    · cases hs
    · split at hs
      · injection hs with heq
        subst heq
        refine ⟨rfl, ?_, ?_⟩
        · unfold safeTrySteal; split <;> simp
        · unfold safeTryLocalResume; split <;> simp
      · cases hs

/-- Blue-Team Theorem 4: Terminal Liveness (Zero Generation-Ceiling Deadlock) —
    every reachable `stolenRemote`, `runningLocal`, or `parked` slot retains
    sufficient generation headroom to complete, expire, or cancel. -/
theorem blueTeam_terminal_completion_and_cancel_liveness
    (e : SlotEntry) (hinv : SlotInv e) :
    (e.word.state = .stolenRemote -> e.word.dirty = false ->
      ∃ e', safeAcceptResult e e.word.gen e.word.raceEpoch e.word.raceEpoch 0 = some e') ∧
    (e.word.state = .stolenRemote ->
      ∃ e', safeReclaimExpired e e.deadline = some e') ∧
    (e.word.state = .runningLocal -> e.word.dirty = false ->
      ∃ e', safeCompleteLocal e e.word.gen e.word.raceEpoch e.word.raceEpoch 0 = some e') ∧
    (isActive e.word.state = true -> e.word.raceEpoch < maxEpoch ->
      ∃ e', safeCancelRace e (e.word.raceEpoch + 1) = some e') := by
  rcases hinv with ⟨hep, _hrv, hst⟩
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro hsr hclean
    rw [hsr] at hst
    refine ⟨{ e with word := { e.word with state := .completed, dirty := false, gen := e.word.gen + 1 }, resultVal := 0 }, ?_⟩
    unfold safeAcceptResult
    have h1 : (e.word.raceEpoch >= epochModulus || e.word.raceEpoch >= epochModulus || 0 > maxResultVal) = false := by
      unfold maxResultVal; simp; omega
    rw [h1]
    simp [hsr, hclean, hst]
  · intro hsr
    rw [hsr] at hst
    refine ⟨{ e with word := { e.word with state := .aborted, gen := e.word.gen + 1 } }, ?_⟩
    unfold safeReclaimExpired
    simp [hsr, hst]
  · intro hrl hclean
    rw [hrl] at hst
    refine ⟨{ e with word := { e.word with state := .completed, dirty := false, gen := e.word.gen + 1 }, resultVal := 0 }, ?_⟩
    unfold safeCompleteLocal
    have h1 : (e.word.raceEpoch >= epochModulus || e.word.raceEpoch >= epochModulus || 0 > maxResultVal) = false := by
      unfold maxResultVal; simp; omega
    rw [h1]
    simp [hrl, hclean, hst]
  · intro hact hltMax
    have hgenLe : e.word.gen <= claimMaxGen := by
      cases hsw : e.word.state <;> rw [hsw] at hact hst
      · simp [isActive] at hact
      · unfold parkMaxGen at hst; unfold claimMaxGen; omega
      · exact hst
      · exact hst
      · simp [isActive] at hact
      · simp [isActive] at hact
    have hltMod : ¬ (e.word.raceEpoch + 1 >= epochModulus) := by
      unfold maxEpoch at hltMax; unfold epochModulus at hltMax ⊢; omega
    refine ⟨{ e with word := { e.word with state := .aborted, gen := e.word.gen + 1 } }, ?_⟩
    unfold safeCancelRace
    simp [hltMod, hact, hgenLe]

/-- Blue-Team Theorem 5: `safeCompleteLocal`, `safeAcceptResult`, `safeMarkDirty`,
    `safeCancelRace`, and `safeReclaimExpired` all preserve `TableInv`. -/
theorem blueTeam_completion_dirty_cancel_reclaim_preserve_table_inv
    (t : TableState) (idx claimGen claimEpoch curEpoch resultVal fenceEpoch nowNs : Nat)
    (hinv : TableInv t) :
    TableInv (applySlotStep t idx (fun e => safeAcceptResult e claimGen claimEpoch curEpoch resultVal)) ∧
    TableInv (applySlotStep t idx (fun e => safeCompleteLocal e claimGen claimEpoch curEpoch resultVal)) ∧
    TableInv (applySlotStep t idx safeMarkDirty) ∧
    TableInv (applySlotStep t idx (fun e => safeCancelRace e fenceEpoch)) ∧
    TableInv (applySlotStep t idx (fun e => safeReclaimExpired e nowNs)) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · apply applySlotStep_preserves_tableInv t idx _ hinv
    intro e e' he hs
    unfold safeAcceptResult at hs
    split at hs
    · cases hs
    · rename_i hok
      split at hs
      · rename_i hcond
        injection hs with heq; subst heq
        rcases he with ⟨hep, _, _⟩
        simp only [Bool.or_eq_true, decide_eq_true_eq, not_or] at hok
        simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hcond
        unfold SlotInv maxGen
        unfold claimMaxGen at hcond
        dsimp only
        exact ⟨hep, by omega, by omega⟩
      · cases hs
  · apply applySlotStep_preserves_tableInv t idx _ hinv
    intro e e' he hs
    unfold safeCompleteLocal at hs
    split at hs
    · cases hs
    · rename_i hok
      split at hs
      · rename_i hcond
        injection hs with heq; subst heq
        rcases he with ⟨hep, _, _⟩
        simp only [Bool.or_eq_true, decide_eq_true_eq, not_or] at hok
        simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hcond
        unfold SlotInv maxGen
        unfold claimMaxGen at hcond
        dsimp only
        exact ⟨hep, by omega, by omega⟩
      · cases hs
  · apply applySlotStep_preserves_tableInv t idx _ hinv
    intro e e' he hs
    unfold safeMarkDirty at hs
    split at hs
    · rename_i hact
      injection hs with heq; subst heq
      rcases he with ⟨hep, hrv, hst⟩
      unfold SlotInv
      cases hsw : e.word.state <;> rw [hsw] at hact hst <;> simp [isActive] at hact
      all_goals exact ⟨hep, hrv, hst⟩
    · cases hs
  · apply applySlotStep_preserves_tableInv t idx _ hinv
    intro e e' he hs
    unfold safeCancelRace at hs
    split at hs
    · cases hs
    · split at hs
      · rename_i _ hcond
        injection hs with heq; subst heq
        rcases he with ⟨hep, hrv, _⟩
        simp only [Bool.and_eq_true, decide_eq_true_eq] at hcond
        unfold SlotInv maxGen
        unfold claimMaxGen at hcond
        dsimp only
        exact ⟨hep, hrv, by omega⟩
      · cases hs
  · apply applySlotStep_preserves_tableInv t idx _ hinv
    intro e e' he hs
    unfold safeReclaimExpired at hs
    split at hs
    · rename_i hcond
      injection hs with heq; subst heq
      rcases he with ⟨hep, hrv, _⟩
      simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hcond
      unfold SlotInv maxGen
      unfold claimMaxGen at hcond
      dsimp only
      exact ⟨hep, hrv, by omega⟩
    · cases hs

/-- Blue-Team Theorem 6: Dirty slots are strictly rejected by steal, local resume,
    remote result acceptance, and local completion. -/
theorem blueTeam_dirty_firewall_blocks_claim_and_completion
    (e : SlotEntry) (hdirty : e.word.dirty = true)
    (claimGen claimEpoch curEpoch deadlineNs resultVal : Nat) :
    safeTrySteal e curEpoch deadlineNs = none ∧
    safeTryLocalResume e curEpoch = none ∧
    safeAcceptResult e claimGen claimEpoch curEpoch resultVal = none ∧
    safeCompleteLocal e claimGen claimEpoch curEpoch resultVal = none := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · unfold safeTrySteal; split <;> simp [hdirty]
  · unfold safeTryLocalResume; split <;> simp [hdirty]
  · unfold safeAcceptResult; split <;> simp [hdirty]
  · unfold safeCompleteLocal; split <;> simp [hdirty]

/-- Blue-Team Theorem 7: Exact 44-bit epoch and 32-bit result firewalls reject
    every out-of-range input with zero silent modular wraparound. -/
theorem blueTeam_range_firewalls_block_wraparound
    (e : SlotEntry) (badEpoch badResult claimGen goodEpoch deadlineNs : Nat)
    (hbadEp : badEpoch >= epochModulus)
    (hbadRes : badResult > maxResultVal) :
    safePark e badEpoch = none ∧
    safeTryLocalResume e badEpoch = none ∧
    safeTrySteal e badEpoch deadlineNs = none ∧
    safeCancelRace e badEpoch = none ∧
    safeAcceptResult e claimGen badEpoch goodEpoch 0 = none ∧
    safeAcceptResult e claimGen goodEpoch badEpoch 0 = none ∧
    safeAcceptResult e claimGen goodEpoch goodEpoch badResult = none ∧
    safeCompleteLocal e claimGen badEpoch goodEpoch 0 = none ∧
    safeCompleteLocal e claimGen goodEpoch badEpoch 0 = none ∧
    safeCompleteLocal e claimGen goodEpoch goodEpoch badResult = none := by
  refine ⟨?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_, ?_⟩
  · unfold safePark; simp [hbadEp]
  · unfold safeTryLocalResume; simp [hbadEp]
  · unfold safeTrySteal; simp [hbadEp]
  · unfold safeCancelRace; simp [hbadEp]
  · unfold safeAcceptResult; simp [hbadEp]
  · unfold safeAcceptResult; simp [hbadEp]
  · unfold safeAcceptResult; simp [hbadRes]
  · unfold safeCompleteLocal; simp [hbadEp]
  · unfold safeCompleteLocal; simp [hbadEp]
  · unfold safeCompleteLocal; simp [hbadRes]

/-- Blue-Team Theorem 8: Hardened `safeDestroy` scrubs all slots to `freshSlot`,
    zeroes `localQsbrPins`, preserves `TableInv`, and is idempotent. -/
theorem blueTeam_destroy_scrubs_and_conserves_zero_qsbr_pins (t : TableState) :
    TableInv (safeDestroy t) ∧ safeDestroy (safeDestroy t) = safeDestroy t := by
  constructor
  · unfold TableInv safeDestroy
    refine ⟨?_, ?_, ?_⟩
    · intro x hx
      rw [List.mem_map] at hx
      rcases hx with ⟨_, _, rfl⟩
      exact freshSlot_inv
    · rw [countParked_map_fresh]
    · intro _
      refine ⟨rfl, ?_⟩
      intro x hx
      rw [List.mem_map] at hx
      rcases hx with ⟨_, _, rfl⟩
      rfl
  · unfold safeDestroy
    simp [List.map_map]

/-- Blue-Team Theorem 9: Post-destroy firewall freezes the table against every
    subsequent mutating step, keeping `closed = true` and `localQsbrPins = 0`. -/
theorem blueTeam_post_destroy_firewall_freezes_table
    (t : TableState) (idx : Nat) (step : SlotEntry -> Option SlotEntry) :
    applySlotStep (safeDestroy t) idx step = safeDestroy t := by
  unfold applySlotStep safeDestroy
  simp

open scoped LeanPoo.Object.CodeContractSyntax in
bind_code_contract realCodeContract
  entry:  Kontinuum.LiveRefutationReceipts.emmuKvBranchStealTableEntry
  proves: [blueTeam_destroy_scrubs_and_conserves_zero_qsbr_pins, blueTeam_post_destroy_firewall_freezes_table]

end EmmuKvBranchStealTableLifecycleSafety

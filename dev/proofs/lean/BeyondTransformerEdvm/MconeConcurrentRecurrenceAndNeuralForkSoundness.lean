import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Soundness & Constructive Refutation Suite for:
1. Demand-Driven Adaptive Dyadic Concurrent GDN Recurrence Replay:
   - Eliminates all hardcoded scratch-width ceilings by deriving the effective
     width bound `effCap = min(platCap, byteBudget / (nGdn * rowBytes))`
     directly from active `:clan/poo` platform capabilities and model geometry.
   - Grows scratch capacity dyadically on demand (`nextPow2(nAcc)` clamped to
     `effCap`), proving universally that `nAcc <= newWidth <= effCap`, total
     device bytes `nGdn * rowBytes * newWidth <= byteBudget`, pairwise layer
     `y_out` slices `[gi * yStride, (gi+1) * yStride)` are strictly disjoint,
     and any reallocation that frees a previous buffer strictly evicts cached
     replay tapes before reuse.
2. Post-Spine Dark-Slot Neural Top-2 Fork Grafting:
   - Places competing roots `r_1 .. r_{K-1}` first after the contiguous leading
     spine `[0 .. primaryDepth - 1]` and grafts high-mass `DFlash` Top-2 forks
     into remaining dark slots while strictly preserving `K >= 2` competing
     roots, distinct sibling tokens, zero cross-tree ancestor mask leakage,
     leading-spine zero-compaction, and exact compaction on rescued fork hits.
-/

namespace BeyondTransformerEdvm.MconeConcurrentRecurrenceAndNeuralForkSoundness

open LeanPoo.Verification

def forkSlotCap (isRecurrent : Bool) : Nat :=
  if isRecurrent then 8 else 16

/-- Bounded-fuel smallest power of two `>= x`. -/
def nextPow2Aux : Nat -> Nat -> Nat -> Nat
  | 0, p, _ => p
  | fuel + 1, p, x => if p >= x then p else nextPow2Aux fuel (p * 2) x

def nextPow2 (x : Nat) : Nat :=
  nextPow2Aux x 1 x

/-- Effective concurrent recurrence scratch width ceiling derived strictly from
    platform capability `platCap`, model layer geometry `(nGdn, rowBytes)`, and
    platform memory envelope `byteBudget` (zero hardcoded widths). -/
def adaptiveScratchEffCap (platCap nGdn rowBytes byteBudget : Nat) : Nat :=
  if nGdn == 0 || rowBytes == 0 then 0
  else Nat.min platCap (byteBudget / (nGdn * rowBytes))

/-- Demand-driven dyadic adaptive scratch-width planner mirroring
    `recur-replay-adaptive-scratch-width` in `device-program-waves.ss`. -/
def adaptiveScratchWidth
    (curWidth nAcc platCap nGdn rowBytes byteBudget : Nat) : Nat :=
  if nAcc == 0 || platCap == 0 || nGdn == 0 || rowBytes == 0 || byteBudget == 0 then
    0
  else
    let effCap := adaptiveScratchEffCap platCap nGdn rowBytes byteBudget
    if nAcc > effCap then
      0
    else if curWidth >= nAcc && curWidth <= effCap then
      curWidth
    else
      Nat.min effCap (nextPow2 nAcc)

/-- Concurrent GDN recurrence replay admissibility gate. -/
def concurrentRecurrenceAdmissible
    (nGdn nAcc maxScratchB : Nat) (hasScratchBuf : Bool) : Bool :=
  hasScratchBuf && decide (0 < nGdn) && decide (1 <= nAcc) && decide (nAcc <= maxScratchB)

/-- Total device bytes for disjoint per-layer `y_out` scratch. -/
def concurrentRecurrenceScratchBytes (nGdn rowBytes width : Nat) : Nat :=
  nGdn * (rowBytes * width)

/-- Maximum spare dark slots available for post-spine neural forks while strictly
    reserving at least one disjoint slot for competing root `r_1` (`K >= 2`). -/
def maxDarkSlotForkBudget (isRecurrent : Bool) (primaryDepth maxPolicyForks : Nat) : Nat :=
  let cap := forkSlotCap isRecurrent
  if primaryDepth + 1 < cap then
    Nat.min maxPolicyForks (cap - primaryDepth - 1)
  else
    0

/-- Eligibility gate for grafting a single `DFlash` Top-2 neural fork at `parentSlot`. -/
def neuralForkEntryAdmissible
    (parentSlot primaryDepth primaryChildTok altTok altP2Bps minP2Bps
     parentP1Bps minParentP1Bps : Nat) : Bool :=
  decide (parentSlot + 1 < primaryDepth) &&
  decide (altTok != primaryChildTok) &&
  decide (altP2Bps >= minP2Bps) &&
  (decide (parentSlot = 0) || decide (parentP1Bps >= minParentP1Bps))

/-- Contiguous leading-prefix predicate `[0, 1, ..., n - 1]`. -/
def isContigPrefixAux : List Nat -> Nat -> Bool
  | [], _ => true
  | x :: xs, idx => decide (x = idx) && isContigPrefixAux xs (idx + 1)

def forkCompactionRequired (accPath : List Nat) : Bool :=
  !(isContigPrefixAux accPath 0)

/-- Adaptive concurrent recurrence replay audit record (fully parametric). -/
structure AdaptiveRecurrenceAudit where
  nGdn               : Nat
  rowBytes           : Nat
  platCap            : Nat
  byteBudget         : Nat
  curWidth           : Nat
  nAcc               : Nat
  newWidth           : Nat
  hasScratchBuf      : Bool
  dispatchedConcur   : Bool
  reallocatedBuf     : Bool
  evictedReplayTapes : Bool
  deriving Repr, DecidableEq

/-- Dark-slot neural fork grafting & commit audit record. -/
structure DarkSlotNeuralForkAudit where
  isRecurrent      : Bool
  primaryDepth     : Nat
  maxPolicyForks   : Nat
  forkCount        : Nat
  rootCount        : Nat
  totalNodes       : Nat
  forkParentSlot   : Nat
  forkSlot         : Nat
  primaryChildTok  : Nat
  forkAltTok       : Nat
  forkOwnerRoot    : Nat
  crossTreeBits    : Nat
  accPath          : List Nat
  needsCompactFlag : Bool
  postRoMode       : Nat
  deriving Repr, DecidableEq

/-- Complete admissibility law for demand-driven adaptive concurrent recurrence replay:
    1. Planned `newWidth` equals `adaptiveScratchWidth` (zero hardcoded ceilings).
    2. Total device footprint never exceeds `byteBudget`.
    3. Concurrent dispatch requires valid scratch covering `nAcc <= newWidth`.
    4. Any reallocation replacing a live buffer (`curWidth > 0 && reallocatedBuf`)
       strictly requires evicting cached replay tapes before freeing the old buffer. -/
def adaptiveRecurrenceAuditValid (a : AdaptiveRecurrenceAudit) : Bool :=
  let planned := adaptiveScratchWidth a.curWidth a.nAcc a.platCap a.nGdn a.rowBytes a.byteBudget
  decide (0 < a.nGdn) &&
  decide (0 < a.rowBytes) &&
  decide (0 < a.platCap) &&
  decide (1 <= a.nAcc) &&
  decide (a.newWidth = planned) &&
  decide (concurrentRecurrenceScratchBytes a.nGdn a.rowBytes a.newWidth <= a.byteBudget) &&
  (if a.reallocatedBuf && decide (a.curWidth > 0) then a.evictedReplayTapes else true) &&
  (if a.dispatchedConcur then
     concurrentRecurrenceAdmissible a.nGdn a.nAcc a.newWidth a.hasScratchBuf
   else true)

/-- Complete admissibility law for post-spine dark-slot neural fork grafting. -/
def darkSlotNeuralForkAuditValid (a : DarkSlotNeuralForkAudit) : Bool :=
  let cap    := forkSlotCap a.isRecurrent
  let budget := maxDarkSlotForkBudget a.isRecurrent a.primaryDepth a.maxPolicyForks
  decide (a.primaryDepth >= 2) &&
  decide (a.primaryDepth < cap) &&
  decide (a.forkCount <= budget) &&
  decide (a.rootCount >= 2) &&
  decide (a.primaryDepth + a.forkCount + (a.rootCount - 1) <= cap) &&
  decide (a.totalNodes = a.primaryDepth + a.forkCount + (a.rootCount - 1)) &&
  decide (a.crossTreeBits = 0) &&
  (if a.forkCount > 0 then
     decide (a.forkParentSlot + 1 < a.primaryDepth) &&
     decide (a.forkSlot >= a.primaryDepth) &&
     decide (a.forkSlot < a.totalNodes) &&
     decide (a.forkAltTok != a.primaryChildTok) &&
     decide (a.forkOwnerRoot = 0)
   else true) &&
  decide (a.accPath.length >= 1) &&
  decide (a.accPath.length <= a.primaryDepth) &&
  decide (a.needsCompactFlag = forkCompactionRequired a.accPath) &&
  decide (a.postRoMode = 0)

-- ============================================================================
-- Positive Universal & Parametric Soundness Theorems
-- ============================================================================

/-- Pairwise disjoint per-layer `y_out` byte spans `[gi * stride, (gi+1) * stride)`
    eliminate all write-after-write hazards under concurrent dispatch. -/
theorem concurrent_recurrence_disjoint_y_slices
    (gi gj yStride : Nat) (hNe : gi != gj) :
    (gi + 1) * yStride <= gj * yStride ∨ (gj + 1) * yStride <= gi * yStride := by
  have hNe' : gi ≠ gj := by
    intro hEq
    subst hEq
    simp at hNe
  rcases Nat.lt_or_gt_of_ne hNe' with hLt | hGt
  · left
    exact Nat.mul_le_mul_right yStride (Nat.succ_le_of_lt hLt)
  · right
    exact Nat.mul_le_mul_right yStride (Nat.succ_le_of_lt hGt)

private theorem nextPow2Aux_ge :
    ∀ fuel p x : Nat, p > 0 -> p + fuel >= x -> nextPow2Aux fuel p x >= x := by
  intro fuel
  induction fuel with
  | zero =>
    intro p x _ hGe
    simpa [nextPow2Aux] using hGe
  | succ k ih =>
    intro p x hp hGe
    unfold nextPow2Aux
    by_cases h : p >= x
    · simp [h]
    · simp [h]
      apply ih (p * 2) x (by omega)
      omega

theorem nextPow2_ge (x : Nat) : nextPow2 x >= x := by
  unfold nextPow2
  exact nextPow2Aux_ge x 1 x (by omega) (by omega)

/-- Universal parametric safety theorem (zero hardcoded constants):
    for ANY model geometry `(nGdn, rowBytes)`, ANY platform cap `platCap`,
    ANY memory budget `byteBudget`, and ANY commit width `nAcc`, if
    `adaptiveScratchWidth` returns `w > 0`, then:
    1. `nAcc <= w` (covers the commit width),
    2. `w <= platCap` (respects dynamic platform capability),
    3. `nGdn * (rowBytes * w) <= byteBudget` (never overflows SLC / memory budget). -/
theorem adaptive_scratch_width_universal_envelope
    (curWidth nAcc platCap nGdn rowBytes byteBudget : Nat)
    (hPos : adaptiveScratchWidth curWidth nAcc platCap nGdn rowBytes byteBudget > 0) :
    let w := adaptiveScratchWidth curWidth nAcc platCap nGdn rowBytes byteBudget
    nAcc <= w ∧ w <= platCap ∧
    concurrentRecurrenceScratchBytes nGdn rowBytes w <= byteBudget := by
  intro w
  have hwDef : w = adaptiveScratchWidth curWidth nAcc platCap nGdn rowBytes byteBudget := rfl
  unfold adaptiveScratchWidth at hwDef hPos
  by_cases hZero : nAcc == 0 || platCap == 0 || nGdn == 0 || rowBytes == 0 || byteBudget == 0
  · simp [hZero] at hPos
  · simp only [hZero, Bool.false_eq_true, ite_false] at hwDef hPos
    by_cases hOver : nAcc > adaptiveScratchEffCap platCap nGdn rowBytes byteBudget
    · simp only [hOver, ite_true] at hPos
      omega
    · simp only [hOver, ite_false] at hwDef hPos
      have hNgdNe : nGdn ≠ 0 := by
        intro hEq; simp [hEq] at hZero
      have hRowNe : rowBytes ≠ 0 := by
        intro hEq; simp [hEq] at hZero
      have hEffVal :
          adaptiveScratchEffCap platCap nGdn rowBytes byteBudget =
          Nat.min platCap (byteBudget / (nGdn * rowBytes)) := by
        unfold adaptiveScratchEffCap
        have hNz : (nGdn == 0 || rowBytes == 0) = false := by
          simp [hNgdNe, hRowNe]
        simp [hNz]
      have hEffLePlat : adaptiveScratchEffCap platCap nGdn rowBytes byteBudget <= platCap := by
        rw [hEffVal]; exact Nat.min_le_left _ _
      have hEffLeMem :
          adaptiveScratchEffCap platCap nGdn rowBytes byteBudget <= byteBudget / (nGdn * rowBytes) := by
        rw [hEffVal]; exact Nat.min_le_right _ _
      have hBound : nAcc <= w ∧ w <= adaptiveScratchEffCap platCap nGdn rowBytes byteBudget := by
        by_cases hKeep :
            (decide (curWidth >= nAcc) &&
             decide (curWidth <= adaptiveScratchEffCap platCap nGdn rowBytes byteBudget)) = true
        · simp only [hKeep, ite_true] at hwDef
          simp only [Bool.and_eq_true, decide_eq_true_eq] at hKeep
          omega
        · simp only [hKeep] at hwDef
          have hP2 : nextPow2 nAcc >= nAcc := nextPow2_ge nAcc
          rw [hwDef]
          exact ⟨Nat.le_min.mpr ⟨by omega, hP2⟩, Nat.min_le_left _ _⟩
      have hBytes : concurrentRecurrenceScratchBytes nGdn rowBytes w <= byteBudget := by
        unfold concurrentRecurrenceScratchBytes
        have hWleDiv : w <= byteBudget / (nGdn * rowBytes) := Nat.le_trans hBound.2 hEffLeMem
        have hMul : nGdn * rowBytes * w <= nGdn * rowBytes * (byteBudget / (nGdn * rowBytes)) :=
          Nat.mul_le_mul_left (nGdn * rowBytes) hWleDiv
        have hDivLe : nGdn * rowBytes * (byteBudget / (nGdn * rowBytes)) <= byteBudget :=
          Nat.mul_div_le byteBudget (nGdn * rowBytes)
        have hAssoc : nGdn * (rowBytes * w) = nGdn * rowBytes * w := (Nat.mul_assoc _ _ _).symm
        omega
      exact ⟨hBound.1, Nat.le_trans hBound.2 hEffLePlat, hBytes⟩

/-- Universal fail-closed theorem: exceeding platform capability OR memory budget
    always yields `0` (safe serial fallback). -/
theorem adaptive_scratch_width_fails_closed
    (curWidth nAcc platCap nGdn rowBytes byteBudget : Nat)
    (hExceed : nAcc > adaptiveScratchEffCap platCap nGdn rowBytes byteBudget) :
    adaptiveScratchWidth curWidth nAcc platCap nGdn rowBytes byteBudget = 0 := by
  unfold adaptiveScratchWidth
  by_cases hZero : nAcc == 0 || platCap == 0 || nGdn == 0 || rowBytes == 0 || byteBudget == 0
  · simp [hZero]
  · simp [hZero, hExceed]

/-- Concrete multi-model, multi-platform adaptive instantiations (zero hardcoded widths):
    - 24L OpenJEV-4B on unified 4 MiB Metal (`platCap=8`): dyadic `0->1->2->4->8`, `9->0`.
    - 30L Qwen4-35B on unified 4 MiB Metal (`platCap=8`): `5->8` (`3.75 MiB <= 4 MiB`).
    - 64L large model on unified 4 MiB Metal (`platCap=8`): auto-capped to `effCap=4` (`4.0 MiB`), `5->0`.
    - 24L model on discrete 16 MiB HBM GPU (`platCap=16`): auto-scales `12->16` (`6.0 MiB <= 16 MiB`).
    - 24L model on unified CPU-SIMD (`platCap=4`): auto-capped to `4`, `5->0`. -/
theorem adaptive_scratch_multi_model_platform_instantiations :
    adaptiveScratchWidth 0 1 8 24 16384 4194304 = 1 ∧
    adaptiveScratchWidth 1 2 8 24 16384 4194304 = 2 ∧
    adaptiveScratchWidth 2 3 8 24 16384 4194304 = 4 ∧
    adaptiveScratchWidth 4 5 8 24 16384 4194304 = 8 ∧
    adaptiveScratchWidth 8 4 8 24 16384 4194304 = 8 ∧
    adaptiveScratchWidth 8 9 8 24 16384 4194304 = 0 ∧
    adaptiveScratchWidth 0 5 8 30 16384 4194304 = 8 ∧
    adaptiveScratchWidth 0 4 8 64 16384 4194304 = 4 ∧
    adaptiveScratchWidth 4 5 8 64 16384 4194304 = 0 ∧
    adaptiveScratchWidth 0 12 16 24 16384 16777216 = 16 ∧
    adaptiveScratchWidth 0 5 4 24 16384 4194304 = 0 := by
  decide

/-- Dark-slot fork budget strictly reserves at least one competing root slot (`K >= 2`)
    for every `primaryDepth in [2 .. slotCap - 1]`. -/
theorem dark_slot_fork_budget_preserves_competing_root
    (isRecurrent : Bool) (primaryDepth maxPolicyForks : Nat)
    (hDepth : primaryDepth < forkSlotCap isRecurrent) :
    primaryDepth + maxDarkSlotForkBudget isRecurrent primaryDepth maxPolicyForks + 1
      <= forkSlotCap isRecurrent := by
  cases isRecurrent
  · simp only [maxDarkSlotForkBudget, forkSlotCap, Bool.false_eq_true, ite_false, Nat.min_def] at hDepth ⊢
    split
    · split <;> omega
    · omega
  · simp only [maxDarkSlotForkBudget, forkSlotCap, ite_true, Nat.min_def] at hDepth ⊢
    split
    · split <;> omega
    · omega

/-- Primary leading-spine hits `[0 .. nAcc - 1]` stay zero-compaction even with
    dark-slot forks present, whereas rescued neural fork hits strictly require compaction. -/
theorem leading_spine_zero_compact_and_fork_hit_compact :
    forkCompactionRequired [0] = false ∧
    forkCompactionRequired [0, 1] = false ∧
    forkCompactionRequired [0, 1, 2, 3, 4, 5, 6] = false ∧
    forkCompactionRequired [0, 4] = true ∧
    forkCompactionRequired [0, 7] = true ∧
    forkCompactionRequired [0, 1, 6] = true := by
  decide

private def verifiedForkRescueWitness : DarkSlotNeuralForkAudit :=
  { isRecurrent := true, primaryDepth := 4, maxPolicyForks := 2, forkCount := 1,
    rootCount := 4, totalNodes := 8, forkParentSlot := 0, forkSlot := 7,
    primaryChildTok := 101, forkAltTok := 202, forkOwnerRoot := 0,
    crossTreeBits := 0, accPath := [0, 7], needsCompactFlag := true, postRoMode := 0 }

theorem verified_dark_slot_fork_rescue_sound :
    darkSlotNeuralForkAuditValid verifiedForkRescueWitness = true := by
  decide

/-- Any valid dark-slot neural fork audit guarantees `K >= 2`, `totalNodes <= slotCap`,
    `crossTreeBits = 0`, and `postRoMode = 0`. -/
theorem dark_slot_neural_fork_valid_guarantees_safety
    (a : DarkSlotNeuralForkAudit) (h : darkSlotNeuralForkAuditValid a = true) :
    a.rootCount >= 2 ∧ a.totalNodes <= forkSlotCap a.isRecurrent ∧
    a.crossTreeBits = 0 ∧ a.postRoMode = 0 := by
  unfold darkSlotNeuralForkAuditValid at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  omega

-- ============================================================================
-- Constructive Adversarial Refutations (6/6 via `refuteOptimization_disproves`)
-- ============================================================================

-- Refutation 1: Hardcoded width `8` overflows the `4 MiB` unified budget on a `64`-layer model.
def buggyHardcodedWidthOverflowsBudget (a : AdaptiveRecurrenceAudit) : Bool :=
  decide (0 < a.nGdn) && decide (0 < a.rowBytes) &&
  decide (1 <= a.nAcc) && decide (a.nAcc <= a.platCap) && a.hasScratchBuf

private def witnessHardcodedOverflow64L : AdaptiveRecurrenceAudit :=
  { nGdn := 64, rowBytes := 16384, platCap := 8, byteBudget := 4194304,
    curWidth := 4, nAcc := 5, newWidth := 8, hasScratchBuf := true,
    dispatchedConcur := true, reallocatedBuf := true, evictedReplayTapes := true }

theorem refute_hardcoded_width_overflows_budget :
    ¬ (∀ a : AdaptiveRecurrenceAudit,
        decide (buggyHardcodedWidthOverflowsBudget a = adaptiveRecurrenceAuditValid a) = true) :=
  refuteOptimization_disproves [witnessHardcodedOverflow64L]
    adaptiveRecurrenceAuditValid buggyHardcodedWidthOverflowsBudget
    (fun _ safe cand => decide (cand = safe)) witnessHardcodedOverflow64L (by decide)

-- Refutation 2: Reallocating & freeing old scratch buffer without evicting cached replay tapes.
def buggyNoTapeEvictionOnGrowth (a : AdaptiveRecurrenceAudit) : Bool :=
  let planned := adaptiveScratchWidth a.curWidth a.nAcc a.platCap a.nGdn a.rowBytes a.byteBudget
  decide (0 < a.nGdn) && decide (0 < a.rowBytes) && decide (0 < a.platCap) &&
  decide (1 <= a.nAcc) && decide (a.newWidth = planned) &&
  decide (concurrentRecurrenceScratchBytes a.nGdn a.rowBytes a.newWidth <= a.byteBudget) &&
  (if a.dispatchedConcur then
     concurrentRecurrenceAdmissible a.nGdn a.nAcc a.newWidth a.hasScratchBuf
   else true)

private def witnessStaleTapeOnGrowth : AdaptiveRecurrenceAudit :=
  { nGdn := 24, rowBytes := 16384, platCap := 8, byteBudget := 4194304,
    curWidth := 4, nAcc := 5, newWidth := 8, hasScratchBuf := true,
    dispatchedConcur := true, reallocatedBuf := true, evictedReplayTapes := false }

theorem refute_stale_tape_after_adaptive_growth :
    ¬ (∀ a : AdaptiveRecurrenceAudit,
        decide (buggyNoTapeEvictionOnGrowth a = adaptiveRecurrenceAuditValid a) = true) :=
  refuteOptimization_disproves [witnessStaleTapeOnGrowth]
    adaptiveRecurrenceAuditValid buggyNoTapeEvictionOnGrowth
    (fun _ safe cand => decide (cand = safe)) witnessStaleTapeOnGrowth (by decide)

-- Refutation 3: Grafting a fork on `D = 7` (`slotCap = 8`), starving `K >= 2` competing roots.
def buggyForkStarvesCompetingRoot (a : DarkSlotNeuralForkAudit) : Bool :=
  decide (a.primaryDepth >= 2) && decide (a.totalNodes <= forkSlotCap a.isRecurrent) &&
  decide (a.crossTreeBits = 0) && decide (a.postRoMode = 0)

private def witnessForkStarvesK2 : DarkSlotNeuralForkAudit :=
  { isRecurrent := true, primaryDepth := 7, maxPolicyForks := 2, forkCount := 1,
    rootCount := 1, totalNodes := 8, forkParentSlot := 0, forkSlot := 7,
    primaryChildTok := 101, forkAltTok := 202, forkOwnerRoot := 0,
    crossTreeBits := 0, accPath := [0, 7], needsCompactFlag := true, postRoMode := 0 }

theorem refute_fork_starves_competing_root :
    ¬ (∀ a : DarkSlotNeuralForkAudit,
        decide (buggyForkStarvesCompetingRoot a = darkSlotNeuralForkAuditValid a) = true) :=
  refuteOptimization_disproves [witnessForkStarvesK2]
    darkSlotNeuralForkAuditValid buggyForkStarvesCompetingRoot
    (fun _ safe cand => decide (cand = safe)) witnessForkStarvesK2 (by decide)

-- Refutation 4: Grafting a duplicate sibling token (`forkAltTok = primaryChildTok`).
def buggyDuplicateSiblingFork (a : DarkSlotNeuralForkAudit) : Bool :=
  decide (a.primaryDepth >= 2) && decide (a.rootCount >= 2) &&
  decide (a.totalNodes <= forkSlotCap a.isRecurrent) &&
  decide (a.crossTreeBits = 0) && decide (a.postRoMode = 0)

private def witnessDuplicateSiblingFork : DarkSlotNeuralForkAudit :=
  { isRecurrent := true, primaryDepth := 5, maxPolicyForks := 2, forkCount := 1,
    rootCount := 3, totalNodes := 8, forkParentSlot := 0, forkSlot := 5,
    primaryChildTok := 101, forkAltTok := 101, forkOwnerRoot := 0,
    crossTreeBits := 0, accPath := [0, 5], needsCompactFlag := true, postRoMode := 0 }

theorem refute_duplicate_sibling_fork :
    ¬ (∀ a : DarkSlotNeuralForkAudit,
        decide (buggyDuplicateSiblingFork a = darkSlotNeuralForkAuditValid a) = true) :=
  refuteOptimization_disproves [witnessDuplicateSiblingFork]
    darkSlotNeuralForkAuditValid buggyDuplicateSiblingFork
    (fun _ safe cand => decide (cand = safe)) witnessDuplicateSiblingFork (by decide)

-- Refutation 5: Skipping compaction (`needsCompactFlag = false`) on a rescued neural fork hit.
def buggySkipCompactOnForkHit (a : DarkSlotNeuralForkAudit) : Bool :=
  decide (a.primaryDepth >= 2) && decide (a.rootCount >= 2) &&
  decide (a.totalNodes <= forkSlotCap a.isRecurrent) &&
  decide (a.forkAltTok != a.primaryChildTok) &&
  decide (a.crossTreeBits = 0) && decide (a.postRoMode = 0)

private def witnessForkHitNoCompact : DarkSlotNeuralForkAudit :=
  { isRecurrent := true, primaryDepth := 5, maxPolicyForks := 2, forkCount := 1,
    rootCount := 3, totalNodes := 8, forkParentSlot := 0, forkSlot := 5,
    primaryChildTok := 101, forkAltTok := 202, forkOwnerRoot := 0,
    crossTreeBits := 0, accPath := [0, 5], needsCompactFlag := false, postRoMode := 0 }

theorem refute_skip_compact_on_fork_hit :
    ¬ (∀ a : DarkSlotNeuralForkAudit,
        decide (buggySkipCompactOnForkHit a = darkSlotNeuralForkAuditValid a) = true) :=
  refuteOptimization_disproves [witnessForkHitNoCompact]
    darkSlotNeuralForkAuditValid buggySkipCompactOnForkHit
    (fun _ safe cand => decide (cand = safe)) witnessForkHitNoCompact (by decide)

-- Refutation 6: Assigning a dark-slot fork to a competing root owner (`forkOwnerRoot != 0`).
def buggyCrossTreeForkOwner (a : DarkSlotNeuralForkAudit) : Bool :=
  decide (a.primaryDepth >= 2) && decide (a.rootCount >= 2) &&
  decide (a.totalNodes <= forkSlotCap a.isRecurrent) &&
  decide (a.forkAltTok != a.primaryChildTok) &&
  decide (a.needsCompactFlag = forkCompactionRequired a.accPath) &&
  decide (a.postRoMode = 0)

private def witnessCrossTreeFork : DarkSlotNeuralForkAudit :=
  { isRecurrent := true, primaryDepth := 5, maxPolicyForks := 2, forkCount := 1,
    rootCount := 3, totalNodes := 8, forkParentSlot := 0, forkSlot := 5,
    primaryChildTok := 101, forkAltTok := 202, forkOwnerRoot := 1,
    crossTreeBits := 1, accPath := [0, 5], needsCompactFlag := true, postRoMode := 0 }

theorem refute_cross_tree_fork_owner :
    ¬ (∀ a : DarkSlotNeuralForkAudit,
        decide (buggyCrossTreeForkOwner a = darkSlotNeuralForkAuditValid a) = true) :=
  refuteOptimization_disproves [witnessCrossTreeFork]
    darkSlotNeuralForkAuditValid buggyCrossTreeForkOwner
    (fun _ safe cand => decide (cand = safe)) witnessCrossTreeFork (by decide)

end BeyondTransformerEdvm.MconeConcurrentRecurrenceAndNeuralForkSoundness

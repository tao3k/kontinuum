/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Performance Laws for:
    1. Tiered Bilingual Prefix Shortlist Layout & Decoupled Dual-Capacity
       FR-Spec (`K_draft = 32768` vs `K_target = 88064`) with Multi-Char CJK
       Prefix Preservation and Duplicate-Free Swap Pinning
    2. Complete `stage-slot = 0 -> 1` Dyadic Prefill Tail Closure (`B in {1,2,4,8}, lm = true`)

  Model-blind, complete, constructive Lean 4 proofs.
-/

namespace ShannonEntropyBpat.TieredBilingualDraftShortlistAndStageSlotTailClosureLaw

-- ============================================================================
-- Section 1: Tiered Bilingual Prefix Layout & Decoupled `K_draft` vs `K_target`
-- ============================================================================

def alignDown64 (n : Nat) : Nat := (n / 64) * 64

def clampNat (x lo hi : Nat) : Nat :=
  if x < lo then lo else if x > hi then hi else x

/-- Pure Tier-1 decoupled drafter FR-Spec capacity law (default `32768`, 64-aligned):
    preserves `kTarget` verbatim for coverage-exact target LM-head (`3 * kTarget >= V`)
    while bounding the drafter `Q4_0_GPU` projection & top-k table to `min(kTarget, effCap)`. -/
def dflashDraftFrspecK (kTarget vocabSize draftCap : Nat) : Nat :=
  let effCap := alignDown64 (clampNat draftCap 16384 32768)
  let boundedTarget := min kTarget vocabSize
  let alignedTarget := alignDown64 boundedTarget
  if alignedTarget < 256 then
    min boundedTarget effCap
  else if alignedTarget <= effCap then
    alignedTarget
  else
    effCap

def frspecDynamicHeadSize (kDraft : Nat) : Nat :=
  if kDraft <= 256 then
    kDraft
  else
    let tail := min 2048 (kDraft / 8)
    alignDown64 (kDraft - tail)

def frspecQ4GpuBytes (kRows hiddenDim : Nat) : Nat :=
  ((kRows + 31) / 32) * (hiddenDim / 64) * 1152

def targetCoverageExact (kTarget vocabSize : Nat) : Bool :=
  vocabSize > 65536 && kTarget >= 16384 && kTarget < vocabSize && 3 * kTarget >= vocabSize

/-- Tier-0 bilingual prefix split when `lim > draftCap`:
    Given `np` pinned tokens, `nb` raw bytes, `nc1` single-Hanzi CJK, `na` ASCII, `ncN` multi-char CJK,
    computes `(t0Asc, t0CjkN)` placed strictly inside `[0 .. kHeadDraft)` BEFORE `[kHeadDraft .. lim)`,
    guaranteeing BOTH ASCII/code AND multi-char CJK words sit in the drafter's immutable core! -/
def tieredPrefixCounts (kHeadDraft np nb nc1 na ncN : Nat) : Nat × Nat :=
  let fixed := np + nb + nc1
  let avail := kHeadDraft - fixed
  -- Reserve 40% of remaining Tier-0 budget for multi-char CJK (up to ncN) and 60% for ASCII (up to na),
  -- then redistribute any unused slack from either side to the other.
  let wantCjkN := min ncN ((avail * 40) / 100)
  let wantAsc  := min na (avail - wantCjkN)
  let rem1     := avail - (wantCjkN + wantAsc)
  let extraCjk := min (ncN - wantCjkN) rem1
  let rem2     := rem1 - extraCjk
  let extraAsc := min (na - wantAsc) rem2
  (wantAsc + extraAsc, wantCjkN + extraCjk)

theorem draft_k_bounds (kTarget vocabSize draftCap : Nat)
    (hge : alignDown64 (min kTarget vocabSize) >= 256) :
    dflashDraftFrspecK kTarget vocabSize draftCap >= 256 ∧
    dflashDraftFrspecK kTarget vocabSize draftCap <= min kTarget vocabSize ∧
    dflashDraftFrspecK kTarget vocabSize draftCap % 64 = 0 := by
  have hcap : alignDown64 (clampNat draftCap 16384 32768) >= 16384 := by
    unfold alignDown64 clampNat
    split
    · omega
    · split <;> omega
  unfold dflashDraftFrspecK
  dsimp only
  have hnot : ¬ (alignDown64 (min kTarget vocabSize) < 256) := by omega
  simp only [hnot, ↓reduceIte]
  unfold alignDown64 at *
  split
  · refine ⟨hge, ?_, ?_⟩ <;> omega
  · refine ⟨?_, ?_, ?_⟩ <;> omega

theorem draft_k_identity_within_cap (kTarget vocabSize draftCap : Nat)
    (hleV : kTarget <= vocabSize)
    (h64 : kTarget % 64 = 0)
    (hge : kTarget >= 256)
    (hleCap : kTarget <= alignDown64 (clampNat draftCap 16384 32768)) :
    dflashDraftFrspecK kTarget vocabSize draftCap = kTarget := by
  unfold dflashDraftFrspecK alignDown64 at *
  have hmin : min kTarget vocabSize = kTarget := Nat.min_eq_left hleV
  have hmul : kTarget / 64 * 64 = kTarget := by omega
  simp only [hmin, hmul]
  have hnot : ¬ (kTarget < 256) := by omega
  simp only [hnot, ↓reduceIte, hleCap]

theorem tiered_prefix_fits_and_conserves_both_languages
    (kHeadDraft np nb nc1 na ncN : Nat) :
    let (t0Asc, t0CjkN) := tieredPrefixCounts kHeadDraft np nb nc1 na ncN
    t0Asc <= na ∧
    t0CjkN <= ncN ∧
    (np + nb + nc1 <= kHeadDraft → np + nb + nc1 + t0Asc + t0CjkN <= kHeadDraft) := by
  unfold tieredPrefixCounts
  dsimp only
  refine ⟨?_, ?_, ?_⟩ <;> omega

/-- Concrete production proof for `kTarget = 88064`, `V = 262144`, `kDraft = 32768`:
    - `kHeadDraft = 30720` (`2048` dynamic prompt/OOV tail preserved)
    - Tier-0 contains ALL `256` raw bytes + ALL `4096` single-Hanzi CJK + `15815` ASCII + `10543` multi-char CJK!
    - Saves `> 83 MiB` of `Q4_0_GPU` GPU RAM (`133.0 MiB -> 49.5 MiB`, `2.68x` smaller!)
    - Preserves `targetCoverageExact 88064 262144 = true`. -/
theorem production_32k_tiered_bilingual_concrete :
    dflashDraftFrspecK 88064 262144 32768 = 32768 ∧
    frspecDynamicHeadSize 32768 = 30720 ∧
    targetCoverageExact 88064 262144 = true ∧
    (let (t0Asc, t0CjkN) := tieredPrefixCounts 30720 10 256 4096 50000 27000
     t0Asc >= 15000 ∧ t0CjkN >= 10000 ∧ 10 + 256 + 4096 + t0Asc + t0CjkN = 30720) ∧
    frspecQ4GpuBytes 32768 2816 = 51904512 ∧
    frspecQ4GpuBytes 88064 2816 = 139493376 ∧
    frspecQ4GpuBytes 88064 2816 - frspecQ4GpuBytes 32768 2816 > 83 * 1048576 := by
  native_decide

/-- Duplicate-free swap operation on `Fin n -> Nat` preserving strict injectivity. -/
def swapSlots {n : Nat} (ids : Fin n -> Nat) (a b : Fin n) : Fin n -> Nat :=
  fun i => if i = a then ids b else if i = b then ids a else ids i

theorem swapSlots_preserves_injective {n : Nat} (ids : Fin n -> Nat)
    (hinj : Function.Injective ids) (a b : Fin n) :
    Function.Injective (swapSlots ids a b) := by
  intro i j hij
  unfold swapSlots at hij
  by_cases hia : i = a
  · by_cases hja : j = a
    · exact hia.trans hja.symm
    · by_cases hjb : j = b
      · subst hia hjb
        simp only [↓reduceIte, hja] at hij
        exact (hinj hij).symm
      · subst hia
        simp only [↓reduceIte, hja, hjb] at hij
        exact False.elim (hjb (hinj hij).symm)
  · by_cases hib : i = b
    · by_cases hja : j = a
      · subst hib hja
        simp only [↓reduceIte, hia] at hij
        exact (hinj hij).symm
      · by_cases hjb : j = b
        · exact hib.trans hjb.symm
        · subst hib
          simp only [↓reduceIte, hia, hja, hjb] at hij
          exact False.elim (hja (hinj hij).symm)
    · by_cases hja : j = a
      · subst hja
        simp only [↓reduceIte, hia, hib] at hij
        exact False.elim (hib (hinj hij))
      · by_cases hjb : j = b
        · subst hjb
          simp only [↓reduceIte, hia, hib, hja] at hij
          exact False.elim (hia (hinj hij))
        · simp only [hia, hib, hja, hjb, ↓reduceIte] at hij
          exact hinj hij

def writeFreshSlot {n : Nat} (ids : Fin n -> Nat) (slot : Fin n) (tk : Nat) : Fin n -> Nat :=
  fun i => if i = slot then tk else ids i

theorem writeFreshSlot_preserves_injective {n : Nat} (ids : Fin n -> Nat)
    (hinj : Function.Injective ids) (slot : Fin n) (tk : Nat)
    (hfresh : ∀ i : Fin n, ids i ≠ tk) :
    Function.Injective (writeFreshSlot ids slot tk) := by
  intro i j hij
  unfold writeFreshSlot at hij
  by_cases hi : i = slot
  · by_cases hj : j = slot
    · exact hi.trans hj.symm
    · simp only [hi, hj, ↓reduceIte] at hij
      exact False.elim (hfresh j hij.symm)
  · by_cases hj : j = slot
    · simp only [hi, hj, ↓reduceIte] at hij
      exact False.elim (hfresh i hij)
    · simp only [hi, hj, ↓reduceIte] at hij
      exact hinj hij

-- ============================================================================
-- Section 2: Complete `stage-slot = 0 -> 1` Dyadic Prefill Tail Closure
-- ============================================================================

def isDyadicSmallPrefillTailWidth (bw : Nat) : Bool :=
  bw == 1 || bw == 2 || bw == 4 || bw == 8

/-- Pure Lean-bound bijective `stage-slot = 0 -> 1` clone eligibility predicate:
    clones all interior (`lm = false`) entries, all wide tail (`bw >= 16`) entries,
    AND all dyadic small prefill tail (`bw in {1, 2, 4, 8}`, non-shortlist) entries
    so multi-chunk dyadic prefill tails landing on `stage-slot = 1` suffer ZERO misses. -/
def inramStageSlotCloneEligible (runLm : Bool) (bw : Nat) (shortlistActive : Bool) : Bool :=
  (!runLm) || (bw >= 16) || (isDyadicSmallPrefillTailWidth bw && !shortlistActive)

def dyadicTailWidths : List Nat := [1, 2, 4, 8, 16, 32, 64]

theorem stage_slot_clone_covers_all_dyadic_prefill_tails :
    dyadicTailWidths.all (fun bw => inramStageSlotCloneEligible true bw false) = true := by
  native_decide

theorem stage_slot_clone_excludes_shortlist_decode_waves :
    [1, 2, 4, 8].all (fun bw => !(inramStageSlotCloneEligible true bw true)) = true := by
  native_decide

theorem stage_slot_clone_covers_all_interior_chunks (bw : Nat) (sl : Bool) :
    inramStageSlotCloneEligible false bw sl = true := by
  unfold inramStageSlotCloneEligible
  simp

end ShannonEntropyBpat.TieredBilingualDraftShortlistAndStageSlotTailClosureLaw

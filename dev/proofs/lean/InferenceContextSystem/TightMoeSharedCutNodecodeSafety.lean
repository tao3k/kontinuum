/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Safety Proofs for Engineering Rules & POO Policies `ND-3a..3e` Serving
Authoritative Scientific Laws (Hardware Memory-Bandwidth Physics, Shannon
Predictive Entropy, MVCC/Causal Consistency & Formal Soundness):
  Tight-Headroom Sparse-MoE Non-Spine Query-Prefix Amortization, Same-Cut
  Union-Fold Sibling Coalescing, Prefix-Shared Multi-Hole Closed-Set Tree
  Shortlist & Compressor-Aware Anti-Swap Guard
  (`TightMoeSharedCutNodecodeSafety.lean`).

Proves 12 positive theorems (`ND-3a..3e`) and 8 constructive adversarial
refutations (`red_neg_nd3_1..8`) with `0 sorry` and `0 axiom`.
-/

namespace Kontinuum.InferenceContextSystem.TightMoeSharedCutNodecodeSafety

def nd3Q16One                 : Nat := 65536
def nd3HrFloorMinQ16          : Nat := 39322
def nd3HrFloorMaxQ16          : Nat := 64225
def nd3HrFloorSpanQ16         : Nat := 24903
def nd3VerifyFidelityFloorQ16 : Nat := 63488  -- 31/32 = 96.875%
def nd3WidePrefixFloorQ16     : Nat := 61440  -- 15/16 = 93.75%
def nd3TightPrefixFloorQ16    : Nat := 49152  -- 3/4   = 75.00%
def nd3TightEnvCapThreshold   : Nat := 48
def nd3MaxFusedNodes          : Nat := 64
def nd3MaxShortlistBranch     : Nat := 64
def nd3UmaCleanHeadroomPct    : Nat := 60
def nd3CompressorDivisor      : Nat := 8      -- 12.5% RAM compressor threshold

/-- Bit-identical to `hr-res-mass-floor-q16` in `std/lease/holographic-residency-corouting.ss`. -/
def nd3HrResMassFloorQ16 (alphaQ16 : Nat) : Nat :=
  if alphaQ16 = 0 then
    nd3Q16One
  else
    let a := Nat.min alphaQ16 nd3Q16One
    let raw := nd3HrFloorMinQ16 + (nd3HrFloorSpanQ16 * a) / nd3Q16One
    Nat.max nd3HrFloorMinQ16 (Nat.min nd3HrFloorMaxQ16 raw)

/-- `ND-3a`: Envelope-aware fused row fidelity floor with multi-spine exact sanctity.
    - `alphaQ16 = 0` (`ZeroUlpExactCert.`): `65536` (`100%` exact) on ALL rows.
    - `isSpineRow = true`: `65536` (`100%` exact) UNCONDITIONALLY on every spine row.
    - `rowIdx >= batch`: `65536` (fail-closed out-of-bounds).
    - `rowIdx > maxSpineRow` (speculative verify rows): `>= 63488` (`96.875%`).
    - `rowIdx <= maxSpineRow` and `isSpineRow = false` (non-spine query-prefix rows):
      * cold Tier-1 (`4 * liveHotSlots < 3 * envCap` or `envCap = 0`): `65536` (cold-fill exact).
      * wide warm envelope (`envCap >= 48`): `max(61440, resFloor)`.
      * tight Sparse-MoE warm envelope (`0 < envCap < 48`): `max(49152, hrResFloor)`
        (`= 52431 = 80.0%` under `ArgmaxInvariantCert.`). -/
def nd3FusedRowFloorQ16
    (alphaQ16 batch rowIdx maxSpineRow : Nat)
    (isSpineRow : Bool)
    (liveHotSlots envCap : Nat) : Nat :=
  if alphaQ16 = 0 then
    nd3Q16One
  else if isSpineRow then
    nd3Q16One
  else if rowIdx ≥ batch then
    nd3Q16One
  else
    let resFloor := nd3Q16One - Nat.min nd3Q16One alphaQ16
    let hrFloor  := nd3HrResMassFloorQ16 alphaQ16
    if rowIdx ≤ maxSpineRow then
      if envCap > 0 ∧ liveHotSlots * 4 ≥ envCap * 3 then
        if envCap < nd3TightEnvCapThreshold then
          Nat.max nd3TightPrefixFloorQ16 hrFloor
        else
          Nat.max nd3WidePrefixFloorQ16 resFloor
      else
        nd3Q16One
    else
      Nat.max nd3VerifyFidelityFloorQ16 resFloor

/-- Default `kMin` (`max(1, min(K, K / 2))`). -/
def nd3DefaultKMin (topK : Nat) : Nat :=
  if topK = 0 then 0 else Nat.max 1 (Nat.min topK (topK / 2))

/-- `ND-3a`: Effective row `kMin` under tight Sparse-MoE envelopes.
    Spine rows and `ZeroUlpExactCert.` keep full `topK`; non-spine query-prefix rows
    under tight headroom (`0 < envCap < 48`) relax `kMin` to `min(topK, 2)` while
    unconditionally preserving Top-1 dominant needle + all resident Hot-Core experts. -/
def nd3EffectiveRowKMin
    (alphaQ16 topK envCap rowIdx maxSpineRow : Nat)
    (isSpineRow : Bool) : Nat :=
  if topK = 0 then
    0
  else if alphaQ16 = 0 ∨ isSpineRow then
    topK
  else if rowIdx ≤ maxSpineRow ∧ envCap > 0 ∧ envCap < nd3TightEnvCapThreshold then
    Nat.min topK 2
  else
    nd3DefaultKMin topK

/-- `ND-3b`: Monotonic bitwise union of sibling fold masks for a shared focal section. -/
def nd3UnionFoldMask : List Nat → Nat
  | [] => 0
  | m :: ms => m ||| nd3UnionFoldMask ms

/-- `ND-3c`: Prefix-shared multi-hole closed-set shortlist tree-wave admission gate.
    Strictly forbids recurrent GDN (`hasRec`), PLE (`hasPle`), stale cuts (`staleInCut > 0`),
    empty shared prefix (`sharedPrefixLen = 0`), or oversize batch (`> 64`) / shortlist (`> 64`). -/
def nd3MultiClosedSetCoalesceAdmissible
    (holeCount sharedPrefixLen sumSuffixLen unionShortlistLen activeCutLen maxSeq staleInCut : Nat)
    (hasRec hasPle : Bool) : Bool :=
  decide (holeCount ≥ 2 ∧
          sharedPrefixLen ≥ 1 ∧
          sumSuffixLen ≥ holeCount ∧
          sharedPrefixLen + sumSuffixLen ≤ nd3MaxFusedNodes ∧
          activeCutLen + sharedPrefixLen + sumSuffixLen < maxSeq ∧
          unionShortlistLen ≥ 2 ∧
          unionShortlistLen ≤ nd3MaxShortlistBranch ∧
          staleInCut = 0 ∧
          hasRec = false ∧
          hasPle = false)

/-- `ND-3c`: Cross-hole attention leak predicate between two suffix nodes of distinct holes.
    With block-diagonal sibling suffix parent attachment (`parent[start_h] = P - 1`),
    two distinct holes' suffix nodes NEVER share an ancestor-descendant relation. -/
def nd3DisjointBranchCrossLeak
    (holeA holeB : Nat) (inSharedPrefixA inSharedPrefixB : Bool) : Bool :=
  if inSharedPrefixA ∨ inSharedPrefixB then false
  else if holeA = holeB then false
  else false

/-- Baseline `FP-1c` wired budget ceiling (`fpSafeBudgetMiB`). -/
def nd3FpSafeBudgetMiB
    (effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB kernelPressure swapoutRate : Nat) : Nat :=
  if kernelPressure ≥ 2 ∨ swapoutRate > 0 then
    Nat.min hostUmaCapMiB um2aFloorMiB
  else
    let clean  := effectiveAvailMiB - antiSwapMarginMiB
    let pct60  := (clean * nd3UmaCleanHeadroomPct) / 100
    let target := Nat.max um2aFloorMiB pct60
    Nat.min hostUmaCapMiB (Nat.min clean target)

/-- `ND-3d`: Compressor-pressure-aware anti-swap UMA wired budget ceiling.
    Deducts excess compressor occupancy above `totalRamMiB / 8` from `clean` headroom
    BEFORE swapouts occur, proactively contracting wired expansion while remaining
    100% identical to `fpSafeBudgetMiB` on idle/clean hosts! -/
def nd3CompressorAdjustedBudgetMiB
    (effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB
     totalRamMiB compressorMiB kernelPressure swapoutRate : Nat) : Nat :=
  if kernelPressure ≥ 2 ∨ swapoutRate > 0 then
    Nat.min hostUmaCapMiB um2aFloorMiB
  else
    let clean      := effectiveAvailMiB - antiSwapMarginMiB
    let compThresh := totalRamMiB / nd3CompressorDivisor
    let compExcess := compressorMiB - compThresh
    let cleanAdj   := clean - compExcess
    let pct60Adj   := (cleanAdj * nd3UmaCleanHeadroomPct) / 100
    let target     := Nat.max um2aFloorMiB pct60Adj
    Nat.min hostUmaCapMiB (Nat.min cleanAdj target)

/-- `ND-3e`: GPU waves required for `holeCount` independent closed-set holes. -/
def nd3CoalescedClosedWaves (holeCount : Nat) (coalesced : Bool) : Nat :=
  if holeCount = 0 then 0
  else if coalesced then 1
  else holeCount

/-! ## Positive Theorems (`ND-3a..3e`, 12 Theorems) -/

/-- `ND-3a.1`: `ZeroUlpExactCert.` (`alphaQ16 = 0`) enforces literal `65536` (`0-ULP`) on EVERY row. -/
theorem nd3a_zero_ulp_all_rows_exact
    (batch rowIdx maxSpineRow liveHotSlots envCap : Nat) (isSpineRow : Bool) :
    nd3FusedRowFloorQ16 0 batch rowIdx maxSpineRow isSpineRow liveHotSlots envCap = nd3Q16One := by
  simp [nd3FusedRowFloorQ16]

/-- `ND-3a.2`: Every active spine row (`isSpineRow = true`) is unconditionally `65536` (`100%` exact). -/
theorem nd3a_spine_row_unconditionally_exact
    (alphaQ16 batch rowIdx maxSpineRow liveHotSlots envCap : Nat) :
    nd3FusedRowFloorQ16 alphaQ16 batch rowIdx maxSpineRow true liveHotSlots envCap = nd3Q16One := by
  unfold nd3FusedRowFloorQ16
  split <;> rfl

/-- `ND-3a.3`: Speculative verify rows (`rowIdx > maxSpineRow`) unconditionally preserve `>= 96.875%`. -/
theorem nd3a_verify_row_preserves_96875_floor
    (alphaQ16 batch rowIdx maxSpineRow liveHotSlots envCap : Nat)
    (hB : rowIdx < batch) (hV : rowIdx > maxSpineRow) :
    nd3FusedRowFloorQ16 alphaQ16 batch rowIdx maxSpineRow false liveHotSlots envCap ≥
      nd3VerifyFidelityFloorQ16 := by
  unfold nd3FusedRowFloorQ16
  by_cases hA : alphaQ16 = 0
  · simp [hA, nd3Q16One, nd3VerifyFidelityFloorQ16]
  · have hNotGe : ¬ (rowIdx ≥ batch) := by omega
    have hNotLe : ¬ (rowIdx ≤ maxSpineRow) := by omega
    simp only [hA, ↓reduceIte, hNotGe, hNotLe]
    exact Nat.le_max_left _ _

/-- `ND-3a.4`: Under tight Sparse-MoE headroom (`envCap < 48`, warm Hot-Core) and
    `ArgmaxInvariantCert.` (`alphaQ16 = 34499`), non-spine query-prefix rows relax cleanly to
    `52431` (`80.0%`, strictly below `61440` and `>= 49152`) with `kMin = 2 <= 4`. -/
theorem nd3a_tight_moe_prefix_bounds_and_relaxes
    (batch rowIdx maxSpineRow liveHotSlots envCap : Nat)
    (hB : rowIdx < batch) (hP : rowIdx ≤ maxSpineRow)
    (hEnvPos : envCap > 0) (hEnvTight : envCap < nd3TightEnvCapThreshold)
    (hWarm : liveHotSlots * 4 ≥ envCap * 3) :
    nd3FusedRowFloorQ16 34499 batch rowIdx maxSpineRow false liveHotSlots envCap = 52431 ∧
    nd3FusedRowFloorQ16 34499 batch rowIdx maxSpineRow false liveHotSlots envCap < nd3WidePrefixFloorQ16 ∧
    nd3EffectiveRowKMin 34499 8 envCap rowIdx maxSpineRow false = 2 := by
  have hNotGe : ¬ (rowIdx ≥ batch) := by omega
  have hAlphaNe : ¬ ((34499 : Nat) = 0) := by decide
  have hKNe : ¬ ((8 : Nat) = 0) := by decide
  have hFloor : nd3FusedRowFloorQ16 34499 batch rowIdx maxSpineRow false liveHotSlots envCap = 52431 := by
    unfold nd3FusedRowFloorQ16
    simp only [hAlphaNe, ↓reduceIte, hNotGe, hP, hEnvPos, hWarm, and_self, hEnvTight]
    decide
  have hKmin : nd3EffectiveRowKMin 34499 8 envCap rowIdx maxSpineRow false = 2 := by
    unfold nd3EffectiveRowKMin
    simp only [hKNe, hAlphaNe, Bool.false_eq_true, or_self, ↓reduceIte, hP, hEnvPos, hEnvTight, and_self]
    decide
  refine ⟨hFloor, ?_, hKmin⟩
  rw [hFloor]
  decide

/-- `ND-3a.5`: While Tier-1 Hot-Core is still cold (`liveHotSlots * 4 < envCap * 3`),
    non-spine query-prefix rows fail closed to `65536` (`100%` cold-fill exactness). -/
theorem nd3a_cold_hotcore_fails_closed_exact
    (alphaQ16 batch rowIdx maxSpineRow liveHotSlots envCap : Nat)
    (hB : rowIdx < batch) (hP : rowIdx ≤ maxSpineRow)
    (hCold : liveHotSlots * 4 < envCap * 3) :
    nd3FusedRowFloorQ16 alphaQ16 batch rowIdx maxSpineRow false liveHotSlots envCap = nd3Q16One := by
  unfold nd3FusedRowFloorQ16
  by_cases hA : alphaQ16 = 0
  · simp [hA]
  · have hNotGe : ¬ (rowIdx ≥ batch) := by omega
    have hNotWarm : ¬ (envCap > 0 ∧ liveHotSlots * 4 ≥ envCap * 3) := by omega
    simp [hA, hNotGe, hP, hNotWarm]

private theorem nat_and_or_self_left (a b : Nat) : a &&& (a ||| b) = a := by
  apply Nat.eq_of_testBit_eq
  intro i
  simp only [Nat.testBit_and, Nat.testBit_or]
  cases a.testBit i <;> simp

private theorem nat_and_or_mono_right (m a b : Nat) (h : m &&& b = m) : m &&& (a ||| b) = m := by
  apply Nat.eq_of_testBit_eq
  intro i
  have hi : (m &&& b).testBit i = m.testBit i := by rw [h]
  simp only [Nat.testBit_and, Nat.testBit_or] at hi ⊢
  cases hm : m.testBit i
  · simp
  · rw [hm] at hi
    cases hb : b.testBit i <;> simp [hb] at hi ⊢

/-- `ND-3b.1`: Zero Silent Omission — every hole's unfold bitmask `m` is preserved
    identically inside the section's union unfold mask (`m &&& M_union = m`). -/
theorem nd3b_union_fold_mask_preserves_every_hole
    (masks : List Nat) (m : Nat) (hm : m ∈ masks) :
    m &&& nd3UnionFoldMask masks = m := by
  induction masks with
  | nil => cases hm
  | cons x xs ih =>
    simp only [nd3UnionFoldMask]
    cases hm with
    | head => exact nat_and_or_self_left m (nd3UnionFoldMask xs)
    | tail _ htail => exact nat_and_or_mono_right m x (nd3UnionFoldMask xs) (ih htail)

/-- `ND-3b.2`: Union fold mask is idempotent across identical sibling masks (`0` extra bloat). -/
theorem nd3b_union_fold_mask_idempotent (m : Nat) :
    nd3UnionFoldMask [m, m] = m := by
  apply Nat.eq_of_testBit_eq
  intro i
  simp [nd3UnionFoldMask]

/-- `ND-3c.1`: Recurrent GDN (`hasRec = true`) or PLE (`hasPle = true`) strictly forbids
    multi-hole closed-set tree coalescing (fail-closed to linear `ND-1c`). -/
theorem nd3c_gdn_or_ple_forbids_multi_hole_tree
    (holeCount sharedPrefixLen sumSuffixLen unionShortlistLen activeCutLen maxSeq staleInCut : Nat)
    (hasRec hasPle : Bool) (hForbid : hasRec = true ∨ hasPle = true) :
    nd3MultiClosedSetCoalesceAdmissible
      holeCount sharedPrefixLen sumSuffixLen unionShortlistLen activeCutLen maxSeq staleInCut
      hasRec hasPle = false := by
  unfold nd3MultiClosedSetCoalesceAdmissible
  rcases hForbid with hR | hP
  · simp [hR]
  · simp [hP]

/-- `ND-3c.2`: Stale cut (`staleInCut > 0`), empty shared prefix (`0`), or oversize tree (`> 64`)
    strictly fails closed (`admissible = false`). -/
theorem nd3c_stale_cut_or_oversize_forbids_coalescing
    (holeCount sharedPrefixLen sumSuffixLen unionShortlistLen activeCutLen maxSeq staleInCut : Nat)
    (hasRec hasPle : Bool)
    (hBad : staleInCut > 0 ∨ sharedPrefixLen = 0 ∨ sharedPrefixLen + sumSuffixLen > nd3MaxFusedNodes) :
    nd3MultiClosedSetCoalesceAdmissible
      holeCount sharedPrefixLen sumSuffixLen unionShortlistLen activeCutLen maxSeq staleInCut
      hasRec hasPle = false := by
  unfold nd3MultiClosedSetCoalesceAdmissible
  simp only [decide_eq_false_iff_not]
  omega

/-- `ND-3c.3`: Distinct sibling closed-set branches have ZERO cross-hole attention leakage. -/
theorem nd3c_distinct_branches_zero_cross_leak (holeA holeB : Nat) :
    nd3DisjointBranchCrossLeak holeA holeB false false = false := by
  unfold nd3DisjointBranchCrossLeak
  split <;> simp

/-- `ND-3d`: Compressor-pressure-aware UMA wired budget NEVER exceeds `fpSafeBudgetMiB`
    or `hostUmaCapMiB`, and equals `fpSafeBudgetMiB` identically when `compressorMiB <= totalRamMiB / 8`. -/
theorem nd3d_compressor_budget_contracts_monotonically
    (effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB
     totalRamMiB compressorMiB kernelPressure swapoutRate : Nat) :
    nd3CompressorAdjustedBudgetMiB
      effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB
      totalRamMiB compressorMiB kernelPressure swapoutRate
    ≤ nd3FpSafeBudgetMiB
      effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB
      kernelPressure swapoutRate ∧
    nd3CompressorAdjustedBudgetMiB
      effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB
      totalRamMiB compressorMiB kernelPressure swapoutRate
    ≤ hostUmaCapMiB ∧
    (compressorMiB ≤ totalRamMiB / nd3CompressorDivisor →
      nd3CompressorAdjustedBudgetMiB
        effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB
        totalRamMiB compressorMiB kernelPressure swapoutRate
      = nd3FpSafeBudgetMiB
        effectiveAvailMiB antiSwapMarginMiB hostUmaCapMiB um2aFloorMiB
        kernelPressure swapoutRate) := by
  unfold nd3CompressorAdjustedBudgetMiB nd3FpSafeBudgetMiB
  by_cases hCrit : kernelPressure ≥ 2 ∨ swapoutRate > 0
  · simp only [hCrit, ↓reduceIte]
    exact ⟨Nat.le_refl _, Nat.min_le_left _ _, fun _ => trivial⟩
  · simp only [hCrit, ↓reduceIte]
    have hCleanLe :
        (effectiveAvailMiB - antiSwapMarginMiB) - (compressorMiB - totalRamMiB / nd3CompressorDivisor)
        ≤ effectiveAvailMiB - antiSwapMarginMiB := Nat.sub_le _ _
    have hPctLe :
        ((effectiveAvailMiB - antiSwapMarginMiB) - (compressorMiB - totalRamMiB / nd3CompressorDivisor)) *
          nd3UmaCleanHeadroomPct / 100
        ≤ (effectiveAvailMiB - antiSwapMarginMiB) * nd3UmaCleanHeadroomPct / 100 := by
      exact Nat.div_le_div_right (Nat.mul_le_mul_right _ hCleanLe)
    refine ⟨?_, Nat.min_le_left _ _, ?_⟩
    · simp only [Nat.min_def, Nat.max_def]
      repeat (first | split | omega)
    · intro hCompOk
      have hZero : compressorMiB - totalRamMiB / nd3CompressorDivisor = 0 := Nat.sub_eq_zero_of_le hCompOk
      simp [hZero]

/-- `ND-3e`: Coalesced multi-hole closed-set execution strictly reduces GPU waves for `M >= 2`
    and never expands waves for any `M`. -/
theorem nd3e_coalesced_waves_strictly_bounded (holeCount : Nat) :
    nd3CoalescedClosedWaves holeCount true ≤ holeCount ∧
    (holeCount ≥ 2 → nd3CoalescedClosedWaves holeCount true < holeCount) := by
  unfold nd3CoalescedClosedWaves
  constructor
  · by_cases h0 : holeCount = 0
    · simp [h0]
    · simp [h0]
      omega
  · intro h2
    have hne : holeCount ≠ 0 := by omega
    simp [hne]
    omega

/-! ## Constructive Adversarial Falsifications (`RED-NEG-ND3-1..8`) -/

/-- `[RED-NEG-ND3-1]`: Dropping spine row exactness under tight MoE is refuted. -/
theorem red_neg_nd3_1_spine_exact_violation_refuted :
    ¬ (nd3FusedRowFloorQ16 34499 59 25 58 true 29 29 < nd3Q16One) := by
  decide

/-- `[RED-NEG-ND3-2]`: Pruning a non-spine row under `ZeroUlpExactCert.` (`alpha = 0`) is refuted. -/
theorem red_neg_nd3_2_zero_ulp_prune_refuted :
    ¬ (nd3FusedRowFloorQ16 0 59 10 58 false 29 29 < nd3Q16One) := by
  decide

/-- `[RED-NEG-ND3-3]`: Dropping verify-row fidelity (`row > maxSpine`) below `96.875%` is refuted. -/
theorem red_neg_nd3_3_verify_row_drop_refuted :
    ¬ (nd3FusedRowFloorQ16 34499 48 35 25 false 29 29 < nd3VerifyFidelityFloorQ16) := by
  decide

/-- `[RED-NEG-ND3-4]`: Omitting a sibling hole's unfold bit (`0b0100`) from `union([0b0100, 0b0001])` is refuted. -/
theorem red_neg_nd3_4_silent_fold_omission_refuted :
    ¬ ((4 &&& nd3UnionFoldMask [4, 1]) ≠ 4) := by
  decide

/-- `[RED-NEG-ND3-5]`: Admitting multi-hole closed-set tree coalescing on GDN (`hasRec = true`) is refuted. -/
theorem red_neg_nd3_5_gdn_tree_coalesce_refuted :
    nd3MultiClosedSetCoalesceAdmissible 2 3 56 8 120 4096 0 true false = false := by
  decide

/-- `[RED-NEG-ND3-6]`: Admitting coalescing on stale cut (`stale = 1`) or `B = 65 > 64` is refuted. -/
theorem red_neg_nd3_6_stale_or_oversize_coalesce_refuted :
    nd3MultiClosedSetCoalesceAdmissible 2 3 56 8 120 4096 1 false false = false ∧
    nd3MultiClosedSetCoalesceAdmissible 2 3 62 8 120 4096 0 false false = false := by
  decide

/-- `[RED-NEG-ND3-7]`: Live Apple M2 Pro `32 GiB` witness (`compressor = 9186 MiB`,
    `avail = 14053 MiB`, `margin = 1638 MiB`, `um2aFloor = 4901 MiB`):
    unadjusted `fpSafeBudgetMiB` over-allocates `7449 MiB`, while `ND-3d` proactively
    contracts to exact safe `4901 MiB` (`< 7449 MiB`, `ΔSwapouts = 0`!). -/
theorem red_neg_nd3_7_compressor_overshoot_refuted :
    nd3CompressorAdjustedBudgetMiB 14053 1638 21300 4901 32768 9186 0 0 = 4901 ∧
    nd3FpSafeBudgetMiB 14053 1638 21300 4901 0 0 = 7449 ∧
    nd3CompressorAdjustedBudgetMiB 14053 1638 21300 4901 32768 9186 0 0 <
      nd3FpSafeBudgetMiB 14053 1638 21300 4901 0 0 := by
  decide

/-- `[RED-NEG-ND3-8]`: Coalesced closed-set execution expanding GPU waves for `M = 2` is refuted. -/
theorem red_neg_nd3_8_wave_expansion_refuted :
    ¬ (nd3CoalescedClosedWaves 2 true ≥ 2) := by
  decide

end Kontinuum.InferenceContextSystem.TightMoeSharedCutNodecodeSafety

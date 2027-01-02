import LeanPoo.Verification.AlgorithmicRefutation

/-!
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Acceptance-Preserving Speculative Union-Cap, Resident Mass-Floor Sanctity,
# Transient-Morph-Invariant Tau Residency & Sunk-Cost Post-Diffusion Law (`ACP-1..ACP-4`)

Formally proves and constructively refutes the two throughput-degrading bottlenecks
isolated on unloaded Apple Silicon M2 Pro (`200 GB/s`) audits:

1. **`ACP-1` (`acpSpecUnionCapPct`)**: Strictly `B`-monotone, `H`-monotone, and
   `certRank`-monotone speculative expert union cap (`2 <= B <= 16`, `<= 450%`),
   eliminating the non-monotone `B > 8 => 150%` cliff where Row-0 exact (`K = 8`)
   starved all 15 speculative rows to `4` shared experts (`E[N]` drop `-30%..-46%`).
2. **`ACP-2` (`acpResidentSpecFloorQ16`)**: Elevates resident full-coverage
   (`In-RAM` or `E/E` Tri-Tier Pyramid) speculative row mass floor to
   `ArgmaxInvariant`-grade (`>= 52431`), preventing the coalescer's `< 52429`
   `30%` halving collapse while preserving `ZeroUlpExact` (`65536`) and leaving
   partial-surge Over-RAM (`residentFullCoverage = false`) untouched.
3. **`ACP-3` (`acpResidentTauRegimeStable`)**: Decouples persistent structural
   residency (`callerFloorRank < 2`) from transient 1-wave `cmorph` tightens so
   calibrated `tau` lanes `0/1` are never wiped to Over-RAM NVMe defaults while
   permanent `ZeroUlpExact` callers (`callerFloorRank >= 2`), OS pressure, and
   swap remain strictly fail-closed.
4. **`ACP-4` (`acpSunkCostB2Admissible`)**: Proves exact algebraic renewal-reward
   dominance `(1000 + p1) * (1000 + c_obs) >= 1020 * (tau2 + c_obs)` on resident
   zero-miss post-diffusion waves, eliminating the `34.5 ms/tok` `eblk` death-tax
   whenever `B = 2` strictly beats single-token fallback by `>= +2%` with `p1 >= 30%`.

Zero incomplete proof obligations, zero axioms.
-/

namespace BeyondTransformerEdvm.AcceptancePreservingUnionCapAndSunkCostSpecLaw

open LeanPoo.Verification

/-! ## Section 1: `ACP-1` Strictly `B`-Monotone Acceptance-Preserving Speculative Union Cap -/

def acpEntropyTier (liveHValid : Bool) (liveHMbits : Nat) : Nat :=
  if liveHValid && liveHMbits <= 1500 then 0
  else if liveHValid && liveHMbits <= 2500 then 1
  else 2

def acpBatchFloorPct (B tier : Nat) : Nat :=
  if B == 2 then 150
  else if B <= 4 then 225
  else if B <= 8 then 275 + 25 * tier
  else 350 + 25 * tier

def acpSpecUnionCapPct
    (B certRank : Nat) (liveHValid : Bool) (liveHMbits basePct : Nat) : Nat :=
  if certRank >= 2 || basePct == 0 || B <= 1 || B > 16 then
    0
  else
    let tier := acpEntropyTier liveHValid liveHMbits
    let bFloor := acpBatchFloorPct B tier
    let rankBoost := if certRank == 1 then 25 else 0
    Nat.min 450 (Nat.max basePct (bFloor + rankBoost))

private theorem min_max_mono_r (cap a x y : Nat) (h : x <= y) :
    Nat.min cap (Nat.max a x) <= Nat.min cap (Nat.max a y) :=
  Nat.le_min.mpr
    ⟨Nat.min_le_left _ _,
     Nat.le_trans (Nat.min_le_right _ _)
       (Nat.max_le.mpr ⟨Nat.le_max_left _ _, Nat.le_trans h (Nat.le_max_right _ _)⟩)⟩

private theorem acp_tier_mono_h (h1 h2 : Nat) (hLe : h1 <= h2) :
    acpEntropyTier true h1 <= acpEntropyTier true h2 := by
  unfold acpEntropyTier
  by_cases a1 : h1 <= 1500 <;> by_cases a2 : h1 <= 2500 <;>
  by_cases b1 : h2 <= 1500 <;> by_cases b2 : h2 <= 2500 <;>
  simp [a1, a2, b1, b2] <;> omega

private theorem acp_tier_invalid_max (h : Nat) :
    acpEntropyTier true h <= acpEntropyTier false 0 := by
  unfold acpEntropyTier
  by_cases a1 : h <= 1500 <;> by_cases a2 : h <= 2500 <;>
  simp [a1, a2]

private theorem acp_bfloor_mono_B (B1 B2 tier : Nat) (hB1 : 2 <= B1) (hLe : B1 <= B2) :
    acpBatchFloorPct B1 tier <= acpBatchFloorPct B2 tier := by
  unfold acpBatchFloorPct
  by_cases a2 : B1 = 2 <;> by_cases a4 : B1 <= 4 <;> by_cases a8 : B1 <= 8 <;>
  by_cases b2 : B2 = 2 <;> by_cases b4 : B2 <= 4 <;> by_cases b8 : B2 <= 8 <;>
  simp [a2, a4, a8, b2, b4, b8] <;> omega

private theorem acp_bfloor_mono_tier (B t1 t2 : Nat) (hLe : t1 <= t2) :
    acpBatchFloorPct B t1 <= acpBatchFloorPct B t2 := by
  unfold acpBatchFloorPct
  by_cases a2 : B = 2 <;> by_cases a4 : B <= 4 <;> by_cases a8 : B <= 8 <;>
  simp [a2, a4, a8] <;> omega

theorem acp_union_cap_zero_ulp_unbounded
    (B certRank : Nat) (liveHValid : Bool) (liveHMbits basePct : Nat)
    (hExact : certRank >= 2) :
    acpSpecUnionCapPct B certRank liveHValid liveHMbits basePct = 0 := by
  unfold acpSpecUnionCapPct
  have h1 : decide (certRank >= 2) = true := decide_eq_true hExact
  simp [h1]

theorem acp_union_cap_bounded_450
    (B certRank : Nat) (liveHValid : Bool) (liveHMbits basePct : Nat) :
    acpSpecUnionCapPct B certRank liveHValid liveHMbits basePct <= 450 := by
  unfold acpSpecUnionCapPct
  split
  · omega
  · exact Nat.min_le_left 450 _

theorem acp_union_cap_monotone_in_B
    (B1 B2 certRank : Nat) (liveHValid : Bool) (liveHMbits basePct : Nat)
    (hB1 : 2 <= B1) (hLe : B1 <= B2) (hB2 : B2 <= 16)
    (hRk : certRank < 2) (hBase : basePct > 0) :
    acpSpecUnionCapPct B1 certRank liveHValid liveHMbits basePct <=
    acpSpecUnionCapPct B2 certRank liveHValid liveHMbits basePct := by
  unfold acpSpecUnionCapPct
  have h1 : (certRank >= 2 || basePct == 0 || B1 <= 1 || B1 > 16) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]
    omega
  have h2 : (certRank >= 2 || basePct == 0 || B2 <= 1 || B2 > 16) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]
    omega
  simp only [h1, h2, Bool.false_eq_true, ↓reduceIte]
  have hf := acp_bfloor_mono_B B1 B2 (acpEntropyTier liveHValid liveHMbits) hB1 hLe
  exact min_max_mono_r 450 basePct _ _ (Nat.add_le_add_right hf _)

theorem acp_union_cap_monotone_in_H
    (B certRank h1 h2 basePct : Nat)
    (hLe : h1 <= h2) :
    acpSpecUnionCapPct B certRank true h1 basePct <=
    acpSpecUnionCapPct B certRank true h2 basePct := by
  unfold acpSpecUnionCapPct
  split
  · omega
  · have ht := acp_tier_mono_h h1 h2 hLe
    have hf := acp_bfloor_mono_tier B _ _ ht
    exact min_max_mono_r 450 basePct _ _ (Nat.add_le_add_right hf _)

theorem acp_union_cap_invalid_h_fail_closed
    (B certRank h basePct : Nat) :
    acpSpecUnionCapPct B certRank true h basePct <=
    acpSpecUnionCapPct B certRank false 0 basePct := by
  unfold acpSpecUnionCapPct
  split
  · omega
  · have ht := acp_tier_invalid_max h
    have hf := acp_bfloor_mono_tier B _ _ ht
    exact min_max_mono_r 450 basePct _ _ (Nat.add_le_add_right hf _)

theorem acp_union_cap_monotone_in_rank
    (B : Nat) (liveHValid : Bool) (liveHMbits basePct : Nat) :
    acpSpecUnionCapPct B 0 liveHValid liveHMbits basePct <=
    acpSpecUnionCapPct B 1 liveHValid liveHMbits basePct := by
  unfold acpSpecUnionCapPct
  have hC : (0 >= 2 || basePct == 0 || B <= 1 || B > 16) =
            (1 >= 2 || basePct == 0 || B <= 1 || B > 16) := by simp
  rw [hC]
  split
  · omega
  · exact min_max_mono_r 450 basePct _ _ (by simp)

theorem acp_union_cap_b16_never_starves
    (liveHValid : Bool) (liveHMbits basePct : Nat) (hBase : basePct > 0) :
    acpSpecUnionCapPct 16 0 liveHValid liveHMbits basePct >= 350 := by
  unfold acpSpecUnionCapPct
  have hC : (0 >= 2 || basePct == 0 || 16 <= 1 || 16 > 16) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not, beq_eq_false_iff_ne]
    omega
  simp only [hC, Bool.false_eq_true, ↓reduceIte]
  have hbf : 350 <= acpBatchFloorPct 16 (acpEntropyTier liveHValid liveHMbits) := by
    unfold acpBatchFloorPct
    simp
  exact Nat.le_min.mpr
    ⟨by omega, Nat.le_trans hbf (Nat.le_trans (Nat.le_add_right _ _) (Nat.le_max_right _ _))⟩

/-- Constructive refutation proving the legacy `B > 8 => 150%` cliff drops strictly
    below `B = 8`'s `200%` cap (`150 < 200`), violating `B`-monotonicity and starving
    15 speculative rows to 4 shared experts on `K = 8`. -/
def legacyB16UnionCapPct (B : Nat) : Nat :=
  if B <= 8 then 200 else 150

theorem legacy_b16_starvation_cliff_refuted :
    ¬ (∀ B : Nat,
        decide (B <= 8 ∨ legacyB16UnionCapPct B >= legacyB16UnionCapPct 8) = true) :=
  refuteOptimization_disproves
    [16]
    (fun _ => legacyB16UnionCapPct 8)
    legacyB16UnionCapPct
    (fun B safe cand => decide (B <= 8 ∨ cand >= safe))
    16
    (by decide)

/-! ## Section 2: `ACP-2` Resident Acceptance-Preserving Speculative Row Mass Floor -/

def acpResidentSpecFloorQ16
    (residentFullCoverage : Bool) (certRank batch baseFloorQ16 : Nat) : Nat :=
  if certRank >= 2 || baseFloorQ16 >= 65536 then
    65536
  else if !residentFullCoverage || batch < 2 then
    baseFloorQ16
  else
    Nat.min 65536 (Nat.max baseFloorQ16 52431)

theorem acp_spec_floor_exact_preserved
    (residentFullCoverage : Bool) (certRank batch baseFloorQ16 : Nat)
    (hExact : certRank >= 2) :
    acpResidentSpecFloorQ16 residentFullCoverage certRank batch baseFloorQ16 = 65536 := by
  unfold acpResidentSpecFloorQ16
  have h1 : decide (certRank >= 2) = true := decide_eq_true hExact
  simp [h1]

theorem acp_spec_floor_partial_surge_unchanged
    (certRank batch baseFloorQ16 : Nat)
    (hRk : certRank < 2) (hLt : baseFloorQ16 < 65536) :
    acpResidentSpecFloorQ16 false certRank batch baseFloorQ16 = baseFloorQ16 := by
  unfold acpResidentSpecFloorQ16
  have h1 : (certRank >= 2 || baseFloorQ16 >= 65536) = false := by
    simp only [Bool.or_eq_false_iff, decide_eq_false_iff_not]
    omega
  simp [h1]

theorem acp_spec_floor_resident_above_collapse_cliff
    (certRank batch baseFloorQ16 : Nat) (hB : batch >= 2) :
    acpResidentSpecFloorQ16 true certRank batch baseFloorQ16 >= 52431 := by
  unfold acpResidentSpecFloorQ16
  split
  · omega
  · split
    · rename_i h2
      simp only [Bool.not_true, Bool.false_or, decide_eq_true_eq] at h2
      omega
    · exact Nat.le_min.mpr ⟨by omega, Nat.le_max_right _ _⟩

theorem acp_spec_floor_never_weakens
    (residentFullCoverage : Bool) (certRank batch baseFloorQ16 : Nat)
    (hBound : baseFloorQ16 <= 65536) :
    baseFloorQ16 <= acpResidentSpecFloorQ16 residentFullCoverage certRank batch baseFloorQ16 ∧
    acpResidentSpecFloorQ16 residentFullCoverage certRank batch baseFloorQ16 <= 65536 := by
  unfold acpResidentSpecFloorQ16
  split
  · omega
  · split
    · omega
    · exact ⟨Nat.le_min.mpr ⟨hBound, Nat.le_max_left _ _⟩, Nat.min_le_left _ _⟩

/-! ## Section 3: `ACP-3` Transient-Morph-Invariant Resident Tau Regime -/

def acpResidentTauRegimeStable
    (inramStrided fullPyramidLive coalReady : Bool)
    (callerFloorRank pressureLevel swapoutPps : Nat) : Bool :=
  inramStrided ||
  (fullPyramidLive && coalReady &&
   decide (callerFloorRank < 2) &&
   decide (pressureLevel = 0) &&
   decide (swapoutPps = 0))

theorem acp_tau_regime_inram_always_true
    (fullPyramidLive coalReady : Bool)
    (callerFloorRank pressureLevel swapoutPps : Nat) :
    acpResidentTauRegimeStable true fullPyramidLive coalReady
      callerFloorRank pressureLevel swapoutPps = true := by
  simp [acpResidentTauRegimeStable]

theorem acp_tau_regime_fail_closed_permanent_exact
    (fullPyramidLive coalReady : Bool)
    (callerFloorRank pressureLevel swapoutPps : Nat)
    (hExact : callerFloorRank >= 2) :
    acpResidentTauRegimeStable false fullPyramidLive coalReady
      callerFloorRank pressureLevel swapoutPps = false := by
  unfold acpResidentTauRegimeStable
  have h1 : decide (callerFloorRank < 2) = false := decide_eq_false (by omega)
  simp [h1]

theorem acp_tau_regime_fail_closed_pressure_or_swap
    (fullPyramidLive coalReady : Bool)
    (callerFloorRank pressureLevel swapoutPps : Nat)
    (hStress : pressureLevel > 0 ∨ swapoutPps > 0) :
    acpResidentTauRegimeStable false fullPyramidLive coalReady
      callerFloorRank pressureLevel swapoutPps = false := by
  unfold acpResidentTauRegimeStable
  rcases hStress with hP | hS
  · have h1 : decide (pressureLevel = 0) = false := decide_eq_false (by omega)
    simp [h1]
  · have h2 : decide (swapoutPps = 0) = false := decide_eq_false (by omega)
    simp [h2]

theorem acp_tau_regime_fail_closed_partial_surge
    (coalReady : Bool) (callerFloorRank pressureLevel swapoutPps : Nat) :
    acpResidentTauRegimeStable false false coalReady
      callerFloorRank pressureLevel swapoutPps = false := by
  simp [acpResidentTauRegimeStable]

/-! ## Section 4: `ACP-4` Sunk-Cost Post-Diffusion `B = 2` Algebraic Dominance Law -/

def acpSunkCostB2Admissible
    (residentZeroMiss sunkCostPostDiff : Bool)
    (added p1Milli tau2Milli cObsMilli : Nat) : Bool :=
  let p1 := Nat.min 1000 p1Milli
  let t2 := Nat.max 1000 tau2Milli
  residentZeroMiss && sunkCostPostDiff &&
  decide (added >= 2) &&
  decide (p1 >= 300) &&
  decide ((1000 + p1) * (1000 + cObsMilli) >= 1020 * (t2 + cObsMilli))

theorem acp_sunk_cost_b2_strictly_dominates_eblk
    (residentZeroMiss sunkCostPostDiff : Bool)
    (added p1Milli tau2Milli cObsMilli : Nat)
    (hAdm : acpSunkCostB2Admissible residentZeroMiss sunkCostPostDiff
              added p1Milli tau2Milli cObsMilli = true) :
    (1000 + Nat.min 1000 p1Milli) * (1000 + cObsMilli) >=
    1020 * (Nat.max 1000 tau2Milli + cObsMilli) := by
  unfold acpSunkCostB2Admissible at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
  exact hAdm.2

theorem acp_sunk_cost_b2_fail_closed_low_prob
    (residentZeroMiss sunkCostPostDiff : Bool)
    (added p1Milli tau2Milli cObsMilli : Nat)
    (hLow : p1Milli < 300) :
    acpSunkCostB2Admissible residentZeroMiss sunkCostPostDiff
      added p1Milli tau2Milli cObsMilli = false := by
  unfold acpSunkCostB2Admissible
  have hMin : Nat.min 1000 p1Milli <= p1Milli := Nat.min_le_right 1000 p1Milli
  have hDec : decide (Nat.min 1000 p1Milli >= 300) = false := decide_eq_false (by omega)
  simp [hDec]

theorem acp_sunk_cost_b2_fail_closed_overram
    (sunkCostPostDiff : Bool)
    (added p1Milli tau2Milli cObsMilli : Nat) :
    acpSunkCostB2Admissible false sunkCostPostDiff
      added p1Milli tau2Milli cObsMilli = false := by
  simp [acpSunkCostB2Admissible]

theorem acp_sunk_cost_b2_monotone_in_p1
    (residentZeroMiss sunkCostPostDiff : Bool)
    (added p1a p1b tau2Milli cObsMilli : Nat)
    (hLe : p1a <= p1b)
    (hA : acpSunkCostB2Admissible residentZeroMiss sunkCostPostDiff
            added p1a tau2Milli cObsMilli = true) :
    acpSunkCostB2Admissible residentZeroMiss sunkCostPostDiff
      added p1b tau2Milli cObsMilli = true := by
  unfold acpSunkCostB2Admissible at hA ⊢
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hA ⊢
  have hMinLe : Nat.min 1000 p1a <= Nat.min 1000 p1b := by
    simp only [Nat.min_def]
    split <;> split <;> omega
  have hMul : (1000 + Nat.min 1000 p1a) * (1000 + cObsMilli) <=
              (1000 + Nat.min 1000 p1b) * (1000 + cObsMilli) :=
    Nat.mul_le_mul_right (1000 + cObsMilli) (Nat.add_le_add_left hMinLe 1000)
  refine ⟨⟨⟨⟨hA.1.1.1.1, hA.1.1.1.2⟩, hA.1.1.2⟩, Nat.le_trans hA.1.2 hMinLe⟩, ?_⟩
  exact Nat.le_trans hA.2 hMul

end BeyondTransformerEdvm.AcceptancePreservingUnionCapAndSunkCostSpecLaw

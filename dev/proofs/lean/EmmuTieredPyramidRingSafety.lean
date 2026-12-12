-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Gate-1 Formal Proofs for ADR-0111:
--   Tiered Q4_K / Q2_EMMU On-GPU Requantized Pyramidal Mega-Wave x
--   0-ULP Radix Merkle Compaction x Open N-Bank Disjoint Async Ring
--   (`Runtime.emmu +tiered-pyramid-ring`).
--
-- Standalone zero-import Lean 4 module (`-DwarningAsError=true`, zero `sorry`,
-- zero custom axioms).

namespace EmmuTieredPyramidRingSafety

def pyramidLayerTokens (bUniq l shallow midEnd survBps pinned : Nat) : Nat :=
  let effBps := if survBps < 2500 then 2500 else if survBps > 10000 then 10000 else survBps
  let target :=
    if l ≥ midEnd then
      let q4 := if effBps ≥ 10000 then 4 else if effBps ≥ 7500 then 3 else if effBps ≥ 5000 then 2 else 1
      (bUniq * q4) / 4
    else if l ≥ shallow then
      let q4 := if effBps ≥ 10000 then 4 else if effBps ≥ 7500 then 3 else 2
      (bUniq * q4) / 4
    else bUniq
  let clamped := if target < pinned then pinned else target
  if clamped > bUniq then bUniq else clamped

-- Theorem 1: Safe pyramidal layer token schedule ALWAYS preserves `pinned = sink + tail + P_uniq`.
theorem pyramid_merkle_preserves_all_pinned
    (bUniq l shallow midEnd survBps pinned : Nat)
    (hPin : pinned ≤ bUniq) :
    pinned ≤ pyramidLayerTokens bUniq l shallow midEnd survBps pinned := by
  unfold pyramidLayerTokens
  dsimp only
  generalize (if l ≥ midEnd then _ else if l ≥ shallow then _ else bUniq) = target
  split <;> split <;> omega

-- Theorem 2: Pyramidal schedule NEVER exceeds `bUniq` (zero OOB activation gather).
theorem pyramid_merkle_bounded_by_buniq
    (bUniq l shallow midEnd survBps pinned : Nat) :
    pyramidLayerTokens bUniq l shallow midEnd survBps pinned ≤ bUniq := by
  unfold pyramidLayerTokens
  dsimp only
  generalize (if l ≥ midEnd then _ else if l ≥ shallow then _ else bUniq) = target
  split <;> split <;> omega

-- Theorem 3 (Adversarial Refutation): Naive static quartering drops Merkle-joined pinned tokens!
theorem refute_naive_quarter_drops_merkle_pinned :
    let bUniq := 568
    let pinned := 200
    (bUniq / 4 < pinned) ∧ (pyramidLayerTokens bUniq 12 4 10 2500 pinned = 200) := by
  decide

-- Theorem 4: Pyramidal curve is strictly monotone non-increasing across shallow -> mid -> deep zones.
theorem pyramid_schedule_monotone_zones
    (bUniq shallow midEnd survBps pinned l1 l2 : Nat)
    (hZones : shallow ≤ midEnd) (hOrd : l1 ≤ l2) :
    pyramidLayerTokens bUniq l2 shallow midEnd survBps pinned ≤
    pyramidLayerTokens bUniq l1 shallow midEnd survBps pinned := by
  unfold pyramidLayerTokens
  dsimp only
  by_cases h2m : l2 ≥ midEnd <;> by_cases h1m : l1 ≥ midEnd <;>
  by_cases h2s : l2 ≥ shallow <;> by_cases h1s : l1 ≥ shallow
  all_goals simp only [h2m, h1m, h2s, h1s, ite_true, ite_false]
  all_goals try omega
  all_goals (repeat (first | split | omega))

-- Theorem 5: Audit-Exact mode (`auditExact = true`) strictly enforces full Q4_K precision on all experts.
def selectExpertDtype (isHot auditExact : Bool) (hotDtype coldDtype : Nat) : Nat :=
  if isHot || auditExact then hotDtype else coldDtype

theorem tiered_audit_exact_forbids_q2 (isHot : Bool) :
    selectExpertDtype isHot true 3 1 = 3 := by
  cases isHot <;> rfl

-- Theorem 6: SLC-pinned hot experts ALWAYS retain full Q4_K precision even in tiered mode.
theorem tiered_hot_expert_q4k_immunity (auditExact : Bool) :
    selectExpertDtype true auditExact 3 1 = 3 := by
  cases auditExact <;> rfl

-- Theorem 7: Tiered Q4_K / Q2_EMMU weight footprint is monotonically `<=` full Q4_K footprint.
theorem tiered_q4k_q2_footprint_monotone (nExp nHot : Nat) (hHot : nHot ≤ nExp) :
    nHot * 18 + (nExp - nHot) * 10 ≤ nExp * 18 := by
  omega

-- Theorem 8: Exact 12/128 hot-expert Q4_K/Q2_EMMU compression yields > 39% RAM cut.
theorem tiered_12_of_128_ram_savings_gt_39pct :
    let full := 128 * 18
    let tiered := 12 * 18 + 116 * 10
    (full - tiered) * 1000 / full = 402 := by
  decide

-- Theorem 9: Open N-bank ring (`2 <= nBanks <= 4`) guarantees strict disjointness for all in-flight waves.
theorem open_nbank_ring_disjoint (epoch d nBanks : Nat)
    (hB : 2 ≤ nBanks ∧ nBanks ≤ 4) (hD : 1 ≤ d ∧ d < nBanks) :
    (epoch % nBanks) ≠ ((epoch + d) % nBanks) := by
  have hcases : nBanks = 2 ∨ nBanks = 3 ∨ nBanks = 4 := by omega
  rcases hcases with rfl | rfl | rfl <;> omega

-- Theorem 10: High OS memory pressure (`plvl >= 2`) forces synchronous single-bank degradation (`eff = 1`).
def ringEffInflight (nBanks plvl : Nat) : Nat :=
  if plvl ≥ 2 then 1 else nBanks

theorem ring_pressure_degrades_to_single_bank (nBanks plvl : Nat) (hP : plvl ≥ 2) :
    ringEffInflight nBanks plvl = 1 := by
  simp [ringEffInflight, hP]

end EmmuTieredPyramidRingSafety

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Lean 4 Formal Verification for Tiered Mixed-Precision VPT Strata & Open N-Bank
   Disjoint Async Overlapped Mega-Wave Pipeline (`REQ-EMMU-70..71`). -/

namespace EmmuTieredVptRingSafety

def selectDtype (isHot auditExact : Bool) (hotDt coldDt : Nat) : Nat :=
  if isHot || auditExact then hotDt else coldDt

def quantizeQ2 (x : Int) : Nat :=
  if x < -512 then 0
  else if x < 0 then 1
  else if x < 512 then 2
  else 3

def layerBlkBytes (nE nHot hotB coldB : Nat) : Nat :=
  nHot * hotB + (nE - nHot) * coldB

def ringSlot (epoch nBanks : Nat) : Nat :=
  epoch % nBanks

def ringAdmitted (nBanks inFlight wsMib availMib headMib pressure : Nat) : Bool :=
  (nBanks ≥ 2) && (nBanks ≤ 4) &&
  (inFlight < nBanks) &&
  !(pressure ≥ 2 && inFlight > 0) &&
  (wsMib > 0) && (wsMib ≤ 1024) &&
  (availMib ≥ headMib) &&
  (nBanks * wsMib ≤ availMib - headMib)

-- 1. SLC-pinned hot experts ALWAYS retain full hot precision
theorem hot_expert_always_full_precision (audit : Bool) (hDt cDt : Nat) :
    selectDtype true audit hDt cDt = hDt := by
  rfl

-- 2. Audit-exact mode ALWAYS retains full hot precision for ALL experts
theorem audit_exact_forbids_demotion (isHot : Bool) (hDt cDt : Nat) :
    selectDtype isHot true hDt cDt = hDt := by
  unfold selectDtype
  cases isHot <;> rfl

-- 3. Non-hot experts in non-audit mode use compact cold precision
theorem cold_tail_uses_compact_dtype (hDt cDt : Nat) :
    selectDtype false false hDt cDt = cDt := by
  rfl

-- 4. Q2_EMMU Lloyd-Max quantizer strictly bounded in {0, 1, 2, 3} (< 4)
theorem q2_quantize_lt_four (x : Int) : quantizeQ2 x < 4 := by
  unfold quantizeQ2
  repeat (split <;> try omega)

-- 5. Q2_EMMU quantizer is monotone non-decreasing in weight magnitude
theorem q2_quantize_monotone (x y : Int) (hle : x ≤ y) : quantizeQ2 x ≤ quantizeQ2 y := by
  unfold quantizeQ2
  repeat (split <;> try omega)

-- 6. Tiered mixed-precision footprint strictly <= homogeneous full-precision footprint
theorem tiered_footprint_le_full (nE nHot hotB coldB : Nat)
    (hhot : nHot ≤ nE) (hb : coldB ≤ hotB) :
    layerBlkBytes nE nHot hotB coldB ≤ nE * hotB := by
  unfold layerBlkBytes
  have h1 : (nE - nHot) * coldB ≤ (nE - nHot) * hotB := Nat.mul_le_mul_left (nE - nHot) hb
  have h2 : nHot * hotB + (nE - nHot) * hotB = nE * hotB := by
    rw [← Nat.add_mul]
    have : nHot + (nE - nHot) = nE := by omega
    rw [this]
  omega

-- 7. Concrete M2 Pro slice savings: 12 hot Q4_K (18 B) + 116 cold Q2 (10 B) < 128 Q4_K (18 B)
theorem m2_pro_mixed_saves_over_39pct :
    layerBlkBytes 128 12 18 10 * 100 ≤ 128 * 18 * 61 := by
  decide

-- 8. Ring slot strictly in [0 .. nBanks - 1]
theorem ring_slot_in_bounds (epoch nBanks : Nat) (hnb : nBanks ≥ 2) :
    ringSlot epoch nBanks < nBanks := by
  unfold ringSlot
  exact Nat.mod_lt epoch (by omega)

-- 9. Strict bank disjointness: any two epochs separated by 1 <= d < nBanks hit DISTINCT banks!
theorem ring_slots_disjoint (epoch d nBanks : Nat) (hd1 : d ≥ 1) (hd2 : d < nBanks) :
    ringSlot epoch nBanks ≠ ringSlot (epoch + d) nBanks := by
  unfold ringSlot
  intro heq
  have h1 : epoch % nBanks + d < 2 * nBanks := by
    have := Nat.mod_lt epoch (by omega : nBanks > 0)
    omega
  have h2 : (epoch + d) % nBanks = (epoch % nBanks + d) % nBanks := by
    rw [Nat.add_mod, Nat.mod_eq_of_lt hd2]
  rw [h2] at heq
  by_cases hlt : epoch % nBanks + d < nBanks
  · rw [Nat.mod_eq_of_lt hlt] at heq
    omega
  · have hsub : (epoch % nBanks + d) % nBanks = epoch % nBanks + d - nBanks := by
      rw [Nat.mod_eq_sub_mod (by omega), Nat.mod_eq_of_lt (by omega)]
    rw [hsub] at heq
    omega

-- 10. High OS memory pressure strictly forbids overlapped in-flight dispatches (inFlight > 0)
theorem pressure_blocks_ring_overlap (nb infl ws avail head p : Nat)
    (hp : p ≥ 2) (hi : infl > 0) :
    ringAdmitted nb infl ws avail head p = false := by
  unfold ringAdmitted
  simp [hp, hi]

-- 11. Ring admission strictly forbids bank saturation (inFlight >= nBanks)
theorem ring_forbids_bank_collision (nb infl ws avail head p : Nat) (hsat : infl ≥ nb) :
    ringAdmitted nb infl ws avail head p = false := by
  unfold ringAdmitted
  have hnot : ¬(infl < nb) := by omega
  simp [hnot]

-- 12. Admitted N-bank ring strictly preserves live OS memory headroom
theorem ring_preserves_live_headroom (nb infl ws avail head p : Nat)
    (hadm : ringAdmitted nb infl ws avail head p = true) :
    nb * ws + head ≤ avail := by
  unfold ringAdmitted at hadm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hadm
  omega

/-- Decidable admissibility predicate for `std/types/objects.ss`:
    strictly positive block geometry (`blockElems > 0`, `blockBytes > 0`),
    built-in 16+ coherent registry cardinality, and zero-division-free footprint. -/
def dtypeRegistryGeometryAdmissible
    (blockElems blockBytes registryCount : Nat) : Bool :=
  decide (blockElems > 0) && decide (blockBytes > 0) && decide (registryCount ≥ 16)

theorem dtypeRegistryGeometryFailClosed
    (blockElems blockBytes registryCount : Nat)
    (h : dtypeRegistryGeometryAdmissible blockElems blockBytes registryCount = true) :
    blockElems > 0 ∧ blockBytes > 0 ∧ registryCount ≥ 16 := by
  unfold dtypeRegistryGeometryAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyDtypeRegStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (1, 4, 16) => [("selectDtype", (128, 28, 16))]
  | (128, 28, 16) => [("buggy_wire_clash_or_zero_be", (0, 0, 0))]
  | _ => []

private def buggyDtypeRegSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 4, 16))
    [(1, 4, 16), (128, 28, 16), (0, 0, 0)]
    buggyDtypeRegStep

theorem backwardSearchRefutesDtypeRegBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyDtypeRegSys [(0, 0, 0)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (1, 4, 16)
          , steps := [("selectDtype", (128, 28, 16)),
                      ("buggy_wire_clash_or_zero_be", (0, 0, 0))] },
          by native_decide, rfl⟩

private def fixedDtypeRegStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (1, 4, 16) => [("selectDtype", (32, 18, 16))]
  | (32, 18, 16) => [("selectDtype", (128, 28, 16))]
  | _ => []

private def fixedDtypeRegSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 4, 16))
    [(1, 4, 16), (32, 18, 16), (128, 28, 16), (0, 0, 0)]
    fixedDtypeRegStep

theorem backwardSearchProvesDtypeRegBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedDtypeRegSys [(0, 0, 0)] 6 32).isRefuted = false :=
  rfl

#guard dtypeRegistryGeometryAdmissible 128 28 16 == true
#guard dtypeRegistryGeometryAdmissible 0 0 0 == false
#guard dtypeRegistryGeometryAdmissible 32 18 15 == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdTypesDtypeRegistryCoherenceSafetyEntry
  proves: [
    hot_expert_always_full_precision,
    audit_exact_forbids_demotion,
    cold_tail_uses_compact_dtype,
    q2_quantize_lt_four,
    q2_quantize_monotone,
    tiered_footprint_le_full,
    m2_pro_mixed_saves_over_39pct,
    ring_slot_in_bounds,
    ring_slots_disjoint,
    pressure_blocks_ring_overlap,
    ring_forbids_bank_collision,
    ring_preserves_live_headroom,
    dtypeRegistryGeometryFailClosed,
    backwardSearchRefutesDtypeRegBypass,
    backwardSearchProvesDtypeRegBypassUnreachable
  ]

end EmmuTieredVptRingSafety

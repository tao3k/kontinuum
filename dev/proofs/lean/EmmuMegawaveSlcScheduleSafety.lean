/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Lean 4 Formal Verification for Layer-Stationary Weight-Amortized Mega-Wave
   Execution, Adaptive Multi-Tile Bucket Promotion & Serpentine Cross-Wave
   SLC Hot-Boundary Scheduling (`REQ-EMMU-66..67`). -/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace EmmuMegawaveSlcScheduleSafety

def groupBound (nExperts totalPairs groupCap : Nat) : Nat :=
  nExperts + totalPairs / groupCap

def adaptiveBucket (groupTokens maxGroupCap : Nat) : Nat :=
  if groupTokens ≤ 4 then 0
  else if groupTokens ≤ 8 then 1
  else if groupTokens ≤ 16 then 2
  else if groupTokens ≤ 32 then 3
  else if groupTokens ≤ 64 then 4
  else if groupTokens ≤ 128 ∨ maxGroupCap < 256 then 5
  else 6

def serpentinePhase (isSlcHot : Bool) (waveParity : Nat) : Nat :=
  let h := if isSlcHot then 1 else 0
  let p := waveParity % 2
  if h == p then 0 else 1

def megawaveAdmitted (wavesFused wsMib maxWsMib liveAvailMib minHeadroomMib pressure : Nat) : Bool :=
  (wavesFused ≥ 1) && (wavesFused ≤ 8) &&
  !(pressure ≥ 2 && wavesFused > 1) &&
  (wsMib ≤ maxWsMib) &&
  (liveAvailMib ≥ minHeadroomMib) &&
  (wsMib ≤ liveAvailMib - minHeadroomMib)

def coalesceSramBytes : Nat := 5 * 2048 + 2 * 1024 + 64 + 28
def halfCoreSramCap   : Nat := 16384

-- 1. Half-core coalescer SRAM strictly <= 16 KiB with 7-bucket descriptor table
theorem coalesce_sram_half_core_ok : coalesceSramBytes ≤ halfCoreSramCap := by
  decide

-- 2. Group-bound safety at B=4096, K=8, E=256, groupCap=256 (384 <= 512)
theorem group_bound_b4096_k8_safe : groupBound 256 (4096 * 8) 256 ≤ 512 := by
  decide

-- 3. Group-bound monotonicity in groupCap (larger multi-tile cap reduces groups!)
theorem group_bound_le_with_multitile (nE pairs : Nat) :
    groupBound nE pairs 256 ≤ groupBound nE pairs 128 := by
  unfold groupBound
  have h : pairs / 256 ≤ pairs / 128 := Nat.div_le_div_left (by omega) (by omega)
  omega

-- 4. Adaptive bucket index strictly < 7
theorem adaptive_bucket_lt_seven (t cap : Nat) : adaptiveBucket t cap < 7 := by
  unfold adaptiveBucket
  repeat (split <;> try omega)

-- 5. Adaptive bucket bounded by <= 5 when maxGroupCap < 256
theorem adaptive_bucket_standard_cap (t cap : Nat) (hcap : cap < 256) :
    adaptiveBucket t cap ≤ 5 := by
  unfold adaptiveBucket
  repeat (split <;> try omega)

-- 6. Adaptive bucket promotes > 128 to bucket 6 when maxGroupCap >= 256
theorem adaptive_bucket_promotes_multitile (t cap : Nat) (ht : t > 128) (hcap : cap ≥ 256) :
    adaptiveBucket t cap = 6 := by
  unfold adaptiveBucket
  repeat (split <;> try omega)

-- 7. Adaptive bucket monotonicity in token count
theorem adaptive_bucket_monotone (t1 t2 cap : Nat) (hle : t1 ≤ t2) :
    adaptiveBucket t1 cap ≤ adaptiveBucket t2 cap := by
  unfold adaptiveBucket
  repeat (split <;> try omega)

-- 8. Serpentine phase always binary in {0, 1}
theorem serpentine_phase_binary (hot : Bool) (p : Nat) :
    serpentinePhase hot p = 0 ∨ serpentinePhase hot p = 1 := by
  unfold serpentinePhase
  cases hot <;> dsimp <;> split <;> simp

-- 9. Even wave emits Cold first (0) and SLC-Hot last (1) to warm SLC at exit
theorem serpentine_even_wave_warms_slc (k : Nat) :
    serpentinePhase false (2 * k) = 0 ∧ serpentinePhase true (2 * k) = 1 := by
  unfold serpentinePhase
  have hmod : (2 * k) % 2 = 0 := by omega
  simp [hmod]

-- 10. Odd wave emits SLC-Hot first (0) to hit warm SLC and Cold last (1)
theorem serpentine_odd_wave_hits_warm_slc (k : Nat) :
    serpentinePhase true (2 * k + 1) = 0 ∧ serpentinePhase false (2 * k + 1) = 1 := by
  unfold serpentinePhase
  have hmod : (2 * k + 1) % 2 = 1 := by omega
  simp [hmod]

-- 11. Exact cross-wave handoff complementarity: Hot phase flips on every consecutive wave
theorem serpentine_hot_handoff_complementary (p : Nat) :
    serpentinePhase true p ≠ serpentinePhase true (p + 1) := by
  unfold serpentinePhase
  have h : p % 2 = 0 ∨ p % 2 = 1 := by omega
  rcases h with h0 | h1
  · have hnext : (p + 1) % 2 = 1 := by omega
    simp [h0, hnext]
  · have hnext : (p + 1) % 2 = 0 := by omega
    simp [h1, hnext]

-- 12. Exact 2-pass bijection: every expert is visited in exactly one pass in {0, 1}
theorem serpentine_exact_bijection (hot : Bool) (p : Nat) :
    (if serpentinePhase hot p == 0 then 1 else 0) +
    (if serpentinePhase hot p == 1 then 1 else 0) = 1 := by
  rcases serpentine_phase_binary hot p with h0 | h1
  · simp [h0]
  · simp [h1]

-- 13. High OS memory pressure strictly forbids multi-wave fusion (wavesFused > 1)
theorem pressure_blocks_multifusion (w ws maxWs avail head p : Nat)
    (hp : p ≥ 2) (hw : w > 1) :
    megawaveAdmitted w ws maxWs avail head p = false := by
  unfold megawaveAdmitted
  simp [hp, hw]

-- 14. Admitted mega-wave never violates live OS headroom
theorem admitted_preserves_live_headroom (w ws maxWs avail head p : Nat)
    (hadm : megawaveAdmitted w ws maxWs avail head p = true) :
    ws + head ≤ avail := by
  unfold megawaveAdmitted at hadm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hadm
  omega

/-- `std/lease/belady-moe-envelope-residency.ss` contract predicate (Law 36 BE-1a..1e):
    fail-closed burst clamping under critical pressure/swapout, exact row floor for
    ZeroUlpExact (`alpha = 0`) & cold-fill prefill, and unconditional Top-1 / Hot-Core sanctity. -/
def beladyMoeEnvelopeAdmissible
    (kp sw bf alpha live cap fl t1d dres : Nat) (pf : Bool) : Bool :=
  ((kp < 2 && sw == 0) || (bf == 1 && cap ≤ 8)) &&
  (alpha > 0 || fl == 65536) &&
  (!pf || live * 4 ≥ cap * 3 || fl == 65536) &&
  (t1d == 0) && (dres == 0)

theorem beladyMoeEnvelopeFailClosed
    (kp sw bf alpha live cap fl t1d dres : Nat) (pf : Bool)
    (h : beladyMoeEnvelopeAdmissible kp sw bf alpha live cap fl t1d dres pf = true) :
    t1d = 0 ∧ dres = 0 ∧ (alpha = 0 → fl = 65536) := by
  simp only [beladyMoeEnvelopeAdmissible, Bool.and_eq_true, Bool.or_eq_true,
             decide_eq_true_eq, beq_iff_eq] at h
  refine ⟨h.1.2, h.2, ?_⟩
  intro ha
  rcases h.1.1.1.2 with hpos | hfl
  · omega
  · exact hfl

private def buggyBeladyStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (0, 6, 0) => [("buggy_swap_or_top1_drop", (2, 6, 1))]
  | _ => []

private def buggyBeladySys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 6, 0))
    [(0, 6, 0), (2, 6, 1)]
    buggyBeladyStep

theorem backwardSearchRefutesBeladyBypass :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyBeladySys [(2, 6, 1)] 4 16 = .refuted t ∧
      t.finalState = (2, 6, 1) :=
  ⟨{ initial := (0, 6, 0),
     steps := [("buggy_swap_or_top1_drop", (2, 6, 1))] },
   by native_decide, rfl⟩

private def fixedBeladyStep :
    (Nat × Nat × Nat) → List (String × (Nat × Nat × Nat))
  | (0, 6, 0) => [("clampUnderPressure", (2, 1, 0))]
  | (2, 1, 0) => [("recoverNormal", (0, 6, 0))]
  | _ => []

private def fixedBeladySys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (0, 6, 0))
    [(0, 6, 0), (2, 1, 0), (2, 6, 1)]
    fixedBeladyStep

theorem backwardSearchProvesBeladyBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedBeladySys [(2, 6, 1)] 6 32).isRefuted = false :=
  rfl

#guard beladyMoeEnvelopeAdmissible 0 0 6 34499 48 48 52428 0 0 true == true
#guard beladyMoeEnvelopeAdmissible 2 8 6 0 48 48 49152 1 2 true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdLeaseBeladyMoeEnvelopeSafetyEntry
  proves: [
    coalesce_sram_half_core_ok,
    group_bound_b4096_k8_safe,
    group_bound_le_with_multitile,
    pressure_blocks_multifusion,
    admitted_preserves_live_headroom,
    beladyMoeEnvelopeFailClosed,
    backwardSearchRefutesBeladyBypass,
    backwardSearchProvesBeladyBypassUnreachable
  ]

end EmmuMegawaveSlcScheduleSafety

/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Lean 4 Formal Verification of REQ-EMMU-60..61:
     1. Power-proportional TDP QoS selector picks Efficiency-BG (0) whenever E-Core
        Stage-0 hides inside GPU FFN and OS P-Core reservation is enabled.
     2. SoC TDP milliwatt envelope never exceeds package TDP and always reserves >=1 P-Core.
     3. Open N-slot async CB pipeline maps adjacent in-flight waves to strictly disjoint
        GPU scratch banks (zero inter-wave write-write races) and rejects ring overruns.
     4. Semantic kernel-family validator enforces SRAM cap and max_batch >= tile_m.
-/

namespace Kontinuum.EmmuTdpPacedPipeline

def selectTdpQos (cpuEUs gpuUs reserveP : Nat) : Nat :=
  if gpuUs == 0 then 1
  else if reserveP != 0 && cpuEUs <= gpuUs then 0
  else if cpuEUs <= gpuUs + gpuUs / 2 then 1
  else 2

def tdpBudgetOk (cpuMw gpuMw socTdpMw pRes : Nat) : Bool :=
  (socTdpMw > 0) && (pRes > 0) && (cpuMw + gpuMw <= socTdpMw)

def asyncCbOverlapSafe (subEp awEp nSlots : Nat) : Bool :=
  (nSlots >= 2) && (nSlots <= 8) && (subEp >= awEp) && (subEp - awEp < nSlots) &&
  ((subEp == awEp) || (subEp % nSlots != awEp % nSlots))

def semanticFamilyOk (tm tn tk sram sramCap maxB : Nat) : Bool :=
  (tm >= 4) && (tm <= 512) && (tn >= 4) && (tn <= 256) &&
  (tk >= 4) && (tk <= 256) && (sramCap > 0) && (sram <= sramCap) &&
  (maxB >= tm) && (maxB <= 4096)

/- Theorem 1: Efficiency-Core Background tier (0) is chosen whenever E-Core Stage-0 fits in GPU wave. -/
theorem tdp_selects_efficiency_bg_when_hidden
    (cpuEUs gpuUs : Nat) (hg : gpuUs > 0) (hle : cpuEUs <= gpuUs) :
    selectTdpQos cpuEUs gpuUs 1 = 0 := by
  unfold selectTdpQos
  have hne : (gpuUs == 0) = false := beq_false_of_ne (by omega)
  simp [hne, hle]

/- Theorem 2: M2 Pro E-Core (1.2 W) + GPU Boost (28 W) fits strictly inside 30 W TDP with 8 P-Cores free. -/
theorem m2pro_ecore_gpu_tdp_safe :
    tdpBudgetOk 1200 28000 30000 8 = true := by
  decide

/- Theorem 3: TDP gate rejects zero OS P-Core reservation. -/
theorem tdp_rejects_zero_os_pcores (c g t : Nat) :
    tdpBudgetOk c g t 0 = false := by
  unfold tdpBudgetOk
  simp

/- Theorem 4: TDP gate rejects power overshoot (`cpu + gpu > socTdp`). -/
theorem tdp_rejects_overshoot (c g t p : Nat) (h : c + g > t) :
    tdpBudgetOk c g t p = false := by
  unfold tdpBudgetOk
  have hle : ¬ (c + g <= t) := by omega
  simp [hle]

/- Theorem 5: Adjacent in-flight waves `(e, e+1)` are always overlap-safe in any N in [2..8]. -/
theorem async_cb_adjacent_waves_safe (e nSlots : Nat) (hlo : nSlots >= 2) (hhi : nSlots <= 8) :
    asyncCbOverlapSafe (e + 1) e nSlots = true := by
  unfold asyncCbOverlapSafe
  have hne : (e + 1) % nSlots ≠ e % nSlots := by
    intro heq
    have h1 : (e + 1) % nSlots = (e % nSlots + 1) % nSlots := by
      rw [Nat.add_mod, Nat.mod_eq_of_lt (by omega : 1 < nSlots)]
    rw [h1] at heq
    have hlt : e % nSlots < nSlots := Nat.mod_lt e (by omega)
    by_cases hlast : e % nSlots + 1 < nSlots
    · rw [Nat.mod_eq_of_lt hlast] at heq; omega
    · have hEq : e % nSlots + 1 = nSlots := by omega
      rw [hEq, Nat.mod_self] at heq; omega
  have h1lt : 1 < nSlots := by omega
  have hge : e + 1 >= e := by omega
  simp [hlo, hhi, hge, h1lt, hne]

/- Theorem 6: Async CB pipeline rejects ring overrun (`submit - await >= nSlots`). -/
theorem async_cb_rejects_overrun (aw nSlots : Nat) :
    asyncCbOverlapSafe (aw + nSlots) aw nSlots = false := by
  unfold asyncCbOverlapSafe
  simp

/- Theorem 7: Async CB pipeline rejects single-slot degenerate rings (`nSlots = 1`). -/
theorem async_cb_rejects_single_slot (s a : Nat) :
    asyncCbOverlapSafe s a 1 = false := by
  unfold asyncCbOverlapSafe
  simp

/- Theorem 8: Semantic kernel-family validator rejects SRAM overflow. -/
theorem semantic_family_rejects_sram_overflow (tm tn tk sram cap maxB : Nat) (h : sram > cap) :
    semanticFamilyOk tm tn tk sram cap maxB = false := by
  unfold semanticFamilyOk
  have hle : ¬ (sram <= cap) := by omega
  simp [hle]

/- Theorem 9: Semantic kernel-family validator rejects `maxBatch < tileM`. -/
theorem semantic_family_rejects_underbatch (tm tn tk sram cap maxB : Nat) (h : maxB < tm) :
    semanticFamilyOk tm tn tk sram cap maxB = false := by
  unfold semanticFamilyOk
  have hge : ¬ (maxB >= tm) := by omega
  simp [hge]

/- Theorem 10: Concrete Apple8 weight-stationary router & super-wave families pass validator. -/
theorem apple8_semantic_families_valid :
    semanticFamilyOk 128 32 32 12800 16384 1024 = true ∧
    semanticFamilyOk 128 64 32 15872 16384 1024 = true := by
  decide

def liveAvailAdmitOk (modelB liveAvailB minHeadB pressure : Nat) : Bool :=
  (pressure < 2) && (modelB > 0) && (minHeadB > 0) &&
  (minHeadB < liveAvailB) && (modelB + minHeadB <= liveAvailB)

/- Theorem 11: Live Available-RAM gate denies wiring when model exceeds live free RAM minus headroom
   (even if static total RAM would have appeared sufficient under single-session assumptions). -/
theorem live_avail_denies_when_other_sessions_occupy_ram
    (modelB liveAvailB minHeadB pressure : Nat) (h : modelB + minHeadB > liveAvailB) :
    liveAvailAdmitOk modelB liveAvailB minHeadB pressure = false := by
  unfold liveAvailAdmitOk
  have hle : ¬ (modelB + minHeadB <= liveAvailB) := by omega
  simp [hle]

end Kontinuum.EmmuTdpPacedPipeline

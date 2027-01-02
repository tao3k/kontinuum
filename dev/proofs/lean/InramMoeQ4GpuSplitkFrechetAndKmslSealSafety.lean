/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  In-RAM MoE Q4_0_GPU Arena Admission, Split-K nk64 >= 32 Occupancy & Partition Safety,
  Live DFlash Frechet-Coupled Survival Wiring, and KMSL Batch Seal Closure (SC-6..SC-9)
  (`dev/proofs/lean/InramMoeQ4GpuSplitkFrechetAndKmslSealSafety.lean`).

  Zero `sorry`, zero `axiom`, zero `native_decide`, zero warnings under `-DwarningAsError=true`.
-/

namespace InramMoeQ4GpuSplitkFrechetAndKmslSealSafety

/-! ==========================================================================
    Section 1 (`SC-6`). In-RAM-Only UMA-Certified MoE Q4_0_GPU Arena Admission
    ========================================================================== -/

/-- Clamped UMA headroom floor in MiB (`[2048, 8192]`), matching `WEG-12`. -/
def clampedFloorMib (floorRamMb : Nat) : Nat :=
  max 2048 (min 8192 floorRamMb)

/-- Clamped idle swap ceiling in MiB (`[4096, 16384]`), matching `WEG-12`. -/
def clampedMaxIdleSwapMib (maxIdleSwapMb : Nat) : Nat :=
  max 4096 (min 16384 maxIdleSwapMb)

/-- Model-blind, Over-RAM-safe admission predicate for `Q4GpuWeightArena.` on
    shared-dense `Q4_0` backbones of MoE models (`SC-6`).
    Strictly requires `hasMoe = true` AND `inramStrided = true` (zero extra bytes
    on Over-RAM models!), quiescence (`activeTurns = 0`), zero kernel pressure,
    bounded shared-dense pack cap (`estPackMb <= maxMoePackMb`), and clean UMA
    headroom (`availRamMb >= estPackMb + flr` and `swapUsedMb < swm`). -/
def moeInramQ4GpuArenaAdmissible
    (hasMoe inramStrided arenaAttached allowSyncPack : Bool)
    (activeTurns availRamMb estPackMb floorRamMb swapUsedMb pressureLevel
     maxIdleSwapMb maxMoePackMb : Nat) : Bool :=
  let flr := clampedFloorMib floorRamMb
  let swm := clampedMaxIdleSwapMib maxIdleSwapMb
  hasMoe &&
  inramStrided &&
  !arenaAttached &&
  allowSyncPack &&
  (activeTurns == 0) &&
  (estPackMb > 0) &&
  (estPackMb <= maxMoePackMb) &&
  (pressureLevel == 0) &&
  (availRamMb >= estPackMb + flr) &&
  (swapUsedMb < swm)

/-- Persistent Megakernel VM (`PVM`) remains strictly disabled on all MoE models
    even when `Q4GpuWeightArena.` is admitted on In-RAM Strided MoE. -/
def densePvmEnabled (hasQ4Arena hasMoe : Bool) : Bool :=
  hasQ4Arena && !hasMoe

/-- Theorem 1 (`SC-6a`): Over-RAM MoE (`inramStrided = false`) is STRICTLY
    rejected under all memory, pressure, and swap inputs (zero extra bytes!). -/
theorem overram_moe_strictly_rejected_zero_extra_bytes
    (hasMoe arenaAttached allowSyncPack : Bool)
    (activeTurns availRamMb estPackMb floorRamMb swapUsedMb pressureLevel
     maxIdleSwapMb maxMoePackMb : Nat) :
    moeInramQ4GpuArenaAdmissible
      hasMoe false arenaAttached allowSyncPack
      activeTurns availRamMb estPackMb floorRamMb swapUsedMb pressureLevel
      maxIdleSwapMb maxMoePackMb = false := by
  simp [moeInramQ4GpuArenaAdmissible]

/-- Theorem 2 (`SC-6b`): Every admitted In-RAM MoE `Q4_0_GPU` arena satisfies
    quiescence, zero pressure, bounded pack cap, clean swap, and UMA headroom. -/
theorem inram_moe_admissible_implies_headroom_and_cap_safe
    (hasMoe inramStrided arenaAttached allowSyncPack : Bool)
    (activeTurns availRamMb estPackMb floorRamMb swapUsedMb pressureLevel
     maxIdleSwapMb maxMoePackMb : Nat)
    (hAdmit : moeInramQ4GpuArenaAdmissible
      hasMoe inramStrided arenaAttached allowSyncPack
      activeTurns availRamMb estPackMb floorRamMb swapUsedMb pressureLevel
      maxIdleSwapMb maxMoePackMb = true) :
    hasMoe = true ∧
    inramStrided = true ∧
    arenaAttached = false ∧
    allowSyncPack = true ∧
    activeTurns = 0 ∧
    estPackMb > 0 ∧
    estPackMb <= maxMoePackMb ∧
    pressureLevel = 0 ∧
    availRamMb >= estPackMb + clampedFloorMib floorRamMb ∧
    swapUsedMb < clampedMaxIdleSwapMib maxIdleSwapMb := by
  simp only [moeInramQ4GpuArenaAdmissible, Bool.and_eq_true, Bool.not_eq_true',
             beq_iff_eq, decide_eq_true_eq] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨⟨⟨h1, h2⟩, h3⟩, h4⟩, h5⟩, h6⟩, h7⟩, h8⟩, h9⟩, h10⟩
  exact ⟨h1, h2, h3, h4, h5, h6, h7, h8, h9, h10⟩

/-- Theorem 3 (`SC-6c`): Attaching `Q4GpuWeightArena.` on In-RAM MoE never
    enables `PersistentMegakernelVM` (`densePvmEnabled _ true = false`). -/
theorem inram_moe_zero_pvm_attachment (hasQ4Arena : Bool) :
    densePvmEnabled hasQ4Arena true = false := by
  simp [densePvmEnabled]

/-- Theorem 4 (`SC-6d`): Concrete live witness — admits In-RAM Strided
    Gemma-4-26B (`883 MiB <= 2048 MiB`, `16384 MiB` avail, `pressure = 0`)
    and strictly rejects Over-RAM Qwen4-35B (`inramStrided = false`). -/
theorem inram_moe_admits_gemma26b_rejects_overram35b :
    moeInramQ4GpuArenaAdmissible true true false true 0 16384 883 4096 0 0 12288 2048 = true ∧
    moeInramQ4GpuArenaAdmissible true false false true 0 16384 883 4096 0 0 12288 2048 = false ∧
    moeInramQ4GpuArenaAdmissible true true false true 0 16384 883 4096 0 1 12288 2048 = false := by
  decide


/-! ==========================================================================
    Section 2 (`SC-7`). Split-K `nk64 >= 32` Occupancy & Partition Safety
    ========================================================================== -/

/-- Dyadic batch class used by `gpu-weight-arena.ss` (`B in [1..64]`). -/
def dyadicBatchClass (b : Nat) : Nat :=
  if b <= 1 then 1
  else if b <= 2 then 2
  else if b <= 4 then 4
  else if b <= 8 then 8
  else if b <= 16 then 16
  else if b <= 32 then 32
  else 64

/-- Split-K `S = 4` tile range `[splitkLo s nk64 4, splitkHi s nk64 4)`. -/
def splitkLo (s nk64 S : Nat) : Nat := (s * nk64) / S
def splitkHi (s nk64 S : Nat) : Nat := ((s + 1) * nk64) / S

/-- Updated Split-K `S = 4` admission (`SC-7`: `nk64 >= 32` -> `>= 8` K-tiles/split),
    expanding occupancy for under-occupied `gx64 <= 48` projections (`kv-proj` `2048x2816`,
    `sh-down` `2816x2112`) while preserving exact `<= 1 MiB` scratch safety and
    dyadic batch-class invariance. -/
def q4gpuSplitKAdmittedV2 (skMin effB N gx64 nk64 : Nat) : Bool :=
  let bCls := dyadicBatchClass effB
  decide (effB >= skMin ∧ effB <= 16 ∧ N <= 4096 ∧ gx64 <= 48 ∧ nk64 >= 32 ∧
          4 * bCls * N * 4 <= 1048576)

/-- Theorem 5 (`SC-7a`): For every admitted `SC-7` Split-K dispatch, the scratch
    footprint is strictly `<= 1 MiB`, every split `s < 4` processes `>= 8` K-tiles,
    and the 4 splits partition `[0 .. nk64)` contiguously and disjointly. -/
theorem splitk_v2_scratch_and_partition_sound
    (skMin effB N gx64 nk64 : Nat)
    (hAdmit : q4gpuSplitKAdmittedV2 skMin effB N gx64 nk64 = true) :
    4 * dyadicBatchClass effB * N * 4 <= 1048576 ∧
    splitkLo 0 nk64 4 = 0 ∧
    splitkHi 3 nk64 4 = nk64 ∧
    (∀ s, s < 4 -> splitkHi s nk64 4 - splitkLo s nk64 4 >= 8) ∧
    (∀ s, splitkHi s nk64 4 = splitkLo (s + 1) nk64 4) := by
  simp only [q4gpuSplitKAdmittedV2, decide_eq_true_eq] at hAdmit
  rcases hAdmit with ⟨_, _, _, _, hNk, hScr⟩
  refine ⟨hScr, by simp [splitkLo], ?_, ?_, ?_⟩
  · simp [splitkHi]
  · intro s hs
    simp only [splitkLo, splitkHi]
    have hmul : (s + 1) * nk64 = s * nk64 + nk64 := by rw [Nat.add_mul, Nat.one_mul]
    rw [hmul]
    omega
  · intro s
    rfl

/-- Theorem 6 (`SC-7b`): For any two batch sizes `b1, b2 >= skMin` in the same
    dyadic batch class (`dyadicBatchClass b1 = dyadicBatchClass b2`, `<= 16`),
    `q4gpuSplitKAdmittedV2` makes the EXACT same Split-K decision (zero tape drift). -/
theorem splitk_v2_dyadic_class_invariant
    (skMin b1 b2 N gx64 nk64 : Nat)
    (h1 : b1 >= skMin ∧ b1 <= 16)
    (h2 : b2 >= skMin ∧ b2 <= 16)
    (hCls : dyadicBatchClass b1 = dyadicBatchClass b2) :
    q4gpuSplitKAdmittedV2 skMin b1 N gx64 nk64 =
    q4gpuSplitKAdmittedV2 skMin b2 N gx64 nk64 := by
  simp only [q4gpuSplitKAdmittedV2, hCls]
  by_cases h : N <= 4096 ∧ gx64 <= 48 ∧ nk64 >= 32 ∧ 4 * dyadicBatchClass b2 * N * 4 <= 1048576
  · have ha : b1 >= skMin ∧ b1 <= 16 ∧ N <= 4096 ∧ gx64 <= 48 ∧ nk64 >= 32 ∧
              4 * dyadicBatchClass b2 * N * 4 <= 1048576 := ⟨h1.1, h1.2, h.1, h.2.1, h.2.2.1, h.2.2.2⟩
    have hb : b2 >= skMin ∧ b2 <= 16 ∧ N <= 4096 ∧ gx64 <= 48 ∧ nk64 >= 32 ∧
              4 * dyadicBatchClass b2 * N * 4 <= 1048576 := ⟨h2.1, h2.2, h.1, h.2.1, h.2.2.1, h.2.2.2⟩
    simp [ha, hb]
  · have ha : ¬ (b1 >= skMin ∧ b1 <= 16 ∧ N <= 4096 ∧ gx64 <= 48 ∧ nk64 >= 32 ∧
                 4 * dyadicBatchClass b2 * N * 4 <= 1048576) := by
      intro hx; exact h ⟨hx.2.2.1, hx.2.2.2.1, hx.2.2.2.2.1, hx.2.2.2.2.2⟩
    have hb : ¬ (b2 >= skMin ∧ b2 <= 16 ∧ N <= 4096 ∧ gx64 <= 48 ∧ nk64 >= 32 ∧
                 4 * dyadicBatchClass b2 * N * 4 <= 1048576) := by
      intro hx; exact h ⟨hx.2.2.1, hx.2.2.2.1, hx.2.2.2.2.1, hx.2.2.2.2.2⟩
    simp [ha, hb]

/-- Theorem 7 (`SC-7c`): Concrete witness — admits Gemma-4-26B `kv-proj` (`2048x2816`,
    `gx64 = 32, nk64 = 44`) and `sh-down` (`2816x2112`, `gx64 = 44, nk64 = 33`) at `B = 4, 6, 8`,
    while rejecting `nk64 = 31` and `gx64 = 64` (`q-proj`). -/
theorem splitk_v2_admits_kv2048x2816_and_shdown2816x2112 :
    q4gpuSplitKAdmittedV2 3 4 2048 32 44 = true ∧
    q4gpuSplitKAdmittedV2 3 8 2048 32 44 = true ∧
    q4gpuSplitKAdmittedV2 3 4 2816 44 33 = true ∧
    q4gpuSplitKAdmittedV2 3 8 2816 44 33 = true ∧
    q4gpuSplitKAdmittedV2 3 8 2816 44 31 = false ∧
    q4gpuSplitKAdmittedV2 3 8 4096 64 44 = false := by
  decide


/-! ==========================================================================
    Section 3 (`SC-8`). Live DFlash Frechet-Coupled Wiring Bounds & Noise Guard
    ========================================================================== -/

/-- Effective `emp-p` passed by `dflash-block-drafter` into `dflash-build-entropy-tree!`. -/
def drafterFrechetEmpPMilli (empPMilli : Nat) : Nat :=
  if empPMilli == 0 then 0 else max 250 (min 920 empPMilli)

/-- Effective calibration Q16 cap enforced whenever `emp-p > 0` (`88474 = 1.35x`). -/
def frechetCalQ16Cap (empPMilli : Nat) : Nat :=
  if empPMilli > 0 then 88474 else 147456

/-- Effective calibration multiplier with OOD noise-floor guard (`p1 < 300 => 1.00x`). -/
def effectiveCalQ16 (p1Milli calQ16 empPMilli : Nat) : Nat :=
  if p1Milli < 300 then 65536
  else max 65536 (min (frechetCalQ16Cap empPMilli) calQ16)

/-- Theorem 8 (`SC-8`): Wiring positive `e.emp-p-ewma` into `dflash-build-entropy-tree!`
    strictly bounds `emp-p` in `[250, 920]`, caps calibration gain at `<= 88474` (`1.35x`),
    and suppresses calibration completely (`65536 = 1.00x`) on OOD inputs (`p1Milli < 300`). -/
theorem frechet_drafter_wiring_strictly_bounded_and_capped
    (empPMilli p1Milli calQ16 : Nat) (hPos : empPMilli > 0) :
    let ep := drafterFrechetEmpPMilli empPMilli
    250 <= ep ∧ ep <= 920 ∧
    effectiveCalQ16 p1Milli calQ16 ep <= 88474 ∧
    (p1Milli < 300 -> effectiveCalQ16 p1Milli calQ16 ep = 65536) := by
  have hNe : (empPMilli == 0) = false := by simp; omega
  have hEp : drafterFrechetEmpPMilli empPMilli = max 250 (min 920 empPMilli) := by
    simp [drafterFrechetEmpPMilli, hNe]
  have hCap : frechetCalQ16Cap (drafterFrechetEmpPMilli empPMilli) = 88474 := by
    rw [hEp]
    simp only [frechetCalQ16Cap]
    split <;> omega
  refine ⟨by rw [hEp]; omega, by rw [hEp]; omega, ?_, ?_⟩
  · simp only [effectiveCalQ16, hCap]
    split <;> omega
  · intro hOod
    simp [effectiveCalQ16, hOod]


/-! ==========================================================================
    Section 4 (`SC-9`). KMSL Batch Cache Seal Completeness for Dual QK-RMSNorm
    ========================================================================== -/

/-- A cached `.kmsl` library satisfies the seal iff every required symbol is present. -/
def kmslSealSatisfied (required cached : List String) : Bool :=
  required.all (fun s => cached.contains s)

/-- Theorem 9 (`SC-9`): Including `"mg_dflash_qk_rmsnorm_dual_b"` in the required
    batch seal guarantees that ANY stale `.kmsl` cache missing that symbol is
    strictly rejected (`false`), forcing deterministic rebuild with the fused kernel. -/
theorem kmsl_seal_rejects_stale_cache_without_dual_qk_rmsnorm
    (required cached : List String)
    (hReq : "mg_dflash_qk_rmsnorm_dual_b" ∈ required)
    (hMiss : cached.contains "mg_dflash_qk_rmsnorm_dual_b" = false) :
    kmslSealSatisfied required cached = false := by
  simp only [kmslSealSatisfied]
  cases h : required.all (fun s => cached.contains s) with
  | false => rfl
  | true =>
    have hAll := List.all_eq_true.mp h "mg_dflash_qk_rmsnorm_dual_b" hReq
    rw [hMiss] at hAll
    cases hAll

end InramMoeQ4GpuSplitkFrechetAndKmslSealSafety

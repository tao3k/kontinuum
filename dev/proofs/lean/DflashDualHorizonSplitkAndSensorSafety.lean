/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal Mechanical Proofs for RFC-0007 (`SC-1..SC-5`):
  1. `SC-1a`: Dual-Horizon Zero-Stall Warm-Prime Closure (`dflashWarmPrimeBlockSizes`)
     - Every primed horizon `b` satisfies `1 <= b <= max 1 maxBd` (ZERO buffer overrun).
     - Whenever `maxBd >= 16`, BOTH `8` and `16` are primed before Wave 0 (eliminating
       mid-turn `Bd 8 <-> 16` cold Metal PSO/tape freeze).
  2. `SC-1b`: Deterministic Split-K `Q4_0_GPU` Linear MMA (`dflashSplitkLinearSplits`)
     - Split count `S in {1, 2, 4}` strictly enforces `S * g * N * 4 <= skBufBytes`
       (`<= 1 MiB` SLC scratch conservation, ZERO out-of-bounds partial write).
     - Disjoint, contiguous, non-empty K-tile partition `[s*nk64/S .. (s+1)*nk64/S)`
       covering `[0 .. nk64)` exactly once.
     - Verified concrete witnesses for `Gemma-4-26B + DFlash` (`w-fc`, `w-o`, `w-down`,
       `w-kv` -> `S = 4`; wide `w-qkv` and prefill `g = 64` -> `S = 1`).
  3. `SC-4`: Fused Dual QK-RMSNorm (`dflashDualQkNormOffset`)
     - Exact bit-for-bit offset equivalence with separate Q-norm and K-norm dispatches
       and pairwise-disjoint slot access (ZERO race hazard).
  4. `SC-2`: Dual-Sensor Monotonic Silicon Entropy Freshness (`dualSensorPoll`)
     - Strictly advances active nonce on fresh waves and NEVER replays stale waves.
-/

namespace Kontinuum.DflashDualHorizonSplitkAndSensorSafety

-- ============================================================================
-- Section 1 (`SC-1a`): Dual-Horizon Zero-Stall Warm-Prime Closure
-- ============================================================================

def dflashWarmPrimeBlockSizes (curBd maxBd : Nat) : List Nat :=
  let hi := max 1 maxBd
  let c  := max 1 (min curBd hi)
  if hi >= 16 then
    if c == 8 || c == 16 then [8, 16] else [c, 8, 16]
  else if hi >= 8 then
    if c < 8 then [c, 8] else [8]
  else
    [c]

theorem warm_prime_all_within_allocated_cap (curBd maxBd b : Nat)
    (hb : b ∈ dflashWarmPrimeBlockSizes curBd maxBd) :
    1 <= b ∧ b <= max 1 maxBd := by
  unfold dflashWarmPrimeBlockSizes at hb
  dsimp only at hb
  split at hb
  · split at hb <;> simp only [List.mem_cons, List.not_mem_nil, or_false] at hb <;> omega
  · split at hb
    · split at hb <;> simp only [List.mem_cons, List.not_mem_nil, or_false] at hb <;> omega
    · simp only [List.mem_cons, List.not_mem_nil, or_false] at hb
      omega

theorem warm_prime_covers_8_and_16_when_max16 (curBd maxBd : Nat) (h16 : maxBd >= 16) :
    8 ∈ dflashWarmPrimeBlockSizes curBd maxBd ∧ 16 ∈ dflashWarmPrimeBlockSizes curBd maxBd := by
  unfold dflashWarmPrimeBlockSizes
  dsimp only
  have hhi : max 1 maxBd >= 16 := by omega
  simp [hhi]
  split <;> simp

theorem warm_prime_never_exceeds_8_when_max8 (curBd b : Nat)
    (hb : b ∈ dflashWarmPrimeBlockSizes curBd 8) :
    1 <= b ∧ b <= 8 := by
  have h := warm_prime_all_within_allocated_cap curBd 8 b hb
  omega

-- ============================================================================
-- Section 2 (`SC-1b`): Deterministic Split-K `Q4_0_GPU` Linear MMA & Partition
-- ============================================================================

def cdiv64 (n : Nat) : Nat := (n + 63) / 64

def dflashSplitkLinearSplits
    (pk hasSkPsos : Bool) (skBufBytes N K g : Nat) : Nat :=
  if pk && hasSkPsos && 1 <= g && g <= 16 && N > 0 && K > 0 &&
     K % 64 == 0 && cdiv64 N <= 48 && K / 64 >= 44 then
    let baseBytes := g * (N * 4)
    if 4 * baseBytes <= skBufBytes then 4
    else if 2 * baseBytes <= skBufBytes then 2
    else 1
  else
    1

theorem splitk_splits_in_1_2_4 (pk hasSkPsos : Bool) (skBufBytes N K g : Nat) :
    let S := dflashSplitkLinearSplits pk hasSkPsos skBufBytes N K g
    S = 1 ∨ S = 2 ∨ S = 4 := by
  unfold dflashSplitkLinearSplits
  dsimp only
  split
  · split
    · exact Or.inr (Or.inr rfl)
    · split
      · exact Or.inr (Or.inl rfl)
      · exact Or.inl rfl
  · exact Or.inl rfl

theorem splitk_scratch_conservation (pk hasSkPsos : Bool) (skBufBytes N K g : Nat)
    (hgt : dflashSplitkLinearSplits pk hasSkPsos skBufBytes N K g > 1) :
    dflashSplitkLinearSplits pk hasSkPsos skBufBytes N K g * g * N * 4 <= skBufBytes ∧
    1 <= g ∧ g <= 16 ∧ K % 64 = 0 ∧ K / 64 >= 44 := by
  unfold dflashSplitkLinearSplits at hgt ⊢
  dsimp only at hgt ⊢
  split
  · rename_i hcond
    simp only [hcond, ↓reduceIte] at hgt
    have hcond' := hcond
    simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hcond'
    rcases hcond' with ⟨⟨⟨⟨⟨⟨⟨⟨_, _⟩, hg1⟩, hg16⟩, _⟩, _⟩, hk64⟩, _⟩, hnk44⟩
    split
    · rename_i h4
      have heq : 4 * g * N * 4 = 4 * (g * (N * 4)) := by
        rw [Nat.mul_assoc, Nat.mul_assoc]
      exact ⟨heq ▸ h4, hg1, hg16, hk64, hnk44⟩
    · rename_i h4
      simp only [h4, ↓reduceIte] at hgt
      split
      · rename_i h2
        have heq : 2 * g * N * 4 = 2 * (g * (N * 4)) := by
          rw [Nat.mul_assoc, Nat.mul_assoc]
        exact ⟨heq ▸ h2, hg1, hg16, hk64, hnk44⟩
      · rename_i h2
        simp only [h2, ↓reduceIte] at hgt
        omega
  · rename_i hcond
    simp [hcond] at hgt

def splitkLo (s nk64 S : Nat) : Nat := (s * nk64) / S
def splitkHi (s nk64 S : Nat) : Nat := ((s + 1) * nk64) / S

theorem splitk_partition_nonempty_contiguous_and_exact (nk64 S : Nat)
    (hS : S >= 2) (hK : nk64 >= S) :
    splitkLo 0 nk64 S = 0 ∧
    splitkHi (S - 1) nk64 S = nk64 ∧
    (∀ s, s < S -> splitkLo s nk64 S < splitkHi s nk64 S) ∧
    (∀ s, splitkHi s nk64 S = splitkLo (s + 1) nk64 S) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · simp [splitkLo]
  · unfold splitkHi
    have h1 : S - 1 + 1 = S := by omega
    rw [h1]
    exact Nat.mul_div_cancel_left nk64 (by omega)
  · intro s _
    unfold splitkLo splitkHi
    have hstep : (s + 1) * nk64 = s * nk64 + nk64 := by
      rw [Nat.add_mul, Nat.one_mul]
    rw [hstep]
    have hle : s * nk64 + S <= s * nk64 + nk64 := Nat.add_le_add_left hK _
    have hdiv1 : (s * nk64 + S) / S = s * nk64 / S + 1 := Nat.add_div_right (s * nk64) (by omega)
    have hdiv2 : (s * nk64 + S) / S <= (s * nk64 + nk64) / S := Nat.div_le_div_right hle
    omega
  · intro s
    rfl

-- Concrete Gemma-4-26B + DFlash witnesses (1 MiB = 1048576 B SLC scratch):
theorem gemma26b_dflash_splitk_witnesses :
    dflashSplitkLinearSplits true true 1048576 2816 16896 1  = 4 ∧
    dflashSplitkLinearSplits true true 1048576 2816 16896 16 = 4 ∧
    dflashSplitkLinearSplits true true 1048576 2816 4096  8  = 4 ∧
    dflashSplitkLinearSplits true true 1048576 2816 5632  16 = 4 ∧
    dflashSplitkLinearSplits true true 1048576 2048 2816  4  = 4 ∧
    dflashSplitkLinearSplits true true 1048576 6144 2816  8  = 1 ∧
    dflashSplitkLinearSplits true true 1048576 2816 16896 64 = 1 := by
  decide

-- ============================================================================
-- Section 3 (`SC-4`): Fused Dual QK-RMSNorm Offset Identity & Disjointness
-- ============================================================================

def dflashDualQkNormBase (r h rowStride hd : Nat) : Nat :=
  r * rowStride + h * hd

theorem dual_qknorm_q_offset_exact (r h rowStride hd : Nat) :
    dflashDualQkNormBase r h rowStride hd = r * rowStride + (0 + h * hd) := by
  unfold dflashDualQkNormBase
  omega

theorem dual_qknorm_k_offset_exact (r nq k rowStride hd : Nat) :
    dflashDualQkNormBase r (nq + k) rowStride hd =
    r * rowStride + (nq * hd + k * hd) := by
  unfold dflashDualQkNormBase
  rw [Nat.add_mul]

theorem dual_qknorm_slots_disjoint
    (r1 h1 t1 r2 h2 t2 nq nkv rowStride hd : Nat)
    (hh1 : h1 < nq + nkv) (hh2 : h2 < nq + nkv)
    (ht1 : t1 < hd) (ht2 : t2 < hd)
    (hstr : (nq + nkv) * hd <= rowStride)
    (heq : dflashDualQkNormBase r1 h1 rowStride hd + t1 =
           dflashDualQkNormBase r2 h2 rowStride hd + t2) :
    r1 = r2 ∧ h1 = h2 ∧ t1 = t2 := by
  unfold dflashDualQkNormBase at heq
  have h1_lt : h1 * hd + t1 < rowStride := by
    have hmul : (h1 + 1) * hd <= (nq + nkv) * hd := Nat.mul_le_mul_right hd (by omega)
    rw [Nat.add_mul, Nat.one_mul] at hmul
    omega
  have h2_lt : h2 * hd + t2 < rowStride := by
    have hmul : (h2 + 1) * hd <= (nq + nkv) * hd := Nat.mul_le_mul_right hd (by omega)
    rw [Nat.add_mul, Nat.one_mul] at hmul
    omega
  have hr : r1 = r2 := by
    rcases Nat.lt_trichotomy r1 r2 with hlt | heqr | hgt
    · have hle : (r1 + 1) * rowStride <= r2 * rowStride := Nat.mul_le_mul_right rowStride (by omega)
      rw [Nat.add_mul, Nat.one_mul] at hle
      omega
    · exact heqr
    · have hle : (r2 + 1) * rowStride <= r1 * rowStride := Nat.mul_le_mul_right rowStride (by omega)
      rw [Nat.add_mul, Nat.one_mul] at hle
      omega
  subst hr
  have hht : h1 * hd + t1 = h2 * hd + t2 := by omega
  have hh : h1 = h2 := by
    rcases Nat.lt_trichotomy h1 h2 with hlt | heqh | hgt
    · have hle : (h1 + 1) * hd <= h2 * hd := Nat.mul_le_mul_right hd (by omega)
      rw [Nat.add_mul, Nat.one_mul] at hle
      omega
    · exact heqh
    · have hle : (h2 + 1) * hd <= h1 * hd := Nat.mul_le_mul_right hd (by omega)
      rw [Nat.add_mul, Nat.one_mul] at hle
      omega
  subst hh
  exact ⟨rfl, rfl, by omega⟩

-- ============================================================================
-- Section 4 (`SC-2`): Dual-Sensor Monotonic Silicon Entropy Freshness
-- ============================================================================

structure DualSensorState where
  lastGpuWaves    : Nat
  lastPrunerNonce : Nat
  deriving DecidableEq, Repr

def dualSensorPoll (st : DualSensorState) (gpuWaves prunerNonce : Nat) :
    Bool × DualSensorState :=
  if gpuWaves > st.lastGpuWaves then
    (true, { st with lastGpuWaves := gpuWaves })
  else if prunerNonce > st.lastPrunerNonce then
    (true, { st with lastPrunerNonce := prunerNonce })
  else
    (false, st)

theorem dual_sensor_stale_never_replays (st : DualSensorState) (gw pn : Nat)
    (hgw : gw <= st.lastGpuWaves) (hpn : pn <= st.lastPrunerNonce) :
    dualSensorPoll st gw pn = (false, st) := by
  unfold dualSensorPoll
  have h1 : ¬ (gw > st.lastGpuWaves) := by omega
  have h2 : ¬ (pn > st.lastPrunerNonce) := by omega
  simp [h1, h2]

theorem dual_sensor_fresh_strictly_monotone (st : DualSensorState) (gw pn : Nat) :
    let res := dualSensorPoll st gw pn
    res.2.lastGpuWaves >= st.lastGpuWaves ∧
    res.2.lastPrunerNonce >= st.lastPrunerNonce ∧
    (res.1 = true ->
      res.2.lastGpuWaves > st.lastGpuWaves ∨
      res.2.lastPrunerNonce > st.lastPrunerNonce) := by
  unfold dualSensorPoll
  dsimp only
  split
  · rename_i h1
    dsimp only
    refine ⟨by omega, by omega, fun _ => Or.inl h1⟩
  · split
    · rename_i h2
      dsimp only
      refine ⟨by omega, by omega, fun _ => Or.inr h2⟩
    · dsimp only
      refine ⟨by omega, by omega, fun h => by cases h⟩

end Kontinuum.DflashDualHorizonSplitkAndSensorSafety

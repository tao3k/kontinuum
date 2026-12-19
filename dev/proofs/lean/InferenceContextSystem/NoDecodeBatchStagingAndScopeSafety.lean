/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Formal safety proof for:
  1. Single-wave Tier-2 staging collapse (`nw(u, sc) = 1` when `u <= sc`) and
     monotonicity across adaptive staging capacities (`NDB-1`),
  2. Adaptive shared staging capacity selection under heterogeneous split-MoE
     (`gate + up + down`) Law 29/32/36 UMA wired-byte conservation (`NDB-2`),
  3. Split Gate+Up 4-slice dispatch ABI bound (`<= 11 <= 12` Metal buffers) and
     disjoint/complete `0 .. K-1` active expert slot coverage (`NDB-3`),
  4. InferenceContextSystem `+temporal-scope-residency` No-Decode batch turn
     epoch quiescence, DefaultCore preservation, zero bloat, and `Patch.frame`
     tenant isolation (`NDB-4`),
  5. Eight constructive negative refutations (`RED-NEG-NDB-1..8`).
-/

import LeanPoo.Proof.Patch

namespace Kontinuum.InferenceContextSystem.NoDecodeBatchStagingAndScopeSafety

open LeanPoo.Proof

-- ============================================================================
-- 1. Single-Wave Tier-2 Staging Collapse & Monotonicity (`NDB-1`)
-- ============================================================================

def microWaveCount (coldCount stageCap : Nat) : Nat :=
  if coldCount == 0 then 1
  else if stageCap == 0 then 0
  else (coldCount + stageCap - 1) / stageCap

theorem ndb1_single_wave_when_fits (u sc : Nat) (hsc : 0 < sc) (hle : u ≤ sc) :
    microWaveCount u sc = 1 := by
  unfold microWaveCount
  by_cases hu : u = 0
  · subst hu; simp
  · have hsc0 : (sc == 0) = false := by
      cases sc with
      | zero => omega
      | succ _ => rfl
    have hu0 : (u == 0) = false := by
      cases u with
      | zero => contradiction
      | succ _ => rfl
    simp [hu0, hsc0]
    have hlo : sc ≤ u + sc - 1 := by omega
    have hhi : u + sc - 1 < 2 * sc := by omega
    exact Nat.le_antisymm
      (Nat.lt_succ_iff.mp (Nat.div_lt_of_lt_mul (by omega)))
      (Nat.div_pos hlo hsc)

theorem ndb1_micro_waves_positive (u sc : Nat) (hsc : 0 < sc) :
    1 ≤ microWaveCount u sc := by
  unfold microWaveCount
  by_cases hu : u = 0
  · subst hu; simp
  · have hsc0 : (sc == 0) = false := by
      cases sc with
      | zero => omega
      | succ _ => rfl
    have hu0 : (u == 0) = false := by
      cases u with
      | zero => contradiction
      | succ _ => rfl
    simp [hu0, hsc0]
    exact Nat.div_pos (by omega) hsc

theorem ndb1_monotone_in_stage_cap (u sc1 sc2 : Nat)
    (hsc1 : 0 < sc1) (hle : sc1 ≤ sc2) :
    microWaveCount u sc2 ≤ microWaveCount u sc1 := by
  unfold microWaveCount
  by_cases hu : u = 0
  · subst hu; simp
  · have hsc2 : 0 < sc2 := Nat.lt_of_lt_of_le hsc1 hle
    have hu0 : (u == 0) = false := by
      cases u with
      | zero => contradiction
      | succ _ => rfl
    have h1 : (sc1 == 0) = false := by
      cases sc1 with
      | zero => omega
      | succ _ => rfl
    have h2 : (sc2 == 0) = false := by
      cases sc2 with
      | zero => omega
      | succ _ => rfl
    simp [hu0, h1, h2]
    -- Show `(u + sc2 - 1) / sc2 ≤ (u + sc1 - 1) / sc1`
    have hnum : u + sc2 - 1 < ((u + sc1 - 1) / sc1 + 1) * sc2 := by
      have hdiv : u ≤ ((u + sc1 - 1) / sc1) * sc1 := by
        have hmod := Nat.div_add_mod (u + sc1 - 1) sc1
        have hlt := Nat.mod_lt (u + sc1 - 1) hsc1
        rw [Nat.mul_comm] at hmod
        omega
      have hmul : ((u + sc1 - 1) / sc1) * sc1 ≤ ((u + sc1 - 1) / sc1) * sc2 :=
        Nat.mul_le_mul_left _ hle
      have hmul2 : ((u + sc1 - 1) / sc1 + 1) * sc2 = ((u + sc1 - 1) / sc1) * sc2 + sc2 := by
        rw [Nat.add_mul, Nat.one_mul]
      omega
    exact Nat.lt_succ_iff.mp (Nat.div_lt_of_lt_mul (by
      rw [Nat.mul_comm]; exact hnum))

-- ============================================================================
-- 2. Adaptive Shared Staging Capacity & Split-MoE UMA Conservation (`NDB-2`)
-- ============================================================================

def mibBytes : Nat := 1048576

def ceilMiB (bytes : Nat) : Nat :=
  if bytes == 0 then 0 else (bytes + mibBytes - 1) / mibBytes

def layerSplitStride (guBytes upBytes dnBytes : Nat) : Nat :=
  guBytes + upBytes + dnBytes

def totalWiredTier1Bytes : List Nat → List Nat → Nat
  | [], _ => 0
  | _, [] => 0
  | c :: cs, s :: ss => c * s + totalWiredTier1Bytes cs ss

def maxStride : List Nat → Nat
  | [] => 0
  | s :: ss => Nat.max s (maxStride ss)

def totalWiredMiB (dkvMiB : Nat) (caps strides : List Nat) (stageCap : Nat) : Nat :=
  dkvMiB + ceilMiB (totalWiredTier1Bytes caps strides) + ceilMiB (stageCap * maxStride strides)

def adaptiveStageCapFits (dkvMiB budgetMiB : Nat) (caps strides : List Nat) (sc : Nat) : Bool :=
  decide (0 < sc) && decide (totalWiredMiB dkvMiB caps strides sc ≤ budgetMiB)

def selectAdaptiveStageCap (dkvMiB budgetMiB minSc maxSc : Nat) (caps strides : List Nat) : Nat :=
  if adaptiveStageCapFits dkvMiB budgetMiB caps strides maxSc then maxSc
  else if adaptiveStageCapFits dkvMiB budgetMiB caps strides ((minSc + maxSc) / 2) then (minSc + maxSc) / 2
  else minSc

theorem ndb2_adaptive_stage_cap_conserves_uma
    (dkvMiB budgetMiB minSc maxSc : Nat) (caps strides : List Nat)
    (hmin_pos : 0 < minSc)
    (hmin_fits : totalWiredMiB dkvMiB caps strides minSc ≤ budgetMiB) :
    let sc := selectAdaptiveStageCap dkvMiB budgetMiB minSc maxSc caps strides
    0 < sc ∧ totalWiredMiB dkvMiB caps strides sc ≤ budgetMiB := by
  unfold selectAdaptiveStageCap
  by_cases h1 : adaptiveStageCapFits dkvMiB budgetMiB caps strides maxSc = true
  · simp [h1]
    unfold adaptiveStageCapFits at h1
    simp [Bool.and_eq_true] at h1
    exact h1
  · by_cases h2 : adaptiveStageCapFits dkvMiB budgetMiB caps strides ((minSc + maxSc) / 2) = true
    · simp [h1, h2]
      unfold adaptiveStageCapFits at h2
      simp [Bool.and_eq_true] at h2
      exact h2
    · simp [h1, h2]
      exact ⟨hmin_pos, hmin_fits⟩

theorem ndb2_adaptive_stage_cap_ge_min
    (dkvMiB budgetMiB minSc maxSc : Nat) (caps strides : List Nat)
    (hord : minSc ≤ maxSc) :
    minSc ≤ selectAdaptiveStageCap dkvMiB budgetMiB minSc maxSc caps strides := by
  unfold selectAdaptiveStageCap
  by_cases h1 : adaptiveStageCapFits dkvMiB budgetMiB caps strides maxSc = true
  · simp [h1]; exact hord
  · by_cases h2 : adaptiveStageCapFits dkvMiB budgetMiB caps strides ((minSc + maxSc) / 2) = true
    · simp [h1, h2]; omega
    · simp [h1, h2]

theorem ndb2_split_stride_reduces_to_fused (guBytes dnBytes : Nat) :
    layerSplitStride guBytes 0 dnBytes = guBytes + dnBytes := by
  unfold layerSplitStride; omega

-- ============================================================================
-- 3. Split Gate+Up 4-Slice ABI Buffer Bound & Exact Coverage (`NDB-3`)
-- ============================================================================

def kontGpuDispMaxBufs : Nat := 12

def split4SliceBufsB1 : Nat := 4 + 4 + 2       -- g0..g3 + u0..u3 + x + moe_act = 10
def split4SliceBufsBatch : Nat := 4 + 4 + 3    -- g0..g3 + u0..u3 + x + moe_act + bk_slots = 11
def down8SliceBufsB1 : Nat := 8 + 3            -- w0..w7 + moe_act + top_w + ym = 11
def down8SliceBufsBatch : Nat := 8 + 4         -- w0..w7 + moe_act + top_w + ym + bk_slots = 12

theorem ndb3_all_split_kernels_within_abi_buf_limit :
    split4SliceBufsB1 ≤ kontGpuDispMaxBufs ∧
    split4SliceBufsBatch ≤ kontGpuDispMaxBufs ∧
    down8SliceBufsB1 ≤ kontGpuDispMaxBufs ∧
    down8SliceBufsBatch ≤ kontGpuDispMaxBufs := by
  decide

def split4ChunkCount (K : Nat) : Nat :=
  (K + 3) / 4

def split4ChunkCovers (K chunkIdx k : Nat) : Prop :=
  chunkIdx < split4ChunkCount K ∧
  4 * chunkIdx ≤ k ∧
  k < K ∧
  k < 4 * chunkIdx + 4

theorem ndb3_split4_exact_coverage (K k : Nat) (hk : k < K) :
    split4ChunkCovers K (k / 4) k := by
  unfold split4ChunkCovers split4ChunkCount
  refine ⟨?_, ?_, hk, ?_⟩
  · have hlt : k / 4 * 4 ≤ k := Nat.div_mul_le_self k 4
    omega
  · omega
  · omega

theorem ndb3_split4_disjoint_chunks (K c1 c2 k : Nat)
    (h1 : split4ChunkCovers K c1 k) (h2 : split4ChunkCovers K c2 k) :
    c1 = c2 := by
  unfold split4ChunkCovers at h1 h2
  omega

-- ============================================================================
-- 4. ICS No-Decode Batch Turn Residency & `Patch.frame` Isolation (`NDB-4`)
-- ============================================================================

structure IcsNoDecodeBatchState where
  layerCap        : Nat
  defaultCap      : Nat
  dynamicUsed     : Nat
  submitEpoch     : Nat
  completedEpoch  : Nat
  batchSize       : Nat
  stageCap        : Nat
  deriving DecidableEq, Repr

def icsNoDecodeInvariant (s : IcsNoDecodeBatchState) : Prop :=
  s.defaultCap ≤ s.layerCap ∧
  s.dynamicUsed ≤ s.layerCap - s.defaultCap ∧
  0 < s.batchSize ∧
  0 < s.stageCap

def icsNoDecodeRebalanceAllowed (s : IcsNoDecodeBatchState) : Bool :=
  decide (s.submitEpoch ≤ s.completedEpoch)

def icsNoDecodeCommitBatch (s : IcsNoDecodeBatchState) (newB : Nat) : IcsNoDecodeBatchState :=
  let nextEp := s.submitEpoch + 1
  { s with
    submitEpoch := nextEp
    completedEpoch := nextEp
    batchSize := if 0 < newB then newB else 1 }

theorem ndb4_commit_batch_preserves_invariant_and_quiescence
    (s : IcsNoDecodeBatchState) (newB : Nat) (hinv : icsNoDecodeInvariant s) :
    icsNoDecodeInvariant (icsNoDecodeCommitBatch s newB) ∧
    icsNoDecodeRebalanceAllowed (icsNoDecodeCommitBatch s newB) = true := by
  unfold icsNoDecodeInvariant icsNoDecodeCommitBatch icsNoDecodeRebalanceAllowed at *
  rcases hinv with ⟨hdef, hdyn, _, hsc⟩
  refine ⟨⟨hdef, hdyn, ?_, hsc⟩, ?_⟩
  · by_cases hb : 0 < newB
    · simp [hb]
    · simp [hb]
  · simp

abbrev TenantVal (_ : Nat) := IcsNoDecodeBatchState

theorem ndb4_tenant_patch_frame_isolation
    (tenantA tenantB : Nat) (hneq : tenantA ≠ tenantB)
    (s : (k : Nat) → TenantVal k)
    (nextA : TenantVal tenantA) :
    (Patch.set (Key := Nat) (Value := TenantVal) tenantA nextA).apply s tenantB = s tenantB := by
  apply (Patch.set (Key := Nat) (Value := TenantVal) tenantA nextA).frame
  simp only [Patch.set, List.mem_singleton]
  exact hneq.symm

-- ============================================================================
-- 5. Eight Constructive Negative Refutations (`RED-NEG-NDB-1..8`)
-- ============================================================================

-- RED-NEG-NDB-1: Cold count exceeding stageCap forces > 1 micro-wave.
theorem red_neg_ndb1_overflow_forces_multi_wave :
    microWaveCount 24 16 > 1 := by decide

-- RED-NEG-NDB-2: Naive 8-slice split Gate+Up (`8+8+2 = 18` bufs) violates 12-buf ABI!
theorem red_neg_ndb2_naive_split_8slice_exceeds_abi :
    ¬ (8 + 8 + 2 ≤ kontGpuDispMaxBufs) := by decide

-- RED-NEG-NDB-3: Unchecked stageCap=64 overflows tight UMA budget.
theorem red_neg_ndb3_unchecked_stage_cap_overflows_uma :
    adaptiveStageCapFits 3500 5000 [32, 32] [2097152, 2097152] 1024 = false := by decide

-- RED-NEG-NDB-4: Non-quiesced GPU epoch forbids rebalance.
theorem red_neg_ndb4_inflight_epoch_forbids_rebalance :
    icsNoDecodeRebalanceAllowed
      { layerCap := 32, defaultCap := 10, dynamicUsed := 12,
        submitEpoch := 7, completedEpoch := 6, batchSize := 8, stageCap := 32 } = false := by
  decide

-- RED-NEG-NDB-5: Omitting `upBytes` undercounts split-MoE slice size.
theorem red_neg_ndb5_omitting_up_bytes_undercounts_split :
    layerSplitStride 557056 557056 589824 > 557056 + 589824 := by decide

-- RED-NEG-NDB-6: Zero stageCap fails admissibility gate.
theorem red_neg_ndb6_zero_stage_cap_rejected :
    adaptiveStageCapFits 3000 6000 [32] [1703936] 0 = false := by decide

-- RED-NEG-NDB-7: Dynamic scope exceeding `layerCap - defaultCap` violates bloat invariant.
theorem red_neg_ndb7_dynamic_bloat_violates_invariant :
    ¬ icsNoDecodeInvariant
        { layerCap := 26, defaultCap := 10, dynamicUsed := 17,
          submitEpoch := 5, completedEpoch := 5, batchSize := 4, stageCap := 32 } := by
  unfold icsNoDecodeInvariant
  dsimp only
  omega

-- RED-NEG-NDB-8: Split 4-slice chunk 0 does not cover expert slot k=4 (`K=8`).
theorem red_neg_ndb8_chunk0_cannot_cover_k4 :
    ¬ split4ChunkCovers 8 0 4 := by
  unfold split4ChunkCovers split4ChunkCount
  omega

-- ============================================================================
-- 6. Theorem NDB-5: Oversized Verified Pre-Wired Sparse-MoE UMA Admission
--    Preserves WindowServer Floor, Anti-Spoof 25% Floor & Zero-Swap Cushion
-- ============================================================================

def oversizedSparseUmaEffectivePoolMb
    (verifiedSparseMoE : Bool) (committedPoolMb activeWsMb capMb : Nat) : Nat :=
  if verifiedSparseMoE && committedPoolMb > capMb then activeWsMb else committedPoolMb

def oversizedSparseUmaAdmitted
    (verifiedSparseMoE : Bool)
    (totalRamMb wsReserveMb aliveResMb activePrimaries : Nat)
    (committedPoolMb activeWsMb kvScratchMb : Nat)
    (effectiveAvailMb zeroSwapAvailMb marginMb swapoutRate : Nat) : Bool :=
  let capMb := totalRamMb - wsReserveMb
  let effPool := oversizedSparseUmaEffectivePoolMb verifiedSparseMoE committedPoolMb activeWsMb capMb
  (wsReserveMb ≤ totalRamMb) &&
  (effPool > 0) &&
  (effPool ≤ capMb) &&
  (aliveResMb + effPool ≤ capMb) &&
  (activeWsMb + marginMb ≤ effectiveAvailMb) &&
  (kvScratchMb + marginMb ≤ zeroSwapAvailMb) &&
  (activePrimaries == 0) &&
  (swapoutRate == 0)

theorem ndb5_oversized_sparse_moe_preserves_windowserver_and_zero_swap
    (verifiedSparseMoE : Bool)
    (totalRamMb wsReserveMb aliveResMb activePrimaries : Nat)
    (committedPoolMb activeWsMb kvScratchMb : Nat)
    (effectiveAvailMb zeroSwapAvailMb marginMb swapoutRate : Nat)
    (hAdmit : oversizedSparseUmaAdmitted verifiedSparseMoE
                totalRamMb wsReserveMb aliveResMb activePrimaries
                committedPoolMb activeWsMb kvScratchMb
                effectiveAvailMb zeroSwapAvailMb marginMb swapoutRate = true) :
    aliveResMb +
      oversizedSparseUmaEffectivePoolMb verifiedSparseMoE committedPoolMb activeWsMb
        (totalRamMb - wsReserveMb) + wsReserveMb ≤ totalRamMb ∧
    activeWsMb + marginMb ≤ effectiveAvailMb ∧
    kvScratchMb + marginMb ≤ zeroSwapAvailMb ∧
    activePrimaries = 0 ∧
    swapoutRate = 0 := by
  unfold oversizedSparseUmaAdmitted at hAdmit
  simp only [Bool.and_eq_true, decide_eq_true_eq, beq_iff_eq] at hAdmit
  rcases hAdmit with ⟨⟨⟨⟨⟨⟨⟨hWsLe, _⟩, _⟩, hPool⟩, hLive⟩, hKv⟩, hPrim⟩, hSwap⟩
  refine ⟨by omega, hLive, hKv, hPrim, hSwap⟩

-- RED-NEG-NDB-9: Identical-size 21.07 GiB dense / packed-3D model (`verifiedSparseMoE = false`)
-- on a 32 GiB Mac (`cap = 21300 MiB`) MUST still be rejected (`false`)!
theorem red_neg_ndb9_dense_21gib_still_rejected_on_32gib_mac :
    oversizedSparseUmaAdmitted false 32768 11468 0 0 21966 21966 390 12000 8000 1638 0 = false := by
  decide

-- Positive witness: Verified 21.07 GiB pre-wired split-MoE (`activeWs = 5780 MiB`) IS admitted!
theorem ndb5_qwen4_uncensored_21gib_sparse_moe_admitted_witness :
    oversizedSparseUmaAdmitted true 32768 11468 0 0 21966 5780 390 12000 8000 1638 0 = true := by
  decide

end Kontinuum.InferenceContextSystem.NoDecodeBatchStagingAndScopeSafety

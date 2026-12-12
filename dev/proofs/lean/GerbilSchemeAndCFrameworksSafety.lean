/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Formal Safety Proofs for Gerbil-Scheme and C Frameworks Separation:
   Stateless C Mechanism Framework <-> Gerbil-Scheme Dynamic Concurrency
   & Speculative Cascade Framework (`ADR-0089`).
   Zero external imports, `-DwarningAsError=true`, `0 sorryAx`. -/

namespace Kontinuum.GerbilSchemeAndCFrameworks

/-- Closed 4-role mask admission (`1..15`) and strict zero-policy law (`policyBits = 0`). -/
def roleAdmissible (roleMask policyBits : Nat) : Bool :=
  (roleMask ≥ 1) && (roleMask ≤ 15) && (policyBits == 0)

/-- 1. Valid C Substrate Framework roles satisfy closed mask and zero policy. -/
theorem thm1_c_substrate_zero_policy_and_closed_roles (roleMask : Nat)
    (hLo : roleMask ≥ 1) (hHi : roleMask ≤ 15) :
    roleAdmissible roleMask 0 = true := by
  unfold roleAdmissible
  simp [hLo, hHi]

/-- 2. Any C-side policy bit (> 0) or out-of-range role mask is rejected fail-closed. -/
theorem thm2_c_substrate_rejects_policy_or_unknown_role (roleMask policyBits : Nat)
    (hBad : roleMask = 0 ∨ roleMask ≥ 16 ∨ policyBits > 0) :
    roleAdmissible roleMask policyBits = false := by
  unfold roleAdmissible
  rcases hBad with h0 | h16 | hPol
  · subst h0; simp
  · have hNotLe : ¬(roleMask ≤ 15) := by omega
    simp [hNotLe]
  · have hNe : policyBits ≠ 0 := by omega
    simp [hNe]

/-- 3. Distinct fan-out workers own strictly disjoint per-worker scratch slabs. -/
theorem thm3_worker_slab_disjointness
    (slabStride w1 w2 off1 off2 : Nat)
    (hOff1 : off1 < slabStride) (hOff2 : off2 < slabStride)
    (hEq : w1 * slabStride + off1 = w2 * slabStride + off2) :
    w1 = w2 ∧ off1 = off2 := by
  have hS : slabStride > 0 := by omega
  have hDiv1 : (w1 * slabStride + off1) / slabStride = w1 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_div_left _ _ hS,
        Nat.div_eq_of_lt hOff1]; omega
  have hDiv2 : (w2 * slabStride + off2) / slabStride = w2 := by
    rw [Nat.add_comm, Nat.mul_comm, Nat.add_mul_div_left _ _ hS,
        Nat.div_eq_of_lt hOff2]; omega
  have hW : w1 = w2 := by rw [← hDiv1, hEq, hDiv2]
  subst hW
  exact ⟨rfl, by omega⟩

/-- 4. Per-worker scratch slab access stays strictly within total slab pool. -/
theorem thm4_worker_slab_bounds
    (maxWorkers slabStride w off : Nat)
    (hW : w < maxWorkers) (hOff : off < slabStride) :
    w * slabStride + off < maxWorkers * slabStride := by
  have h1 : (w + 1) * slabStride ≤ maxWorkers * slabStride :=
    Nat.mul_le_mul_right slabStride (by omega)
  rw [Nat.add_mul, Nat.one_mul] at h1
  omega

/-- 5. Distinct requests in an fan-out wave write strictly disjoint output slices. -/
theorem thm5_wave_output_slice_disjointness
    (stride r1 r2 i1 i2 : Nat)
    (hI1 : i1 < stride) (hI2 : i2 < stride)
    (hEq : r1 * stride + i1 = r2 * stride + i2) :
    r1 = r2 ∧ i1 = i2 := by
  exact thm3_worker_slab_disjointness stride r1 r2 i1 i2 hI1 hI2 hEq

/-- 6. Wave output indexing stays strictly within `R * stride`. -/
theorem thm6_wave_output_bounds (R stride r i : Nat) (hR : r < R) (hI : i < stride) :
    r * stride + i < R * stride := by
  exact thm4_worker_slab_bounds R stride r i hR hI

/-- 7. Cascade continuation chaining monotonically extends forced spans up to `maxW`. -/
def chainedWaveLen (flen cont maxW : Nat) : Nat :=
  min maxW (flen + cont)

theorem thm7_cascade_chaining_monotone_bounded (flen cont maxW : Nat) (hF : flen ≤ maxW) :
    flen ≤ chainedWaveLen flen cont maxW ∧ chainedWaveLen flen cont maxW ≤ maxW := by
  unfold chainedWaveLen
  omega

/-- 8. Adaptive fan-out worker selector stays positive and bounded by `min(R, maxWorkers)`. -/
def clampWorkers (nReqs desired maxWorkers : Nat) : Nat :=
  min (min (max 1 desired) nReqs) maxWorkers

theorem thm8_fanout_worker_count_bounded_positive
    (nReqs desired maxWorkers : Nat)
    (hR : nReqs ≥ 1) (hM : maxWorkers ≥ 1) :
    1 ≤ clampWorkers nReqs desired maxWorkers ∧
    clampWorkers nReqs desired maxWorkers ≤ nReqs ∧
    clampWorkers nReqs desired maxWorkers ≤ maxWorkers := by
  unfold clampWorkers
  omega

/-- 9. Chunk partitioning for Chase-Lev work-stealing covers `[0, R)` exactly. -/
theorem thm9_chunk_partition_exact_cover (R C : Nat) (hC : C ≥ 1) :
    C * (R / C) + R % C = R ∧ R % C < C := by
  exact ⟨Nat.div_add_mod R C, Nat.mod_lt R (by omega)⟩

/-- 10. Strict unidirectional framework layer ordering prevents circular C<->Scheme coupling:
        C_SUBSTRATE (0) < SUBSTRATE_BRIDGE (1) < SCHEME_DYNAMIC_FW (2) < SERVER (3). -/
inductive FrameworkLayer where
  | cSubstrate
  | substrateBridge
  | schemeDynamicFw
  | serverLayer

def layerRank : FrameworkLayer → Nat
  | .cSubstrate      => 0
  | .substrateBridge => 1
  | .schemeDynamicFw => 2
  | .serverLayer     => 3

def depAllowed (src dst : FrameworkLayer) : Bool :=
  layerRank src > layerRank dst

theorem thm10_strict_layer_acyclic_separation :
    depAllowed .serverLayer .schemeDynamicFw = true ∧
    depAllowed .schemeDynamicFw .substrateBridge = true ∧
    depAllowed .substrateBridge .cSubstrate = true ∧
    depAllowed .cSubstrate .schemeDynamicFw = false ∧
    depAllowed .schemeDynamicFw .serverLayer = false ∧
    depAllowed .substrateBridge .serverLayer = false := by
  decide

end Kontinuum.GerbilSchemeAndCFrameworks

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of the Batch-Aware Superstage Fusion Admission Gate
  (`superstage-fusion-batch-admissible?` in `std/decoding/core-laws.ss`).

  Admits serial row-per-threadgroup cross-op superstage fusion
  (`rmsnorm-merge`, `router-tri-norm`, `router-dual-norm`) strictly for narrow
  decode/verify waves (`1 <= B <= 4`) where launch-overhead reduction dominates,
  and rejects wide speculative/prefill waves (`B >= 5`) where decoupled kernels
  under concurrent DAG execution saturate all compute units.

  Zero proof holes, zero external dependencies (`Init` only).
-/

namespace SuperstageFusionBatchGateLaw

/-- Maximum batch width admitted for row-per-TG cross-op superstage fusion. -/
def maxSuperstageFusionBatch : Nat := 4

/-- Pure Tier-1 batch-width admissibility gate for cross-op superstage fusion. -/
def superstageFusionBatchAdmissible (B : Nat) : Bool :=
  decide (1 ≤ B ∧ B ≤ maxSuperstageFusionBatch)

/-- Number of dispatches saved when a pattern of `baseSaved` dispatches is
    evaluated at batch width `B`. -/
def effectiveDispatchesSaved (B baseSaved : Nat) : Nat :=
  if superstageFusionBatchAdmissible B then baseSaved else 0

theorem superstage_batch_admissible_iff (B : Nat) :
    superstageFusionBatchAdmissible B = true ↔ 1 ≤ B ∧ B ≤ 4 := by
  unfold superstageFusionBatchAdmissible maxSuperstageFusionBatch
  simp

theorem superstage_batch_zero_fails_closed :
    superstageFusionBatchAdmissible 0 = false := by
  native_decide

theorem superstage_batch_narrow_waves_admitted :
    superstageFusionBatchAdmissible 1 = true ∧
    superstageFusionBatchAdmissible 2 = true ∧
    superstageFusionBatchAdmissible 3 = true ∧
    superstageFusionBatchAdmissible 4 = true := by
  native_decide

theorem superstage_batch_wide_waves_rejected (B : Nat) (hB : B ≥ 5) :
    superstageFusionBatchAdmissible B = false := by
  unfold superstageFusionBatchAdmissible maxSuperstageFusionBatch
  have h : ¬(1 ≤ B ∧ B ≤ 4) := by omega
  simp [h]

theorem superstage_batch_dyadic_wide_rejected :
    superstageFusionBatchAdmissible 8 = false ∧
    superstageFusionBatchAdmissible 16 = false ∧
    superstageFusionBatchAdmissible 32 = false ∧
    superstageFusionBatchAdmissible 64 = false := by
  native_decide

/-- Monotonicity above the narrow-wave floor (`B >= 1`): if `B1 <= B2` and `B2`
    is admitted, then `B1` is also admitted. -/
theorem superstage_batch_downward_closed (B1 B2 : Nat)
    (h1 : 1 ≤ B1) (hle : B1 ≤ B2)
    (hadm : superstageFusionBatchAdmissible B2 = true) :
    superstageFusionBatchAdmissible B1 = true := by
  rw [superstage_batch_admissible_iff] at hadm ⊢
  omega

/-- Wide waves (`B >= 5`) strictly emit zero fused superstage dispatches,
    preserving full concurrent DAG parallelism across all layers. -/
theorem superstage_wide_wave_zero_fusion (B baseSaved : Nat) (hB : B ≥ 5) :
    effectiveDispatchesSaved B baseSaved = 0 := by
  unfold effectiveDispatchesSaved
  rw [superstage_batch_wide_waves_rejected B hB]
  rfl

/-- Narrow waves (`1 <= B <= 4`) strictly preserve all `baseSaved` fused dispatches. -/
theorem superstage_narrow_wave_preserves_savings (B baseSaved : Nat)
    (hlo : 1 ≤ B) (hhi : B ≤ 4) :
    effectiveDispatchesSaved B baseSaved = baseSaved := by
  unfold effectiveDispatchesSaved
  have h : superstageFusionBatchAdmissible B = true :=
    (superstage_batch_admissible_iff B).2 ⟨hlo, hhi⟩
  rw [h]
  rfl

end SuperstageFusionBatchGateLaw

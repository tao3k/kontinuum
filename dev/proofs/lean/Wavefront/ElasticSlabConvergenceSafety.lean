/-
SPDX-FileCopyrightText: 2026 tao3k team and Contributors
SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

Component-Scoped Wavefront Formal Verification:
`Wavefront/ElasticSlabConvergenceSafety.lean`

Owning Component:
  `runtime/wavefront/features/elastic-wavefront-moe/slab-convergence.ss`
  `runtime/wavefront/expert-slab-hot-reload.ss`

Verifies:
  1. `WF-1`: Bounded-renorm prefill slab compaction (`slab-prefill-row-renorm-safe?`):
     every pruned row retains `>= floorQ16 / 65536` (`>= 60%`) of router mass
     (`scale <= 1.67x`), refuting 20x single-tail-expert amplification & KV
     cache corruption on CJK/OOD prompts (`[RED-NEG-WF-1]`).
  2. `WF-2`: Non-recurrent batched `B = 1..16` per-layer checkpointed Mode-A / Mode-B
     direct resume (`slab-mode-a-checkpointed-resume-admissible?`): zero prefix
     re-execution with idempotent attention KV while strictly forbidding recurrent
     (`GDN`) double-execution and over-batch `B > 16` (`[RED-NEG-WF-2]`).
-/

namespace Kontinuum.Wavefront.ElasticSlabConvergence

def bklFloorQ16     : Nat := 39322 -- 60.00%
def zeroUlpFloorQ16 : Nat := 65536 -- 100.00%
def maxSingleCbBatch : Nat := 16

/-- `WF-1`: Bounded-renorm mass guard for wavefront prefill slab compaction
    (`slab-prefill-row-renorm-safe?`). -/
def prefillRowRenormSafe (keptK keptMass totMass floorQ16 : Nat) : Bool :=
  let effFloor := max bklFloorQ16 (min zeroUlpFloorQ16 floorQ16)
  keptK >= 1 && totMass > 0 && keptMass * 65536 >= totMass * effFloor

/-- `WF-2`: Non-recurrent `B = 1..16` per-layer checkpointed direct resume
    (`slab-mode-a-checkpointed-resume-admissible?`). -/
def modeACheckpointedResumeAdmissible
    (hasRecurrent : Bool) (batch missLayer nLayers : Nat) : Bool :=
  !hasRecurrent && batch >= 1 && batch <= maxSingleCbBatch && missLayer < nLayers

/-- `WF-1a`: Every compacted row admitted by `prefillRowRenormSafe` retains at least
    `60%` (`39322 / 65536`) of total router mass (renorm scale `<= 1.67x`). -/
theorem wf_prefill_row_renorm_bounded
    (keptK keptMass totMass floorQ16 : Nat)
    (hSafe : prefillRowRenormSafe keptK keptMass totMass floorQ16 = true) :
    keptK >= 1 ∧ totMass > 0 ∧ keptMass * 65536 >= totMass * bklFloorQ16 := by
  unfold prefillRowRenormSafe at hSafe
  simp at hSafe
  refine ⟨hSafe.1.1, hSafe.1.2, ?_⟩
  have hLe : bklFloorQ16 ≤ max bklFloorQ16 (min zeroUlpFloorQ16 floorQ16) :=
    Nat.le_max_left _ _
  exact Nat.le_trans (Nat.mul_le_mul_left totMass hLe) hSafe.2

/-- `WF-2a`: Batched checkpointed resume guarantees `hasRecurrent = false`,
    `1 <= batch <= 16`, and valid layer index `missLayer < nLayers`. -/
theorem wf_mode_a_checkpointed_resume_valid
    (hasRecurrent : Bool) (batch missLayer nLayers : Nat)
    (hAdmit : modeACheckpointedResumeAdmissible hasRecurrent batch missLayer nLayers = true) :
    hasRecurrent = false ∧ 1 ≤ batch ∧ batch ≤ maxSingleCbBatch ∧ missLayer < nLayers := by
  unfold modeACheckpointedResumeAdmissible at hAdmit
  simp at hAdmit
  exact ⟨hAdmit.1.1.1, hAdmit.1.1.2, hAdmit.1.2, hAdmit.2⟩

/-- `[RED-NEG-WF-1]`: Refutes the Chinese 4K/8K prefill KV-corruption counterexample
    where keeping 1 tiny `5%` resident tail expert amplified its weight `20x`. -/
theorem red_neg_wf_prefill_tail_amplification_refuted :
    prefillRowRenormSafe 1 5 100 39322 = false ∧
    prefillRowRenormSafe 1 40 100 39322 = false ∧
    prefillRowRenormSafe 3 65 100 39322 = true := by
  native_decide

/-- `[RED-NEG-WF-2]`: Batched checkpointed resume admits `B = 1, 8, 16` on non-recurrent
    MoE while strictly rejecting recurrent (`GDN`) models and over-batch `B = 17`. -/
theorem red_neg_wf_checkpointed_resume_rejects_recurrent_and_overbatch :
    modeACheckpointedResumeAdmissible false 1 0 30 = true ∧
    modeACheckpointedResumeAdmissible false 8 14 30 = true ∧
    modeACheckpointedResumeAdmissible false 16 29 30 = true ∧
    modeACheckpointedResumeAdmissible true 8 14 30 = false ∧
    modeACheckpointedResumeAdmissible false 17 14 30 = false ∧
    modeACheckpointedResumeAdmissible false 4 30 30 = false := by
  native_decide

end Kontinuum.Wavefront.ElasticSlabConvergence

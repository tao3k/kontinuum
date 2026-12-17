import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

/- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
   SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

   Unbounded Formal Proof Suite (`dev/proofs/lean/StateAwareCheckpointMoeAndCudaSsm.lean`):
   Mechanized algebraic and protocol invariants for:
     1. State-aware UnifiedCheckpointProtocol across `'paged-kv`, `'mla-latent`,
        and `'ssm-snapshot` with unified `'keep` / `'replay` cut policies.
     2. Cross-layer Metal Sparse MoE canonical residual reduction + next RMSNorm
        fusion algebra and pass/DRAM-read elimination count.
     3. NVIDIA CUDA column-parallel Hybrid Gated DeltaNet SSM threadgroup sizing,
        race-free bijective column partitioning, and constant bounded SMEM
        (`1,104 B <= 49,152 B` independent of `d_k`, `d_v`, `d_c`, `B`, `seq_len`).

   Checked with `lean -DwarningAsError=true`; zero axioms, zero placeholders. -/

namespace Kontinuum.Runtime.CheckpointMoeCudaSsm

inductive ModelStateKind where
  | pagedKv
  | mlaLatent
  | ssmSnapshot
  deriving DecidableEq, Repr

inductive CutPolicy where
  | keep
  | replay
  deriving DecidableEq, Repr

structure StateAwareCheckpoint where
  stateKind            : ModelStateKind
  cutPolicy            : CutPolicy
  hasKvSeq             : Bool
  generation           : Nat
  materializedKvPos    : Nat
  prefixBlocks         : Nat
  factRevision         : Nat
  producerDigest       : Nat
  committedOutputPos   : Nat
  externalReceiptCount : Nat
  revoked              : Bool
  released             : Bool
  deriving DecidableEq, Repr

/-- Capture admissibility across both `'keep` (requires live COW sequence handle)
    and `'replay` (permits deferred prefix rebuild without pinned slabs). -/
def captureValid (c : StateAwareCheckpoint) : Bool :=
  (!c.released) &&
  decide (c.committedOutputPos ≤ c.materializedKvPos) &&
  match c.cutPolicy with
  | .keep   => c.hasKvSeq
  | .replay => true

/-- State-aware restore guard unifying live HTTP rollback and actor repair. -/
def canRestoreStateAware
    (c : StateAwareCheckpoint)
    (expectedKind : ModelStateKind)
    (curDigest curCommitted curReceipts curFactRev nextGen : Nat) : Bool :=
  (!c.released) &&
  (!c.revoked) &&
  (c.stateKind == expectedKind) &&
  (match c.cutPolicy with | .keep => c.hasKvSeq | .replay => true) &&
  (c.producerDigest == curDigest) &&
  decide (curCommitted ≤ c.materializedKvPos) &&
  decide (c.externalReceiptCount ≤ curReceipts) &&
  ((c.factRevision == curFactRev) || decide (c.generation < nextGen))

/-- Cross-state-kind restore is unconditionally rejected (prevents silently
    replaying a `'paged-kv` checkpoint onto an `'ssm-snapshot` or `'mla-latent` engine). -/
theorem state_kind_mismatch_rejected
    (c : StateAwareCheckpoint)
    (expectedKind : ModelStateKind)
    (curDigest curCommitted curReceipts curFactRev nextGen : Nat)
    (hNe : c.stateKind ≠ expectedKind) :
    canRestoreStateAware c expectedKind curDigest curCommitted curReceipts curFactRev nextGen = false := by
  unfold canRestoreStateAware
  have hBeq : (c.stateKind == expectedKind) = false := beq_false_of_ne hNe
  simp [hBeq]

/-- A `'keep` checkpoint with a dropped sequence handle is never restorable,
    and any admitted `'keep` or `'replay` restore enforces output non-retraction,
    external-receipt monotonicity, and producer-digest equality uniformly. -/
theorem keep_and_replay_uniform_boundary
    (c : StateAwareCheckpoint)
    (expectedKind : ModelStateKind)
    (curDigest curCommitted curReceipts curFactRev nextGen : Nat)
    (hOk : canRestoreStateAware c expectedKind curDigest curCommitted curReceipts curFactRev nextGen = true) :
    c.stateKind = expectedKind ∧
    c.producerDigest = curDigest ∧
    curCommitted ≤ c.materializedKvPos ∧
    c.externalReceiptCount ≤ curReceipts ∧
    (c.cutPolicy = .keep → c.hasKvSeq = true) := by
  unfold canRestoreStateAware at hOk
  simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at hOk
  refine ⟨hOk.1.1.1.1.1.2, hOk.1.1.1.2, hOk.1.1.2, hOk.1.2, ?_⟩
  intro hKeep
  have hPol := hOk.1.1.1.1.2
  rw [hKeep] at hPol
  exact hPol

/-- Algebraic kernel dispatch & DRAM float-read accounting for fused Metal
    Sparse MoE canonical reduction + next-layer RMSNorm across `nLayers` layers. -/
def unfusedMoeRmsDispatches (nLayers : Nat) (computeLogits : Bool) : Nat :=
  if computeLogits then 2 * nLayers else if nLayers = 0 then 0 else 2 * nLayers - 1

def fusedMoeRmsDispatches (nLayers : Nat) : Nat :=
  nLayers

def unfusedMoeRmsFloatReads (nLayers B H : Nat) (computeLogits : Bool) : Nat :=
  if computeLogits then 2 * nLayers * B * H
  else if nLayers = 0 then 0 else (2 * nLayers - 1) * B * H

def fusedMoeRmsFloatReads (nLayers B H : Nat) : Nat :=
  nLayers * B * H

/-- Fusing MoE canonical reduce with the subsequent RMSNorm strictly cuts
    kernel dispatches and residual-tensor DRAM re-reads in half whenever
    `computeLogits = true` and `nLayers > 0`, `B > 0`, `H > 0`. -/
theorem fused_moe_rmsnorm_halves_dispatches_and_reads
    (nLayers B H : Nat)
    (hL : 0 < nLayers) (hB : 0 < B) (hH : 0 < H) :
    fusedMoeRmsDispatches nLayers < unfusedMoeRmsDispatches nLayers true ∧
    unfusedMoeRmsDispatches nLayers true - fusedMoeRmsDispatches nLayers = nLayers ∧
    fusedMoeRmsFloatReads nLayers B H < unfusedMoeRmsFloatReads nLayers B H true := by
  simp only [unfusedMoeRmsDispatches, fusedMoeRmsDispatches,
             unfusedMoeRmsFloatReads, fusedMoeRmsFloatReads, ite_true]
  have hBH : 0 < B * H := Nat.mul_pos hB hH
  have hLBH : 0 < nLayers * (B * H) := Nat.mul_pos hL hBH
  refine ⟨?_, ?_, ?_⟩
  · omega
  · omega
  · have hEq1 : nLayers * B * H = nLayers * (B * H) := Nat.mul_assoc nLayers B H
    have hEq2 : 2 * nLayers * B * H = 2 * (nLayers * (B * H)) := by
      rw [Nat.mul_assoc, Nat.mul_assoc]
    rw [hEq1, hEq2]
    omega

/-- Static CUDA Hybrid SSM DeltaNet threadgroup width selection:
    depends strictly on model `d_v` (never on batch `B` or causal chain count). -/
def cudaSsmDeltaNetTg (d_v : Nat) : Nat :=
  if d_v ≤ 32 then 32
  else if d_v ≤ 64 then 64
  else if d_v ≤ 128 then 128
  else 256

/-- Static CTA shared-memory budget for `kont_cu_ssm_deltanet_0ulp`:
    `s_q[128] + s_k[128] + s_red_q[8] + s_red_k[8] + s_scalars[4]` floats. -/
def cudaSsmDeltaNetSmemBytes : Nat :=
  (128 + 128 + 8 + 8 + 4) * 4

def cudaMaxStaticSmemBytes : Nat := 49152

/-- Threadgroup sizing is always a positive multiple of 32 (full warp occupancy),
    bounded by 256, and invariant to batch size and chain topology. -/
theorem cuda_ssm_deltanet_tg_warp_aligned_and_batch_invariant
    (d_v : Nat) :
    cudaSsmDeltaNetTg d_v % 32 = 0 ∧
    32 ≤ cudaSsmDeltaNetTg d_v ∧
    cudaSsmDeltaNetTg d_v ≤ 256 ∧
    cudaSsmDeltaNetSmemBytes = 1104 ∧
    cudaSsmDeltaNetSmemBytes ≤ cudaMaxStaticSmemBytes := by
  unfold cudaSsmDeltaNetTg cudaSsmDeltaNetSmemBytes cudaMaxStaticSmemBytes
  split <;> try decide
  split <;> try decide
  split <;> decide

/-- Bijective race-free column ownership for CUDA column-parallel DeltaNet:
    every column `j < d_v` is owned by the unique thread `tid = j % tg` on
    iteration `iter = j / tg`, and two distinct `(tid, iter)` pairs never collide. -/
theorem cuda_ssm_column_partition_bijective
    (d_v j tid1 iter1 tid2 iter2 : Nat)
    (hT1 : tid1 < cudaSsmDeltaNetTg d_v)
    (hT2 : tid2 < cudaSsmDeltaNetTg d_v) :
    let tg := cudaSsmDeltaNetTg d_v
    (j % tg < tg ∧ (j / tg) * tg + j % tg = j) ∧
    (iter1 * tg + tid1 = iter2 * tg + tid2 → iter1 = iter2 ∧ tid1 = tid2) := by
  have hPos : 0 < cudaSsmDeltaNetTg d_v := by
    have h := (cuda_ssm_deltanet_tg_warp_aligned_and_batch_invariant d_v).2.1
    omega
  dsimp only
  refine ⟨⟨Nat.mod_lt j hPos, ?_⟩, ?_⟩
  · have hDiv := Nat.div_add_mod j (cudaSsmDeltaNetTg d_v)
    rw [Nat.mul_comm]
    exact hDiv
  · intro hEq
    have hMod : (iter1 * cudaSsmDeltaNetTg d_v + tid1) % cudaSsmDeltaNetTg d_v =
                (iter2 * cudaSsmDeltaNetTg d_v + tid2) % cudaSsmDeltaNetTg d_v :=
      congrArg (· % cudaSsmDeltaNetTg d_v) hEq
    rw [Nat.mul_add_mod_self_right, Nat.mul_add_mod_self_right,
        Nat.mod_eq_of_lt hT1, Nat.mod_eq_of_lt hT2] at hMod
    subst hMod
    have hMul : iter1 * cudaSsmDeltaNetTg d_v = iter2 * cudaSsmDeltaNetTg d_v :=
      Nat.add_right_cancel hEq
    exact ⟨Nat.eq_of_mul_eq_mul_right hPos hMul, rfl⟩

def stdHostHttpPortCapAdmissible (sliceCount : Nat)
    (badBoundsOrClosedReadAdmitted hostHttpPortSealed : Bool) : Bool :=
  decide (sliceCount = 2) && (!badBoundsOrClosedReadAdmitted) && hostHttpPortSealed

theorem stdHostHttpPortCapAdmissibleFailClosed (sliceCount : Nat)
    (badBoundsOrClosedReadAdmitted hostHttpPortSealed : Bool)
    (h : stdHostHttpPortCapAdmissible sliceCount badBoundsOrClosedReadAdmitted hostHttpPortSealed = true) :
    sliceCount = 2 ∧ badBoundsOrClosedReadAdmitted = false ∧ hostHttpPortSealed = true := by
  unfold stdHostHttpPortCapAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1, h.1.2, h.2⟩

private def buggyHostHttpPortStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_bad_bounds_or_closed_rd", (0, false))]
  | _ => []

private def buggyHostHttpPortSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyHostHttpPortStep

theorem backwardSearchRefutesHostHttpPortBadBoundsOrClosedRd :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyHostHttpPortSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_bad_bounds_or_closed_rd", (0, false))] },
   by rfl, rfl⟩

private def fixedHostHttpPortStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepHttpPort", (1, true))]
  | _ => []

private def fixedHostHttpPortSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedHostHttpPortStep

theorem backwardSearchProvesHostHttpPortBadBoundsOrClosedRdUnreachable :
    (LeanPoo.Verification.backwardSearch fixedHostHttpPortSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard stdHostHttpPortCapAdmissible 2 false true == true
#guard stdHostHttpPortCapAdmissible 2 true true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdHostHttpPortCapSafetyEntry
  proves: [
    state_kind_mismatch_rejected,
    keep_and_replay_uniform_boundary,
    fused_moe_rmsnorm_halves_dispatches_and_reads,
    cuda_ssm_deltanet_tg_warp_aligned_and_batch_invariant,
    cuda_ssm_column_partition_bijective,
    stdHostHttpPortCapAdmissibleFailClosed,
    backwardSearchRefutesHostHttpPortBadBoundsOrClosedRd,
    backwardSearchProvesHostHttpPortBadBoundsOrClosedRdUnreachable
  ]

end Kontinuum.Runtime.CheckpointMoeCudaSsm

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Machine-Checked Safety & Latency Proofs for Round 15 (`M7` SPSC Worker Ring,
  `M5b` `16 KiB` Unified Page Buffer, `M8` Triple-Overlap Wave Algebra) and
  Fail-Closed Noncrypto Hash Slice Bounds (`std/ops/noncrypto-hash-ops.ss`).
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace Kontinuum.SingleHost.SpscAndOverlap

/-! ### Part 1: M7 `16 KiB`-Page `128 B`-Padded SPSC Worker Ring -/

theorem spsc_slots_fit_single_16k_page (nWorkers : Nat)
    (hpos : nWorkers ≥ 1) (hmax : nWorkers ≤ 12) :
    nWorkers * 128 ≤ 16384 := by
  omega

def dispatcherOwns (cmdSeq ackSeq : Nat) : Bool := cmdSeq == ackSeq
def workerHasCmd (cmdSeq ackSeq : Nat) : Bool := cmdSeq == ackSeq + 1

theorem spsc_ownership_strictly_exclusive (cmdSeq ackSeq : Nat) :
    ¬ (dispatcherOwns cmdSeq ackSeq = true ∧ workerHasCmd cmdSeq ackSeq = true) := by
  unfold dispatcherOwns workerHasCmd
  intro ⟨hd, hw⟩
  simp at hd hw
  omega

theorem spsc_dispatch_then_ack_restores_quiescent (seq : Nat) :
    dispatcherOwns seq seq = true ∧
    workerHasCmd (seq + 1) seq = true ∧
    dispatcherOwns (seq + 1) (seq + 1) = true := by
  unfold dispatcherOwns workerHasCmd
  simp

theorem spsc_cacheline128_workers_disjoint (w1 w2 : Nat) (hne : w1 ≠ w2) :
    (w1 * 128) / 128 ≠ (w2 * 128) / 128 := by
  omega

/-! ### Part 2: M7 Exact Gap-Free / Overlap-Free Slice Partitioning -/

def sliceLo (count workers wid : Nat) : Nat :=
  wid * (count / workers) + min wid (count % workers)

def sliceHi (count workers wid : Nat) : Nat :=
  sliceLo count workers wid + (count / workers) + (if wid < count % workers then 1 else 0)

theorem spsc_slice_bounds_cover_exact (count workers wid : Nat)
    (hw : workers > 0) (_hwid : wid < workers) :
    sliceHi count workers wid = sliceLo count workers (wid + 1) ∧
    sliceLo count workers 0 = 0 ∧
    sliceLo count workers workers = count := by
  unfold sliceHi sliceLo
  have hmod : count % workers < workers := Nat.mod_lt count hw
  have hdiv : workers * (count / workers) + count % workers = count := by
    have := Nat.div_add_mod count workers
    omega
  refine ⟨?_, ?_, ?_⟩
  · have hmul : (wid + 1) * (count / workers) = wid * (count / workers) + count / workers := by
      rw [Nat.add_mul, Nat.one_mul]
    rw [hmul]
    split <;> omega
  · simp
  · have hmin : min workers (count % workers) = count % workers := by omega
    rw [hmin]
    exact hdiv

theorem spsc_slice_bounds_monotone_le_count (count workers wid : Nat)
    (hw : workers > 0) (hwid : wid < workers) :
    sliceLo count workers wid ≤ sliceHi count workers wid ∧
    sliceHi count workers wid ≤ count := by
  have hcov := spsc_slice_bounds_cover_exact count workers wid hw hwid
  have hmod : count % workers < workers := Nat.mod_lt count hw
  have hle : sliceLo count workers (wid + 1) ≤ sliceLo count workers workers := by
    unfold sliceLo
    have hmul : (wid + 1) * (count / workers) ≤ workers * (count / workers) :=
      Nat.mul_le_mul_right (count / workers) (by omega)
    omega
  constructor
  · unfold sliceHi
    exact Nat.le_trans (Nat.le_add_right _ _) (Nat.le_add_right _ _)
  · calc sliceHi count workers wid
      _ = sliceLo count workers (wid + 1) := hcov.1
      _ ≤ sliceLo count workers workers := hle
      _ = count := hcov.2.2

def workerNextRunning (opCode : Nat) : Bool := opCode != 99

theorem spsc_shutdown_terminates_cleanly :
    workerNextRunning 99 = false ∧ workerNextRunning 0 = true := by
  decide

/-! ### Part 3: M5b Native `16 KiB` Page Allocation & M8 Triple-Overlap Savings -/

def alignedPage16k (wantBytes : Nat) : Nat :=
  if wantBytes == 0 then 16384
  else ((wantBytes + 16383) / 16384) * 16384

theorem m5b_page_alloc_nonzero_and_aligned (wantBytes : Nat) :
    alignedPage16k wantBytes > 0 ∧
    alignedPage16k wantBytes ≥ wantBytes ∧
    alignedPage16k wantBytes % 16384 = 0 := by
  unfold alignedPage16k
  split
  · rename_i h0
    simp at h0
    subst h0
    omega
  · rename_i hne
    simp at hne
    refine ⟨?_, ?_, ?_⟩
    · have : (wantBytes + 16383) / 16384 ≥ 1 := by omega
      omega
    · omega
    · exact Nat.mul_mod_left _ 16384

def overlapSaved (tGpu tPCore tECore : Nat) : Nat :=
  (tGpu + tPCore + tECore) - max tGpu (max tPCore tECore)

theorem m8_overlap_saved_exact_and_bounded (tGpu tPCore tECore : Nat) :
    overlapSaved tGpu tPCore tECore + max tGpu (max tPCore tECore) = tGpu + tPCore + tECore ∧
    overlapSaved tGpu tPCore tECore ≤ tGpu + tPCore + tECore := by
  unfold overlapSaved
  constructor <;> omega

theorem m8_overlap_hides_both_cpu_lanes_under_gpu (tGpu tPCore tECore : Nat)
    (hp : tPCore ≤ tGpu) (he : tECore ≤ tGpu) :
    overlapSaved tGpu tPCore tECore = tPCore + tECore := by
  unfold overlapSaved
  omega

def noncryptoHashSliceAdmissible (len st en nb : Nat) (par : Bool) : Bool :=
  decide (st ≤ en) && decide (en ≤ len) && decide (nb ≤ 8) && par

theorem noncryptoHashSliceAdmissibleFailClosed (len st en nb : Nat) (par : Bool)
    (h : noncryptoHashSliceAdmissible len st en nb par = true) :
    st ≤ en ∧ en ≤ len ∧ nb ≤ 8 ∧ par = true := by
  unfold noncryptoHashSliceAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1, h.1.1.2, h.1.2, h.2⟩

private def buggyNoncryptoHashStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_inverted_slice_or_nbytes", (0, false))]
  | _ => []

private def buggyNoncryptoHashSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyNoncryptoHashStep

theorem backwardSearchRefutesNoncryptoInvertedSliceOrNbytes :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyNoncryptoHashSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_inverted_slice_or_nbytes", (0, false))] },
   by rfl, rfl⟩

private def fixedNoncryptoHashStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepHash", (1, true))]
  | _ => []

private def fixedNoncryptoHashSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedNoncryptoHashStep

theorem backwardSearchProvesNoncryptoInvertedSliceOrNbytesUnreachable :
    (LeanPoo.Verification.backwardSearch fixedNoncryptoHashSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard noncryptoHashSliceAdmissible 32 4 24 8 true == true
#guard noncryptoHashSliceAdmissible 32 20 8 9 false == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: stdOpsNoncryptoHashSafetyEntry
  proves: [
    spsc_slots_fit_single_16k_page,
    spsc_ownership_strictly_exclusive,
    spsc_dispatch_then_ack_restores_quiescent,
    spsc_cacheline128_workers_disjoint,
    spsc_slice_bounds_cover_exact,
    spsc_slice_bounds_monotone_le_count,
    spsc_shutdown_terminates_cleanly,
    m5b_page_alloc_nonzero_and_aligned,
    m8_overlap_saved_exact_and_bounded,
    m8_overlap_hides_both_cpu_lanes_under_gpu,
    noncryptoHashSliceAdmissibleFailClosed,
    backwardSearchRefutesNoncryptoInvertedSliceOrNbytes,
    backwardSearchProvesNoncryptoInvertedSliceOrNbytesUnreachable
  ]

end Kontinuum.SingleHost.SpscAndOverlap

#print axioms Kontinuum.SingleHost.SpscAndOverlap.spsc_slots_fit_single_16k_page
#print axioms Kontinuum.SingleHost.SpscAndOverlap.spsc_ownership_strictly_exclusive
#print axioms Kontinuum.SingleHost.SpscAndOverlap.spsc_slice_bounds_cover_exact
#print axioms Kontinuum.SingleHost.SpscAndOverlap.m5b_page_alloc_nonzero_and_aligned
#print axioms Kontinuum.SingleHost.SpscAndOverlap.m8_overlap_hides_both_cpu_lanes_under_gpu

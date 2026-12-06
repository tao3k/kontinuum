-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Machine-Checked Lean 4 Proof Suite for `REQ-EMMU-46..47`:
--   1. `tenant_isolation_before_sink`: cross-tenant block is NEVER admitted, even on sink!
--   2. `seqlock_dirty_rejected_before_sink`: dirty Seqlock/DRed block is NEVER admitted!
--   3. `sink_pinned_when_eligible`: eligible sink block is always admitted.
--   4. `local_pinned_when_eligible`: eligible local-window block is always admitted.
--   5. `cold_interior_pruned_zero_reads`: eligible interior block below threshold is pruned.
--   6. `shared_ws128_half_core_resident`: Shared Expert WS128-2Bar fits 2 TGs/core (<= 16,384 B).

namespace Kontinuum.EmmuGpuSuper32UnifiedLayer

def blockEligible (blkDom waveDom seqVer : Nat) : Bool :=
  waveDom > 0 && blkDom == waveDom && (seqVer % 4 == 0)

def blockAdmit (blkDom waveDom seqVer blkIdx nBlocks nSink nLocal : Nat)
    (upperGeThresh : Bool) : Bool :=
  if blkIdx ≥ nBlocks then false
  else if !blockEligible blkDom waveDom seqVer then false
  else if blkIdx < nSink then true
  else if nLocal > 0 && blkIdx + nLocal ≥ nBlocks then true
  else upperGeThresh

theorem tenant_isolation_before_sink (blkDom waveDom seqVer blkIdx nBlocks nSink nLocal : Nat)
    (hNe : blkDom ≠ waveDom) (u : Bool) :
    blockAdmit blkDom waveDom seqVer blkIdx nBlocks nSink nLocal u = false := by
  unfold blockAdmit blockEligible
  have hbeq : (blkDom == waveDom) = false := beq_false_of_ne hNe
  simp [hbeq]

theorem seqlock_dirty_rejected_before_sink (blkDom waveDom seqVer blkIdx nBlocks nSink nLocal : Nat)
    (hDirty : seqVer % 4 ≠ 0) (u : Bool) :
    blockAdmit blkDom waveDom seqVer blkIdx nBlocks nSink nLocal u = false := by
  unfold blockAdmit blockEligible
  have hbeq : (seqVer % 4 == 0) = false := beq_false_of_ne hDirty
  simp [hbeq]

theorem sink_pinned_when_eligible (dom seqVer blkIdx nBlocks nSink nLocal : Nat)
    (hDom : dom > 0) (hClean : seqVer % 4 = 0)
    (hIn : blkIdx < nBlocks) (hSink : blkIdx < nSink) (u : Bool) :
    blockAdmit dom dom seqVer blkIdx nBlocks nSink nLocal u = true := by
  unfold blockAdmit blockEligible
  have hNotGe : ¬(blkIdx ≥ nBlocks) := by omega
  simp [hDom, hClean, hNotGe, hSink]

theorem local_pinned_when_eligible (dom seqVer blkIdx nBlocks nSink nLocal : Nat)
    (hDom : dom > 0) (hClean : seqVer % 4 = 0)
    (hIn : blkIdx < nBlocks) (hLocPos : nLocal > 0) (hLoc : blkIdx + nLocal ≥ nBlocks) (u : Bool) :
    blockAdmit dom dom seqVer blkIdx nBlocks nSink nLocal u = true := by
  unfold blockAdmit blockEligible
  have hNotGe : ¬(blkIdx ≥ nBlocks) := by omega
  by_cases hs : blkIdx < nSink
  · simp [hDom, hClean, hNotGe, hs]
  · simp [hDom, hClean, hNotGe, hs, hLocPos, hLoc]

theorem cold_interior_pruned_zero_reads (dom seqVer blkIdx nBlocks nSink nLocal : Nat)
    (hDom : dom > 0) (hClean : seqVer % 4 = 0)
    (hIn : blkIdx < nBlocks) (hNotSink : ¬(blkIdx < nSink))
    (hNotLoc : blkIdx + nLocal < nBlocks) :
    blockAdmit dom dom seqVer blkIdx nBlocks nSink nLocal false = false := by
  unfold blockAdmit blockEligible
  have hNotGe : ¬(blkIdx ≥ nBlocks) := by omega
  have hNotLocGe : ¬(blkIdx + nLocal ≥ nBlocks) := by omega
  simp [hDom, hClean, hNotGe, hNotSink, hNotLocGe]

theorem shared_ws128_half_core_resident :
    (128 + 64) * 40 * 2 = 15360 ∧ (128 + 64) * 40 * 2 * 2 ≤ 32768 := by
  decide

#eval IO.println "LEAN4_GPU_SUPER32_UNIFIED_LAYER_OK"

end Kontinuum.EmmuGpuSuper32UnifiedLayer

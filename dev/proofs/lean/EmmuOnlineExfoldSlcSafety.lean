-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Lean 4 Mechanized Safety Proofs for REQ-EMMU-64..65:
--   Online Adaptive GPU ExFold Router-Centroid Self-Learning, Cross-Wave
--   Hot-Expert SLC Residency Pinning & Zero-Penalty Context Ceiling Governor.

namespace KontinuumEmmuOnlineExfoldSlc

def bpsScale : Nat := 10000
def maxExperts : Nat := 512
def maxFaninCap : Nat := 8

def onlineLossBps (cosSim : Nat) : Nat :=
  if cosSim >= bpsScale then 0 else bpsScale - cosSim

def onlineExfoldCosineOk (src dst nExp cosSim minCos dstHot fanUsed maxFan : Nat) : Bool :=
  (nExp > 0) && (nExp <= maxExperts) &&
  (src < nExp) && (dst < nExp) && (src != dst) &&
  (dstHot > 0) &&
  (minCos > 0) && (minCos <= bpsScale) &&
  (cosSim <= bpsScale) && (cosSim >= minCos) &&
  (maxFan > 0) && (maxFan <= maxFaninCap) && (fanUsed < maxFan)

def slcHotSetBudgetOk (nPinned expBytes slcBudget slcTotal reqHeadroom : Nat) : Bool :=
  (nPinned > 0) && (nPinned <= maxExperts) &&
  (expBytes > 0) && (slcBudget > 0) && (slcTotal > 0) &&
  (slcBudget <= slcTotal) &&
  (reqHeadroom == 0 || slcBudget < slcTotal) &&
  (nPinned * expBytes <= slcBudget)

def slcPinPromoteOk (emaHits thresh curPinned maxPinned : Nat) : Bool :=
  (maxPinned > 0) && (maxPinned <= maxExperts) &&
  (curPinned < maxPinned) && (thresh > 0) && (emaHits >= thresh)

def zeroPenaltyCtxHiddenOk (gdnUs slopeUsPerK ctxK gpuUs : Nat) : Bool :=
  (gpuUs > 0) && (ctxK > 0) && (ctxK <= 2048) &&
  (gdnUs + slopeUsPerK * ctxK <= gpuUs)

-- Theorem 1: Online cosine admission forbids self-folding cycles (src == dst).
theorem online_exfold_no_self_cycle (e nExp cosSim minCos dstHot fanUsed maxFan : Nat) :
    onlineExfoldCosineOk e e nExp cosSim minCos dstHot fanUsed maxFan = false := by
  unfold onlineExfoldCosineOk
  simp

-- Theorem 2: Online cosine admission requires an actively SLC-pinned hot target.
theorem online_exfold_requires_slc_hot_target (src dst nExp cosSim minCos fanUsed maxFan : Nat) :
    onlineExfoldCosineOk src dst nExp cosSim minCos 0 fanUsed maxFan = false := by
  unfold onlineExfoldCosineOk
  simp

-- Theorem 3: Admitted online fold bounds cosine loss <= 10000 - minCos and fan-in < maxFan <= 8.
theorem online_exfold_loss_and_fanin_bound (src dst nExp cosSim minCos dstHot fanUsed maxFan : Nat)
    (h : onlineExfoldCosineOk src dst nExp cosSim minCos dstHot fanUsed maxFan = true) :
    onlineLossBps cosSim <= bpsScale - minCos ∧ fanUsed < maxFan ∧ maxFan <= maxFaninCap := by
  unfold onlineExfoldCosineOk at h
  unfold onlineLossBps bpsScale maxFaninCap at *
  simp only [Bool.and_eq_true, decide_eq_true_eq, bne_iff_ne] at h
  split <;> omega

-- Theorem 4: Audit-0ULP cosine floor (minCos = 10000) forces exact zero loss (loss == 0).
theorem online_exfold_audit_zero_ulp_exact (src dst nExp cosSim dstHot fanUsed maxFan : Nat)
    (h : onlineExfoldCosineOk src dst nExp cosSim bpsScale dstHot fanUsed maxFan = true) :
    onlineLossBps cosSim = 0 := by
  have hb := online_exfold_loss_and_fanin_bound src dst nExp cosSim bpsScale dstHot fanUsed maxFan h
  omega

-- Theorem 5: SLC hot-set admission strictly bounds working set within total SLC capacity.
theorem slc_working_set_le_total (nPinned expBytes slcBudget slcTotal reqHeadroom : Nat)
    (h : slcHotSetBudgetOk nPinned expBytes slcBudget slcTotal reqHeadroom = true) :
    nPinned * expBytes <= slcTotal := by
  unfold slcHotSetBudgetOk at h
  simp only [Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq] at h
  omega

-- Theorem 6: When SLC headroom is required (reqHeadroom = 1), working set is strictly < slcTotal.
theorem slc_headroom_strictly_preserved (nPinned expBytes slcBudget slcTotal : Nat)
    (h : slcHotSetBudgetOk nPinned expBytes slcBudget slcTotal 1 = true) :
    nPinned * expBytes < slcTotal := by
  unfold slcHotSetBudgetOk at h
  simp only [Bool.and_eq_true, Bool.or_eq_true, decide_eq_true_eq, beq_iff_eq] at h
  omega

-- Theorem 7: SLC promotion never exceeds maxPinned capacity.
theorem slc_promote_bounded (emaHits thresh curPinned maxPinned : Nat)
    (h : slcPinPromoteOk emaHits thresh curPinned maxPinned = true) :
    curPinned + 1 <= maxPinned ∧ maxPinned <= maxExperts := by
  unfold slcPinPromoteOk at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  omega

-- Theorem 8: Zero-penalty context hiding guarantees Stage-0 total <= GPU FFN wall.
theorem zero_penalty_stage0_hidden (gdnUs slopeUsPerK ctxK gpuUs : Nat)
    (h : zeroPenaltyCtxHiddenOk gdnUs slopeUsPerK ctxK gpuUs = true) :
    gdnUs <= gpuUs ∧ gdnUs + slopeUsPerK * ctxK <= gpuUs := by
  unfold zeroPenaltyCtxHiddenOk at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  omega

-- Theorem 9: Monotonicity of zero-penalty context ceiling: any shorter context also stays hidden.
theorem zero_penalty_shorter_ctx_hidden (gdnUs slopeUsPerK c1 c2 gpuUs : Nat)
    (hc1 : c1 > 0) (hle : c1 <= c2)
    (h : zeroPenaltyCtxHiddenOk gdnUs slopeUsPerK c2 gpuUs = true) :
    zeroPenaltyCtxHiddenOk gdnUs slopeUsPerK c1 gpuUs = true := by
  unfold zeroPenaltyCtxHiddenOk at *
  simp only [Bool.and_eq_true, decide_eq_true_eq] at *
  have hmul : slopeUsPerK * c1 <= slopeUsPerK * c2 := Nat.mul_le_mul_left _ hle
  omega

-- Theorem 10: Zero-penalty hiding implies heterogeneous wall-clock equals GPU wall-clock.
theorem zero_penalty_wall_equals_gpu (gdnUs slopeUsPerK ctxK gpuUs : Nat)
    (h : zeroPenaltyCtxHiddenOk gdnUs slopeUsPerK ctxK gpuUs = true) :
    max (gdnUs + slopeUsPerK * ctxK) gpuUs = gpuUs := by
  have hb := zero_penalty_stage0_hidden gdnUs slopeUsPerK ctxK gpuUs h
  omega

-- Theorem 11: Online cosine loss is monotonically non-increasing in cosine similarity.
theorem online_loss_antitone (c1 c2 : Nat) (hle : c1 <= c2) :
    onlineLossBps c2 <= onlineLossBps c1 := by
  unfold onlineLossBps bpsScale
  split <;> split <;> omega

end KontinuumEmmuOnlineExfoldSlc

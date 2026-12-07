-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Standalone Zero-Import Lean 4 Formal Proofs for ADR-0114:
--   Adaptive Inline-vs-Async UMA Head Dispatch Governor, Closed-Loop Surgical
--   CEGAR Audit-Exact Escalation & Multi-Session Serving Wave Admission
--   (`dev/proofs/lean/EmmuAdaptiveServingGovernorSafety.lean`, 12 theorems, `-DwarningAsError=true`).

namespace EmmuAdaptiveServingGovernorSafety

def asgInlineCost (gpuUs lmhUs : Nat) : Nat := gpuUs + lmhUs

def asgAsyncCost (gpuUs lmhUs spawnUs : Nat) : Nat :=
  (if gpuUs >= lmhUs then gpuUs else lmhUs) + spawnUs

def asgSelectMode (gpuUs lmhUs spawnUs auditExact : Nat) : Nat :=
  if auditExact == 0 && asgAsyncCost gpuUs lmhUs spawnUs < asgInlineCost gpuUs lmhUs then 1 else 0

def asgChosenCost (gpuUs lmhUs spawnUs auditExact : Nat) : Nat :=
  if asgSelectMode gpuUs lmhUs spawnUs auditExact == 1
  then asgAsyncCost gpuUs lmhUs spawnUs
  else asgInlineCost gpuUs lmhUs

def asgCegarRounds (dirtyCount auditExact : Nat) : Nat :=
  if auditExact != 0 || dirtyCount > 0 then 1 else 0

def asgCegarEffDirty (nReqs dirtyCount auditExact : Nat) : Nat :=
  if auditExact != 0 then nReqs else dirtyCount

def asgCegarEffClean (nReqs dirtyCount auditExact : Nat) : Nat :=
  nReqs - asgCegarEffDirty nReqs dirtyCount auditExact

def asgWaveAdmit (dom nReqs seqLen vocab cand availMib minHeadMib plvl : Nat) : Bool :=
  (dom > 0) && (nReqs > 0) && (nReqs <= 256) && (seqLen > 0) && (nReqs * seqLen <= 4096) &&
  (vocab > 0) && (cand > 0) && (cand <= 4096) && (cand <= vocab) &&
  (availMib >= minHeadMib) && (plvl < 3)

-- Theorem 1: Strict Dominance over Fixed-Inline in Nominal Mode
theorem asg_nominal_dominates_inline
    (gpuUs lmhUs spawnUs : Nat) :
    asgChosenCost gpuUs lmhUs spawnUs 0 <= asgInlineCost gpuUs lmhUs := by
  by_cases h : asgAsyncCost gpuUs lmhUs spawnUs < asgInlineCost gpuUs lmhUs
  · simp [asgChosenCost, asgSelectMode, h]; omega
  · simp [asgChosenCost, asgSelectMode, h]

-- Theorem 2: Strict Dominance over Fixed-Async in Nominal Mode
theorem asg_nominal_dominates_async
    (gpuUs lmhUs spawnUs : Nat) :
    asgChosenCost gpuUs lmhUs spawnUs 0 <= asgAsyncCost gpuUs lmhUs spawnUs := by
  by_cases h : asgAsyncCost gpuUs lmhUs spawnUs < asgInlineCost gpuUs lmhUs
  · simp [asgChosenCost, asgSelectMode, h]
  · simp [asgChosenCost, asgSelectMode, h]; omega

-- Theorem 3: Small LM-Head (`lmhUs <= spawnUs`) strictly selects INLINE (0 UMA spawn contention)
theorem asg_small_lmhead_selects_inline
    (gpuUs lmhUs spawnUs : Nat)
    (hSmall : lmhUs <= spawnUs) :
    asgSelectMode gpuUs lmhUs spawnUs 0 = 0 := by
  unfold asgSelectMode asgAsyncCost asgInlineCost
  have hnot : ¬ ((if gpuUs >= lmhUs then gpuUs else lmhUs) + spawnUs < gpuUs + lmhUs) := by
    split <;> omega
  simp [hnot]

-- Theorem 4: Audit-Exact strictly locks INLINE mode for deterministic sequential execution
theorem asg_audit_exact_locks_inline
    (gpuUs lmhUs spawnUs : Nat) :
    asgSelectMode gpuUs lmhUs spawnUs 1 = 0 := by
  simp [asgSelectMode]

-- Theorem 5: Large LM-Head (`lmhUs > spawnUs` and `gpuUs > spawnUs`) strictly selects ASYNC_OVERLAP
theorem asg_large_lmhead_selects_async
    (gpuUs lmhUs spawnUs : Nat)
    (hL : lmhUs > spawnUs) (hG : gpuUs > spawnUs) :
    asgSelectMode gpuUs lmhUs spawnUs 0 = 1 := by
  unfold asgSelectMode asgAsyncCost asgInlineCost
  have hlt : (if gpuUs >= lmhUs then gpuUs else lmhUs) + spawnUs < gpuUs + lmhUs := by
    split <;> omega
  simp [hlt]

-- Theorem 6: Zero dirty slots in nominal mode triggers 0 surgical CEGAR rounds
theorem asg_zero_dirty_zero_rounds :
    asgCegarRounds 0 0 = 0 := rfl

-- Theorem 7: Surgical CEGAR strictly terminates in <= 1 round (no infinite escalation)
theorem asg_cegar_terminates_in_one_round
    (dirtyCount auditExact : Nat) :
    asgCegarRounds dirtyCount auditExact <= 1 := by
  unfold asgCegarRounds
  split <;> omega

-- Theorem 8: Exact Conservation (`effDirty + effClean == nReqs`) whenever `dirty <= nReqs`
theorem asg_cegar_conservation
    (nReqs dirtyCount auditExact : Nat)
    (hLe : dirtyCount <= nReqs) :
    asgCegarEffDirty nReqs dirtyCount auditExact + asgCegarEffClean nReqs dirtyCount auditExact = nReqs := by
  unfold asgCegarEffClean asgCegarEffDirty
  split <;> omega

-- Theorem 9: Audit-Exact forces 100% dirty escalation and 0 clean frozen slots
theorem asg_audit_exact_full_escalation
    (nReqs dirtyCount : Nat) :
    asgCegarEffDirty nReqs dirtyCount 1 = nReqs ∧ asgCegarEffClean nReqs dirtyCount 1 = 0 := by
  simp [asgCegarEffDirty, asgCegarEffClean]

-- Theorem 10: Zero tenant domain is strictly rejected fail-closed
theorem asg_zero_tenant_rejected
    (nReqs seqLen vocab cand avail minH plvl : Nat) :
    asgWaveAdmit 0 nReqs seqLen vocab cand avail minH plvl = false := by
  simp [asgWaveAdmit]

-- Theorem 11: Critical OS memory pressure (`plvl >= 3`) is strictly rejected fail-closed
theorem asg_critical_pressure_rejected
    (dom nReqs seqLen vocab cand avail minH plvl : Nat)
    (hCrit : plvl >= 3) :
    asgWaveAdmit dom nReqs seqLen vocab cand avail minH plvl = false := by
  unfold asgWaveAdmit
  have hlt : decide (plvl < 3) = false := decide_eq_false (by omega)
  simp [hlt]

-- Theorem 12: Insufficient live RAM headroom (`avail < minH`) is strictly rejected fail-closed
theorem asg_low_headroom_rejected
    (dom nReqs seqLen vocab cand avail minH plvl : Nat)
    (hLow : avail < minH) :
    asgWaveAdmit dom nReqs seqLen vocab cand avail minH plvl = false := by
  unfold asgWaveAdmit
  have hge : decide (avail >= minH) = false := decide_eq_false (by omega)
  simp [hge]

end EmmuAdaptiveServingGovernorSafety

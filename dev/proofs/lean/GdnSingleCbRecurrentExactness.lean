-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Formal Safety & Exactness Proofs for Recurrent-Safe Single-CB Metal 3
-- GPU-Resident Split-MoE Indirect Dispatch (`Qwen4-35B-A3B` & hybrid GDN/PLE/QSA).
--
-- Mirrors:
--   - `runtime/wavefront/features/elastic-wavefront-moe/slab-convergence.ss`
--   - `runtime/wavefront/expert-slab-split-ind.ss`
--   - `kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-ind-tiles.ss`
--
-- Zero `sorry`, zero custom axioms.

namespace Kontinuum.GdnSingleCbRecurrentExactness

-- 1. Core Algebraic Predicates (1-to-1 mirror of `slab-convergence.ss`)

def bklFloorQ16 : Nat := 39322
def argmaxFloorQ16 : Nat := 52429

def clampPct (lo hi x : Nat) : Nat :=
  Nat.max lo (Nat.min hi x)

def liveSingleCbB1CertAdmissible
    (batch cap nExperts floorQ16 bklMinPct exactMinPct : Nat) : Bool :=
  decide (1 ≤ batch ∧ batch ≤ 16 ∧ nExperts > 0 ∧ cap > 0) &&
  let reqPct :=
    if batch > 1 then 25
    else if floorQ16 ≤ bklFloorQ16 then clampPct 25 100 bklMinPct
    else clampPct 50 100 exactMinPct
  decide (cap * 100 ≥ nExperts * reqPct)

def liveRecurrentSplitSingleCbAdmissible
    (closed hasRecurrent splitIndReady gatedRecReady : Bool)
    (batch cap nExperts floorQ16 cooldownLeft bklMinPct exactMinPct : Nat) : Bool :=
  (!closed) && splitIndReady && ((!hasRecurrent) || gatedRecReady) &&
  decide (batch = 1) && decide (cooldownLeft = 0) &&
  liveSingleCbB1CertAdmissible 1 cap nExperts floorQ16 bklMinPct exactMinPct

def liveRecurrentSplitUnbindOrderSafe
    (gCleared uCleared dCleared unbindCalled : Bool) : Bool :=
  (!unbindCalled) || (gCleared && uCleared && dCleared)

def liveRecurrentSplitRecoveryBounds
    (prevEndOp moeEntryOp routerOp layerEndOp blkHi : Nat) : Bool :=
  decide (moeEntryOp > prevEndOp ∧ moeEntryOp ≤ routerOp ∧
          layerEndOp > routerOp ∧ layerEndOp ≤ blkHi)

def b1SafeFloorQ16 (rawFloorQ16 cap nExperts minCapPct : Nat) : Nat :=
  if nExperts > 0 ∧ rawFloorQ16 < argmaxFloorQ16 ∧ cap * 100 < nExperts * minCapPct then
    argmaxFloorQ16
  else
    rawFloorQ16

-- 2. Formal Execution Model of Gated Single-CB + Post-A_m In-Place Recovery

/-- Number of times layer `l`'s stateful Attn/GDN/PLE half `A_l` executes during
    one gated Single-CB pass `[0 .. nl-1]` with first miss at `missOpt`, followed
    by post-`A_m` residual restore (`M_m` only) and gated resume `[m+1 .. nl-1]`. -/
def gatedCbAttnExecCount (missOpt : Option Nat) (l : Nat) : Nat :=
  match missOpt with
  | none => 1
  | some m =>
    if l < m then 1            -- executed in CB before miss, never re-run
    else if l = m then 1       -- A_m ran once before save_res[m]; recovery runs M_m only
    else 0                     -- l > m: miss_flag != 0 gated A_l off in CB1

/-- Execution count of `A_l` during the resume phase after recovering `M_m`. -/
def resumePhaseAttnExecCount (missOpt : Option Nat) (l : Nat) : Nat :=
  match missOpt with
  | none => 0
  | some m =>
    if l > m then 1            -- cleanly executed once in resumed CB2 / exact tail
    else 0                     -- l <= m never re-executed

/-- Total `A_l` executions across gated CB + exact recovery + resume. -/
def totalAttnExecCount (missOpt : Option Nat) (l : Nat) : Nat :=
  gatedCbAttnExecCount missOpt l + resumePhaseAttnExecCount missOpt l

/-- Buggy un-gated CB model (for `[RED-NEG-RSPLIT-1]`): `l > m` still runs `A_l` in CB1
    AND again in resume phase! -/
def ungatedTotalAttnExecCount (m l : Nat) : Nat :=
  1 + (if l > m then 1 else 0)

/-- Buggy pre-`A_m` checkpoint recovery model (`[RED-NEG-RSPLIT-2]`): re-runs `A_m`! -/
def preAttnRecoveryTotalExecCount (m l : Nat) : Nat :=
  if l = m then 2 else 1

-- 3. Unbounded Theorems (S1..S8)

theorem rec_split_single_cb_requires_b1
    (closed hasRec splitOk gatedOk : Bool)
    (batch cap nExperts floorQ16 cd bklPct exPct : Nat)
    (hB : batch ≠ 1) :
    liveRecurrentSplitSingleCbAdmissible closed hasRec splitOk gatedOk
      batch cap nExperts floorQ16 cd bklPct exPct = false := by
  unfold liveRecurrentSplitSingleCbAdmissible
  simp [hB]

theorem rec_split_single_cb_requires_gated_rec
    (closed splitOk : Bool)
    (batch cap nExperts floorQ16 cd bklPct exPct : Nat) :
    liveRecurrentSplitSingleCbAdmissible closed true splitOk false
      batch cap nExperts floorQ16 cd bklPct exPct = false := by
  unfold liveRecurrentSplitSingleCbAdmissible
  simp

theorem rec_split_single_cb_respects_residency_floor
    (closed hasRec splitOk gatedOk : Bool)
    (cap nExperts floorQ16 cd bklPct exPct : Nat)
    (hAdm : liveRecurrentSplitSingleCbAdmissible closed hasRec splitOk gatedOk
              1 cap nExperts floorQ16 cd bklPct exPct = true) :
    cap * 100 ≥ nExperts * (if floorQ16 ≤ bklFloorQ16 then clampPct 25 100 bklPct
                            else clampPct 50 100 exPct) := by
  unfold liveRecurrentSplitSingleCbAdmissible liveSingleCbB1CertAdmissible at hAdm
  simp only [Bool.and_eq_true, decide_eq_true_eq] at hAdm
  simpa using hAdm.2.2

theorem rec_split_single_exec_invariant (missOpt : Option Nat) (l : Nat) :
    totalAttnExecCount missOpt l = 1 := by
  cases missOpt with
  | none =>
    simp [totalAttnExecCount, gatedCbAttnExecCount, resumePhaseAttnExecCount]
  | some m =>
    unfold totalAttnExecCount gatedCbAttnExecCount resumePhaseAttnExecCount
    by_cases hlt : l < m
    · have hne : ¬ (l = m) := Nat.ne_of_lt hlt
      have hgt : ¬ (l > m) := Nat.not_lt.mpr (Nat.le_of_lt hlt)
      simp [hlt, hgt]
    · by_cases heq : l = m
      · subst heq
        simp
      · have hgt : l > m := Nat.lt_of_le_of_ne (Nat.not_lt.mp hlt) (Ne.symm heq)
        simp [hlt, heq, hgt]

theorem rec_split_post_miss_zero_mutation (m l : Nat) (hgt : l > m) :
    gatedCbAttnExecCount (some m) l = 0 := by
  have hlt : ¬ (l < m) := Nat.not_lt.mpr (Nat.le_of_lt hgt)
  have hne : ¬ (l = m) := Nat.ne_of_gt hgt
  simp [gatedCbAttnExecCount, hlt, hne]

theorem rec_split_recovery_starts_strictly_after_attn
    (prevEnd moeEntry routerOp layerEnd blkHi : Nat)
    (hValid : liveRecurrentSplitRecoveryBounds prevEnd moeEntry routerOp layerEnd blkHi = true) :
    moeEntry > prevEnd ∧ layerEnd > routerOp := by
  unfold liveRecurrentSplitRecoveryBounds at hValid
  simp only [decide_eq_true_eq] at hValid
  exact ⟨hValid.1, hValid.2.2.1⟩

theorem rec_split_3tensor_unbind_before_free
    (g u d : Bool)
    (hSafe : liveRecurrentSplitUnbindOrderSafe g u d true = true) :
    g = true ∧ u = true ∧ d = true := by
  unfold liveRecurrentSplitUnbindOrderSafe at hSafe
  simp only [Bool.not_true, Bool.false_or, Bool.and_eq_true] at hSafe
  exact ⟨hSafe.1.1, hSafe.1.2, hSafe.2⟩

theorem rec_split_b1_floor_preserves_tight_uma_safety :
    b1SafeFloorQ16 bklFloorQ16 64 256 32 = argmaxFloorQ16 ∧
    b1SafeFloorQ16 bklFloorQ16 47 128 32 = bklFloorQ16 ∧
    b1SafeFloorQ16 bklFloorQ16 123 256 32 = bklFloorQ16 := by
  decide

-- 4. Adversarial Counterexample Refutations ([RED-NEG-RSPLIT-1..6])

theorem red_neg_rsplit_1_ungated_gdn_double_exec :
    ungatedTotalAttnExecCount 5 6 = 2 ∧ ungatedTotalAttnExecCount 5 6 ≠ 1 := by
  decide

theorem red_neg_rsplit_2_pre_attn_recovery_double_exec :
    preAttnRecoveryTotalExecCount 5 5 = 2 ∧ preAttnRecoveryTotalExecCount 5 5 ≠ 1 := by
  decide

theorem red_neg_rsplit_3_batch_b2_rejected :
    liveRecurrentSplitSingleCbAdmissible false true true true 2 123 256 bklFloorQ16 0 32 75 = false := by
  decide

theorem red_neg_rsplit_4_partial_up_unbind_rejected :
    liveRecurrentSplitUnbindOrderSafe true false true true = false := by
  decide

theorem red_neg_rsplit_5_low_residency_25pct_rejected :
    liveRecurrentSplitSingleCbAdmissible false true true true 1 64 256 bklFloorQ16 0 32 75 = false := by
  decide

theorem red_neg_rsplit_6_missing_gated_rec_rejected :
    liveRecurrentSplitSingleCbAdmissible false true true false 1 123 256 bklFloorQ16 0 32 75 = false := by
  decide

end Kontinuum.GdnSingleCbRecurrentExactness

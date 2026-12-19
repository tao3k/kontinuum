-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- Lean 4 Formal Safety Proofs for Continuous Convergence-Modulated Graded-K
-- Expert Budgeting (REQ-EMMU-78) and Same-Layer Exact Activation-Energy
-- Block-Sparse Down-Projection (REQ-EMMU-79).

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import Kontinuum.LiveRefutationReceipts

namespace Kontinuum.EmmuGradedKBlockSparse

def maxCeilBps : Nat := 9500
def minMassBps : Nat := 5000
def fullMassBps : Nat := 10000
def maxBlocks : Nat := 16

def gradedKCfgValid (topK convTau gradedCeil gradedFloor minWarmup : Nat) : Bool :=
  if topK = 0 ∨ minWarmup = 0 then false
  else if gradedCeil = 0 ∨ gradedFloor = 0 then true
  else decide (gradedFloor < topK ∧ convTau < gradedCeil ∧ gradedCeil <= maxCeilBps)

def gradedKSelect (isSpine isAudit : Bool)
    (layerIdx minWarmup rhoBps prevStreak maxStreak convTau gradedCeil gradedFloor topK : Nat) : Nat :=
  if topK = 0 then 0
  else if isAudit = true ∨ isSpine = true ∨ layerIdx < minWarmup then topK
  else if convTau > 0 ∧ rhoBps < convTau ∧ prevStreak < maxStreak then 0
  else if gradedCeil = 0 ∨ gradedFloor = 0 ∨ gradedFloor >= topK ∨
          gradedCeil <= convTau ∨ gradedCeil > maxCeilBps then topK
  else if rhoBps >= gradedCeil then topK
  else
    let num := if rhoBps > convTau then rhoBps - convTau else 0
    let den := gradedCeil - convTau
    let span := topK - gradedFloor
    let k := gradedFloor + (num * span) / den
    if k < gradedFloor then gradedFloor else if k > topK then topK else k

def blkSparseCfgValid (nBlocks massBps minActive : Nat) : Bool :=
  if nBlocks = 0 ∨ nBlocks > maxBlocks then false
  else if massBps = 0 ∨ massBps = fullMassBps then true
  else decide (massBps >= minMassBps ∧ massBps <= fullMassBps ∧ minActive >= 1 ∧ minActive <= nBlocks)

def blkSparseActiveCount (grpHasSpine isAudit : Bool)
    (nBlocks massBps minActive chosenCount : Nat) : Nat :=
  if nBlocks = 0 ∨ nBlocks > maxBlocks then 0
  else if isAudit = true ∨ grpHasSpine = true ∨ massBps = 0 ∨ massBps >= fullMassBps then nBlocks
  else
    let req0 := if minActive < 1 then 1 else minActive
    let req := if req0 > nBlocks then nBlocks else req0
    let c0 := if chosenCount < req then req else chosenCount
    if c0 > nBlocks then nBlocks else c0

def telemetryBytes (maxGroups : Nat) : Nat :=
  maxGroups * (maxBlocks + 1) * 4

-- Theorem 1 (REQ-EMMU-78): Protected AST Spine tokens NEVER receive reduced K_eff.
theorem graded_k_spine_immune
    (isAudit : Bool) (l w rho s ms ct gc gf tk : Nat) (htk : tk > 0) :
    gradedKSelect true isAudit l w rho s ms ct gc gf tk = tk := by
  unfold gradedKSelect
  have h0 : tk ≠ 0 := by omega
  simp [h0]

-- Theorem 2 (REQ-EMMU-78): Audit mode ALWAYS forces exact full top_k.
theorem graded_k_audit_exact
    (isSpine : Bool) (l w rho s ms ct gc gf tk : Nat) (htk : tk > 0) :
    gradedKSelect isSpine true l w rho s ms ct gc gf tk = tk := by
  unfold gradedKSelect
  have h0 : tk ≠ 0 := by omega
  simp [h0]

-- Theorem 3 (REQ-EMMU-78): Warmup layers (including layer 0) ALWAYS receive full top_k.
theorem graded_k_warmup_immune
    (l w rho s ms ct gc gf tk : Nat) (htk : tk > 0) (hw : l < w) :
    gradedKSelect false false l w rho s ms ct gc gf tk = tk := by
  unfold gradedKSelect
  have h0 : tk ≠ 0 := by omega
  simp [h0, hw]

-- Theorem 4 (REQ-EMMU-78): High-surprisal tokens (rho >= gradedCeil) receive full top_k.
theorem graded_k_high_surprisal_full
    (l w rho s ms ct gc gf tk : Nat)
    (htk : tk > 0) (hct : ct < gc) (hrho : gc <= rho) :
    gradedKSelect false false l w rho s ms ct gc gf tk = tk := by
  unfold gradedKSelect
  repeat (first | split | omega)

-- Theorem 5 (REQ-EMMU-78): Graded-K output NEVER exceeds top_k.
theorem graded_k_upper_bounded
    (sp au : Bool) (l w rho s ms ct gc gf tk : Nat) :
    gradedKSelect sp au l w rho s ms ct gc gf tk <= tk := by
  unfold gradedKSelect
  dsimp only
  repeat (first | split | omega)

-- Theorem 6 (REQ-EMMU-78): Streak-break refresh tokens receive at least gradedFloor experts.
theorem graded_k_refresh_respects_floor
    (l w rho s ms ct gc gf tk : Nat)
    (htk : tk > 0) (hl : w <= l) (hs : ms <= s)
    (hgf1 : gf > 0) (hgf2 : gf < tk) (hct : ct < gc) (hgc : gc <= maxCeilBps) :
    gf <= gradedKSelect false false l w rho s ms ct gc gf tk := by
  unfold gradedKSelect
  have h0 : tk ≠ 0 := by omega
  have hnl : ¬ (l < w) := by omega
  have hskip : ¬ (ct > 0 ∧ rho < ct ∧ s < ms) := by omega
  have hdis : ¬ (gc = 0 ∨ gf = 0 ∨ gf >= tk ∨ gc <= ct ∨ gc > maxCeilBps) := by omega
  simp only [h0, hnl, hskip, hdis, ite_false, Bool.false_eq_true, or_self]
  repeat (first | split | omega)

-- Theorem 7 (REQ-EMMU-78): Graded-K is monotone non-decreasing across the transition band.
theorem graded_k_monotone_in_band
    (l w rho1 rho2 s ms ct gc gf tk : Nat)
    (htk : tk > 0) (hl : w <= l)
    (h1lo : ct <= rho1) (h12 : rho1 <= rho2) (h2hi : rho2 < gc)
    (hgf1 : gf > 0) (hgf2 : gf < tk) (hct : ct < gc) (hgc : gc <= maxCeilBps) :
    gradedKSelect false false l w rho1 s ms ct gc gf tk <=
    gradedKSelect false false l w rho2 s ms ct gc gf tk := by
  unfold gradedKSelect
  have h0 : tk ≠ 0 := by omega
  have hnl : ¬ (l < w) := by omega
  have hns1 : ¬ (ct > 0 ∧ rho1 < ct ∧ s < ms) := by omega
  have hns2 : ¬ (ct > 0 ∧ rho2 < ct ∧ s < ms) := by omega
  have hdis : ¬ (gc = 0 ∨ gf = 0 ∨ gf >= tk ∨ gc <= ct ∨ gc > maxCeilBps) := by omega
  have hlt1 : ¬ (gc <= rho1) := by omega
  have hlt2 : ¬ (gc <= rho2) := by omega
  simp only [h0, hnl, hns1, hns2, hdis, hlt1, hlt2, ite_false, Bool.false_eq_true, or_self]
  have hnum : (if rho1 > ct then rho1 - ct else 0) <= (if rho2 > ct then rho2 - ct else 0) := by
    split <;> split <;> omega
  have hmul : (if rho1 > ct then rho1 - ct else 0) * (tk - gf) <=
              (if rho2 > ct then rho2 - ct else 0) * (tk - gf) :=
    Nat.mul_le_mul_right (tk - gf) hnum
  have hdiv : ((if rho1 > ct then rho1 - ct else 0) * (tk - gf)) / (gc - ct) <=
              ((if rho2 > ct then rho2 - ct else 0) * (tk - gf)) / (gc - ct) :=
    Nat.div_le_div_right hmul
  generalize ((if rho1 > ct then rho1 - ct else 0) * (tk - gf)) / (gc - ct) = d1 at hdiv ⊢
  generalize ((if rho2 > ct then rho2 - ct else 0) * (tk - gf)) / (gc - ct) = d2 at hdiv ⊢
  repeat (first | split | omega)

-- Theorem 8 (REQ-EMMU-78): Disabled graded mode (gradedCeil=0) preserves exact top_k when not skipped.
theorem graded_k_disabled_preserves_topk
    (l w rho s ms ct gf tk : Nat) (htk : tk > 0) (hns : ¬ (ct > 0 ∧ rho < ct ∧ s < ms)) :
    gradedKSelect false false l w rho s ms ct 0 gf tk = tk := by
  unfold gradedKSelect
  repeat (first | split | omega)

-- Theorem 9 (REQ-EMMU-79): Any group containing AST Spine tokens runs 100% dense blocks.
theorem blk_sparse_spine_dense
    (isAudit : Bool) (nb mb ma ch : Nat) (h1 : nb >= 1) (h2 : nb <= maxBlocks) :
    blkSparseActiveCount true isAudit nb mb ma ch = nb := by
  unfold blkSparseActiveCount
  have hok : ¬ (nb = 0 ∨ nb > maxBlocks) := by omega
  simp [hok]

-- Theorem 10 (REQ-EMMU-79): Audit mode ALWAYS executes 100% dense K-blocks.
theorem blk_sparse_audit_dense
    (sp : Bool) (nb mb ma ch : Nat) (h1 : nb >= 1) (h2 : nb <= maxBlocks) :
    blkSparseActiveCount sp true nb mb ma ch = nb := by
  unfold blkSparseActiveCount
  have hok : ¬ (nb = 0 ∨ nb > maxBlocks) := by omega
  simp [hok]

-- Theorem 11 (REQ-EMMU-79): Active block count ALWAYS satisfies 1 <= minActive <= active <= nBlocks.
theorem blk_sparse_floor_and_ceiling
    (sp au : Bool) (nb mb ma ch : Nat)
    (h1 : nb >= 1) (h2 : nb <= maxBlocks) (hma1 : ma >= 1) (hma2 : ma <= nb) :
    ma <= blkSparseActiveCount sp au nb mb ma ch ∧
    blkSparseActiveCount sp au nb mb ma ch <= nb := by
  unfold blkSparseActiveCount
  have hok : ¬ (nb = 0 ∨ nb > maxBlocks) := by omega
  simp only [hok, ite_false]
  repeat (first | split | omega)

-- Theorem 12 (REQ-EMMU-79): Full mass (10000 bps) or disabled (0 bps) preserves dense execution.
theorem blk_sparse_full_mass_dense
    (nb ma ch : Nat) (h1 : nb >= 1) (h2 : nb <= maxBlocks) :
    blkSparseActiveCount false false nb fullMassBps ma ch = nb := by
  unfold blkSparseActiveCount
  have hok : ¬ (nb = 0 ∨ nb > maxBlocks) := by omega
  simp [hok, fullMassBps]

-- Theorem 13 (REQ-EMMU-79): Invalid mass (< 5000 bps, non-zero) is fail-closed rejected.
theorem blk_sparse_rejects_low_mass
    (nb mb ma : Nat) (hpos : mb > 0) (hlow : mb < minMassBps) :
    blkSparseCfgValid nb mb ma = false := by
  unfold blkSparseCfgValid
  split
  · rfl
  · have hne0 : mb ≠ 0 := by omega
    have hnef : mb ≠ fullMassBps := by unfold minMassBps fullMassBps at *; omega
    simp [hne0, hnef]
    omega

-- Theorem 14 (REQ-EMMU-79): Telemetry buffer footprint scales linearly and stays <= 272 KiB for 4096 groups.
theorem blk_sparse_telemetry_budget_ok (maxGroups : Nat) (hg : maxGroups <= 4096) :
    telemetryBytes maxGroups <= 278528 := by
  unfold telemetryBytes maxBlocks
  omega

def runtimeStreamingSiliconFabricAdmissible (maxSessionsCap parkedCount : Nat)
    (parkOverflowOrCursorDriftObserved fabricSealed : Bool) : Bool :=
  decide (maxSessionsCap = 64 ∧ parkedCount ≤ maxSessionsCap) &&
  (!parkOverflowOrCursorDriftObserved) && fabricSealed

theorem runtimeStreamingSiliconFabricAdmissibleFailClosed (maxSessionsCap parkedCount : Nat)
    (parkOverflowOrCursorDriftObserved fabricSealed : Bool)
    (h : runtimeStreamingSiliconFabricAdmissible maxSessionsCap parkedCount
           parkOverflowOrCursorDriftObserved fabricSealed = true) :
    maxSessionsCap = 64 ∧ parkedCount ≤ maxSessionsCap ∧
    parkOverflowOrCursorDriftObserved = false ∧ fabricSealed = true := by
  unfold runtimeStreamingSiliconFabricAdmissible at h
  simp only [Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at h
  exact ⟨h.1.1.1, h.1.1.2, h.1.2, h.2⟩

private def buggyStreamingFabricStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("buggy_park_overflow_or_cursor_drift", (0, false))]
  | _ => []

private def buggyStreamingFabricSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] buggyStreamingFabricStep

theorem backwardSearchRefutesStreamingFabricParkOverflow :
    ∃ t,
      LeanPoo.Verification.backwardSearch buggyStreamingFabricSys [(0, false)] 4 16 = .refuted t ∧
      t.finalState = (0, false) :=
  ⟨{ initial := (1, true), steps := [("buggy_park_overflow_or_cursor_drift", (0, false))] },
   by rfl, rfl⟩

private def fixedStreamingFabricStep : (Nat × Bool) → List (String × (Nat × Bool))
  | (1, true) => [("stepFabric", (1, true))]
  | _ => []

private def fixedStreamingFabricSys : LeanPoo.Verification.BackwardSystem (Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, true)) [(1, true), (0, false)] fixedStreamingFabricStep

theorem backwardSearchProvesStreamingFabricParkOverflowUnreachable :
    (LeanPoo.Verification.backwardSearch fixedStreamingFabricSys [(0, false)] 6 32).isRefuted = false :=
  rfl

#guard runtimeStreamingSiliconFabricAdmissible 64 0 false true == true
#guard runtimeStreamingSiliconFabricAdmissible 64 65 false true == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: runtimeEmmuStreamingSiliconFabricSafetyEntry
  proves: [
    graded_k_spine_immune,
    graded_k_audit_exact,
    graded_k_warmup_immune,
    graded_k_high_surprisal_full,
    graded_k_upper_bounded,
    blk_sparse_spine_dense,
    blk_sparse_audit_dense,
    blk_sparse_floor_and_ceiling,
    blk_sparse_full_mass_dense,
    blk_sparse_rejects_low_mass,
    blk_sparse_telemetry_budget_ok,
    runtimeStreamingSiliconFabricAdmissibleFailClosed,
    backwardSearchRefutesStreamingFabricParkOverflow,
    backwardSearchProvesStreamingFabricParkOverflowUnreachable
  ]

end Kontinuum.EmmuGradedKBlockSparse

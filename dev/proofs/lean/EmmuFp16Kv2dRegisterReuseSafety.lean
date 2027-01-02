-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
import LeanPoo.Verification.BackwardSearch
import LeanPoo.Object.CodeContractSyntax
import LiveRefutationReceipts
/-
  ADR-0101 Formal Proof Suite & `profiles/inference/configs.ss`
  (`inference-profile-bundle-mop-and-patch-safety`).
-/

namespace Kontinuum.EmmuFp16Kv2dRegisterReuseSafety

/-- GQA 2-QHead pair slice validity: `gqaRatio = nQ / nKv` is even >= 2 and `pLo <= pHi <= nQ/2`. -/
def pairSliceValid (pLo pHi nQ nKv : Nat) : Bool :=
  nKv > 0 && nQ > 0 && (nQ % nKv == 0) &&
  (let r := nQ / nKv; r >= 2 && r % 2 == 0) &&
  pLo <= pHi && pHi <= nQ / 2

/-- Both heads `2*p` and `2*p+1` in a valid pair map to the EXACT SAME `kv_head`. -/
def kvHeadOf (qh nQ nKv : Nat) : Nat := qh / (nQ / nKv)

/-- FP16 Plane-B byte footprint vs FP32 Plane-B byte footprint. -/
def fp16Bytes (nKv nBlk blkTok hd : Nat) : Nat := nKv * nBlk * blkTok * hd * 2
def fp32Bytes (nKv nBlk blkTok hd : Nat) : Nat := nKv * nBlk * blkTok * hd * 4

/-- 2D KV-load count (`ceil(B/4) * (nQ/2) * nKept`) vs naive per-(query, qhead, block) loads. -/
def loads2d (B nQ nKept : Nat) : Nat := ((B + 3) / 4) * (nQ / 2) * nKept
def loadsNaive (B nQ nBlk : Nat) : Nat := B * nQ * nBlk

/-- Fail-closed FP16 Plane-B read guard: Weaver match, Seqlock clean, and visible. -/
def blockSafeToRead (blkDom waveDom seqVer : Nat) (visAny : Bool) : Bool :=
  waveDom > 0 && blkDom == waveDom && (seqVer % 4 == 0) && visAny

/-- Theorem 1: FP16 Plane-B halves DRAM footprint vs FP32 (`2 * fp16 = fp32`). -/
theorem thm_fp16_plane_b_halves_dram (nKv nBlk blkTok hd : Nat) :
    2 * fp16Bytes nKv nBlk blkTok hd = fp32Bytes nKv nBlk blkTok hd := by
  unfold fp16Bytes fp32Bytes
  omega

/-- Theorem 2: Even GQA ratio guarantees sibling pair `(2*p, 2*p+1)` shares ONE `kv_head`. -/
theorem thm_even_gqa_pair_shares_kv_head (p k : Nat) (_hk : k > 0) :
    (2 * p) / (2 * k) = (2 * p + 1) / (2 * k) := by
  rw [← Nat.div_div_eq_div_mul, ← Nat.div_div_eq_div_mul]
  congr 1
  omega

/-- Theorem 3: Qwen4-35B-A3B (`16Q/2KV`) full 8-pair slice is valid and saturates 8 P-cores. -/
theorem thm_qwen4_pair_slice_valid :
    pairSliceValid 0 8 16 2 = true := by
  decide

/-- Theorem 4: Gemma-4-26B-A4B-it (`16Q/8KV`) full 8-pair slice is valid and saturates 8 P-cores. -/
theorem thm_gemma4_pair_slice_valid :
    pairSliceValid 0 8 16 8 = true := by
  decide

/-- Theorem 5: Odd GQA ratio (`gqa = 3`) is strictly rejected fail-closed. -/
theorem thm_odd_gqa_rejected :
    pairSliceValid 0 3 6 2 = false := by
  decide

/-- Theorem 6: Out-of-bounds pair slice (`pHi > nQ/2`) is strictly rejected. -/
theorem thm_oob_pair_slice_rejected (pLo pHi nQ nKv : Nat) (hOob : pHi > nQ / 2) :
    pairSliceValid pLo pHi nQ nKv = false := by
  unfold pairSliceValid
  have hFalse : decide (pHi ≤ nQ / 2) = false := decide_eq_false (Nat.not_le_of_gt hOob)
  simp [hFalse]

/-- Theorem 7: Hidden blocks (`visAny = false`) are NEVER read from Plane-B (zero NaN leak). -/
theorem thm_hidden_block_zero_plane_b_read (blkDom waveDom seqVer : Nat) :
    blockSafeToRead blkDom waveDom seqVer false = false := by
  unfold blockSafeToRead
  simp

/-- Theorem 8: Cross-tenant or dirty Seqlock blocks are NEVER read from FP16 Plane-B. -/
theorem thm_dirty_or_cross_tenant_zero_read (blkDom waveDom seqVer : Nat) (v : Bool)
    (hBad : blkDom ≠ waveDom ∨ seqVer % 4 ≠ 0) :
    blockSafeToRead blkDom waveDom seqVer v = false := by
  unfold blockSafeToRead
  cases hBad with
  | inl hNe =>
    have hb : (blkDom == waveDom) = false := beq_false_of_ne hNe
    simp [hb]
  | inr hDir =>
    have hs : (seqVer % 4 == 0) = false := beq_false_of_ne hDir
    simp [hs]

/-- Theorem 9: Disjoint worker pair ranges `[lo1, hi1)` and `[lo2, hi2)` never alias Q-heads. -/
theorem thm_disjoint_pair_slices_disjoint_qheads (p1 p2 : Nat) (hLt : p1 < p2) :
    2 * p1 + 1 < 2 * p2 := by
  omega

/-- Theorem 10: Exact 256x compound DRAM reduction at `B=16, 16Q, 16/256` kept (FP16 + 8x 2D + 16x S32). -/
theorem thm_compound_256x_dram_reduction_qwen4_8k :
    256 * (loads2d 16 16 16 * 2) = loadsNaive 16 16 256 * 4 := by
  decide

/-! ## Code-Bound Inference Profile Bundle MOP & Hot-Swap Patch Safety
    (`profiles/inference/configs.ss`) -/

private def profileBundleGuardOk (gen specWindow dupKeys : Nat)
    (reqPoo reqAudit : Bool) : Bool :=
  decide (1 ≤ gen ∧ 1 ≤ specWindow ∧ specWindow ≤ 16 ∧ dupKeys = 0 ∧
          reqPoo = true ∧ reqAudit = true)

theorem profileBundleGuardFailClosed
    (gen specWindow dupKeys : Nat) (reqPoo reqAudit : Bool) :
    profileBundleGuardOk gen specWindow dupKeys reqPoo reqAudit = true ↔
      (1 ≤ gen ∧ 1 ≤ specWindow ∧ specWindow ≤ 16 ∧ dupKeys = 0 ∧
       reqPoo = true ∧ reqAudit = true) := by
  simp [profileBundleGuardOk, decide_eq_true_eq]

private def buggyBundleStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (1, 4, false) => [("applyHotSwapPatch", (2, 6, false))]
  | (2, 6, false) => [("buggy_floor_weaken_or_dup_patch", (3, 0, true))]
  | _ => []

private def buggyBundleSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 4, false))
    [(1, 4, false), (2, 6, false), (3, 0, true)]
    buggyBundleStep

theorem backwardSearchRefutesBundleBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyBundleSys [(3, 0, true)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (1, 4, false)
          , steps := [("applyHotSwapPatch", (2, 6, false)),
                      ("buggy_floor_weaken_or_dup_patch", (3, 0, true))] },
          by native_decide, rfl⟩

private def fixedBundleStep :
    (Nat × Nat × Bool) → List (String × (Nat × Nat × Bool))
  | (1, 4, false) => [("applyHotSwapPatch", (2, 6, false))]
  | (2, 6, false) => [("applyHotSwapPatch", (3, 8, false))]
  | _ => []

private def fixedBundleSys :
    LeanPoo.Verification.BackwardSystem (Nat × Nat × Bool) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (1, 4, false))
    [(1, 4, false), (2, 6, false), (3, 8, false), (3, 0, true)]
    fixedBundleStep

theorem backwardSearchProvesBundleBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedBundleSys [(3, 0, true)] 6 32).isRefuted = false :=
  rfl

#guard profileBundleGuardOk 2 6 0 true true == true
#guard profileBundleGuardOk 3 0 1 false false == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: inferenceProfileBundleMopAndPatchSafetyEntry
  proves: [
    thm_fp16_plane_b_halves_dram,
    thm_odd_gqa_rejected,
    profileBundleGuardFailClosed,
    backwardSearchRefutesBundleBypass,
    backwardSearchProvesBundleBypassUnreachable
  ]

end Kontinuum.EmmuFp16Kv2dRegisterReuseSafety

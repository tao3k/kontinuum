/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Lean 4 Formal Verification for:
    - REQ-EMMU-34: Apple Silicon Platform Mixed-Precision FP16-Input / FP32-Acc
                   K64 Double-Step Bank-Conflict-Free AMX Tile Contract
    - REQ-EMMU-35: Single-Read Super-Block Pair Decoding & Open Pareto
                   Split-N (M8/M16) + Split-M (M32/M64 N16) Multi-Strata Dispatch
-/

import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.BackwardSearch
import LiveRefutationReceipts

namespace EmmuAppleFp16AmxK64Safety

def tileK : Nat := 64
def sramStrideHalves : Nat := 72
def coreSramBytes : Nat := 32768
def halfSramCapBytes : Nat := 16384

def tgRowsOf (mCap : Nat) : Nat :=
  if mCap = 8 ∨ mCap = 16 then 32
  else if mCap = 32 ∨ mCap = 64 then 16
  else 0

def fp16K64SramBytes (mCap : Nat) : Nat :=
  let r := if tgRowsOf mCap = 0 then 16 else tgRowsOf mCap
  (mCap + 2 * r) * sramStrideHalves * 2 + mCap * 8

def selectGroupCap (b : Nat) : Nat :=
  if b = 0 then 0
  else if b ≤ 8 then 8
  else if b ≤ 16 then 16
  else if b ≤ 32 then 32
  else 64

/-- Theorem 1: All admitted Pareto M-strip regimes (M8, M16, M32 Split-M, M64 Split-M)
    satisfy `fp16K64SramBytes <= 16,384 B` (`>= 2` concurrent TGs per 32 KiB core),
    and M8 & M32 Split-M fit `>= 3` concurrent TGs per core. -/
theorem all_regimes_fit_two_tgs_per_core :
    fp16K64SramBytes 8 * 3 ≤ coreSramBytes ∧
    fp16K64SramBytes 16 * 2 ≤ coreSramBytes ∧
    fp16K64SramBytes 32 * 3 ≤ coreSramBytes ∧
    fp16K64SramBytes 64 * 2 ≤ coreSramBytes := by
  decide

/-- Theorem 2: In-place FP32 accumulator staging never overflows SRAM across
    Split-N (`wg_raw`/`wu_raw` for M8/M16) and Split-M (`x_raw` for M32/M64). -/
theorem inplace_fp32_output_staging_fits :
    (8 * 32 * 4 ≤ 32 * sramStrideHalves * 2) ∧
    (16 * 32 * 4 ≤ 32 * sramStrideHalves * 2) ∧
    (2 * 32 * 16 * 4 ≤ 32 * sramStrideHalves * 2) ∧
    (2 * 64 * 16 * 4 ≤ 64 * sramStrideHalves * 2) := by
  decide

/-- Theorem 3: Oversized M=128 regime is strictly rejected by the 16 KiB SRAM cap. -/
theorem oversized_m128_rejected :
    fp16K64SramBytes 128 > halfSramCapBytes ∧ tgRowsOf 128 = 0 := by
  decide

/-- Theorem 4: Bank-skewed stride (72 halves = 144 B) is strictly non-aligned
    with the 128 B SRAM bank cycle (144 mod 128 = 16 != 0). -/
theorem sram_stride_bank_skew_nonzero :
    (sramStrideHalves * 2) % 128 = 16 ∧
    (sramStrideHalves * 2) % 128 ≠ 0 := by
  decide

/-- Theorem 5: Every K64 super-block pair step maps `kPair` cleanly to
    256-weight super-block `kPair / 4` and consecutive sub-block pair
    `(2 * (kPair % 4), 2 * (kPair % 4) + 1)` with both `< 8`, sharing one
    32-byte `Q4_K` nibble chunk per pair. -/
theorem k64_pair_maps_to_shared_q4k_chunk (kPair : Nat) :
    let sb := kPair / 4
    let pairInSb := kPair % 4
    let ibEven := 2 * pairInSb
    let ibOdd := ibEven + 1
    sb * 8 + ibEven = kPair * 2 ∧
    ibEven / 2 = ibOdd / 2 ∧
    ibOdd < 8 := by
  dsimp only
  omega

/-- Theorem 6: K64 divides real official model hidden & FFN dimensions
    (Qwen4-35B-A3B: H=2048, F=512; Gemma-4-26B-A4B: H=2816, F=704) exactly,
    halving threadgroup barrier count vs K32. -/
theorem official_model_dims_divisible_by_k64 :
    2048 % tileK = 0 ∧ 512 % tileK = 0 ∧
    2816 % tileK = 0 ∧ 704 % tileK = 0 ∧
    (2048 / 64) * 2 = 2048 / 32 ∧
    (2816 / 64) * 2 = 2816 / 32 := by
  decide

/-- Theorem 7: Pareto group-cap selector always returns an admitted cap in
    `{8, 16, 32, 64}` for any positive batch size `b >= 1` within the 16 KiB SRAM cap. -/
theorem select_group_cap_total_and_bounded (b : Nat) (hb : b ≥ 1) :
    (selectGroupCap b = 8 ∨ selectGroupCap b = 16 ∨
     selectGroupCap b = 32 ∨ selectGroupCap b = 64) ∧
    fp16K64SramBytes (selectGroupCap b) ≤ halfSramCapBytes := by
  by_cases h8 : b ≤ 8
  · have h0 : b ≠ 0 := by omega
    simp [selectGroupCap, h0, h8, fp16K64SramBytes, tgRowsOf, sramStrideHalves, halfSramCapBytes]
  · by_cases h16 : b ≤ 16
    · have h0 : b ≠ 0 := by omega
      simp [selectGroupCap, h0, h8, h16, fp16K64SramBytes, tgRowsOf, sramStrideHalves, halfSramCapBytes]
    · by_cases h32 : b ≤ 32
      · have h0 : b ≠ 0 := by omega
        simp [selectGroupCap, h0, h8, h16, h32, fp16K64SramBytes, tgRowsOf, sramStrideHalves, halfSramCapBytes]
      · have h0 : b ≠ 0 := by omega
        simp [selectGroupCap, h0, h8, h16, h32, fp16K64SramBytes, tgRowsOf, sramStrideHalves, halfSramCapBytes]

/-- Decidable admissibility predicate for `compiler/abi/gvm-c-inline.ss` C11 ABI
    struct layout alignment, tail-padding bounds, and GVM `##c-code` arity cap. -/
def gvmCInlineAbiLayoutAdmissible (minAlign structAlign structSize tailPad fieldCount argCount : Nat) : Bool :=
  decide (minAlign > 0) && decide (structAlign > 0) && decide (structSize > 0) &&
  decide (structSize % structAlign = 0) && decide (tailPad < structAlign) &&
  decide (fieldCount > 0) && decide (argCount ≤ 64)

theorem gvmCInlineAbiLayoutFailClosed
    (minAlign structAlign structSize tailPad fieldCount argCount : Nat)
    (h : gvmCInlineAbiLayoutAdmissible minAlign structAlign structSize tailPad fieldCount argCount = true) :
    minAlign > 0 ∧ structAlign > 0 ∧ structSize > 0 ∧
      structSize % structAlign = 0 ∧ tailPad < structAlign ∧
      fieldCount > 0 ∧ argCount ≤ 64 := by
  unfold gvmCInlineAbiLayoutAdmissible at h
  simp only [Bool.and_eq_true, decide_eq_true_eq] at h
  exact ⟨h.1.1.1.1.1.1, h.1.1.1.1.1.2, h.1.1.1.1.2, h.1.1.1.2, h.1.1.2, h.1.2, h.2⟩

private def buggyGvmInlineStep :
    (Bool × Nat × Nat) → List (String × (Bool × Nat × Nat))
  | (true, 8, 16) => [("selectLayout", (true, 16, 32))]
  | (true, 16, 32) => [("buggy_non_pow2_align_or_dup_field", (false, 3, 10))]
  | _ => []

private def buggyGvmInlineSys :
    LeanPoo.Verification.BackwardSystem (Bool × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (true, 8, 16))
    [(true, 8, 16), (true, 16, 32), (false, 3, 10)]
    buggyGvmInlineStep

theorem backwardSearchRefutesGvmInlineBypass :
    ∃ tr, LeanPoo.Verification.backwardSearch buggyGvmInlineSys [(false, 3, 10)] 6 32 = .refuted tr ∧
      tr.steps.length = 2 := by
  refine ⟨{ initial := (true, 8, 16)
          , steps := [("selectLayout", (true, 16, 32)),
                      ("buggy_non_pow2_align_or_dup_field", (false, 3, 10))] },
          by native_decide, rfl⟩

private def fixedGvmInlineStep :
    (Bool × Nat × Nat) → List (String × (Bool × Nat × Nat))
  | (true, 8, 16) => [("selectLayout", (true, 8, 24))]
  | (true, 8, 24) => [("selectLayout", (true, 16, 32))]
  | _ => []

private def fixedGvmInlineSys :
    LeanPoo.Verification.BackwardSystem (Bool × Nat × Nat) String :=
  LeanPoo.Verification.BackwardSystem.ofForwardStep
    (fun s => s == (true, 8, 16))
    [(true, 8, 16), (true, 8, 24), (true, 16, 32), (false, 3, 10)]
    fixedGvmInlineStep

theorem backwardSearchProvesGvmInlineBypassUnreachable :
    (LeanPoo.Verification.backwardSearch fixedGvmInlineSys [(false, 3, 10)] 6 32).isRefuted = false :=
  rfl

#guard gvmCInlineAbiLayoutAdmissible 16 16 32 7 4 6 == true
#guard gvmCInlineAbiLayoutAdmissible 8 8 24 4 3 4 == true
#guard gvmCInlineAbiLayoutAdmissible 3 3 10 3 0 65 == false

open LeanPoo.Object.CodeContractSyntax in
open Kontinuum.LiveRefutationReceipts in
bind_code_contract realCodeContract
  entry: compilerGvmCInlineAbiLayoutAndCodeStmtSafetyEntry
  proves: [
    all_regimes_fit_two_tgs_per_core,
    inplace_fp32_output_staging_fits,
    oversized_m128_rejected,
    sram_stride_bank_skew_nonzero,
    k64_pair_maps_to_shared_q4k_chunk,
    official_model_dims_divisible_by_k64,
    select_group_cap_total_and_bounded,
    gvmCInlineAbiLayoutFailClosed,
    backwardSearchRefutesGvmInlineBypass,
    backwardSearchProvesGvmInlineBypassUnreachable
  ]

end EmmuAppleFp16AmxK64Safety

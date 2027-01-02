import LeanPoo.Object.CodeContractSyntax
import LeanPoo.Verification.AlgorithmicRefutation
import LiveRefutationReceipts

/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  ADR-0033: Zero-Inflation Per-Tensor Heterogeneous Mixed-Precision Frontier Safetensors
  (OCP MXFP4 + 2D Block-Scaled FP8 + BF16 + F16 + F32)

  Unbounded algebraic & structural theorems (Theorems 148--151), verified with
  zero unproven placeholders, zero external axioms, and `-DwarningAsError=true`:

    * Theorem 148 (`zero_inflation_native_bpw_strict_bound`):
      Every quantized or half-precision weight representation retained natively
      (`BF16`, `F16`, `2D Block-Scaled FP8_E4M3` with `br, bc >= 16`, and
      `OCP MXFP4` with `32 | cols`) occupies strictly fewer bytes than an
      F32-inflated weight buffer (`4 * rows * cols`).

    * Theorem 149 (`per_tensor_dispatch_priority_deterministic`):
      The 3-tier per-tensor Safetensors dtype resolver (`Tier 1: *.blocks+*.scales`
      > `Tier 2: F8_E4M3 + weight_scale_inv` > `Tier 3: BF16/F16/F32`) is total,
      deterministic, independent of layer-name strings, and fail-closed whenever
      required companion scale tensors are absent.

    * Theorem 150 (`moe_fp8_row_block_gcd_refinement`):
      For any stacked per-expert MoE FP8 weight `[E * R_e, C]` with nominal row
      block size `br > 0`, the refined row block size `br' = Nat.gcd R_e br`
      satisfies `0 < br' <= br`, `br' | R_e`, and `br' | (E * R_e)`, proving
      zero cross-expert scale-block aliasing.

    * Theorem 151 (`mixed_frontier_compression_monotonicity`):
      For any 3-zone frontier model partition (`E_bf16` BF16 elements,
      `E_fp8` 2D-FP8 elements with `br, bc >= 16`, and `E_mx4` MXFP4 elements
      with `32 | E_mx4` and `E_mx4 > 0`), total zero-inflation mixed storage
      is strictly smaller than both pure F32 storage and pure BF16 storage.
-/

namespace Kontinuum.MixedPrecisionFrontierSafetensors

/-- Native weight byte footprint for a 2D matrix `[rows, cols]`. -/
def f32Bytes (rows cols : Nat) : Nat := 4 * (rows * cols)
def bf16Bytes (rows cols : Nat) : Nat := 2 * (rows * cols)
def f16Bytes (rows cols : Nat) : Nat := 2 * (rows * cols)
def mxfp4Bytes (rows cols : Nat) : Nat := ((rows * cols) / 32) * 17

/-- Ceiling division `ceil(a / b)` for positive `b`. -/
def ceilDiv (a b : Nat) : Nat := (a + b - 1) / b

/-- Native byte footprint of 2D block-scaled FP8_E4M3 (`1 B/elem` + `4 B` F32 scale per `[br, bc]` tile). -/
def fp8BlockBytes (rows cols br bc : Nat) : Nat :=
  rows * cols + 4 * (ceilDiv rows br * ceilDiv cols bc)

private theorem ceilDiv_mul_le_two_mul {a b : Nat} (ha : 0 < a) (hb : 16 ≤ b) :
    2 * ceilDiv a b ≤ a + 1 := by
  unfold ceilDiv
  have hbpos : 0 < b := by omega
  have h1 : (a + b - 1) / b ≤ a / b + 1 := by
    have hnum : a + b - 1 ≤ a + b := by omega
    have hle : (a + b - 1) / b ≤ (a + b) / b := Nat.div_le_div_right hnum
    rw [Nat.add_div_right a hbpos] at hle
    exact hle
  have hcases : a / b = 0 ∨ 1 ≤ a / b := by
    cases hq : a / b with
    | zero => exact Or.inl rfl
    | succ k => exact Or.inr (Nat.succ_le_succ (Nat.zero_le k))
  cases hcases with
  | inl hz =>
    have hle1 : (a + b - 1) / b ≤ 1 := by omega
    omega
  | inr hge1 =>
    have hmul : 16 * (a / b) ≤ a := by
      have hm : b * (a / b) ≤ a := Nat.mul_div_le a b
      have hg : 16 * (a / b) ≤ b * (a / b) := Nat.mul_le_mul_right (a / b) hb
      exact Nat.le_trans hg hm
    omega

private theorem two_mul_ceilDiv_le_self {x b : Nat} (hx : 4 ≤ x) (hb : 16 ≤ b) :
    2 * ceilDiv x b ≤ x := by
  unfold ceilDiv
  have hbpos : 0 < b := by omega
  have hcases : x / b = 0 ∨ 1 ≤ x / b := by
    cases hq : x / b with
    | zero => exact Or.inl rfl
    | succ k => exact Or.inr (Nat.succ_le_succ (Nat.zero_le k))
  cases hcases with
  | inl hz =>
    have hlt : x < b := (Nat.div_eq_zero_iff_lt hbpos).mp hz
    have hle1 : (x + b - 1) / b ≤ 1 := by
      have hnum : x + b - 1 < 2 * b := by omega
      have hdiv : (x + b - 1) / b < 2 := by
        rw [Nat.div_lt_iff_lt_mul hbpos]
        omega
      omega
    omega
  | inr hge1 =>
    have hnum : x + b - 1 ≤ x + b := by omega
    have hle : (x + b - 1) / b ≤ (x + b) / b := Nat.div_le_div_right hnum
    rw [Nat.add_div_right x hbpos] at hle
    have hmul : 16 * (x / b) ≤ x := by
      have hm : b * (x / b) ≤ x := Nat.mul_div_le x b
      have hg : 16 * (x / b) ≤ b * (x / b) := Nat.mul_le_mul_right (x / b) hb
      exact Nat.le_trans hg hm
    omega

private theorem four_mul_eq_two_mul_two (u v : Nat) :
    4 * (u * v) = (2 * u) * (2 * v) := by
  have h : (2 * u) * (2 * v) = 2 * (2 * (u * v)) := by
    simp [Nat.mul_assoc, Nat.mul_left_comm]
  omega

/-- Auxiliary: for `br, bc >= 16` and `rows, cols >= 2`, the FP8 2D scale overhead
    `4 * ceil(rows/br) * ceil(cols/bc)` is strictly bounded by `3 * rows * cols`. -/
private theorem fp8_scale_overhead_strict {rows cols br bc : Nat}
    (hr : 2 ≤ rows) (hc : 2 ≤ cols) (hbr : 16 ≤ br) (hbc : 16 ≤ bc) :
    4 * (ceilDiv rows br * ceilDiv cols bc) < 3 * (rows * cols) := by
  have h1 : 2 * ceilDiv rows br ≤ rows + 1 := ceilDiv_mul_le_two_mul (by omega) hbr
  have h2 : 2 * ceilDiv cols bc ≤ cols + 1 := ceilDiv_mul_le_two_mul (by omega) hbc
  have hprod : (2 * ceilDiv rows br) * (2 * ceilDiv cols bc) ≤ (rows + 1) * (cols + 1) :=
    Nat.mul_le_mul h1 h2
  have hlhs := four_mul_eq_two_mul_two (ceilDiv rows br) (ceilDiv cols bc)
  have hrhs : (rows + 1) * (cols + 1) < 3 * (rows * cols) := by
    have hrc : rows + cols + 1 < 2 * (rows * cols) := by
      have h1' : rows * 2 ≤ rows * cols := Nat.mul_le_mul_left rows hc
      have h2' : 2 * cols ≤ rows * cols := Nat.mul_le_mul_right cols hr
      omega
    have hexp : (rows + 1) * (cols + 1) = rows * cols + rows + cols + 1 := by
      simp [Nat.mul_add, Nat.add_mul, Nat.add_assoc, Nat.add_left_comm, Nat.add_comm]
    omega
  omega

/-- **Theorem 148 (`zero_inflation_native_bpw_strict_bound`)**:
    Retaining `BF16`, `F16`, `2D Block-Scaled FP8_E4M3` (`br, bc >= 16`), and
    `OCP MXFP4` (`32 | cols`) in their native formats strictly reduces storage
    relative to F32 inflation (`4 * rows * cols`). -/
theorem zero_inflation_native_bpw_strict_bound
    (rows cols br bc : Nat)
    (hr : 2 ≤ rows) (hc : 2 ≤ cols)
    (hbr : 16 ≤ br) (hbc : 16 ≤ bc)
    (h32 : 32 ∣ cols) :
    bf16Bytes rows cols < f32Bytes rows cols ∧
    f16Bytes rows cols < f32Bytes rows cols ∧
    fp8BlockBytes rows cols br bc < f32Bytes rows cols ∧
    mxfp4Bytes rows cols < bf16Bytes rows cols := by
  have hrc : 4 ≤ rows * cols := by
    have hmul : 2 * 2 ≤ rows * cols := Nat.mul_le_mul hr hc
    omega
  have hbf16 : bf16Bytes rows cols < f32Bytes rows cols := by
    unfold bf16Bytes f32Bytes
    omega
  have hf16 : f16Bytes rows cols < f32Bytes rows cols := by
    unfold f16Bytes f32Bytes
    omega
  have hfp8 : fp8BlockBytes rows cols br bc < f32Bytes rows cols := by
    unfold fp8BlockBytes f32Bytes
    have hsc := fp8_scale_overhead_strict hr hc hbr hbc
    omega
  have hmx4 : mxfp4Bytes rows cols < bf16Bytes rows cols := by
    unfold mxfp4Bytes bf16Bytes
    rcases h32 with ⟨k, hk⟩
    have hdiv : (rows * cols) / 32 = rows * k := by
      have hre : rows * cols = (rows * k) * 32 := by
        rw [hk]
        simp [Nat.mul_assoc, Nat.mul_comm]
      rw [hre, Nat.mul_div_cancel _ (by omega)]
    rw [hdiv]
    have hpos : 1 ≤ rows * k := by
      have hkpos : 1 ≤ k := by omega
      have hrpos : 1 ≤ rows := by omega
      exact Nat.mul_le_mul hrpos hkpos
    have hre2 : rows * cols = 32 * (rows * k) := by
      rw [hk]
      simp [Nat.mul_assoc, Nat.mul_comm]
    omega
  exact ⟨hbf16, hf16, hfp8, hmx4⟩

/-- Safetensors per-tensor structural probe (strictly independent of layer name). -/
inductive RawWeightDtype where
  | f8_e4m3
  | bf16
  | f16
  | f32
  | unsupported
  deriving DecidableEq

structure TensorProbe where
  hasBlocks : Bool
  hasScales : Bool
  hasWeight : Bool
  weightDtype : RawWeightDtype
  hasWeightScaleInv : Bool
  deriving DecidableEq

inductive ResolvedNativeDtype where
  | nativeMxfp4
  | nativeFp8Block
  | nativeBf16
  | nativeF16
  | nativeF32
  | rejectFailClosed
  deriving DecidableEq

/-- Pure 3-tier per-tensor dtype resolution implementing `mxfp4_load_mat_wt` (ADR-0033). -/
def resolvePerTensorDtype (p : TensorProbe) : ResolvedNativeDtype :=
  if p.hasBlocks then
    if p.hasScales then .nativeMxfp4 else .rejectFailClosed
  else if p.hasWeight then
    match p.weightDtype with
    | .f8_e4m3 => if p.hasWeightScaleInv then .nativeFp8Block else .rejectFailClosed
    | .bf16 => .nativeBf16
    | .f16 => .nativeF16
    | .f32 => .nativeF32
    | .unsupported => .rejectFailClosed
  else
    .rejectFailClosed

/-- **Theorem 149 (`per_tensor_dispatch_priority_deterministic`)**:
    The 3-tier per-tensor resolver is total, deterministic, and strictly fail-closed:
    (a) MXFP4 blocks without scales always reject;
    (b) FP8_E4M3 weight without `weight_scale_inv` (and no MXFP4 pair) always rejects;
    (c) BF16/F16 weights (without MXFP4 pair) never inflate to F32;
    (d) Missing both blocks and weight always rejects. -/
theorem per_tensor_dispatch_priority_deterministic (p : TensorProbe) :
    (p.hasBlocks = true → p.hasScales = false →
      resolvePerTensorDtype p = .rejectFailClosed) ∧
    (p.hasBlocks = false → p.hasWeight = true → p.weightDtype = .f8_e4m3 →
      p.hasWeightScaleInv = false → resolvePerTensorDtype p = .rejectFailClosed) ∧
    (p.hasBlocks = false → p.hasWeight = true → p.weightDtype = .bf16 →
      resolvePerTensorDtype p = .nativeBf16) ∧
    (p.hasBlocks = false → p.hasWeight = false →
      resolvePerTensorDtype p = .rejectFailClosed) := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · intro hb hs
    simp [resolvePerTensorDtype, hb, hs]
  · intro hb hw hd hsc
    simp [resolvePerTensorDtype, hb, hw, hd, hsc]
  · intro hb hw hd
    simp [resolvePerTensorDtype, hb, hw, hd]
  · intro hb hw
    simp [resolvePerTensorDtype, hb, hw]

/-- **Theorem 150 (`moe_fp8_row_block_gcd_refinement`)**:
    Refining a nominal FP8 row block size `br` against per-expert rows `R_e`
    via `br' = Nat.gcd R_e br` guarantees `0 < br' <= br`, `br' | R_e`, and
    `br' | (E * R_e)` for every expert count `E`, proving zero cross-expert
    scale-block aliasing in stacked MoE FP8 tensors. -/
theorem moe_fp8_row_block_gcd_refinement
    (nExperts rowsPerExpert br : Nat)
    (hR : 0 < rowsPerExpert) (hbr : 0 < br) :
    let br' := Nat.gcd rowsPerExpert br
    0 < br' ∧ br' ≤ br ∧ br' ∣ rowsPerExpert ∧ br' ∣ (nExperts * rowsPerExpert) := by
  intro br'
  have hpos : 0 < br' := Nat.gcd_pos_of_pos_left br hR
  have hle : br' ≤ br := Nat.le_of_dvd hbr (Nat.gcd_dvd_right rowsPerExpert br)
  have hdvdR : br' ∣ rowsPerExpert := Nat.gcd_dvd_left rowsPerExpert br
  have hdvdER : br' ∣ (nExperts * rowsPerExpert) := Nat.dvd_mul_left_of_dvd hdvdR nExperts
  exact ⟨hpos, hle, hdvdR, hdvdER⟩

/-- **Theorem 151 (`mixed_frontier_compression_monotonicity`)**:
    For any 3-zone frontier model partition (`E_bf16` BF16 weights,
    `E_fp8 = r_fp8 * c_fp8` 2D-FP8 weights with `r_fp8, c_fp8 >= 4`, `br, bc >= 16`,
    and `E_mx4 = r_mx4 * c_mx4` MXFP4 weights with `32 | c_mx4` and `r_mx4, c_mx4 >= 1`),
    total zero-inflation mixed storage is strictly smaller than BOTH pure F32
    storage and pure BF16 storage of the same parameter count. -/
theorem mixed_frontier_compression_monotonicity
    (eBf16 rFp8 cFp8 br bc rMx4 cMx4 : Nat)
    (hrFp8 : 4 ≤ rFp8) (hcFp8 : 4 ≤ cFp8)
    (hbr : 16 ≤ br) (hbc : 16 ≤ bc)
    (hrMx4 : 1 ≤ rMx4) (hcMx4 : 1 ≤ cMx4) (h32 : 32 ∣ cMx4) :
    let totalElems := eBf16 + rFp8 * cFp8 + rMx4 * cMx4
    let mixedBytes := 2 * eBf16 + fp8BlockBytes rFp8 cFp8 br bc + mxfp4Bytes rMx4 cMx4
    mixedBytes < 2 * totalElems ∧ mixedBytes < 4 * totalElems := by
  intro totalElems mixedBytes
  have hfp8_le_bf16 : fp8BlockBytes rFp8 cFp8 br bc ≤ 2 * (rFp8 * cFp8) := by
    unfold fp8BlockBytes
    have hlhs := four_mul_eq_two_mul_two (ceilDiv rFp8 br) (ceilDiv cFp8 bc)
    have ht1 : 2 * ceilDiv rFp8 br ≤ rFp8 := two_mul_ceilDiv_le_self hrFp8 hbr
    have ht2 : 2 * ceilDiv cFp8 bc ≤ cFp8 := two_mul_ceilDiv_le_self hcFp8 hbc
    have hp2 : (2 * ceilDiv rFp8 br) * (2 * ceilDiv cFp8 bc) ≤ rFp8 * cFp8 :=
      Nat.mul_le_mul ht1 ht2
    omega
  have hmx4_lt_bf16 : mxfp4Bytes rMx4 cMx4 < 2 * (rMx4 * cMx4) := by
    unfold mxfp4Bytes
    rcases h32 with ⟨k, hk⟩
    have hkpos : 1 ≤ k := by omega
    have hdiv : (rMx4 * cMx4) / 32 = rMx4 * k := by
      have hre : rMx4 * cMx4 = (rMx4 * k) * 32 := by
        rw [hk]
        simp [Nat.mul_assoc, Nat.mul_comm]
      rw [hre, Nat.mul_div_cancel _ (by omega)]
    rw [hdiv]
    have hpos : 1 ≤ rMx4 * k := Nat.mul_le_mul hrMx4 hkpos
    have hre2 : rMx4 * cMx4 = 32 * (rMx4 * k) := by
      rw [hk]
      simp [Nat.mul_assoc, Nat.mul_comm]
    omega
  have h1 : mixedBytes < 2 * totalElems := by
    dsimp [mixedBytes, totalElems]
    omega
  have h2 : mixedBytes < 4 * totalElems := by
    dsimp [mixedBytes, totalElems]
    omega
  exact ⟨h1, h2⟩

/-! ### Constructive Cost-Domination Refutation & Real Code Contract -/

def simdTilePrecond (dims : Nat × Nat) : Bool :=
  decide (0 < dims.1 ∧ 0 < dims.2)

def simdNaiveInflationBytes (dims : Nat × Nat) : Nat :=
  dims.1 * dims.2 * 128

def simdPrepackedTileBytes (dims : Nat × Nat) : Nat :=
  dims.1 * dims.2 * 36

/-- Constructive disproof (`LeanPoo.Verification.AlgorithmicRefutation`):
    retaining inflated F32 activations (`128` bytes per 32-element block) strictly
    exceeds prepacked Q8 SIMD tile storage (`36` bytes per 32-element block)
    implemented by `simd-q8-prepack-bytes` in `std/ops/simd-kernels.ss`. -/
theorem simd_kernels_naive_inflation_tile_cost_refuted :
    ¬ (∀ d, simdTilePrecond d = true → simdNaiveInflationBytes d ≤ simdPrepackedTileBytes d) :=
  LeanPoo.Verification.refuteCostDomination_disproves
    [(2, 2)]
    simdTilePrecond
    simdNaiveInflationBytes
    simdPrepackedTileBytes
    (2, 2)
    rfl

section RealCodeBinding

open LeanPoo.Object.CodeContractSyntax
open LeanPoo.Verification
open Kontinuum.LiveRefutationReceipts

bind_code_contract simdKernelsContract
  entry:          simdKernelsEntry
  require_probes: [conformanceProbe "simd-kernels:quint-loader-check",
                   goalAttackProbe "simd-kernels:goal:cpu-simd-frontier-quant-unpack-corner",
                   goalAttackProbe "simd-kernels:goal:cpu-simd-frontier-quant-master-safety",
                   theoreticalBoundRefuteProbe "simd-kernels:attack:simd-kernels-naive-unpacked-quant-and-stride"]
  proves:         [simd_kernels_naive_inflation_tile_cost_refuted]

end RealCodeBinding

end Kontinuum.MixedPrecisionFrontierSafetensors

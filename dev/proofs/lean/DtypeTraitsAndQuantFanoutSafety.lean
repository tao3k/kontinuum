-- SPDX-FileCopyrightText: 2026 tao3k team and Contributors
-- SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
--
-- ADR-0050: Universal 12-Dtype Matrix Sizing Overflow Freedom, FWHT Step
-- Non-Wraparound, OCP MXFP4 E8M0 Biased Exponent Bounds & Multi-Row Actor-Fanout
-- Quantization Slice Disjointness (`csrc/core/dtype_traits.c` + `server/fanout-quant.ss`).
--
-- Zero external imports (`lean -DwarningAsError=true`), 0 `sorry`, 4 theorems:
--   1. `dtype_matrix_bytes_exact_product`: division-guarded matrix byte sizing
--      satisfies `rows * rowBytes <= maxBytes` whenever `rows <= maxBytes / rowBytes`.
--   2. `fwht_step_no_wrap`: for every FWHT block size `1 <= block <= 2^20` and
--      butterfly stage `len < block`, `block + 2 * len < 2^32` (never wraps `uint32_t`).
--   3. `mxfp4_e8m0_code_bounded`: clamping shared exponent `sh` into `[-127, 125]`
--      and biasing by `+127` guarantees `e <= 252 < 255` (never OCP NaN sentinel).
--   4. `fanout_quant_row_slices_disjoint`: distinct rows `r1 != r2` write strictly
--      disjoint byte ranges `[r * rowBytes, (r + 1) * rowBytes)` in `dst_u8`/`dst_f32`.

namespace Kontinuum.DtypeTraitsAndQuantFanoutSafety

/-- Theorem 1: Division-guarded `kont_dtype_matrix_bytes` never exceeds `maxBytes`. -/
theorem dtype_matrix_bytes_exact_product
    (rows rowBytes maxBytes : Nat)
    (hGuard : rows <= maxBytes / rowBytes) :
    rows * rowBytes <= maxBytes := by
  have h1 : rows * rowBytes <= (maxBytes / rowBytes) * rowBytes :=
    Nat.mul_le_mul_right rowBytes hGuard
  have h2 : (maxBytes / rowBytes) * rowBytes <= maxBytes := by
    rw [Nat.mul_comm]
    exact Nat.mul_div_le maxBytes rowBytes
  exact Nat.le_trans h1 h2

/-- Theorem 2: Under the ADR-0050 FWHT cap `block <= 2^20`, every butterfly
    stage `len < block` satisfies `block + 2 * len < 2^32`, eliminating
    `uint32_t` loop wraparound in `kont_fwht_f32`. -/
theorem fwht_step_no_wrap
    (block len : Nat)
    (hCap : block <= 1048576)
    (hLen : len < block) :
    block + 2 * len < 4294967296 := by
  omega

/-- Clamped OCP MXFP4 biased E8M0 shared-exponent code (`sh` shifted by `+127`
    in `[0..252]` for any integer `sh`, with subnormal flush mapped to `-127`). -/
def mxfp4ClampE8M0 (sh : Int) : Int :=
  (if sh < -127 then -127 else if sh > 125 then 125 else sh) + 127

/-- Theorem 3: Biased OCP MXFP4 E8M0 shared exponent code always lies in
    `[0, 252]` and is strictly distinct from the OCP NaN sentinel `255`. -/
theorem mxfp4_e8m0_code_bounded (sh : Int) :
    0 <= mxfp4ClampE8M0 sh ∧ mxfp4ClampE8M0 sh <= 252 ∧ mxfp4ClampE8M0 sh ≠ 255 := by
  unfold mxfp4ClampE8M0
  split
  · omega
  · split <;> omega

/-- Theorem 4: Persistent-pool Actor-Fanout multi-row quantization & dequantization
    write strictly disjoint byte indices for distinct rows `r1 ≠ r2`. -/
theorem fanout_quant_row_slices_disjoint
    (r1 r2 rowBytes o1 o2 : Nat)
    (hNe : r1 ≠ r2)
    (ho1 : o1 < rowBytes)
    (ho2 : o2 < rowBytes) :
    r1 * rowBytes + o1 ≠ r2 * rowBytes + o2 := by
  intro hEq
  cases Nat.lt_or_gt_of_ne hNe with
  | inl hLt =>
    have hStep : (r1 + 1) * rowBytes <= r2 * rowBytes := Nat.mul_le_mul_right rowBytes hLt
    have hBound : r1 * rowBytes + o1 < (r1 + 1) * rowBytes := by
      rw [Nat.add_mul, Nat.one_mul]
      exact Nat.add_lt_add_left ho1 (r1 * rowBytes)
    have hStrict : r1 * rowBytes + o1 < r2 * rowBytes + o2 :=
      Nat.lt_of_lt_of_le (Nat.lt_of_lt_of_le hBound hStep) (Nat.le_add_right (r2 * rowBytes) o2)
    exact Nat.ne_of_lt hStrict hEq
  | inr hGt =>
    have hStep : (r2 + 1) * rowBytes <= r1 * rowBytes := Nat.mul_le_mul_right rowBytes hGt
    have hBound : r2 * rowBytes + o2 < (r2 + 1) * rowBytes := by
      rw [Nat.add_mul, Nat.one_mul]
      exact Nat.add_lt_add_left ho2 (r2 * rowBytes)
    have hStrict : r2 * rowBytes + o2 < r1 * rowBytes + o1 :=
      Nat.lt_of_lt_of_le (Nat.lt_of_lt_of_le hBound hStep) (Nat.le_add_right (r1 * rowBytes) o1)
    exact Nat.ne_of_lt hStrict hEq.symm

end Kontinuum.DtypeTraitsAndQuantFanoutSafety

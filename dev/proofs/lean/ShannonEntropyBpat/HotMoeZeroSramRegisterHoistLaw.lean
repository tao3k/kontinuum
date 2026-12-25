/-
  HotMoeZeroSramRegisterHoistLaw.lean

  Formal verification of Zero-SRAM, Zero-Barrier 32-Lane Register-Hoisted
  `B = 2..8` Hot-MoE Kernels (`mg_moe_gu_ind_hot_reg_q4_k`,
  `mg_moe_down_ind_hot_reg_q8_0`) and Disjoint `coal_meta` Indirect Slots.

  1. Disjoint 16-byte-aligned `coal_meta` indirect slots `+6432B` (`u32[1608..1610]`)
     and `+6448B` (`u32[1612..1614]`) within the `8192 B` (`2048 u32`) buffer,
     complete row coverage for `4` rows/TG (`1` row/warp), and fail-closed
     miss zeroing (`grid = 0` when `miss_flag != 0`).
  2. 32-lane `Q4_K` superblock bijection: `qsByteOff lane = lane * 4` yields a
     contiguous 128-byte coalesced warp read, exact bijection onto `[0, 256)`,
     and exact algebraic equivalence between pre-hoisted `w_i = d*sc*q_i - dm*mn`
     dot products and `d*sc*dot(q, x) - dm*mn*sum(x)`.
  3. 32-lane `Q8_0` `packed_char4` block-stride partition: unique coverage of
     every `k < nb * 32` across `blk0 = lane / 4`, `off = (lane % 4) * 8`, with
     strictly in-bounds `[2, 34)` payload reads per 34-byte block.
  4. Admissibility guards (`2 <= B <= 8`), `cnt <= B <= 8` register-slot
     completeness (zero dropped tokens), and zero-SRAM / zero-barrier dominance.
-/

namespace ShannonEntropyBpat.HotMoeZeroSramRegisterHoistLaw

/-! ## Section 1: Disjoint `coal_meta` Indirect Dispatch Slots (`+6432B`, `+6448B`) -/

def coalMetaWords : Nat := 2048
def coalMetaBytes : Nat := 8192

def hotRegGuWordOff : Nat := 1608
def hotRegDnWordOff : Nat := 1612
def hotRegGuByteOff : Nat := hotRegGuWordOff * 4
def hotRegDnByteOff : Nat := hotRegDnWordOff * 4

def w4SlotEndWord : Nat := 1607
def hotMetaEndWord : Nat := 288 + 64 * 20 -- 1568

theorem coal_meta_hot_reg_byte_offsets :
    hotRegGuByteOff = 6432 ∧ hotRegDnByteOff = 6448 := by
  decide

theorem coal_meta_hot_reg_16b_aligned :
    hotRegGuByteOff % 16 = 0 ∧ hotRegDnByteOff % 16 = 0 := by
  decide

theorem coal_meta_hot_reg_disjoint_and_in_bounds :
    hotMetaEndWord ≤ w4SlotEndWord ∧
    w4SlotEndWord ≤ hotRegGuWordOff ∧
    hotRegGuWordOff + 3 ≤ hotRegDnWordOff ∧
    hotRegDnWordOff + 3 ≤ coalMetaWords ∧
    (hotRegDnWordOff + 3) * 4 ≤ coalMetaBytes := by
  decide

def gridRows4 (n : Nat) : Nat := (n + 3) / 4

theorem grid_rows4_covers_all (n r : Nat) (hr : r < n) :
    r / 4 < gridRows4 n ∧ (r / 4) * 4 + (r % 4) = r ∧ r % 4 < 4 := by
  refine ⟨?_, ?_, Nat.mod_lt r (by decide)⟩
  · unfold gridRows4
    omega
  · omega

theorem grid_rows4_zero_on_empty : gridRows4 0 = 0 := by
  decide

structure IndirectGrid where
  gx : Nat
  gy : Nat
  gz : Nat
  deriving DecidableEq

def emitHotRegGuGrid (miss : Bool) (ff_e n_hot : Nat) : IndirectGrid :=
  if miss then ⟨0, 0, 1⟩ else ⟨gridRows4 ff_e, n_hot, 1⟩

def emitHotRegDnGrid (miss : Bool) (H n_hot : Nat) : IndirectGrid :=
  if miss then ⟨0, 0, 1⟩ else ⟨gridRows4 H, n_hot, 1⟩

theorem miss_flag_forces_zero_hot_reg_workgroups (ff_e H n_hot : Nat) :
    (emitHotRegGuGrid true ff_e n_hot).gx * (emitHotRegGuGrid true ff_e n_hot).gy = 0 ∧
    (emitHotRegDnGrid true H n_hot).gx * (emitHotRegDnGrid true H n_hot).gy = 0 := by
  simp [emitHotRegGuGrid, emitHotRegDnGrid]

/-! ## Section 2: 32-Lane `Q4_K` Contiguous 128B Burst & Hoisted-Weight Equivalence -/

def lane32Pair (lane : Nat) : Nat := lane / 8
def lane32Off (lane : Nat) : Nat := (lane % 8) * 4
def lane32QsByteOff (lane : Nat) : Nat := lane32Pair lane * 32 + lane32Off lane

theorem lane32_qs_burst_is_contiguous_128b (lane : Nat) (hl : lane < 32) :
    lane32QsByteOff lane = lane * 4 ∧ lane32QsByteOff lane + 4 ≤ 128 := by
  unfold lane32QsByteOff lane32Pair lane32Off
  omega

def lane32ElemIdx (lane half c : Nat) : Nat :=
  lane32Pair lane * 64 + half * 32 + lane32Off lane + c

def invLane32 (k : Nat) : Nat := (k / 64) * 8 + ((k % 32) / 4)
def invHalf32 (k : Nat) : Nat := (k % 64) / 32
def invCol32 (k : Nat) : Nat := k % 4

theorem lane32_q4k_bijection_256 (k : Nat) (hk : k < 256) :
    invLane32 k < 32 ∧ invHalf32 k < 2 ∧ invCol32 k < 4 ∧
    lane32ElemIdx (invLane32 k) (invHalf32 k) (invCol32 k) = k := by
  unfold invLane32 invHalf32 invCol32 lane32ElemIdx lane32Pair lane32Off
  omega

theorem lane32_q4k_injective (l1 h1 c1 l2 h2 c2 : Nat)
    (hl1 : l1 < 32) (hh1 : h1 < 2) (hc1 : c1 < 4)
    (hl2 : l2 < 32) (hh2 : h2 < 2) (hc2 : c2 < 4)
    (heq : lane32ElemIdx l1 h1 c1 = lane32ElemIdx l2 h2 c2) :
    l1 = l2 ∧ h1 = h2 ∧ c1 = c2 := by
  unfold lane32ElemIdx lane32Pair lane32Off at heq
  omega

/-- Exact algebraic equivalence between register-hoisted weight dot product
    `∑ (ds * q_i - dm) * x_i` and factored `ds * ∑ (q_i * x_i) - dm * ∑ x_i`. -/
theorem hoisted_q4k_dot4_exact (ds dm q0 q1 q2 q3 x0 x1 x2 x3 : Int) :
    (ds * q0 - dm) * x0 + (ds * q1 - dm) * x1 +
    (ds * q2 - dm) * x2 + (ds * q3 - dm) * x3 =
    ds * (q0 * x0 + q1 * x1 + q2 * x2 + q3 * x3) - dm * (x0 + x1 + x2 + x3) := by
  have h0 : (ds * q0 - dm) * x0 = ds * (q0 * x0) - dm * x0 := by
    rw [Int.sub_mul, Int.mul_assoc]
  have h1 : (ds * q1 - dm) * x1 = ds * (q1 * x1) - dm * x1 := by
    rw [Int.sub_mul, Int.mul_assoc]
  have h2 : (ds * q2 - dm) * x2 = ds * (q2 * x2) - dm * x2 := by
    rw [Int.sub_mul, Int.mul_assoc]
  have h3 : (ds * q3 - dm) * x3 = ds * (q3 * x3) - dm * x3 := by
    rw [Int.sub_mul, Int.mul_assoc]
  rw [h0, h1, h2, h3]
  have hd : ds * (q0 * x0 + q1 * x1 + q2 * x2 + q3 * x3) =
      ds * (q0 * x0) + ds * (q1 * x1) + ds * (q2 * x2) + ds * (q3 * x3) := by
    repeat rw [Int.mul_add]
  have hm : dm * (x0 + x1 + x2 + x3) =
      dm * x0 + dm * x1 + dm * x2 + dm * x3 := by
    repeat rw [Int.mul_add]
  rw [hd, hm]
  omega

/-! ## Section 3: 32-Lane `Q8_0` `packed_char4` Block-Stride Partition (`HOT_DN`) -/

def q8LaneBlk0 (lane : Nat) : Nat := lane / 4
def q8LaneOff (lane : Nat) : Nat := (lane % 4) * 8

def q8ElemIdx (lane iter c : Nat) : Nat :=
  (q8LaneBlk0 lane + 8 * iter) * 32 + q8LaneOff lane + c

def q8InvLane (k : Nat) : Nat := ((k / 32) % 8) * 4 + ((k % 32) / 8)
def q8InvIter (k : Nat) : Nat := (k / 32) / 8
def q8InvCol (k : Nat) : Nat := k % 8

theorem q8_lane32_payload_in_bounds (lane : Nat) (hl : lane < 32) :
    2 + q8LaneOff lane + 8 ≤ 34 ∧ (2 + q8LaneOff lane) % 2 = 0 := by
  unfold q8LaneOff
  omega

theorem q8_lane32_bijection (nb k : Nat) (hk : k < nb * 32) :
    q8InvLane k < 32 ∧ q8InvCol k < 8 ∧
    q8LaneBlk0 (q8InvLane k) + 8 * q8InvIter k < nb ∧
    q8ElemIdx (q8InvLane k) (q8InvIter k) (q8InvCol k) = k := by
  unfold q8InvLane q8InvIter q8InvCol q8ElemIdx q8LaneBlk0 q8LaneOff
  omega

theorem q8_lane32_injective (l1 i1 c1 l2 i2 c2 : Nat)
    (hl1 : l1 < 32) (hc1 : c1 < 8)
    (hl2 : l2 < 32) (hc2 : c2 < 8)
    (heq : q8ElemIdx l1 i1 c1 = q8ElemIdx l2 i2 c2) :
    l1 = l2 ∧ i1 = i2 ∧ c1 = c2 := by
  unfold q8ElemIdx q8LaneBlk0 q8LaneOff at heq
  omega

/-! ## Section 4: Admissibility, `cnt <= B <= 8` Completeness, and Zero-SRAM Law -/

def hotRegMaxTokens : Nat := 8

def hotRegGuQ4kAdmissible (B H ff_e : Nat) : Bool :=
  decide (2 ≤ B ∧ B ≤ hotRegMaxTokens ∧ 0 < H ∧ H % 256 = 0 ∧ 0 < ff_e)

def hotRegDnQ8Admissible (B H ff_e : Nat) : Bool :=
  decide (2 ≤ B ∧ B ≤ hotRegMaxTokens ∧ 0 < H ∧ 0 < ff_e ∧ ff_e % 32 = 0)

theorem hot_reg_gu_admissible_implies_slot_complete (B H ff_e cnt : Nat)
    (hAdm : hotRegGuQ4kAdmissible B H ff_e = true)
    (hCntLo : 2 ≤ cnt) (hCntHi : cnt ≤ B) :
    2 ≤ cnt ∧ cnt ≤ hotRegMaxTokens ∧ 0 < H / 256 ∧ (H / 256) * 256 = H := by
  unfold hotRegGuQ4kAdmissible hotRegMaxTokens at hAdm ⊢
  simp only [decide_eq_true_eq] at hAdm
  omega

theorem hot_reg_dn_admissible_implies_slot_complete (B H ff_e cnt : Nat)
    (hAdm : hotRegDnQ8Admissible B H ff_e = true)
    (hCntLo : 2 ≤ cnt) (hCntHi : cnt ≤ B) :
    2 ≤ cnt ∧ cnt ≤ hotRegMaxTokens ∧ 0 < ff_e / 32 ∧ (ff_e / 32) * 32 = ff_e := by
  unfold hotRegDnQ8Admissible hotRegMaxTokens at hAdm ⊢
  simp only [decide_eq_true_eq] at hAdm
  omega

theorem hot_reg_rejects_b_over_8 (B H ff_e : Nat) (hOver : 8 < B) :
    hotRegGuQ4kAdmissible B H ff_e = false ∧
    hotRegDnQ8Admissible B H ff_e = false := by
  unfold hotRegGuQ4kAdmissible hotRegDnQ8Admissible hotRegMaxTokens
  simp only [decide_eq_false_iff_not]
  constructor <;> omega

structure HotKernelProfile where
  sramBytes    : Nat
  barrierCount : Nat
  headerLoadsPerSb : Nat
  deriving DecidableEq

def hotRegProfile : HotKernelProfile := ⟨0, 0, 1⟩
def hotAmxW4Bk64Profile (nk64 : Nat) : HotKernelProfile := ⟨5440, 2 * nk64 + 1, 4⟩
def hotAmxW4Bk128Profile (nk128 : Nat) : HotKernelProfile := ⟨10560, 2 * nk128 + 1, 2⟩

theorem hot_reg_strictly_dominates_amx_overhead (nk64 nk128 : Nat) :
    hotRegProfile.sramBytes < (hotAmxW4Bk64Profile nk64).sramBytes ∧
    hotRegProfile.sramBytes < (hotAmxW4Bk128Profile nk128).sramBytes ∧
    hotRegProfile.barrierCount < (hotAmxW4Bk64Profile nk64).barrierCount ∧
    hotRegProfile.barrierCount < (hotAmxW4Bk128Profile nk128).barrierCount ∧
    hotRegProfile.headerLoadsPerSb < (hotAmxW4Bk64Profile nk64).headerLoadsPerSb ∧
    hotRegProfile.headerLoadsPerSb < (hotAmxW4Bk128Profile nk128).headerLoadsPerSb := by
  simp [hotRegProfile, hotAmxW4Bk64Profile, hotAmxW4Bk128Profile]

/-! ## Section 5: 4-Lane `uint4` 16-Byte Vectorized `BK=128` `Q4_K` & `B = 3..8` Admissibility -/

def wq4Qp (wq : Nat) : Nat := wq / 2
def wq4Half16 (wq : Nat) : Nat := (wq % 2) * 16
def wq4QsBaseByte (wq : Nat) : Nat := wq * 16

theorem wq4_uint4_load_16b_aligned_and_contiguous (wq : Nat) (hw : wq < 4) :
    wq4QsBaseByte wq % 16 = 0 ∧ wq4QsBaseByte wq + 16 ≤ 64 ∧
    wq4QsBaseByte wq = wq4Qp wq * 32 + wq4Half16 wq := by
  unfold wq4QsBaseByte wq4Qp wq4Half16
  omega

def wq4ElemIdx (wq nibble fld c : Nat) : Nat :=
  wq4Qp wq * 64 + nibble * 32 + wq4Half16 wq + fld * 4 + c

def invWq4 (k : Nat) : Nat := (k / 64) * 2 + ((k % 32) / 16)
def invNibble4 (k : Nat) : Nat := (k % 64) / 32
def invFld4 (k : Nat) : Nat := (k % 16) / 4
def invCol4 (k : Nat) : Nat := k % 4

theorem wq4_uint4_bk128_bijection (k : Nat) (hk : k < 128) :
    invWq4 k < 4 ∧ invNibble4 k < 2 ∧ invFld4 k < 4 ∧ invCol4 k < 4 ∧
    wq4ElemIdx (invWq4 k) (invNibble4 k) (invFld4 k) (invCol4 k) = k := by
  unfold invWq4 invNibble4 invFld4 invCol4 wq4ElemIdx wq4Qp wq4Half16
  omega

theorem wq4_uint4_bk128_injective (w1 n1 f1 c1 w2 n2 f2 c2 : Nat)
    (hw1 : w1 < 4) (hn1 : n1 < 2) (hf1 : f1 < 4) (hc1 : c1 < 4)
    (hw2 : w2 < 4) (hn2 : n2 < 2) (hf2 : f2 < 4) (hc2 : c2 < 4)
    (heq : wq4ElemIdx w1 n1 f1 c1 = wq4ElemIdx w2 n2 f2 c2) :
    w1 = w2 ∧ n1 = n2 ∧ f1 = f2 ∧ c1 = c2 := by
  unfold wq4ElemIdx wq4Qp wq4Half16 at heq
  omega

theorem wq4_uint4_bk128_subblock_scale_match (wq nibble fld c : Nat)
    (hw : wq < 4) (hn : nibble < 2) (hf : fld < 4) (hc : c < 4) :
    wq4ElemIdx wq nibble fld c / 32 = wq4Qp wq * 2 + nibble := by
  unfold wq4ElemIdx wq4Qp wq4Half16
  omega

def w4Bk128AdmissibleB8 (B H ff_e : Nat) : Bool :=
  decide (3 ≤ B ∧ B ≤ 8 ∧ 0 < H ∧ H % 256 = 0 ∧ 0 < ff_e ∧ ff_e % 64 = 0)

theorem w4_bk128_b8_admissible_implies_bm8_safe (B H ff_e cnt : Nat)
    (hAdm : w4Bk128AdmissibleB8 B H ff_e = true)
    (hCnt : cnt ≤ B) :
    cnt ≤ 8 ∧ (H / 128) % 2 = 0 ∧ (H / 128) * 128 = H := by
  unfold w4Bk128AdmissibleB8 at hAdm
  simp only [decide_eq_true_eq] at hAdm
  omega

end ShannonEntropyBpat.HotMoeZeroSramRegisterHoistLaw

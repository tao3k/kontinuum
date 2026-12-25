/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Safety & Optimality Laws for Wide-Verify (`B = 9..16`) Single-Read
  `BK = 128` Dense & Hot-MoE 4-Warp Tiles, Single-Pass `BM = 16` Closed-Set
  Shortlist LM-Head, AMX Router Admission, and Early Overlapped In-RAM
  Background `MADV_WILLNEED` Prefetch:
    1. Early single-flight interruptible In-RAM background `MADV_WILLNEED` launch
       right after core-session open (overlapping SSD read-ahead with CPU-only
       tape compilation and auxiliary drafter warm at zero synchronous warm tax).
    2. Single-pass `BM = 16` Closed-Set Shortlist LM-Head (`ceil(lmB / tileM) = 1`
       for all `1 <= lmB <= 16`, eliminating `2x` weight re-reads) with exact
       `sA` epilogue-alias and SRAM containment bounds.
    3. `BM = 16` 4-warp (`128t`) single-read `BK = 128, BN = 32` (`Q4_K`/`Q6_K`)
       and `BK = 64, BN = 32` (`Q5_0`/`Q8_0`) dense verify schedules + AMX router
       admission (`B >= 8, H % 32 == 0`).
    4. `BM = 16` 4-warp (`128t`) dual-tier Hot-MoE `w4_bk128_v16` (`Q4_K` GU,
       `12,672 B` SRAM) and `w4_v16` (Down, `6,528 B` SRAM) with warp-uniform
       `cnt <= 8` fast-tier skipping, strict batch partitioning from `B <= 8`,
       and zero `coal_meta` ABI expansion (`+6400B`/`+6416B`).

  Zero `sorry`, zero `axiom`, zero warnings under `lean -M 1024 -DwarningAsError=true`.
-/

namespace ShannonEntropyBpat.WideVerifyBk128ShortlistHotMoeAndEarlyAdviseLaw

def ceilDiv (a b : Nat) : Nat :=
  if b == 0 then 0 else (a + b - 1) / b

-- ============================================================================
-- Section 1: Early Single-Flight Interruptible Background MADV_WILLNEED Launch
-- ============================================================================

def inramBgAdviseLaunchAdmissible
    (inramStrided alreadyLaunched yieldRequested sameSlot earlyPhase : Bool)
    (pressureLvl : Nat) : Bool :=
  inramStrided && !alreadyLaunched && !yieldRequested && sameSlot &&
    (!earlyPhase || pressureLvl == 0)

def residualTurn1FaultMs (adviseCostMs warmOverlapMs : Nat) (launchedEarly : Bool) : Nat :=
  if launchedEarly then adviseCostMs - warmOverlapMs else adviseCostMs

theorem early_advise_requires_inram
    (alreadyLaunched yieldRequested sameSlot earlyPhase : Bool) (pressureLvl : Nat) :
    inramBgAdviseLaunchAdmissible false alreadyLaunched yieldRequested sameSlot earlyPhase pressureLvl = false := by
  rfl

theorem early_advise_single_flight_no_duplicate
    (inramStrided yieldRequested sameSlot earlyPhase : Bool) (pressureLvl : Nat) :
    inramBgAdviseLaunchAdmissible inramStrided true yieldRequested sameSlot earlyPhase pressureLvl = false := by
  simp [inramBgAdviseLaunchAdmissible]

theorem early_advise_fail_closed_on_yield
    (inramStrided alreadyLaunched sameSlot earlyPhase : Bool) (pressureLvl : Nat) :
    inramBgAdviseLaunchAdmissible inramStrided alreadyLaunched true sameSlot earlyPhase pressureLvl = false := by
  simp [inramBgAdviseLaunchAdmissible]

theorem early_advise_fail_closed_on_slot_mismatch
    (inramStrided alreadyLaunched yieldRequested earlyPhase : Bool) (pressureLvl : Nat) :
    inramBgAdviseLaunchAdmissible inramStrided alreadyLaunched yieldRequested false earlyPhase pressureLvl = false := by
  simp [inramBgAdviseLaunchAdmissible]

theorem early_advise_fail_closed_under_pressure
    (inramStrided alreadyLaunched yieldRequested sameSlot : Bool)
    (pressureLvl : Nat) (hPrs : pressureLvl >= 1) :
    inramBgAdviseLaunchAdmissible inramStrided alreadyLaunched yieldRequested sameSlot true pressureLvl = false := by
  have hNe : (pressureLvl == 0) = false := by
    simp only [beq_eq_false_iff_ne]
    omega
  simp [inramBgAdviseLaunchAdmissible, hNe]

theorem early_advise_admitted_when_nominal :
    inramBgAdviseLaunchAdmissible true false false true true 0 = true ∧
    inramBgAdviseLaunchAdmissible true false false true false 1 = true := by
  decide

theorem early_advise_eliminates_turn1_fault_when_overlapped
    (adviseCostMs warmOverlapMs : Nat)
    (hCov : adviseCostMs <= warmOverlapMs) :
    residualTurn1FaultMs adviseCostMs warmOverlapMs true = 0 := by
  simp [residualTurn1FaultMs]
  omega

theorem early_advise_never_worsens_turn1_fault
    (adviseCostMs warmOverlapMs : Nat) :
    residualTurn1FaultMs adviseCostMs warmOverlapMs true <=
      residualTurn1FaultMs adviseCostMs warmOverlapMs false := by
  simp [residualTurn1FaultMs]

-- ============================================================================
-- Section 2: Single-Pass BM=16 Closed-Set Shortlist LM-Head
-- ============================================================================

def lmheadShortlistTileM (lmB : Nat) (v16Ready : Bool) : Nat :=
  if lmB >= 9 && v16Ready then 16 else 8

def lmheadShortlistPasses (lmB : Nat) (v16Ready : Bool) : Nat :=
  ceilDiv lmB (lmheadShortlistTileM lmB v16Ready)

def lmheadShortlistSramBytes (bm bn bk pad : Nat) : Nat :=
  2 * (bm + bn) * (bk + pad)

theorem lmhead_shortlist_v16_single_pass_for_all_b1_to_16
    (lmB : Nat) (hLo : 1 <= lmB) (hHi : lmB <= 16) :
    lmheadShortlistPasses lmB true = 1 := by
  unfold lmheadShortlistPasses lmheadShortlistTileM ceilDiv
  by_cases h9 : lmB >= 9
  · simp [h9]
    omega
  · simp [h9]
    omega

theorem lmhead_shortlist_v16_strictly_halves_wide_passes
    (lmB : Nat) (hLo : 9 <= lmB) (hHi : lmB <= 16) :
    lmheadShortlistPasses lmB true = 1 ∧ lmheadShortlistPasses lmB false = 2 := by
  unfold lmheadShortlistPasses lmheadShortlistTileM ceilDiv
  have h9 : lmB >= 9 := hLo
  simp [h9]
  omega

theorem lmhead_shortlist_v16_sram_and_sa_alias_safe :
    lmheadShortlistSramBytes 16 64 64 4 = 10880 ∧
    lmheadShortlistSramBytes 16 64 64 4 <= 16384 ∧
    16 * 64 <= 16 * (64 + 4) := by
  decide

-- ============================================================================
-- Section 3: BM=16 4-Warp Dense BK=128 (Q4_K/Q6_K) & W4 (Q5_0/Q8_0) + Router AMX
-- ============================================================================

def denseVerifyBk128Bn32Admissible (bm bn bk warps K : Nat) : Bool :=
  (bm == 8 || bm == 16) && bn == 32 && bk == 128 && warps == 4 && K > 0 && K % 128 == 0

def denseVerifySramBytes (bm bn bk pad : Nat) : Nat :=
  2 * (bm + bn) * (bk + pad)

def routerProjAmxAdmissible (B H : Nat) : Bool :=
  B >= 8 && H > 0 && H % 32 == 0

theorem dense_bk128_bn32_v8_and_v16_sram_and_occupancy :
    denseVerifySramBytes 8 32 128 4 = 10560 ∧
    32768 / denseVerifySramBytes 8 32 128 4 = 3 ∧
    denseVerifySramBytes 16 32 128 4 = 12672 ∧
    denseVerifySramBytes 16 32 128 4 <= 16384 ∧
    32768 / denseVerifySramBytes 16 32 128 4 = 2 ∧
    16 * 32 * 4 <= 32 * 132 * 2 := by
  decide

theorem dense_w4_bn32_v16_sram_five_tgs_per_core :
    denseVerifySramBytes 16 32 64 4 = 6528 ∧
    32768 / denseVerifySramBytes 16 32 64 4 = 5 ∧
    16 * 32 <= 16 * 68 := by
  decide

theorem dense_bk128_bn32_admits_v8_and_v16_aligned
    (K : Nat) (hPos : K > 0) (hDiv : K % 128 == 0) :
    denseVerifyBk128Bn32Admissible 8 32 128 4 K = true ∧
    denseVerifyBk128Bn32Admissible 16 32 128 4 K = true := by
  simp [denseVerifyBk128Bn32Admissible, hPos, hDiv]

theorem router_amx_admits_b8_and_b16_aligned
    (H : Nat) (hPos : H > 0) (hDiv : H % 32 == 0) :
    routerProjAmxAdmissible 8 H = true ∧
    routerProjAmxAdmissible 16 H = true ∧
    routerProjAmxAdmissible 7 H = false := by
  simp [routerProjAmxAdmissible, hPos, hDiv]

-- ============================================================================
-- Section 4: BM=16 4-Warp Dual-Tier Hot-MoE w4_bk128_v16 & w4_v16
-- ============================================================================

def coalHotPkW4V8Admissible (B H ffE : Nat) : Bool :=
  B >= 3 && B <= 8 && H > 0 && ffE > 0 && H % 64 == 0 && ffE % 64 == 0

def coalHotPkW4V16Admissible (B H ffE : Nat) : Bool :=
  B >= 9 && B <= 16 && H > 0 && ffE > 0 && H % 64 == 0 && ffE % 64 == 0

def coalHotPkW4Bk128V16Admissible (B H ffE : Nat) : Bool :=
  B >= 9 && B <= 16 && H > 0 && ffE > 0 && H % 256 == 0 && ffE % 64 == 0

def coalHotV16ActiveBm (cnt : Nat) : Nat :=
  if cnt <= 8 then 8 else 16

def coalHotGuV16SramBytes (bm bn bk pad : Nat) : Nat :=
  2 * (bm + 2 * bn) * (bk + pad)

def coalHotDnV16SramBytes (bm bn bk pad : Nat) : Nat :=
  2 * (bm + bn) * (bk + pad)

theorem coal_hot_w4_v8_and_v16_strictly_disjoint
    (B H ffE : Nat) :
    !(coalHotPkW4V8Admissible B H ffE && coalHotPkW4V16Admissible B H ffE) = true := by
  unfold coalHotPkW4V8Admissible coalHotPkW4V16Admissible
  by_cases h8 : B <= 8
  · have h9 : ¬ (B >= 9) := by omega
    simp [h8, h9]
  · simp [h8]

theorem coal_hot_w4_bk128_v16_implies_w4_v16
    (B H ffE : Nat)
    (h : coalHotPkW4Bk128V16Admissible B H ffE = true) :
    coalHotPkW4V16Admissible B H ffE = true := by
  unfold coalHotPkW4Bk128V16Admissible at h
  unfold coalHotPkW4V16Admissible
  simp only [Bool.and_eq_true, beq_iff_eq, decide_eq_true_eq] at h ⊢
  obtain ⟨⟨⟨⟨⟨hB9, hB16⟩, hH⟩, hF⟩, h256⟩, h64⟩ := h
  refine ⟨⟨⟨⟨⟨hB9, hB16⟩, hH⟩, hF⟩, ?_⟩, h64⟩
  omega

theorem coal_hot_v16_dual_tier_complete
    (cnt : Nat) (hLo : 2 <= cnt) (hHi : cnt <= 16) :
    cnt <= coalHotV16ActiveBm cnt ∧
    (cnt <= 8 -> coalHotV16ActiveBm cnt = 8) ∧
    (cnt >= 9 -> coalHotV16ActiveBm cnt = 16) := by
  unfold coalHotV16ActiveBm
  by_cases h8 : cnt <= 8
  · simp [h8]
    omega
  · simp [h8]
    omega

theorem coal_hot_v16_sram_and_abi_bounds :
    coalHotGuV16SramBytes 16 16 128 4 = 12672 ∧
    coalHotGuV16SramBytes 16 16 128 4 <= 16384 ∧
    32768 / coalHotGuV16SramBytes 16 16 128 4 = 2 ∧
    coalHotDnV16SramBytes 16 32 64 4 = 6528 ∧
    32768 / coalHotDnV16SramBytes 16 32 64 4 = 5 ∧
    16 * 16 * 4 <= 16 * 132 * 2 ∧
    16 * 32 * 4 <= 32 * 68 * 2 ∧
    6416 + 16 <= 8192 := by
  decide

end ShannonEntropyBpat.WideVerifyBk128ShortlistHotMoeAndEarlyAdviseLaw

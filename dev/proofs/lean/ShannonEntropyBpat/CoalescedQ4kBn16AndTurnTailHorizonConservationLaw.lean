/-
  SPDX-FileCopyrightText: 2026 tao3k team and Contributors
  SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

  Formal Verification of High-Occupancy 16-Lane Coalesced `BN=16, BK=128`
  `Q4_K` Dense Verify Tiling & Turn-Tail `room`-Invariant Diffusion Horizon
  Conservation.

  Zero proof holes, zero external dependencies (`Init` only).
-/

namespace CoalescedQ4kBn16AndTurnTailHorizonConservationLaw

-- ============================================================================
-- Section 1: High-Occupancy 16-Lane Coalesced `BN=16, BK=128` `Q4_K` Tile Law
-- ============================================================================

/-- Threadgroup SRAM footprint in bytes for single-weight Paired-K `BM=8, BK=128`
    (`stride = 132` halfs = `264` bytes/row). -/
def pairedKBk128SramBytes (bn : Nat) : Nat :=
  (8 + bn) * 132 * 2

/-- Resident threadgroups per GPU core under a `32,768`-byte threadgroup SRAM cap. -/
def residentTgsPerCore (sramBytes : Nat) : Nat :=
  if sramBytes = 0 then 0 else 32768 / sramBytes

/-- 16-lane coalesced row index for warp `sg in 0..3`, pass `it in 0..1`,
    half-warp row `sub_r in 0..1`. -/
def lane16RowIdx (sg it subR : Nat) : Nat :=
  sg * 4 + it * 2 + subR

/-- Contiguous byte offset into a 64-byte half-superblock `qs` buffer for
    half-warp lane `hl in 0..15` (`4` bytes/lane). -/
def lane16QsByteOff (hl : Nat) : Nat :=
  hl * 4

/-- Starting element offset in `[0..127]` for half-warp lane `hl in 0..15`
    (lower nibble half4 at `doff`, upper nibble half4 at `doff + 32`). -/
def lane16ElemBase (hl : Nat) : Nat :=
  (hl / 8) * 64 + (hl % 8) * 4

theorem bn16_bk128_sram_exact :
    pairedKBk128SramBytes 16 = 6336 := by
  native_decide

theorem bn32_bk128_sram_exact :
    pairedKBk128SramBytes 32 = 10560 := by
  native_decide

theorem bn16_strictly_lifts_occupancy_from_3_to_5 :
    residentTgsPerCore (pairedKBk128SramBytes 16) = 5 ∧
    residentTgsPerCore (pairedKBk128SramBytes 32) = 3 ∧
    residentTgsPerCore (pairedKBk128SramBytes 16) >
      residentTgsPerCore (pairedKBk128SramBytes 32) := by
  native_decide

/-- Every row `r in 0..15` is covered by a unique `(sg, it, subR)` triple
    (`4 warps x 2 passes x 2 rows/warp = 16 rows`, 2 rows/warp = 4x fewer
    DRAM cache lines per warp load than 8 rows/warp). -/
theorem lane16_row_bijection (r : Nat) (hr : r < 16) :
    let sg := r / 4
    let it := (r % 4) / 2
    let subR := r % 2
    sg < 4 ∧ it < 2 ∧ subR < 2 ∧ lane16RowIdx sg it subR = r := by
  dsimp [lane16RowIdx]
  omega

theorem lane16_row_injective
    (sg1 it1 sr1 sg2 it2 sr2 : Nat)
    (_hsg1 : sg1 < 4) (hit1 : it1 < 2) (hsr1 : sr1 < 2)
    (_hsg2 : sg2 < 4) (hit2 : it2 < 2) (hsr2 : sr2 < 2)
    (heq : lane16RowIdx sg1 it1 sr1 = lane16RowIdx sg2 it2 sr2) :
    sg1 = sg2 ∧ it1 = it2 ∧ sr1 = sr2 := by
  unfold lane16RowIdx at heq
  omega

/-- Every element `k in 0..127` in a half-superblock is written by a unique
    `(hl, hiNibble, laneElem)` triple with `hl < 16`, `hiNibble < 2`, `laneElem < 4`. -/
theorem lane16_elem_bijection (k : Nat) (hk : k < 128) :
    let qp := k / 64
    let rem64 := k % 64
    let hiNib := rem64 / 32
    let off32 := rem64 % 32
    let hl := qp * 8 + off32 / 4
    let le := off32 % 4
    hl < 16 ∧ hiNib < 2 ∧ le < 4 ∧
    lane16ElemBase hl + hiNib * 32 + le = k := by
  dsimp [lane16ElemBase]
  omega

/-- Epilogue `sA` (FP16) and `sB` (FP32) reduction buffers strictly accommodate
    all `4 warps x 8 x 16 = 512` accumulator entries. -/
theorem bn16_epilogue_sram_headroom :
    4 * 8 * 16 ≤ 8 * 132 ∧ 4 * 8 * 16 * 4 ≤ 16 * 132 * 2 := by
  native_decide

-- ============================================================================
-- Section 2: Turn-Tail `room`-Invariant Diffusion Horizon Conservation Law
-- ============================================================================

/-- Hardware-only commit verify cap for diffusion block-size adaptation:
    strictly ignores transient turn-tail `room` so the final `<= 7` tokens of
    Turn `t` never collapse `block_size` from `8` down to `4`. -/
def horizonCommitVerifyCap (dfVcap dfHw : Nat) : Nat :=
  min dfVcap dfHw

/-- Canonical dead-token horizon cap rounding `min(cfgBlk, maxVerifyCap)`
    into `{4, 8, 16}`. -/
def deadTokenHorizonCap (cfgBlk maxVerifyCap : Nat) : Nat :=
  let raw := if maxVerifyCap > 0 then min cfgBlk maxVerifyCap else cfgBlk
  if raw >= 16 then 16
  else if raw >= 8 then 8
  else 4

/-- Turn-boundary horizon preservation law: preserves live `>= 8` horizons
    across turns while preventing a collapsed `4`-token horizon from poisoning
    fresh turns when `maxBlk >= 8`. -/
def turnHorizonPreservedBlockSize (curBlk maxBlk : Nat) : Nat :=
  if curBlk = 0 then
    max 4 maxBlk
  else if maxBlk >= 8 then
    min maxBlk (max 8 curBlk)
  else
    min maxBlk curBlk

theorem commit_cap_invariant_to_turn_tail_room
    (dfVcap dfHw : Nat) (hv : dfVcap >= 8) (hh : dfHw >= 8) :
    horizonCommitVerifyCap dfVcap dfHw >= 8 := by
  unfold horizonCommitVerifyCap
  omega

theorem commit_cap_prevents_tail_horizon_collapse
    (cfgBlk dfVcap dfHw : Nat)
    (hc : cfgBlk >= 8) (hv : dfVcap >= 8) (hh : dfHw >= 8) :
    deadTokenHorizonCap cfgBlk (horizonCommitVerifyCap dfVcap dfHw) >= 8 := by
  unfold deadTokenHorizonCap horizonCommitVerifyCap
  dsimp only
  split
  · split
    · omega
    · split <;> omega
  · omega

theorem turn_horizon_preserves_healthy_and_recovers_collapsed :
    turnHorizonPreservedBlockSize 8 16 = 8 ∧
    turnHorizonPreservedBlockSize 16 16 = 16 ∧
    turnHorizonPreservedBlockSize 0 16 = 16 ∧
    turnHorizonPreservedBlockSize 4 16 = 8 ∧
    turnHorizonPreservedBlockSize 4 8 = 8 ∧
    turnHorizonPreservedBlockSize 4 4 = 4 := by
  native_decide

theorem turn_horizon_bounded_and_noncollapsed
    (curBlk maxBlk : Nat) (hmax : maxBlk >= 8) :
    8 ≤ turnHorizonPreservedBlockSize curBlk maxBlk ∧
    turnHorizonPreservedBlockSize curBlk maxBlk ≤ maxBlk := by
  unfold turnHorizonPreservedBlockSize
  split
  · omega
  · omega

end CoalescedQ4kBn16AndTurnTailHorizonConservationLaw

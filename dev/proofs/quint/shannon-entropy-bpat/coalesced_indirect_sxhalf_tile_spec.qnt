// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine verification for Bank-Conflict-Free `sX[8][264]`
// Coalesced-Indirect Hot MoE Tiles + `SxQ5Zero.` (`Q5_0`) Unpacker.
//
// Verifies across all randomized shapes `(B, H, ff_e, cnt, activeHotGroups)`
// and 3 independent adversarial mutants:
//   - M1_q5_unaligned_stride: wrong odd stride (23B) violates 2-byte alignment
//   - M2_coal_meta_overlap: overlapping HOT sX indirect slot with HOT AMX
//   - M3_tail_oob_block_read: missing `b_idx < nb` tail guard on non-256-multiple `ff_e`

module coalesced_indirect_sxhalf_tile_spec {

  pure val COAL_META_WORDS = 2048
  pure val HOT_AMX_DN_END = 19
  pure val HOT_SX_GU_OFF = 20
  pure val HOT_SX_DN_OFF = 24
  pure val COLD_PAIRS_OFF = 32
  pure val HOT_GROUPS_OFF = 288
  pure val HOT_GROUP_STRIDE = 20
  pure val MAX_HOT_GROUPS = 64

  pure def ceilDiv(a: int, b: int): int =
    if (a <= 0 or b <= 0) 0 else (a + b - 1) / b

  pure def q5StrideBytes: int = 22

  pure def sxQ5Off(lane: int): int = (lane % 4) * 4

  pure def sxQ5AllLoadsAligned(b: int, lane: int): bool = {
    val bp = b * q5StrideBytes
    val off = sxQ5Off(lane)
    bp % 2 == 0 and (bp + 2) % 2 == 0 and (bp + 4) % 2 == 0 and
    (bp + 6 + off) % 2 == 0 and (bp + 8 + off) % 2 == 0
  }

  pure def coalMetaLayoutDisjoint(sxGuOff: int, sxDnOff: int): bool =
    HOT_AMX_DN_END <= sxGuOff and
    sxGuOff + 3 <= sxDnOff and
    sxDnOff + 3 <= COLD_PAIRS_OFF and
    HOT_GROUPS_OFF + MAX_HOT_GROUPS * HOT_GROUP_STRIDE <= COAL_META_WORDS

  pure def hotSxTailBlockSafe(nb: int, iter: int, blk0: int, guardEnabled: bool): bool = {
    val bIdx = iter * 8 + blk0
    if (guardEnabled) (bIdx < nb implies bIdx >= 0 and bIdx < nb)
    else bIdx < nb
  }

  pure def hotAmxBarriers(kDim: int): int = 2 * ceilDiv(kDim, 32)
  pure def hotSxBarriers(kDim: int): int = 2 * ceilDiv(kDim, 256)

  var step: int
  var hDim: int
  var ffE: int
  var cnt: int
  var hotGroups: int
  var lane: int
  var blockIdx: int
  var sxGuOff: int
  var sxDnOff: int
  var tailGuardOn: bool
  var q5Stride: int

  action init = all {
    step' = 0,
    hDim' = 2816,
    ffE' = 704,
    cnt' = 8,
    hotGroups' = 12,
    lane' = 0,
    blockIdx' = 0,
    sxGuOff' = HOT_SX_GU_OFF,
    sxDnOff' = HOT_SX_DN_OFF,
    tailGuardOn' = true,
    q5Stride' = 22,
  }

  action stepWave = {
    nondet h = Set(1024, 2048, 2816, 4096).oneOf()
    nondet f = Set(512, 704, 1408, 2112).oneOf()
    nondet c = Set(2, 3, 4, 5, 6, 7, 8, 9, 12, 16).oneOf()
    nondet g = Set(1, 4, 8, 12, 16, 32, 63).oneOf()
    nondet l = Set(0, 1, 2, 3, 15, 24, 28, 31).oneOf()
    nondet b = Set(0, 1, 7, 15, 21).oneOf()
    all {
      step' = step + 1,
      hDim' = h,
      ffE' = f,
      cnt' = c,
      hotGroups' = g,
      lane' = l,
      blockIdx' = b,
      sxGuOff' = HOT_SX_GU_OFF,
      sxDnOff' = HOT_SX_DN_OFF,
      tailGuardOn' = true,
      q5Stride' = 22,
    }
  }

  // Inv 1: Strict 2-byte alignment of `SxQ5Zero.` loads
  val invQ5Alignment = {
    val bp = blockIdx * q5Stride
    val off = sxQ5Off(lane)
    bp % 2 == 0 and (bp + 6 + off) % 2 == 0 and (bp + 8 + off) % 2 == 0
  }

  // Inv 2: Disjoint `coal_meta` indirect slots
  val invCoalMetaDisjoint = coalMetaLayoutDisjoint(sxGuOff, sxDnOff)

  // Inv 3: Tail-safe `Q5_0` sub-block read across last `k0 += 256` iteration (`blk0 = 7`)
  val invTailBlockSafe = {
    val nb = ffE / 32
    val lastIter = ceilDiv(nb, 8) - 1
    hotSxTailBlockSafe(nb, lastIter, 7, tailGuardOn)
  }

  // Inv 4: Single-pass for `cnt <= 8`, two-pass for `9 <= cnt <= 16`, strictly in-bounds `coal_meta`
  val invChunkAndBounds = {
    val passes = ceilDiv(cnt, 8)
    (cnt <= 8 implies passes == 1) and
    (cnt > 8 implies passes == 2) and
    (HOT_GROUPS_OFF + (hotGroups - 1) * HOT_GROUP_STRIDE + 2 + (cnt - 1) < COAL_META_WORDS)
  }

  // Inv 5: Strict barrier dominance over legacy `hot_amx`
  val invBarrierDominance =
    hotSxBarriers(hDim) < hotAmxBarriers(hDim) and
    hotSxBarriers(ffE) < hotAmxBarriers(ffE)

  val invAll =
    invQ5Alignment and invCoalMetaDisjoint and invTailBlockSafe and
    invChunkAndBounds and invBarrierDominance

  // Adversarial Mutant 1: unaligned odd stride (23B) violates `invQ5Alignment`
  action mutant1OddStride = all {
    step' = step + 1,
    hDim' = hDim,
    ffE' = ffE,
    cnt' = cnt,
    hotGroups' = hotGroups,
    lane' = 3,
    blockIdx' = 1,
    sxGuOff' = sxGuOff,
    sxDnOff' = sxDnOff,
    tailGuardOn' = true,
    q5Stride' = 23,
  }

  // Adversarial Mutant 2: overlapping `coal_meta` slot (`16`) violates `invCoalMetaDisjoint`
  action mutant2OverlapSlot = all {
    step' = step + 1,
    hDim' = hDim,
    ffE' = ffE,
    cnt' = cnt,
    hotGroups' = hotGroups,
    lane' = lane,
    blockIdx' = blockIdx,
    sxGuOff' = 16,
    sxDnOff' = 20,
    tailGuardOn' = true,
    q5Stride' = 22,
  }

  // Adversarial Mutant 3: unguarded tail block on `ffE = 704 (nb = 22)` violates `invTailBlockSafe`
  action mutant3UnguardedTail = all {
    step' = step + 1,
    hDim' = hDim,
    ffE' = 704,
    cnt' = cnt,
    hotGroups' = hotGroups,
    lane' = 31,
    blockIdx' = 21,
    sxGuOff' = sxGuOff,
    sxDnOff' = sxDnOff,
    tailGuardOn' = false,
    q5Stride' = 22,
  }
}

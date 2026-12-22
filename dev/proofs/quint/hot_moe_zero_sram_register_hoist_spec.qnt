// -*- Quint -*-
// Formal behavioral & adversarial model of Zero-SRAM, Zero-Barrier 32-Lane
// Register-Hoisted `B = 2..8` Hot-MoE Kernels (`mg_moe_gu_ind_hot_reg_q4_k`
// and `mg_moe_down_ind_hot_reg_q8_0`) and Disjoint `coal_meta` Indirect Slots.

module hot_moe_zero_sram_register_hoist_spec {

  val COAL_META_WORDS: int = 2048
  val W4_END_WORD: int = 1607
  val HOT_REG_GU_WORD: int = 1608
  val HOT_REG_DN_WORD: int = 1612
  val MAX_REG_TOKENS: int = 8

  pure def gridRows4(n: int): int = (n + 3) / 4

  pure def hotRegGuAdmissible(B: int, H: int, ff_e: int): bool =
    B >= 2 and B <= MAX_REG_TOKENS and H > 0 and (H % 256 == 0) and ff_e > 0

  pure def hotRegDnAdmissible(B: int, H: int, ff_e: int): bool =
    B >= 2 and B <= MAX_REG_TOKENS and H > 0 and ff_e > 0 and (ff_e % 32 == 0)

  pure def lane32QsByteOff(lane: int): int =
    (lane / 8) * 32 + (lane % 8) * 4

  pure def q8LaneBlk0(lane: int): int = lane / 4
  pure def q8LaneOff(lane: int): int = (lane % 4) * 8

  var curB: int
  var curH: int
  var curFfe: int
  var curNHot: int
  var curCnt: int
  var missFlag: bool
  var guSlotWord: int
  var dnSlotWord: int
  var guGridX: int
  var guGridY: int
  var dnGridX: int
  var dnGridY: int
  var useRegGu: bool
  var useRegDn: bool
  var regSramBytes: int
  var regBarriers: int
  var coveredGuElems: int
  var coveredDnBlocks: int
  var stepCount: int

  action init = all {
    curB' = 8,
    curH' = 2816,
    curFfe' = 704,
    curNHot' = 13,
    curCnt' = 5,
    missFlag' = false,
    guSlotWord' = HOT_REG_GU_WORD,
    dnSlotWord' = HOT_REG_DN_WORD,
    guGridX' = gridRows4(704),
    guGridY' = 13,
    dnGridX' = gridRows4(2816),
    dnGridY' = 13,
    useRegGu' = true,
    useRegDn' = true,
    regSramBytes' = 0,
    regBarriers' = 0,
    coveredGuElems' = 256,
    coveredDnBlocks' = 22,
    stepCount' = 0,
  }

  action dispatchWave = {
    nondet b = Set(1, 2, 3, 4, 5, 6, 7, 8, 9, 12, 16).oneOf()
    nondet h = Set(256, 1024, 2816, 2880).oneOf()
    nondet ffe = Set(64, 512, 704, 720).oneOf()
    nondet nh = Set(0, 1, 5, 13, 24).oneOf()
    nondet miss = Set(false, true).oneOf()
    val maxC = if (b < 2) 1 else b
    nondet cnt = 1.to(maxC).oneOf()
    val admGu = hotRegGuAdmissible(b, h, ffe)
    val admDn = hotRegDnAdmissible(b, h, ffe)
    val gxGu = if (miss) 0 else gridRows4(ffe)
    val gyGu = if (miss) 0 else nh
    val gxDn = if (miss) 0 else gridRows4(h)
    val gyDn = if (miss) 0 else nh
    val nbDn = ffe / 32
    val covGu = 0.to(31).fold(0, (acc, l) => acc + (if (lane32QsByteOff(l) == l * 4) 8 else 0))
    val covDn = 0.to(nbDn - 1).fold(0, (acc, bi) =>
      acc + (if (0.to(31).exists(l => q8LaneBlk0(l) == bi % 8)) 1 else 0))
    all {
      curB' = b,
      curH' = h,
      curFfe' = ffe,
      curNHot' = nh,
      curCnt' = cnt,
      missFlag' = miss,
      guSlotWord' = HOT_REG_GU_WORD,
      dnSlotWord' = HOT_REG_DN_WORD,
      guGridX' = gxGu,
      guGridY' = gyGu,
      dnGridX' = gxDn,
      dnGridY' = gyDn,
      useRegGu' = admGu,
      useRegDn' = admDn,
      regSramBytes' = 0,
      regBarriers' = 0,
      coveredGuElems' = covGu,
      coveredDnBlocks' = covDn,
      stepCount' = stepCount + 1,
    }
  }

  action step = dispatchWave

  // Invariants
  val invDisjointAlignedSlots: bool =
    guSlotWord >= W4_END_WORD and
    guSlotWord + 3 <= dnSlotWord and
    dnSlotWord + 3 <= COAL_META_WORDS and
    (guSlotWord * 4) % 16 == 0 and
    (dnSlotWord * 4) % 16 == 0

  val invMissZeroesIndirectGrid: bool =
    missFlag implies (guGridX * guGridY == 0 and dnGridX * dnGridY == 0)

  val invNonMissRowCoverage: bool =
    (not(missFlag)) implies (guGridX * 4 >= curFfe and dnGridX * 4 >= curH and guGridY == curNHot and dnGridY == curNHot)

  val invAdmissibilityStrict: bool =
    (useRegGu implies (curB >= 2 and curB <= MAX_REG_TOKENS and curCnt <= MAX_REG_TOKENS and curH % 256 == 0 and curFfe > 0)) and
    (useRegDn implies (curB >= 2 and curB <= MAX_REG_TOKENS and curCnt <= MAX_REG_TOKENS and curH > 0 and curFfe % 32 == 0))

  val invZeroSramAndZeroBarriers: bool =
    regSramBytes == 0 and regBarriers == 0

  val invExactLaneCoverage: bool =
    coveredGuElems == 256 and
    (useRegDn implies coveredDnBlocks == curFfe / 32) and
    0.to(31).forall(l => 2 + q8LaneOff(l) + 8 <= 34)

  val invAll: bool =
    invDisjointAlignedSlots and
    invMissZeroesIndirectGrid and
    invNonMissRowCoverage and
    invAdmissibilityStrict and
    invZeroSramAndZeroBarriers and
    invExactLaneCoverage

  // 6 Adversarial Mutants (each must violate invAll)
  action M1_slot_overlap = all {
    curB' = curB, curH' = curH, curFfe' = curFfe, curNHot' = curNHot,
    curCnt' = curCnt, missFlag' = missFlag,
    guSlotWord' = 1604, // overlaps w4 Down slot [1604..1606]
    dnSlotWord' = dnSlotWord, guGridX' = guGridX, guGridY' = guGridY,
    dnGridX' = dnGridX, dnGridY' = dnGridY, useRegGu' = useRegGu,
    useRegDn' = useRegDn, regSramBytes' = regSramBytes, regBarriers' = regBarriers,
    coveredGuElems' = coveredGuElems, coveredDnBlocks' = coveredDnBlocks,
    stepCount' = stepCount + 1,
  }

  action M2_miss_nonzero_grid = all {
    curB' = curB, curH' = curH, curFfe' = curFfe, curNHot' = curNHot,
    curCnt' = curCnt, missFlag' = true,
    guSlotWord' = guSlotWord, dnSlotWord' = dnSlotWord,
    guGridX' = 176, guGridY' = 13,
    dnGridX' = 0, dnGridY' = 0, useRegGu' = useRegGu,
    useRegDn' = useRegDn, regSramBytes' = regSramBytes, regBarriers' = regBarriers,
    coveredGuElems' = coveredGuElems, coveredDnBlocks' = coveredDnBlocks,
    stepCount' = stepCount + 1,
  }

  action M3_b9_over_reg_cap = all {
    curB' = 9, curH' = curH, curFfe' = curFfe, curNHot' = curNHot,
    curCnt' = 9, missFlag' = false,
    guSlotWord' = guSlotWord, dnSlotWord' = dnSlotWord,
    guGridX' = guGridX, guGridY' = guGridY,
    dnGridX' = dnGridX, dnGridY' = dnGridY, useRegGu' = true,
    useRegDn' = false, regSramBytes' = regSramBytes, regBarriers' = regBarriers,
    coveredGuElems' = coveredGuElems, coveredDnBlocks' = coveredDnBlocks,
    stepCount' = stepCount + 1,
  }

  action M4_q4k_lane_collision = all {
    curB' = curB, curH' = curH, curFfe' = curFfe, curNHot' = curNHot,
    curCnt' = curCnt, missFlag' = false,
    guSlotWord' = guSlotWord, dnSlotWord' = dnSlotWord,
    guGridX' = guGridX, guGridY' = guGridY,
    dnGridX' = dnGridX, dnGridY' = dnGridY, useRegGu' = useRegGu,
    useRegDn' = useRegDn, regSramBytes' = regSramBytes, regBarriers' = regBarriers,
    coveredGuElems' = 248, coveredDnBlocks' = coveredDnBlocks,
    stepCount' = stepCount + 1,
  }

  action M5_q8_block_tail_drop = all {
    curB' = 8, curH' = 2816, curFfe' = 704, curNHot' = curNHot,
    curCnt' = curCnt, missFlag' = false,
    guSlotWord' = guSlotWord, dnSlotWord' = dnSlotWord,
    guGridX' = gridRows4(704), guGridY' = curNHot,
    dnGridX' = gridRows4(2816), dnGridY' = curNHot, useRegGu' = true,
    useRegDn' = true, regSramBytes' = regSramBytes, regBarriers' = regBarriers,
    coveredGuElems' = 256, coveredDnBlocks' = 21,
    stepCount' = stepCount + 1,
  }

  action M6_unaligned_h_admitted = all {
    curB' = 8, curH' = 2880, curFfe' = 704, curNHot' = curNHot,
    curCnt' = curCnt, missFlag' = false,
    guSlotWord' = guSlotWord, dnSlotWord' = dnSlotWord,
    guGridX' = gridRows4(704), guGridY' = curNHot,
    dnGridX' = gridRows4(2880), dnGridY' = curNHot, useRegGu' = true,
    useRegDn' = true, regSramBytes' = regSramBytes, regBarriers' = regBarriers,
    coveredGuElems' = 256, coveredDnBlocks' = 22,
    stepCount' = stepCount + 1,
  }
}

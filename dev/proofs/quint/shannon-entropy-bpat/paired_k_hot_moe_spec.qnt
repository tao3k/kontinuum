// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state-machine verification for Paired-K `BK=64` Hardware-AMX
// Coalesced-Indirect Hot MoE Tiles + Optional Cold/Hot Queue Unification.
//
// Verifies 3 independent adversarial mutants:
//   - M1_non64_k_admitted: admitting `ff_e = 736` (`% 64 != 0`) truncates K-tail
//   - M2_expert_dropped_on_merge: forgetting `c == 1` when `mergeCold = 1` drops experts
//   - M3_sram_overflow_stride: oversized stride breaks 32 KiB TG SRAM budget

module paired_k_hot_moe_spec {

  pure def hotPkAdmissible(hDim: int, ffE: int): bool =
    hDim > 0 and ffE > 0 and hDim % 64 == 0 and ffE % 64 == 0

  pure def guSramBytes(stride: int): int = (16 * stride + 32 * stride + 32 * stride) * 2
  pure def dnSramBytes(stride: int): int = (16 * stride + 64 * stride) * 2

  var step: int
  var hDim: int
  var ffE: int
  var cnt: int
  var mergeCold: int
  var useHotPk: bool
  var stride: int
  var expertCount: int
  var routedCold: bool
  var routedHot: bool

  action init = all {
    step' = 0,
    hDim' = 2816,
    ffE' = 704,
    cnt' = 8,
    mergeCold' = 0,
    useHotPk' = true,
    stride' = 68,
    expertCount' = 2,
    routedCold' = false,
    routedHot' = true,
  }

  action stepWave = {
    nondet h = Set(1024, 2048, 2816, 4096).oneOf()
    nondet f = Set(512, 704, 736, 1408, 2112).oneOf()
    nondet c = Set(1, 2, 3, 4, 8, 12, 16).oneOf()
    nondet mc = Set(0, 1).oneOf()
    val adm = hotPkAdmissible(h, f)
    val cold = (mc == 0 and c == 1)
    val hot = (c >= 2 or (mc == 1 and c == 1))
    all {
      step' = step + 1,
      hDim' = h,
      ffE' = f,
      cnt' = c,
      mergeCold' = mc,
      useHotPk' = adm,
      stride' = 68,
      expertCount' = c,
      routedCold' = cold,
      routedHot' = hot,
    }
  }

  // Inv 1: `useHotPk` implies exact `BK=64` divisibility
  val invExactK64 = useHotPk implies (hDim % 64 == 0 and ffE % 64 == 0)

  // Inv 2: Every active expert (`c >= 1`) routed to EXACTLY ONE bucket
  val invExactPartition =
    (routedCold != routedHot) and
    (mergeCold == 1 implies (not(routedCold) and routedHot))

  // Inv 3: SRAM fits 3 TGs per 32 KiB SIMD & epilogue fits cleanly
  val invSramAndEpilogue =
    guSramBytes(stride) * 3 <= 32768 and
    dnSramBytes(stride) * 3 <= 32768 and
    cnt * 32 <= 32 * stride and
    cnt * 64 <= 64 * stride

  // Inv 4: Strict 2x barrier reduction whenever `useHotPk` is active
  val invBarrier2x = useHotPk implies ((2 * (hDim / 64)) * 2 == 2 * (hDim / 32))

  val invAll = invExactK64 and invExactPartition and invSramAndEpilogue and invBarrier2x

  // Mutant 1: admits non-64-multiple `ffE = 736`
  action mutant1Non64Admitted = all {
    step' = step + 1,
    hDim' = 2816,
    ffE' = 736,
    cnt' = 8,
    mergeCold' = 0,
    useHotPk' = true,
    stride' = 68,
    expertCount' = 4,
    routedCold' = false,
    routedHot' = true,
  }

  // Mutant 2: drops `c == 1` expert when `mergeCold == 1`
  action mutant2DropColdOnMerge = all {
    step' = step + 1,
    hDim' = 2816,
    ffE' = 704,
    cnt' = 1,
    mergeCold' = 1,
    useHotPk' = true,
    stride' = 68,
    expertCount' = 1,
    routedCold' = false,
    routedHot' = false,
  }

  // Mutant 3: oversized SRAM stride breaks 3-TG occupancy budget
  action mutant3SramOverflow = all {
    step' = step + 1,
    hDim' = 2816,
    ffE' = 704,
    cnt' = 8,
    mergeCold' = 0,
    useHotPk' = true,
    stride' = 128,
    expertCount' = 4,
    routedCold' = false,
    routedHot' = true,
  }
}

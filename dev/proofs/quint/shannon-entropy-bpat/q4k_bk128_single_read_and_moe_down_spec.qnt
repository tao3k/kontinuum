// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial State-Machine Model for Q4_K BK=128 Single-Read AMX,
// Exact Paired-K K%bk==0 Divisibility, and Coalesced K-Quant MoE Down (`QK-1..QK-3`).

module q4k_bk128_single_read_and_moe_down_spec {

  pure def q4kEffectiveSbBytes(bk: int): int =
    (if (bk >= 256) 1 else if (bk >= 128) 2 else 4) * 16 + 128

  pure def pairedKSramBytes(bm: int, bn: int, bk: int, pad: int, stagedW: int): int =
    (bm + stagedW * bn) * (bk + pad) * 2

  pure def pairedKDivisible(isPairedK: bool, K: int, bk: int): bool =
    if (not(isPairedK)) true else (bk > 0 and K % bk == 0)

  pure def q4kSuperblockRereadBps(isMma: bool, isQ4K: bool, stagedW: int, bk: int, K: int): int =
    if (isMma and isQ4K and stagedW == 1 and bk < 128 and K % 128 == 0) 1120 else 1000

  pure def moeDownCoalescedSupported(dt: int): bool =
    dt == 2 or dt == 6 or dt == 8 or dt == 12 or dt == 14

  pure def moeGuHotW4Bk64OccupancyOk(coreSram: int): bool =
    coreSram / pairedKSramBytes(8, 16, 64, 4, 2) >= 6

  pure def moeCoalLayerReady(hasColdGu: bool, hasColdDn: bool, hasLegacyHot: bool, hasPkHot: bool, hasW4Hot: bool): bool =
    hasColdGu and hasColdDn and (hasLegacyHot or (hasPkHot and hasW4Hot))

  var stepCount: int
  var lastK: int
  var lastBk: int
  var lastSram: int
  var lastCoreSram: int
  var lastRereadBps: int
  var lastDownDt: int
  var lastCoalReady: bool
  var truncationViolations: int
  var sramOverflowViolations: int
  var rooflineRefuted: bool

  action init = all {
    stepCount' = 0,
    lastK' = 2816,
    lastBk' = 128,
    lastSram' = 10560,
    lastCoreSram' = 32768,
    lastRereadBps' = 1000,
    lastDownDt' = 12,
    lastCoalReady' = true,
    truncationViolations' = 0,
    sramOverflowViolations' = 0,
    rooflineRefuted' = true
  }

  action dispatchPairedK = {
    nondet K = oneOf(Set(512, 704, 2048, 2112, 2816, 4096))
    nondet bk = oneOf(Set(64, 128))
    nondet coreSram = oneOf(Set(32768, 49152, 65536))
    nondet stagedW = oneOf(Set(1, 2))
    val bn = if (stagedW == 1) 32 else 16
    val sram = pairedKSramBytes(8, bn, bk, 4, stagedW)
    val adm = pairedKDivisible(true, K, bk) and sram <= coreSram
    val effBk = if (adm) bk else 64
    val effSram = pairedKSramBytes(8, bn, effBk, 4, stagedW)
    val trunc = if ((K / effBk) * effBk == K) 0 else 1
    val ovf = if (effSram <= coreSram) 0 else 1
    all {
      stepCount' = stepCount + 1,
      lastK' = K,
      lastBk' = effBk,
      lastSram' = effSram,
      lastCoreSram' = coreSram,
      lastRereadBps' = q4kSuperblockRereadBps(true, true, stagedW, effBk, K),
      lastDownDt' = lastDownDt,
      lastCoalReady' = lastCoalReady,
      truncationViolations' = truncationViolations + trunc,
      sramOverflowViolations' = sramOverflowViolations + ovf,
      rooflineRefuted' = (rooflineRefuted and (q4kEffectiveSbBytes(128) < q4kEffectiveSbBytes(64)))
    }
  }

  action dispatchMoeDownAndHotGu = {
    nondet dt = oneOf(Set(2, 6, 8, 12, 14, 99))
    nondet H = oneOf(Set(704, 2048, 2112, 2816))
    nondet hasLegacy = oneOf(Set(true, false))
    val coldOk = moeDownCoalescedSupported(dt)
    val pkW4Ok = moeDownCoalescedSupported(dt)
    val ready = moeCoalLayerReady(true, coldOk, hasLegacy, pkW4Ok, pkW4Ok)
    val effBk = 64
    val trunc = if ((H / effBk) * effBk == H) 0 else 1
    val sram = pairedKSramBytes(8, 16, effBk, 4, 2)
    val ovf = if (moeGuHotW4Bk64OccupancyOk(lastCoreSram)) 0 else 1
    all {
      stepCount' = stepCount + 1,
      lastK' = H,
      lastBk' = effBk,
      lastSram' = sram,
      lastCoreSram' = lastCoreSram,
      lastRereadBps' = 1000,
      lastDownDt' = dt,
      lastCoalReady' = ready,
      truncationViolations' = truncationViolations + trunc,
      sramOverflowViolations' = sramOverflowViolations + ovf,
      rooflineRefuted' = rooflineRefuted
    }
  }

  action step = any {
    dispatchPairedK,
    dispatchMoeDownAndHotGu
  }

  val invZeroTruncation: bool = truncationViolations == 0
  val invSramBounded: bool = sramOverflowViolations == 0 and lastSram <= lastCoreSram
  val invOccupancy3Tgs: bool = lastCoreSram / lastSram >= 3
  val invRereadBounded: bool = lastRereadBps >= 1000 and lastRereadBps <= 1120
  val invUnknownDownRejected: bool = (lastDownDt == 99) implies not(lastCoalReady)
  val invRooflineRefuted: bool = rooflineRefuted

  val invAll: bool = all {
    invZeroTruncation,
    invSramBounded,
    invOccupancy3Tgs,
    invRereadBounded,
    invUnknownDownRejected,
    invRooflineRefuted
  }
}

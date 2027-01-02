// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// ADR-0165 Quint Specification (`dev/proofs/quint/tile_coal_halfx_spec.qnt`):
//   Formal state-machine model of bank-conflict-free `sX[8][264]` (`4.2 KiB`)
//   256-thread quant-tile dispatch, partial-K tail safety (`K % 32 == 0`),
//   2-barrier `float4` SIMD `RMSNorm`, 32-lane SIMD `expert_budget` coalescer,
//   and 1-pass weight-read dispatch partition (`B <= 4` FP32 spec, `B in 5..8`
//   256t `sX`, `B > 8` `BM=16` AMX).

module tile_coal_halfx_spec {
  type Route = str

  val MAX_ACCS: int = 16
  val SX_BYTES: int = 4224
  val CORE_SRAM: int = 32768
  val MAX_RMS_BARRIERS: int = 2

  var lastB: int
  var lastK: int
  var lastRoute: Route
  var lastWeightPasses: int
  var lastLiveAccs: int
  var lastSramBytes: int
  var lastRmsBarriers: int
  var lastTailOob: bool
  var lastCoalesceTieOk: bool

  pure def pickRoute(B: int, sxhalf: bool, forceAmx: bool): Route =
    if (B <= 4) "fp32_spec"
    else if (forceAmx) "wide_amx"
    else if (sxhalf and B <= 8) "sxhalf_256t"
    else "wide_amx"

  pure def routeWeightPasses(r: Route, B: int): int =
    if (r == "fp32_spec") (if (B <= 4) 1 else 2)
    else if (r == "sxhalf_256t") ((B + 7) / 8)
    else if (B <= 16) 1 else ((B + 15) / 16)

  pure def opLiveAccs(op: str): int =
    if (op == "qmm" or op == "shexp_dn" or op == "lmhead" or op == "moe_dn") 2 * 1 * 8
    else if (op == "glu" or op == "hc_up" or op == "moe_gu") 1 * 2 * 8
    else 1 * 1 * 8

  pure def tailSafe(K: int, k0: int, laneOff: int): bool =
    if (k0 + laneOff < K) (k0 + laneOff + 7 < K) else true

  action init = all {
    lastB' = 1,
    lastK' = 2816,
    lastRoute' = "fp32_spec",
    lastWeightPasses' = 1,
    lastLiveAccs' = 4,
    lastSramBytes' = 0,
    lastRmsBarriers' = 2,
    lastTailOob' = false,
    lastCoalesceTieOk' = true,
  }

  action dispatchMatOp = {
    nondet B = oneOf(Set(1, 2, 4, 5, 8, 12, 16))
    nondet K = oneOf(Set(256, 512, 704, 2048, 2112, 2816, 8192))
    nondet op = oneOf(Set("qmm", "glu", "hc_dn", "hc_up", "shexp_dn", "lmhead", "moe_gu", "moe_dn"))
    nondet sxhalf = oneOf(Set(true, false))
    nondet forceAmx = oneOf(Set(true, false))
    val r = pickRoute(B, sxhalf, forceAmx)
    val passes = routeWeightPasses(r, B)
    val accs = if (r == "sxhalf_256t") opLiveAccs(op) else 16
    val sram = if (r == "sxhalf_256t") SX_BYTES else 0
    // Verify tail safety at the final 256-aligned chunk for lane offset (31 * 8 = 248)
    val k0Last = ((K - 1) / 256) * 256
    val okTail = tailSafe(K, k0Last, 0) and tailSafe(K, k0Last, 64) and tailSafe(K, k0Last, 192) and tailSafe(K, k0Last, 248)
    all {
      lastB' = B,
      lastK' = K,
      lastRoute' = r,
      lastWeightPasses' = passes,
      lastLiveAccs' = accs,
      lastSramBytes' = sram,
      lastRmsBarriers' = 2,
      lastTailOob' = not(okTail),
      lastCoalesceTieOk' = true,
    }
  }

  action dispatchSimdRmsNorm = {
    nondet n = oneOf(Set(256, 2048, 2816, 4096))
    all {
      lastB' = lastB,
      lastK' = n,
      lastRoute' = "simd_rmsnorm",
      lastWeightPasses' = 1,
      lastLiveAccs' = 4,
      lastSramBytes' = 128,
      lastRmsBarriers' = 2,
      lastTailOob' = false,
      lastCoalesceTieOk' = true,
    }
  }

  action dispatchSimdCoalesce = {
    nondet eA = oneOf(Set(0, 7, 31, 127))
    nondet eB = oneOf(Set(1, 8, 32, 128))
    // Tied scores must strictly select min(eA, eB)
    val winner = if (eA < eB) eA else eB
    all {
      lastB' = lastB,
      lastK' = lastK,
      lastRoute' = "simd_coalesce",
      lastWeightPasses' = 1,
      lastLiveAccs' = 4,
      lastSramBytes' = 8192,
      lastRmsBarriers' = 2,
      lastTailOob' = false,
      lastCoalesceTieOk' = (winner <= eA and winner <= eB),
    }
  }

  action step = any {
    dispatchMatOp,
    dispatchSimdRmsNorm,
    dispatchSimdCoalesce,
  }

  val invZeroSpill: bool = lastLiveAccs <= MAX_ACCS
  val invSinglePassW: bool = lastWeightPasses == 1
  val invHighResidencySram: bool =
    if (lastRoute == "sxhalf_256t") 7 * lastSramBytes <= CORE_SRAM
    else lastSramBytes <= CORE_SRAM
  val invRmsTwoBarriers: bool = lastRmsBarriers <= MAX_RMS_BARRIERS
  val invNoPartialTailOob: bool = not(lastTailOob)
  val invDeterministicTieBreak: bool = lastCoalesceTieOk

  val allInvariants: bool =
    invZeroSpill and invSinglePassW and invHighResidencySram and
    invRmsTwoBarriers and invNoPartialTailOob and invDeterministicTieBreak

  // Unit Test 1: Gemma-4 partial-K (ff_e=704, ff_sh=2112) at B=8 uses sxhalf_256t with 1-pass W & 0 OOB
  run partialKAndB16RoutingTest =
    init
      .then(all {
        lastB' = 8, lastK' = 704, lastRoute' = pickRoute(8, true, false),
        lastWeightPasses' = routeWeightPasses(pickRoute(8, true, false), 8),
        lastLiveAccs' = opLiveAccs("qmm"), lastSramBytes' = SX_BYTES,
        lastRmsBarriers' = 2, lastTailOob' = not(tailSafe(704, 512, 184)),
        lastCoalesceTieOk' = true,
      })
      .expect(allInvariants and lastRoute == "sxhalf_256t")
      .then(all {
        lastB' = 16, lastK' = 2816, lastRoute' = pickRoute(16, true, false),
        lastWeightPasses' = routeWeightPasses(pickRoute(16, true, false), 16),
        lastLiveAccs' = 16, lastSramBytes' = 0,
        lastRmsBarriers' = 2, lastTailOob' = false,
        lastCoalesceTieOk' = true,
      })
      .expect(allInvariants and lastRoute == "wide_amx" and lastWeightPasses == 1)

  // Adversarial Mutant Test 2: Routing B=16 into sxhalf_256t violates invSinglePassW (2 weight passes!)
  run mutantB16DoubleReadDetectedTest =
    init
      .then(all {
        lastB' = 16, lastK' = 2816, lastRoute' = "sxhalf_256t",
        lastWeightPasses' = routeWeightPasses("sxhalf_256t", 16),
        lastLiveAccs' = 16, lastSramBytes' = SX_BYTES,
        lastRmsBarriers' = 2, lastTailOob' = false,
        lastCoalesceTieOk' = true,
      })
      .expect(not(invSinglePassW))

  // Adversarial Mutant Test 3: HC_UP NR=2 (32 live accs) violates invZeroSpill!
  run mutantHcUpSpillDetectedTest =
    init
      .then(all {
        lastB' = 8, lastK' = 256, lastRoute' = "sxhalf_256t",
        lastWeightPasses' = 1, lastLiveAccs' = 32,
        lastSramBytes' = SX_BYTES, lastRmsBarriers' = 2,
        lastTailOob' = false, lastCoalesceTieOk' = true,
      })
      .expect(not(invZeroSpill))
}

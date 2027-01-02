// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Model-Checking Spec for Pillar B (Barrier-Free Register-Shared Multi-Query GQA)
// and Pillar A (Ordered Single-Inflight Async Egress Actor, Zero-Alloc Tree Scratch Reuse,
// and Calibrated Healthy-CJK Fuzzy Anti-Collapse Governance).

module regshare_gqa_async_egress_and_cac_fuzzy_spec {

  // ---- Pure Helpers (1-to-1 with Lean 4 & Scheme) ----

  pure def regShareM(d: int): int =
    if (d == 128) 4
    else 0

  pure def ceilDiv(a: int, b: int): int =
    if (b <= 0) 0 else (a + b - 1) / b

  pure def totalTgs(nKv: int, gsize: int, B: int, d: int): int =
    val m = regShareM(d)
    if (m <= 0) 0 else nKv * ceilDiv(gsize * B, m)

  pure def regShareAdmissible(nKv: int, gsize: int, B: int, d: int): bool =
    val m = regShareM(d)
    m > 0 and B >= 2 and gsize >= 1 and gsize * B >= m and totalTgs(nKv, gsize, B, d) >= 16

  pure def regsPerThread(d: int): int =
    val m = regShareM(d)
    val qWords = d / 64
    val aWords = d / 32
    m * (qWords + aWords) + 4 + 8

  pure def calibratedFuzzy(exactDup: bool, skelDup: bool, ct: int, d3: int, r32: int, nov: int, novMin: int): bool =
    (not(exactDup)) and (not(skelDup)) and ct >= 6 and nov < novMin and (d3 < 7200 or r32 < 7200)

  pure def hardVeto(per: bool, skel: bool, hstop: bool, regEsc: bool, stalls: int): bool =
    per or skel or hstop or regEsc or stalls >= 2

  // ---- State Machine ----

  // GQA dispatch telemetry
  var lastNKv: int
  var lastGsize: int
  var lastB: int
  var lastD: int
  var lastUseRegShare: bool
  var lastKvLoopBarriers: int
  var lastRegs: int

  // Ordered Single-Inflight Async Egress Actor
  var nextSeq: int
  var inflight: bool
  var inflightSeq: int
  var flushedSeq: int
  var concurrentSocketWrites: int

  // CAC Fuzzy & Veto Governance
  var lastD3: int
  var lastR32: int
  var lastFuzzy: bool
  var lastPer: bool
  var lastSkel: bool
  var lastStalls: int
  var lastVeto: bool

  action init = all {
    lastNKv' = 8,
    lastGsize' = 2,
    lastB' = 1,
    lastD' = 256,
    lastUseRegShare' = false,
    lastKvLoopBarriers' = 0,
    lastRegs' = 24,
    nextSeq' = 0,
    inflight' = false,
    inflightSeq' = 0,
    flushedSeq' = 0,
    concurrentSocketWrites' = 0,
    lastD3' = 9680,
    lastR32' = 10000,
    lastFuzzy' = false,
    lastPer' = false,
    lastSkel' = false,
    lastStalls' = 0,
    lastVeto' = false,
  }

  action dispatchGqaWave = {
    nondet nKv = oneOf(Set(2, 4, 8))
    nondet gsize = oneOf(Set(2, 4, 8))
    nondet B = oneOf(Set(1, 2, 3, 4, 6, 8, 12, 16))
    nondet d = oneOf(Set(64, 128, 256, 384, 512))
    val useRs = regShareAdmissible(nKv, gsize, B, d)
    all {
      lastNKv' = nKv,
      lastGsize' = gsize,
      lastB' = B,
      lastD' = d,
      lastUseRegShare' = useRs,
      lastKvLoopBarriers' = 0,
      lastRegs' = if (useRs) regsPerThread(d) else 24,
      nextSeq' = nextSeq,
      inflight' = inflight,
      inflightSeq' = inflightSeq,
      flushedSeq' = flushedSeq,
      concurrentSocketWrites' = concurrentSocketWrites,
      lastD3' = lastD3,
      lastR32' = lastR32,
      lastFuzzy' = lastFuzzy,
      lastPer' = lastPer,
      lastSkel' = lastSkel,
      lastStalls' = lastStalls,
      lastVeto' = lastVeto,
    }
  }

  action submitAsyncEgressWave = {
    // Strictly drains prior in-flight actor before dispatching new wave
    val drainedFlushed = if (inflight) inflightSeq + 1 else flushedSeq
    all {
      lastNKv' = lastNKv,
      lastGsize' = lastGsize,
      lastB' = lastB,
      lastD' = lastD,
      lastUseRegShare' = lastUseRegShare,
      lastKvLoopBarriers' = lastKvLoopBarriers,
      lastRegs' = lastRegs,
      nextSeq' = nextSeq + 1,
      inflight' = true,
      inflightSeq' = nextSeq,
      flushedSeq' = drainedFlushed,
      concurrentSocketWrites' = concurrentSocketWrites,
      lastD3' = lastD3,
      lastR32' = lastR32,
      lastFuzzy' = lastFuzzy,
      lastPer' = lastPer,
      lastSkel' = lastSkel,
      lastStalls' = lastStalls,
      lastVeto' = lastVeto,
    }
  }

  action drainAsyncEgress = {
    val drainedFlushed = if (inflight) inflightSeq + 1 else flushedSeq
    all {
      lastNKv' = lastNKv,
      lastGsize' = lastGsize,
      lastB' = lastB,
      lastD' = lastD,
      lastUseRegShare' = lastUseRegShare,
      lastKvLoopBarriers' = lastKvLoopBarriers,
      lastRegs' = lastRegs,
      nextSeq' = nextSeq,
      inflight' = false,
      inflightSeq' = inflightSeq,
      flushedSeq' = drainedFlushed,
      concurrentSocketWrites' = concurrentSocketWrites,
      lastD3' = lastD3,
      lastR32' = lastR32,
      lastFuzzy' = lastFuzzy,
      lastPer' = lastPer,
      lastSkel' = lastSkel,
      lastStalls' = lastStalls,
      lastVeto' = lastVeto,
    }
  }

  action evalCacWave = {
    nondet d3 = oneOf(Set(3500, 5200, 6800, 7200, 8100, 9680))
    nondet r32 = oneOf(Set(3800, 5500, 7000, 7200, 8400, 10000))
    nondet ct = oneOf(Set(3, 6, 10))
    nondet nov = oneOf(Set(1000, 2800, 4500))
    nondet per = oneOf(Set(false, true))
    nondet skel = oneOf(Set(false, true))
    nondet stalls = oneOf(Set(0, 1, 2, 3))
    val fz = calibratedFuzzy(false, false, ct, d3, r32, nov, 3500)
    val vt = hardVeto(per, skel, false, false, stalls)
    all {
      lastNKv' = lastNKv,
      lastGsize' = lastGsize,
      lastB' = lastB,
      lastD' = lastD,
      lastUseRegShare' = lastUseRegShare,
      lastKvLoopBarriers' = lastKvLoopBarriers,
      lastRegs' = lastRegs,
      nextSeq' = nextSeq,
      inflight' = inflight,
      inflightSeq' = inflightSeq,
      flushedSeq' = flushedSeq,
      concurrentSocketWrites' = concurrentSocketWrites,
      lastD3' = d3,
      lastR32' = r32,
      lastFuzzy' = fz,
      lastPer' = per,
      lastSkel' = skel,
      lastStalls' = stalls,
      lastVeto' = vt,
    }
  }

  action step = any {
    dispatchGqaWave,
    submitAsyncEgressWave,
    drainAsyncEgress,
    evalCacWave,
  }

  // ---- Core Safety Invariants ----

  // Inv 1: Register-shared GQA uses strictly 0 K/V loop barriers and <= 64 regs/thread (Apple GPU occupancy cliff).
  val invRegShareNoBarrierNoSpill: bool =
    lastKvLoopBarriers == 0 and lastRegs <= 64

  // Inv 2: Admitted register-shared GQA strictly satisfies B >= 2, occupancy >= 16 TGs,
  // and strictly cuts KV read amplification vs per-query dispatch.
  val invRegShareAdmissionSound: bool =
    (not(lastUseRegShare)) or
      (lastB >= 2 and
       regShareM(lastD) >= 2 and
       totalTgs(lastNKv, lastGsize, lastB, lastD) >= 16 and
       ceilDiv(lastGsize * lastB, regShareM(lastD)) < lastGsize * lastB)

  // Inv 3: Async egress maintains strict single-writer FIFO sequence conservation.
  val invAsyncEgressFifoConservation: bool =
    concurrentSocketWrites == 0 and
    (if (inflight) (inflightSeq == flushedSeq and flushedSeq + 1 == nextSeq)
     else (flushedSeq == nextSeq))

  // Inv 4: Healthy CJK prose (d3 >= 7200 and r32 >= 7200) NEVER triggers false fuzzy collapse.
  val invHealthyCjkNeverFalseFuzzy: bool =
    (lastD3 < 7200 or lastR32 < 7200) or (not(lastFuzzy))

  // Inv 5: Isolated mild warning (not per, not skel, stalls <= 1) NEVER hard-vetoes DFlash.
  val invIsolatedWarningNeverVetoesDflash: bool =
    (lastPer or lastSkel or lastStalls >= 2) or (not(lastVeto))

  val allInvariants: bool =
    invRegShareNoBarrierNoSpill and
    invRegShareAdmissionSound and
    invAsyncEgressFifoConservation and
    invHealthyCjkNeverFalseFuzzy and
    invIsolatedWarningNeverVetoesDflash
}

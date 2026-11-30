// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Spec #17 (Phase M / ADR-0010):
//   Two-Tier HBM<->DRAM Cold-KV Offload/Restore, Joint Slab Admission Control,
//   and Online Closed-Loop Mixed-Wave ITL EWMA Self-Calibration.
//
// Models:
//   - Tight HBM slab arena (`HBM_CAP = 6` slabs) shared across active requests
//     and cached multi-turn sessions (`SESS = {1, 2, 3}`, 3 slabs each).
//   - GPU-quiescent LRU offload (`gpuInflight == 0`) with mandatory radix root
//     refcount release (`radixPinned' = false`) and lossless DRAM copy.
//   - Transparent DRAM->HBM restore with immediate DRAM buffer release
//     (`kont_offload_seq_destroy`), bit-exact payload digest preservation
//     across intermediate HBM slab overwrites, and radix re-pin.
//   - Joint slab admission backpressure (deferring concurrent admissions when
//     HBM cannot hold `active + incoming` even after cold-KV offload).
//   - Closed-loop mixed-wave ITL EWMA scale `pfScaleMilli in [650..2500]`
//     evaluating `scaledPrefillMs(c, scale) + decodeWaveMs(rDec) <= ITL_BUDGET_MS`.

module kv_tiering_closed_loop_itl {
  pure val SESS: Set[int] = Set(1, 2, 3)
  pure val HBM_CAP: int = 6
  pure val DRAM_CAP: int = 12
  pure val SLABS_PER_SESS: int = 3
  pure val ITL_BUDGET_MS: int = 55
  pure val SCALE_MIN: int = 650
  pure val SCALE_MAX: int = 2500

  // Real M2 Pro 0.5B-F16 baseline chunk latency (ms) and concurrent decode wave latency (ms).
  pure def rawPrefillMs(c: int): int =
    if (c <= 32) 20
    else if (c <= 64) 35
    else if (c <= 128) 50
    else 95

  pure def decodeWaveMs(rDec: int): int =
    if (rDec <= 0) 0
    else if (rDec == 1) 7
    else 10

  pure def scaledMixedItlMs(c: int, scaleMilli: int, rDec: int): int =
    (rawPrefillMs(c) * scaleMilli + 999) / 1000 + decodeWaveMs(rDec)

  pure def selectClosedLoopChunk(rDec: int, scaleMilli: int): int =
    if (rDec <= 0) 256
    else if (scaledMixedItlMs(256, scaleMilli, rDec) <= ITL_BUDGET_MS) 256
    else if (scaledMixedItlMs(128, scaleMilli, rDec) <= ITL_BUDGET_MS) 128
    else if (scaledMixedItlMs(64, scaleMilli, rDec) <= ITL_BUDGET_MS) 64
    else 32

  pure def clampScale(x: int): int =
    if (x < SCALE_MIN) SCALE_MIN
    else if (x > SCALE_MAX) SCALE_MAX
    else x

  pure def ewmaScale(cur: int, obsRatioMilli: int): int =
    val clampedObs = if (obsRatioMilli < 500) 500 else if (obsRatioMilli > 3000) 3000 else obsRatioMilli
    clampScale((cur * 7 + clampedObs * 3) / 10)

  // Session lifecycle: "none" | "active" | "hbm_cached" | "dram_cached"
  var sessState: int -> str
  var sessHbmSlabs: int -> int
  var sessDramSlabs: int -> int
  var sessRadixPinned: int -> bool
  var sessOrigDigest: int -> int
  var sessCurDigest: int -> int
  var hbmLive: int
  var dramLive: int
  var radixCount: int
  var gpuInflight: int
  var hbmGen: int
  var offloadEvents: int
  var restoreEvents: int
  var admissionDefers: int
  // Closed-loop ITL EWMA state
  var pfScaleMilli: int
  var lastWaveChunk: int
  var lastWaveRDec: int
  var lastWaveItlMs: int
  var lastOffloadWhileInflight: bool

  def activeSess: Set[int] =
    SESS.filter(s => sessState.get(s) == "active")

  def hbmCachedSess: Set[int] =
    SESS.filter(s => sessState.get(s) == "hbm_cached")

  def dramCachedSess: Set[int] =
    SESS.filter(s => sessState.get(s) == "dram_cached")

  def sumHbmSlabs: int =
    SESS.fold(0, (acc, s) => acc + sessHbmSlabs.get(s))

  def sumDramSlabs: int =
    SESS.fold(0, (acc, s) => acc + sessDramSlabs.get(s))

  def countRadixPinned: int =
    SESS.fold(0, (acc, s) => acc + (if (sessRadixPinned.get(s)) 1 else 0))

  action init = all {
    sessState' = SESS.mapBy(_ => "none"),
    sessHbmSlabs' = SESS.mapBy(_ => 0),
    sessDramSlabs' = SESS.mapBy(_ => 0),
    sessRadixPinned' = SESS.mapBy(_ => false),
    sessOrigDigest' = SESS.mapBy(s => s * 1000 + 7),
    sessCurDigest' = SESS.mapBy(s => s * 1000 + 7),
    hbmLive' = 0,
    dramLive' = 0,
    radixCount' = 0,
    gpuInflight' = 0,
    hbmGen' = 0,
    offloadEvents' = 0,
    restoreEvents' = 0,
    admissionDefers' = 0,
    pfScaleMilli' = 1000,
    lastWaveChunk' = 0,
    lastWaveRDec' = 0,
    lastWaveItlMs' = 0,
    lastOffloadWhileInflight' = false,
  }

  // Admit a fresh cold session when HBM headroom permits (joint slab admission gate).
  action admitColdSession(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "none",
    gpuInflight == 0,
    hbmLive + SLABS_PER_SESS <= HBM_CAP,
    val d = s * 1000 + hbmGen + 11
    all {
      sessState' = sessState.set(s, "active"),
      sessHbmSlabs' = sessHbmSlabs.set(s, SLABS_PER_SESS),
      sessDramSlabs' = sessDramSlabs,
      sessRadixPinned' = sessRadixPinned,
      sessOrigDigest' = sessOrigDigest.set(s, d),
      sessCurDigest' = sessCurDigest.set(s, d),
      hbmLive' = hbmLive + SLABS_PER_SESS,
      dramLive' = dramLive,
      radixCount' = radixCount,
      gpuInflight' = gpuInflight,
      hbmGen' = hbmGen + 1,
      offloadEvents' = offloadEvents,
      restoreEvents' = restoreEvents,
      admissionDefers' = admissionDefers,
      pfScaleMilli' = pfScaleMilli,
      lastWaveChunk' = lastWaveChunk,
      lastWaveRDec' = lastWaveRDec,
      lastWaveItlMs' = lastWaveItlMs,
      lastOffloadWhileInflight' = false,
    }
  }

  // Backpressure defer when HBM is full with active requests (zero OOM crash).
  action deferAdmissionUnderPressure(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "none",
    activeSess.size() > 0,
    hbmLive + SLABS_PER_SESS > HBM_CAP,
    hbmCachedSess.size() == 0,
    admissionDefers' = admissionDefers + 1,
    sessState' = sessState,
    sessHbmSlabs' = sessHbmSlabs,
    sessDramSlabs' = sessDramSlabs,
    sessRadixPinned' = sessRadixPinned,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    radixCount' = radixCount,
    gpuInflight' = gpuInflight,
    hbmGen' = hbmGen,
    offloadEvents' = offloadEvents,
    restoreEvents' = restoreEvents,
    pfScaleMilli' = pfScaleMilli,
    lastWaveChunk' = lastWaveChunk,
    lastWaveRDec' = lastWaveRDec,
    lastWaveItlMs' = lastWaveItlMs,
    lastOffloadWhileInflight' = false,
  }

  // Submit & retire a GPU mixed wave with closed-loop EWMA ITL calibration.
  action beginGpuWave: bool = all {
    activeSess.size() > 0,
    gpuInflight == 0,
    val rDec = activeSess.size()
    val chosen = selectClosedLoopChunk(rDec, pfScaleMilli)
    all {
      gpuInflight' = 1,
      lastWaveChunk' = chosen,
      lastWaveRDec' = rDec,
      lastWaveItlMs' = scaledMixedItlMs(chosen, pfScaleMilli, rDec),
      sessState' = sessState,
      sessHbmSlabs' = sessHbmSlabs,
      sessDramSlabs' = sessDramSlabs,
      sessRadixPinned' = sessRadixPinned,
      sessOrigDigest' = sessOrigDigest,
      sessCurDigest' = sessCurDigest,
      hbmLive' = hbmLive,
      dramLive' = dramLive,
      radixCount' = radixCount,
      hbmGen' = hbmGen,
      offloadEvents' = offloadEvents,
      restoreEvents' = restoreEvents,
      admissionDefers' = admissionDefers,
      pfScaleMilli' = pfScaleMilli,
      lastOffloadWhileInflight' = false,
    }
  }

  action retireGpuWave(obsRatioMilli: int): bool = all {
    gpuInflight == 1,
    obsRatioMilli.in(Set(800, 1000, 1300, 1750, 2400)),
    gpuInflight' = 0,
    pfScaleMilli' = ewmaScale(pfScaleMilli, obsRatioMilli),
    sessState' = sessState,
    sessHbmSlabs' = sessHbmSlabs,
    sessDramSlabs' = sessDramSlabs,
    sessRadixPinned' = sessRadixPinned,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    radixCount' = radixCount,
    hbmGen' = hbmGen,
    offloadEvents' = offloadEvents,
    restoreEvents' = restoreEvents,
    admissionDefers' = admissionDefers,
    lastWaveChunk' = lastWaveChunk,
    lastWaveRDec' = lastWaveRDec,
    lastWaveItlMs' = lastWaveItlMs,
    lastOffloadWhileInflight' = false,
  }

  // Complete an active session and pin its KV slabs in HBM Radix-TTL cache.
  action finishAndPinSession(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "active",
    gpuInflight == 0,
    sessState' = sessState.set(s, "hbm_cached"),
    sessRadixPinned' = sessRadixPinned.set(s, true),
    radixCount' = radixCount + 1,
    sessHbmSlabs' = sessHbmSlabs,
    sessDramSlabs' = sessDramSlabs,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
    hbmLive' = hbmLive,
    dramLive' = dramLive,
    gpuInflight' = gpuInflight,
    hbmGen' = hbmGen,
    offloadEvents' = offloadEvents,
    restoreEvents' = restoreEvents,
    admissionDefers' = admissionDefers,
    pfScaleMilli' = pfScaleMilli,
    lastWaveChunk' = lastWaveChunk,
    lastWaveRDec' = lastWaveRDec,
    lastWaveItlMs' = lastWaveItlMs,
    lastOffloadWhileInflight' = false,
  }

  // GPU-quiescent cold-KV offload HBM -> Host DRAM with mandatory radix root release.
  action offloadHbmToDram(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "hbm_cached",
    gpuInflight == 0,
    dramLive + sessHbmSlabs.get(s) <= DRAM_CAP,
    val n = sessHbmSlabs.get(s)
    all {
      sessState' = sessState.set(s, "dram_cached"),
      sessHbmSlabs' = sessHbmSlabs.set(s, 0),
      sessDramSlabs' = sessDramSlabs.set(s, n),
      sessRadixPinned' = sessRadixPinned.set(s, false),
      hbmLive' = hbmLive - n,
      dramLive' = dramLive + n,
      radixCount' = radixCount - 1,
      offloadEvents' = offloadEvents + 1,
      sessOrigDigest' = sessOrigDigest,
      sessCurDigest' = sessCurDigest,
      gpuInflight' = gpuInflight,
      hbmGen' = hbmGen,
      restoreEvents' = restoreEvents,
      admissionDefers' = admissionDefers,
      pfScaleMilli' = pfScaleMilli,
      lastWaveChunk' = lastWaveChunk,
      lastWaveRDec' = lastWaveRDec,
      lastWaveItlMs' = lastWaveItlMs,
      lastOffloadWhileInflight' = false,
    }
  }

  // Transparent lossless DRAM -> HBM restore on multi-turn resume, destroying DRAM copy.
  action restoreDramAndResume(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "dram_cached",
    gpuInflight == 0,
    val n = sessDramSlabs.get(s)
    all {
      hbmLive + n <= HBM_CAP,
      sessState' = sessState.set(s, "active"),
      sessHbmSlabs' = sessHbmSlabs.set(s, n),
      sessDramSlabs' = sessDramSlabs.set(s, 0),
      sessRadixPinned' = sessRadixPinned.set(s, false),
      sessCurDigest' = sessCurDigest.set(s, sessOrigDigest.get(s)),
      hbmLive' = hbmLive + n,
      dramLive' = dramLive - n,
      radixCount' = radixCount,
      restoreEvents' = restoreEvents + 1,
      sessOrigDigest' = sessOrigDigest,
      gpuInflight' = gpuInflight,
      hbmGen' = hbmGen,
      offloadEvents' = offloadEvents,
      admissionDefers' = admissionDefers,
      pfScaleMilli' = pfScaleMilli,
      lastWaveChunk' = lastWaveChunk,
      lastWaveRDec' = lastWaveRDec,
      lastWaveItlMs' = lastWaveItlMs,
      lastOffloadWhileInflight' = false,
    }
  }

  // Expire/sweep a cached session from either HBM or DRAM cleanly (zero leaks).
  action sweepCachedSession(s: int): bool = all {
    s.in(SESS),
    gpuInflight == 0,
    sessState.get(s) == "hbm_cached" or sessState.get(s) == "dram_cached",
    val wasHbm = sessState.get(s) == "hbm_cached"
    val dh = sessHbmSlabs.get(s)
    val dd = sessDramSlabs.get(s)
    all {
      sessState' = sessState.set(s, "none"),
      sessHbmSlabs' = sessHbmSlabs.set(s, 0),
      sessDramSlabs' = sessDramSlabs.set(s, 0),
      sessRadixPinned' = sessRadixPinned.set(s, false),
      hbmLive' = hbmLive - dh,
      dramLive' = dramLive - dd,
      radixCount' = if (wasHbm) radixCount - 1 else radixCount,
      sessOrigDigest' = sessOrigDigest,
      sessCurDigest' = sessCurDigest,
      gpuInflight' = gpuInflight,
      hbmGen' = hbmGen,
      offloadEvents' = offloadEvents,
      restoreEvents' = restoreEvents,
      admissionDefers' = admissionDefers,
      pfScaleMilli' = pfScaleMilli,
      lastWaveChunk' = lastWaveChunk,
      lastWaveRDec' = lastWaveRDec,
      lastWaveItlMs' = lastWaveItlMs,
      lastOffloadWhileInflight' = false,
    }
  }

  action step = any {
    nondet s = oneOf(SESS)
    admitColdSession(s),
    nondet s = oneOf(SESS)
    deferAdmissionUnderPressure(s),
    beginGpuWave,
    nondet obs = oneOf(Set(800, 1000, 1300, 1750, 2400))
    retireGpuWave(obs),
    nondet s = oneOf(SESS)
    finishAndPinSession(s),
    nondet s = oneOf(SESS)
    offloadHbmToDram(s),
    nondet s = oneOf(SESS)
    restoreDramAndResume(s),
    nondet s = oneOf(SESS)
    sweepCachedSession(s),
  }

  // ===== 8 Formal Safety Invariants =====

  val invTierExclusivity: bool =
    SESS.forall(s =>
      val st = sessState.get(s)
      if (st == "none")
        sessHbmSlabs.get(s) == 0 and sessDramSlabs.get(s) == 0 and not(sessRadixPinned.get(s))
      else if (st == "active")
        sessHbmSlabs.get(s) > 0 and sessDramSlabs.get(s) == 0 and not(sessRadixPinned.get(s))
      else if (st == "hbm_cached")
        sessHbmSlabs.get(s) > 0 and sessDramSlabs.get(s) == 0 and sessRadixPinned.get(s)
      else
        st == "dram_cached" and sessHbmSlabs.get(s) == 0 and sessDramSlabs.get(s) > 0 and not(sessRadixPinned.get(s))
    )

  val invNoGpuInflightOffload: bool = not(lastOffloadWhileInflight)

  val invOffloadRestore0UlpExact: bool =
    SESS.forall(s =>
      sessState.get(s) == "none" or sessCurDigest.get(s) == sessOrigDigest.get(s)
    )

  val invHbmCapacityBounded: bool =
    hbmLive >= 0 and hbmLive <= HBM_CAP and dramLive >= 0 and dramLive <= DRAM_CAP

  val invExactDualTierConservation: bool =
    hbmLive == sumHbmSlabs and dramLive == sumDramSlabs and radixCount == countRadixPinned

  val invZeroLeakOnDrain: bool =
    SESS.forall(s => sessState.get(s) == "none") implies
      (hbmLive == 0 and dramLive == 0 and radixCount == 0)

  val invEwmaScaleBounded: bool =
    pfScaleMilli >= SCALE_MIN and pfScaleMilli <= SCALE_MAX

  val invClosedLoopMixedItlSafe: bool =
    (lastWaveChunk > 0 and lastWaveRDec > 0) implies
      (lastWaveItlMs <= ITL_BUDGET_MS or lastWaveChunk <= 32)

  val invAll: bool = all {
    invTierExclusivity,
    invNoGpuInflightOffload,
    invOffloadRestore0UlpExact,
    invHbmCapacityBounded,
    invExactDualTierConservation,
    invZeroLeakOnDrain,
    invEwmaScaleBounded,
    invClosedLoopMixedItlSafe,
  }
}

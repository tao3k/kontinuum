// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection & Negative-Control Suite for Quint Spec #17
// (`kv_tiering_closed_loop_itl.qnt`). Proves 1 clean end-to-end trace satisfies
// `invAll` and 7 targeted protocol mutants are each caught by their exact invariant.

module kv_tiering_closed_loop_itl_adversarial {
  import kv_tiering_closed_loop_itl.* from "./kv_tiering_closed_loop_itl"

  // Clean end-to-end trace: tight HBM offload -> overwrite recycled HBM -> restore 0-ULP
  // -> closed-loop contention stepdown -> clean drain with 0 HBM/DRAM/radix leaks.
  run cleanTieringAndClosedLoopTraceTest =
    init
      .then(admitColdSession(1))
      .then(beginGpuWave)
      .then(retireGpuWave(1300))
      .then(finishAndPinSession(1))
      .then(admitColdSession(2))
      .then(beginGpuWave)
      .then(retireGpuWave(1750))
      .then(finishAndPinSession(2))
      // HBM is now 6/6 full! Offload S1 to DRAM, admit S3 into recycled HBM slabs.
      .then(offloadHbmToDram(1))
      .then(admitColdSession(3))
      .then(beginGpuWave)
      .then(retireGpuWave(1000))
      .then(finishAndPinSession(3))
      // Offload S2 to DRAM, then transparently restore S1 bit-identically.
      .then(offloadHbmToDram(2))
      .then(restoreDramAndResume(1))
      .then(finishAndPinSession(1))
      // Sweep all cached sessions across both tiers -> exact zero-leak drain!
      .then(sweepCachedSession(1))
      .then(sweepCachedSession(2))
      .then(sweepCachedSession(3))
      .expect(invAll and hbmLive == 0 and dramLive == 0 and radixCount == 0
              and offloadEvents == 2 and restoreEvents == 1)

  // Mutant 1: Offload session to DRAM without releasing its radix root refcount.
  action buggyOffloadForgotRadixRelease(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "hbm_cached",
    val n = sessHbmSlabs.get(s)
    all {
      sessState' = sessState.set(s, "dram_cached"),
      sessHbmSlabs' = sessHbmSlabs.set(s, 0),
      sessDramSlabs' = sessDramSlabs.set(s, n),
      // BUG: leaves sessRadixPinned[s] = true and radixCount unchanged!
      sessRadixPinned' = sessRadixPinned,
      radixCount' = radixCount,
      hbmLive' = hbmLive - n,
      dramLive' = dramLive + n,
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

  run mutant1_ForgotRadixReleaseOnOffloadTest =
    init
      .then(admitColdSession(1))
      .then(finishAndPinSession(1))
      .then(buggyOffloadForgotRadixRelease(1))
      .expect(not(invTierExclusivity))

  // Mutant 2: Trigger cold-KV offload while a GPU command buffer is still in flight.
  action buggyOffloadDuringGpuInflight(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "hbm_cached",
    gpuInflight > 0,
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
      // BUG: executed offload with gpuInflight > 0!
      lastOffloadWhileInflight' = true,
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
    }
  }

  run mutant2_OffloadDuringGpuInflightTest =
    init
      .then(admitColdSession(1))
      .then(finishAndPinSession(1))
      .then(admitColdSession(2))
      .then(beginGpuWave)
      .then(buggyOffloadDuringGpuInflight(1))
      .expect(not(invNoGpuInflightOffload))

  // Mutant 3: Restore from recycled HBM instead of DRAM copy (corrupts 0-ULP payload).
  action buggyRestoreCorruptPayload(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "dram_cached",
    val n = sessDramSlabs.get(s)
    all {
      hbmLive + n <= HBM_CAP,
      sessState' = sessState.set(s, "active"),
      sessHbmSlabs' = sessHbmSlabs.set(s, n),
      sessDramSlabs' = sessDramSlabs.set(s, 0),
      sessRadixPinned' = sessRadixPinned.set(s, false),
      // BUG: stale/overwritten HBM payload digest instead of DRAM copy!
      sessCurDigest' = sessCurDigest.set(s, sessOrigDigest.get(s) + 999),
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

  run mutant3_CorruptPayloadOnRestoreTest =
    init
      .then(admitColdSession(1))
      .then(finishAndPinSession(1))
      .then(offloadHbmToDram(1))
      .then(buggyRestoreCorruptPayload(1))
      .expect(not(invOffloadRestore0UlpExact))

  // Mutant 4: Admit concurrent 3rd session bypassing HBM slab capacity gate -> OOM overrun.
  action buggyAdmitBypassHbmCap(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "none",
    // BUG: ignores hbmLive + SLABS_PER_SESS <= HBM_CAP!
    sessState' = sessState.set(s, "active"),
    sessHbmSlabs' = sessHbmSlabs.set(s, SLABS_PER_SESS),
    sessDramSlabs' = sessDramSlabs,
    sessRadixPinned' = sessRadixPinned,
    sessOrigDigest' = sessOrigDigest,
    sessCurDigest' = sessCurDigest,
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

  run mutant4_BypassAdmissionControlOomTest =
    init
      .then(admitColdSession(1))
      .then(admitColdSession(2))
      .then(buggyAdmitBypassHbmCap(3))
      .expect(not(invHbmCapacityBounded))

  // Mutant 5: Restore DRAM session without calling `kont_offload_seq_destroy` (DRAM leak).
  action buggyRestoreLeaksDramBuffer(s: int): bool = all {
    s.in(SESS),
    sessState.get(s) == "dram_cached",
    val n = sessDramSlabs.get(s)
    all {
      hbmLive + n <= HBM_CAP,
      sessState' = sessState.set(s, "active"),
      sessHbmSlabs' = sessHbmSlabs.set(s, n),
      sessDramSlabs' = sessDramSlabs.set(s, 0),
      sessRadixPinned' = sessRadixPinned.set(s, false),
      sessCurDigest' = sessCurDigest.set(s, sessOrigDigest.get(s)),
      hbmLive' = hbmLive + n,
      // BUG: forgot to free DRAM offload buffer -> dramLive leaks!
      dramLive' = dramLive,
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

  run mutant5_LeakDramBufferOnRestoreTest =
    init
      .then(admitColdSession(1))
      .then(finishAndPinSession(1))
      .then(offloadHbmToDram(1))
      .then(buggyRestoreLeaksDramBuffer(1))
      .expect(not(invExactDualTierConservation))

  // Mutant 6: Unclamped EWMA update allows runaway prefill latency scale divergence.
  action buggyUnclampedEwmaSpike: bool = all {
    // BUG: jumps directly to 4000 (> SCALE_MAX = 2500)!
    pfScaleMilli' = 4000,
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
    admissionDefers' = admissionDefers,
    lastWaveChunk' = lastWaveChunk,
    lastWaveRDec' = lastWaveRDec,
    lastWaveItlMs' = lastWaveItlMs,
    lastOffloadWhileInflight' = false,
  }

  run mutant6_UnboundedEwmaDivergenceTest =
    init
      .then(buggyUnclampedEwmaSpike)
      .expect(not(invEwmaScaleBounded))

  // Mutant 7: Open-loop selector ignores concurrent decodeWaveMs & EWMA scale on 0.5B.
  action buggyOpenLoopMixedWave: bool = all {
    activeSess.size() > 0,
    val rDec = activeSess.size()
    // BUG: rawPrefillMs(128) = 50 <= 55 looks safe open-loop, but 50 + decodeWaveMs(2) = 60 > 55!
    all {
      lastWaveChunk' = 128,
      lastWaveRDec' = rDec,
      lastWaveItlMs' = scaledMixedItlMs(128, pfScaleMilli, rDec),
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
      admissionDefers' = admissionDefers,
      pfScaleMilli' = pfScaleMilli,
      lastOffloadWhileInflight' = false,
    }
  }

  run mutant7_OpenLoopIgnoreDecodeAndScaleTest =
    init
      .then(admitColdSession(1))
      .then(admitColdSession(2))
      .then(buggyOpenLoopMixedWave)
      .expect(not(invClosedLoopMixedItlSafe))
}

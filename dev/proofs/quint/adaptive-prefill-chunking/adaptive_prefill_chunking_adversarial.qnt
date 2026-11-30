// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for Quint Spec #16 (Phase L / ADR-0008):
//   7 targeted negative-control mutants proving each safety invariant in
//   `adaptive_prefill_chunking.qnt` actively detects real scheduling, ITL,
//   memory-reserve, lazy-scratch, 0-ULP boundary, and slab-reclamation bugs,
//   plus 1 clean end-to-end adaptive chunking + drain trace (8/8 passing).

module adaptive_prefill_chunking_adversarial {
  import adaptive_prefill_chunking.* from "./adaptive_prefill_chunking"

  // Mutant 1: Static large chunk (256) fired while R_dec > 0 spikes Decode ITL!
  action buggyUnboundedChunkSpikesDecodeItl(r: int): bool = all {
    r.in(REQS),
    reqState.get(r) == "prefill",
    activeDecodeReqs.size() > 0,
    lastWaveChunk' = 256,
    lastWaveRDec' = activeDecodeReqs.size(),
    lastWaveUrgent' = urgentDecodeActive,
    lastWaveCostMs' = chunkCostMs(256),
    backend' = backend,
    cpuScratchAlloc' = cpuScratchAlloc,
    reqState' = reqState,
    reqUrgent' = reqUrgent,
    reqPrefillPos' = reqPrefillPos,
    reqTokenDigest' = reqTokenDigest,
    reqSlabs' = reqSlabs,
    slabRef' = slabRef,
    lastWaveCpuRan' = lastWaveCpuRan,
    lastWaveReserveOk' = lastWaveReserveOk,
    chunk0UlpExact' = chunk0UlpExact,
  }

  // Mutant 2: Prefill wave ignores urgent decode SLA and runs 64-tok chunk (173ms > 120ms)!
  action buggyUrgentDecodeStarvedByPrefill(r: int): bool = all {
    r.in(REQS),
    reqState.get(r) == "prefill",
    urgentDecodeActive,
    lastWaveChunk' = 64,
    lastWaveRDec' = activeDecodeReqs.size(),
    lastWaveUrgent' = true,
    lastWaveCostMs' = chunkCostMs(64),
    backend' = backend,
    cpuScratchAlloc' = cpuScratchAlloc,
    reqState' = reqState,
    reqUrgent' = reqUrgent,
    reqPrefillPos' = reqPrefillPos,
    reqTokenDigest' = reqTokenDigest,
    reqSlabs' = reqSlabs,
    slabRef' = slabRef,
    lastWaveCpuRan' = lastWaveCpuRan,
    lastWaveReserveOk' = lastWaveReserveOk,
    chunk0UlpExact' = chunk0UlpExact,
  }

  // Mutant 3: Chunk staging exceeds GPU_BATCH capacity!
  action buggyChunkExceedsGpuBatch: bool = all {
    lastWaveChunk' = GPU_BATCH + 64,
    lastWaveRDec' = 0,
    lastWaveUrgent' = false,
    lastWaveCostMs' = chunkCostMs(512),
    backend' = backend,
    cpuScratchAlloc' = cpuScratchAlloc,
    reqState' = reqState,
    reqUrgent' = reqUrgent,
    reqPrefillPos' = reqPrefillPos,
    reqTokenDigest' = reqTokenDigest,
    reqSlabs' = reqSlabs,
    slabRef' = slabRef,
    lastWaveCpuRan' = lastWaveCpuRan,
    lastWaveReserveOk' = lastWaveReserveOk,
    chunk0UlpExact' = chunk0UlpExact,
  }

  // Mutant 4: Prefill allocates into the last decode reserve slab!
  action buggyChunkExhaustsArenaReserve: bool = all {
    lastWaveReserveOk' = false,
    backend' = backend,
    cpuScratchAlloc' = cpuScratchAlloc,
    reqState' = reqState,
    reqUrgent' = reqUrgent,
    reqPrefillPos' = reqPrefillPos,
    reqTokenDigest' = reqTokenDigest,
    reqSlabs' = reqSlabs,
    slabRef' = slabRef,
    lastWaveChunk' = lastWaveChunk,
    lastWaveRDec' = lastWaveRDec,
    lastWaveUrgent' = lastWaveUrgent,
    lastWaveCostMs' = lastWaveCostMs,
    lastWaveCpuRan' = lastWaveCpuRan,
    chunk0UlpExact' = chunk0UlpExact,
  }

  // Mutant 5: CPU backend runs without allocating lazy CPU scratch (NULL deref)!
  action buggyLazyCpuScratchNullDeref: bool = all {
    backend == "cpu",
    not(cpuScratchAlloc),
    lastWaveCpuRan' = true,
    cpuScratchAlloc' = false,
    backend' = backend,
    reqState' = reqState,
    reqUrgent' = reqUrgent,
    reqPrefillPos' = reqPrefillPos,
    reqTokenDigest' = reqTokenDigest,
    reqSlabs' = reqSlabs,
    slabRef' = slabRef,
    lastWaveChunk' = 32,
    lastWaveRDec' = 0,
    lastWaveUrgent' = false,
    lastWaveCostMs' = chunkCostMs(32),
    lastWaveReserveOk' = lastWaveReserveOk,
    chunk0UlpExact' = chunk0UlpExact,
  }

  // Mutant 6: Adaptive chunk switch skips a prompt token, breaking 0-ULP boundary!
  action buggyChunkCorruptsTokenOrder(r: int): bool = all {
    r.in(REQS),
    reqState.get(r) == "prefill",
    val pos = reqPrefillPos.get(r)
    all {
      reqPrefillPos' = reqPrefillPos.set(r, pos + 64),
      reqTokenDigest' = reqTokenDigest.set(r, reqTokenDigest.get(r) + 1),
      chunk0UlpExact' = false,
      backend' = backend,
      cpuScratchAlloc' = cpuScratchAlloc,
      reqState' = reqState,
      reqUrgent' = reqUrgent,
      reqSlabs' = reqSlabs,
      slabRef' = slabRef,
      lastWaveChunk' = 64,
      lastWaveRDec' = 0,
      lastWaveUrgent' = false,
      lastWaveCostMs' = chunkCostMs(64),
      lastWaveCpuRan' = lastWaveCpuRan,
      lastWaveReserveOk' = lastWaveReserveOk,
    }
  }

  // Mutant 7: Request finish drops slab ownership without decrementing slabRef (leak)!
  action buggyAdaptiveChunkRetireLeaksSlab(r: int): bool = all {
    r.in(REQS),
    reqSlabs.get(r).size() > 0,
    reqState' = reqState.set(r, "done"),
    reqSlabs' = reqSlabs.set(r, Set()),
    slabRef' = slabRef,
    backend' = backend,
    cpuScratchAlloc' = cpuScratchAlloc,
    reqUrgent' = reqUrgent,
    reqPrefillPos' = reqPrefillPos,
    reqTokenDigest' = reqTokenDigest,
    lastWaveChunk' = lastWaveChunk,
    lastWaveRDec' = lastWaveRDec,
    lastWaveUrgent' = lastWaveUrgent,
    lastWaveCostMs' = lastWaveCostMs,
    lastWaveCpuRan' = lastWaveCpuRan,
    lastWaveReserveOk' = lastWaveReserveOk,
    chunk0UlpExact' = chunk0UlpExact,
  }

  // ── 8 Deterministic Tests: 1 Clean Trace + 7 Caught Mutants ──

  run cleanAdaptiveChunkTransitionTest =
    init
      .then(admitReq(1, false))
      .then(runAdaptivePrefillWave(1))
      .then(runAdaptivePrefillWave(1))
      .then(runAdaptivePrefillWave(1))
      .then(runAdaptivePrefillWave(1))
      .expect(reqState.get(1) == "decode")
      .then(admitReq(2, false))
      .then(runAdaptivePrefillWave(2))
      .expect(lastWaveChunk <= 64 and invAll)
      .then(finishOrCancelReq(1))
      .then(finishOrCancelReq(2))
      .expect(invAll and invZeroLeakOnDrain)

  run mutant1ItlSpikeCaughtTest =
    init
      .then(admitReq(1, false))
      .then(runAdaptivePrefillWave(1))
      .then(runAdaptivePrefillWave(1))
      .then(runAdaptivePrefillWave(1))
      .then(runAdaptivePrefillWave(1))
      .then(admitReq(2, false))
      .then(buggyUnboundedChunkSpikesDecodeItl(2))
      .expect(not(invDecodeItlBounded) and not(invAll))

  run mutant2UrgentStarveCaughtTest =
    init
      .then(admitReq(1, true))
      .then(runAdaptivePrefillWave(1))
      .then(runAdaptivePrefillWave(1))
      .then(runAdaptivePrefillWave(1))
      .then(runAdaptivePrefillWave(1))
      .then(admitReq(2, false))
      .then(buggyUrgentDecodeStarvedByPrefill(2))
      .expect(not(invUrgentItlGuard) and not(invAll))

  run mutant3BatchCapOverflowCaughtTest =
    init
      .then(buggyChunkExceedsGpuBatch)
      .expect(not(invBatchCapSafe) and not(invAll))

  run mutant4ArenaReserveCaughtTest =
    init
      .then(buggyChunkExhaustsArenaReserve)
      .expect(not(invArenaReserveSafe) and not(invAll))

  run mutant5CpuScratchNullCaughtTest =
    init
      .then(setBackend("cpu"))
      .then(buggyLazyCpuScratchNullDeref)
      .expect(not(invLazyCpuScratchSafe) and not(invAll))

  run mutant6TokenOrderCorruptCaughtTest =
    init
      .then(admitReq(1, false))
      .then(buggyChunkCorruptsTokenOrder(1))
      .expect(not(invChunkBoundary0UlpExact) and not(invAll))

  run mutant7SlabLeakCaughtTest =
    init
      .then(admitReq(1, false))
      .then(buggyAdaptiveChunkRetireLeaksSlab(1))
      .expect(not(invExactSlabConservation) and not(invZeroLeakOnDrain) and not(invAll))
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Fault-Injection Suite for `speculative_decode_engine.qnt`:
//   7 targeted negative-control mutants proving each safety invariant actively
//   catches a real decode-engine failure mode, plus 1 clean end-to-end trace.

module speculative_decode_engine_adversarial {
  import speculative_decode_engine.* from "./speculative_decode_engine"

  // Mutant 1: Skipping recurrent GDN/PLE state rollback on partial reject causes silent state drift!
  action buggySkipRecurrentRollback: bool = all {
    phase == "verifying",
    lastAccepted < lastBatchSize,
    phase' = "idle",
    kvPos' = snapPos + lastAccepted,
    recurDigest' = recurDigest, // BUG: keeps dirty post-reject GDN/PLE state!
    snapValid' = false,
    snapPos' = snapPos + lastAccepted,
    snapDigest' = recurDigest,
    emittedCount' = emittedCount + lastAccepted,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    hasRecurrent' = hasRecurrent,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Mutant 2: Off-by-one KV rollback leaves stale rejected token in KV cache!
  action buggyOffByOneKvRollback: bool = all {
    phase == "verifying",
    lastAccepted < lastBatchSize,
    phase' = "idle",
    kvPos' = snapPos + lastBatchSize, // BUG: forgot to rewind kvPos to snapPos + lastAccepted!
    recurDigest' = exactDigest(snapPos + lastAccepted),
    snapValid' = false,
    snapPos' = snapPos + lastAccepted,
    snapDigest' = exactDigest(snapPos + lastAccepted),
    emittedCount' = emittedCount + lastAccepted,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    rollbackCount' = rollbackCount + 1,
    fullAcceptCount' = fullAcceptCount,
    hasRecurrent' = hasRecurrent,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Mutant 3: Emitting unverified draft token after mismatch breaks 0-ULP lossless parity!
  action buggyAcceptUnverifiedDraft: bool = all {
    phase == "verifying",
    lastAccepted < lastBatchSize,
    phase' = "idle",
    kvPos' = snapPos + lastAccepted,
    recurDigest' = exactDigest(snapPos + lastAccepted),
    snapValid' = false,
    snapPos' = snapPos + lastAccepted,
    snapDigest' = exactDigest(snapPos + lastAccepted),
    emittedCount' = emittedCount + lastAccepted,
    emittedExact' = false, // BUG: emitted mismatched draft token!
    windowGamma' = windowGamma,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount + 1,
    hasRecurrent' = hasRecurrent,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Mutant 4: Batch size overflows MAX_BATCH (32) scratch buffer!
  action buggyBatchOverflow: bool = all {
    lastBatchSize' = MAX_BATCH + 1,
    phase' = phase,
    hasRecurrent' = hasRecurrent,
    kvPos' = kvPos,
    recurDigest' = recurDigest,
    snapValid' = snapValid,
    snapPos' = snapPos,
    snapDigest' = snapDigest,
    emittedCount' = emittedCount,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Mutant 5: Zero-progress stall when all draft tokens reject (livelock)!
  action buggyZeroProgressLivelock: bool = all {
    lastAccepted' = 0,
    phase' = phase,
    hasRecurrent' = hasRecurrent,
    kvPos' = kvPos,
    recurDigest' = recurDigest,
    snapValid' = snapValid,
    snapPos' = snapPos,
    snapDigest' = snapDigest,
    emittedCount' = emittedCount,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Mutant 6: Legacy per-token TCP reconnect during decode streaming!
  action buggyPerTokenTcpReconnect: bool = all {
    rpcReconnects' = rpcReconnects + 1,
    phase' = phase,
    hasRecurrent' = hasRecurrent,
    kvPos' = kvPos,
    recurDigest' = recurDigest,
    snapValid' = snapValid,
    snapPos' = snapPos,
    snapDigest' = snapDigest,
    emittedCount' = emittedCount,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Mutant 7: Adaptive governor grows window past MAX_GAMMA!
  action buggyGovernorOverflow: bool = all {
    windowGamma' = MAX_GAMMA + 1,
    phase' = phase,
    hasRecurrent' = hasRecurrent,
    kvPos' = kvPos,
    recurDigest' = recurDigest,
    snapValid' = snapValid,
    snapPos' = snapPos,
    snapDigest' = snapDigest,
    emittedCount' = emittedCount,
    emittedExact' = emittedExact,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Negative-control run tests (each MUST violate its targeted invariant & invAll)
  run mutant1SkipRecurrentRollbackCaughtTest =
    init
      .then(proposeDraft("mtp", 4, 2))
      .then(runVerifyBatch)
      .then(buggySkipRecurrentRollback)
      .expect(not(invRecurrentStateSynced) and not(invAll))

  run mutant2OffByOneKvRollbackCaughtTest =
    init
      .then(proposeDraft("suffix", 4, 1))
      .then(runVerifyBatch)
      .then(buggyOffByOneKvRollback)
      .expect(not(invKvPosExact) and not(invAll))

  run mutant3AcceptUnverifiedDraftCaughtTest =
    init
      .then(proposeDraft("self_draft", 4, 0))
      .then(runVerifyBatch)
      .then(buggyAcceptUnverifiedDraft)
      .expect(not(invLossless0UlpParity) and not(invAll))

  run mutant4BatchOverflowCaughtTest =
    init
      .then(buggyBatchOverflow)
      .expect(not(invBatchBoundsAndSeqCap) and not(invAll))

  run mutant5ZeroProgressCaughtTest =
    init
      .then(buggyZeroProgressLivelock)
      .expect(not(invStrictProgressNoLivelock) and not(invAll))

  run mutant6PerTokenTcpReconnectCaughtTest =
    init
      .then(buggyPerTokenTcpReconnect)
      .expect(not(invPersistentBurstRpcAndIsolation) and not(invAll))

  run mutant7GovernorOverflowCaughtTest =
    init
      .then(buggyGovernorOverflow)
      .expect(not(invGovernorBounds) and not(invAll))

  // Mutant 8: Skipping EMMU-KV 1-CB tree compaction leaves non-contiguous KV slots uncompacted!
  action buggySkipEmmuKvCompaction: bool = all {
    phase == "verifying",
    draftTier == "tree",
    phase' = "idle",
    kvPos' = snapPos + lastAccepted,
    recurDigest' = exactDigest(snapPos + lastAccepted),
    snapValid' = false,
    snapPos' = snapPos + lastAccepted,
    snapDigest' = exactDigest(snapPos + lastAccepted),
    emittedCount' = emittedCount + lastAccepted,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    hasRecurrent' = hasRecurrent,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = false, // BUG: forgot EMMU-KV 1-CB compaction!
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Mutant 9: Running tree verification with uncertified cyclic/corrupt Ascent mask!
  action buggyUncertifiedAscentTree: bool = all {
    ascentTreeCertified' = false, // BUG: bypassed :gerbil-ascent acyclicity check!
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
    phase' = phase,
    hasRecurrent' = hasRecurrent,
    kvPos' = kvPos,
    recurDigest' = recurDigest,
    snapValid' = snapValid,
    snapPos' = snapPos,
    snapDigest' = snapDigest,
    emittedCount' = emittedCount,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
  }

  // Mutant 10: Per-token continuation capture inside streaming handler (109ms/tok regression!)
  action buggyPerTokenContCapture: bool = all {
    contCaptures' = contCaptures + 1, // BUG: captured one-shot continuation on normal emit!
    phase' = phase,
    hasRecurrent' = hasRecurrent,
    kvPos' = kvPos,
    recurDigest' = recurDigest,
    snapValid' = snapValid,
    snapPos' = snapPos,
    snapDigest' = snapDigest,
    emittedCount' = emittedCount,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Mutant 11: Per-token uncoalesced TCP flush (triggers macOS Nagle + 100ms Delayed ACK!)
  action buggyPerTokenTcpFlush: bool = all {
    phase == "verifying",
    lastAccepted >= 2,
    phase' = "idle",
    kvPos' = snapPos + lastAccepted,
    recurDigest' = exactDigest(snapPos + lastAccepted),
    snapValid' = false,
    snapPos' = snapPos + lastAccepted,
    snapDigest' = exactDigest(snapPos + lastAccepted),
    emittedCount' = emittedCount + lastAccepted,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    hasRecurrent' = hasRecurrent,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = true,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone + 1,
    tcpFlushes' = tcpFlushes + lastAccepted, // BUG: flushed per token instead of per wave!
    ascentColdRuns' = ascentColdRuns,
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
  }

  // Mutant 12: Uncached :gerbil-ascent cold Datalog re-run on an already-certified topology!
  action buggyUncachedAscentRerun: bool = all {
    ascentColdRuns' = ascentColdRuns + 1, // BUG: missed topology cache (60-110ms/wave stall)!
    uniqueTopologies' = uniqueTopologies,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
    phase' = phase,
    hasRecurrent' = hasRecurrent,
    kvPos' = kvPos,
    recurDigest' = recurDigest,
    snapValid' = snapValid,
    snapPos' = snapPos,
    snapDigest' = snapDigest,
    emittedCount' = emittedCount,
    emittedExact' = emittedExact,
    windowGamma' = windowGamma,
    draftTier' = draftTier,
    draftLen' = draftLen,
    draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize,
    lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount,
    fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen,
    rpcReconnects' = rpcReconnects,
    coordGpuMb' = coordGpuMb,
    activeBig' = activeBig,
    ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted,
    contCaptures' = contCaptures,
    wavesDone' = wavesDone,
    tcpFlushes' = tcpFlushes,
  }

  run mutant8SkipEmmuKvCompactionCaughtTest =
    init
      .then(proposeDraft("tree", 4, 2))
      .then(runVerifyBatch)
      .then(buggySkipEmmuKvCompaction)
      .expect(not(invEmmuKvTreeCompactionSafe) and not(invAll))

  run mutant9UncertifiedAscentTreeCaughtTest =
    init
      .then(buggyUncertifiedAscentTree)
      .expect(not(invEmmuKvTreeCompactionSafe) and not(invAll))

  run mutant10PerTokenContCaptureCaughtTest =
    init
      .then(buggyPerTokenContCapture)
      .expect(not(invZeroPerTokenContCapture) and not(invAll))

  run mutant11PerTokenTcpFlushCaughtTest =
    init
      .then(proposeDraft("suffix", 4, 4))
      .then(runVerifyBatch)
      .then(buggyPerTokenTcpFlush)
      .expect(not(invWaveCoalescedFlushBound) and not(invAll))

  // Mutant 13: Single-TG BM=64 AMX allocating 16 simdgroup_float8x8 accumulators (AGX spill!)
  action buggyAmx16AccSpill: bool = all {
    maxAmxAccPerTg' = 16, // BUG: > 8 accumulators causes Apple AGX register spilling!
    smallBucketThreshold' = smallBucketThreshold,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
    phase' = phase, hasRecurrent' = hasRecurrent, kvPos' = kvPos, recurDigest' = recurDigest,
    snapValid' = snapValid, snapPos' = snapPos, snapDigest' = snapDigest,
    emittedCount' = emittedCount, emittedExact' = emittedExact, windowGamma' = windowGamma,
    draftTier' = draftTier, draftLen' = draftLen, draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize, lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount, fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen, rpcReconnects' = rpcReconnects, coordGpuMb' = coordGpuMb,
    activeBig' = activeBig, ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted, contCaptures' = contCaptures,
    wavesDone' = wavesDone, tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns, uniqueTopologies' = uniqueTopologies,
  }

  // Mutant 14: Routing sparse MoE buckets (cnt=2..4) through barrier-heavy AMX instead of c_small!
  action buggyMoeSparseAmxCutoff: bool = all {
    smallBucketThreshold' = 1, // BUG: cnt=2..4 routed to heavy barrier AMX instead of register c_small!
    maxAmxAccPerTg' = maxAmxAccPerTg,
    fullReplayRollbacks' = fullReplayRollbacks,
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
    phase' = phase, hasRecurrent' = hasRecurrent, kvPos' = kvPos, recurDigest' = recurDigest,
    snapValid' = snapValid, snapPos' = snapPos, snapDigest' = snapDigest,
    emittedCount' = emittedCount, emittedExact' = emittedExact, windowGamma' = windowGamma,
    draftTier' = draftTier, draftLen' = draftLen, draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize, lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount, fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen, rpcReconnects' = rpcReconnects, coordGpuMb' = coordGpuMb,
    activeBig' = activeBig, ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted, contCaptures' = contCaptures,
    wavesDone' = wavesDone, tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns, uniqueTopologies' = uniqueTopologies,
  }

  // Mutant 15: Full-model 40-layer replay on partial GDN acceptance (2x wave latency regression!)
  action buggyFullReplayOnPartialGdn: bool = all {
    fullReplayRollbacks' = fullReplayRollbacks + 1, // BUG: re-ran full MoE layers for GDN rollback!
    cControlPlaneLeaks' = cControlPlaneLeaks,
    cBatchShaderLeaks' = cBatchShaderLeaks,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    phase' = phase, hasRecurrent' = hasRecurrent, kvPos' = kvPos, recurDigest' = recurDigest,
    snapValid' = snapValid, snapPos' = snapPos, snapDigest' = snapDigest,
    emittedCount' = emittedCount, emittedExact' = emittedExact, windowGamma' = windowGamma,
    draftTier' = draftTier, draftLen' = draftLen, draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize, lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount, fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen, rpcReconnects' = rpcReconnects, coordGpuMb' = coordGpuMb,
    activeBig' = activeBig, ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted, contCaptures' = contCaptures,
    wavesDone' = wavesDone, tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns, uniqueTopologies' = uniqueTopologies,
  }

  run mutant12UncachedAscentRerunCaughtTest =
    init
      .then(buggyUncachedAscentRerun)
      .expect(not(invAscentCertCacheHitBound) and not(invAll))

  run mutant13Amx16AccSpillCaughtTest =
    init
      .then(buggyAmx16AccSpill)
      .expect(not(invAmxZeroSpill2dTileBound) and not(invAll))

  run mutant14MoeSparseAmxCutoffCaughtTest =
    init
      .then(buggyMoeSparseAmxCutoff)
      .expect(not(invMoeSmallBucketPartitionExact) and not(invAll))

  // Mutant 16: Leaking Graph-Tree / speculative control plane logic back into C/ObjC actuators!
  action buggyCControlPlaneLeak: bool = all {
    cControlPlaneLeaks' = cControlPlaneLeaks + 1, // BUG: tree walk / verify_tree / model logic leaked to C!
    cBatchShaderLeaks' = cBatchShaderLeaks,
    fullReplayRollbacks' = fullReplayRollbacks,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    phase' = phase, hasRecurrent' = hasRecurrent, kvPos' = kvPos, recurDigest' = recurDigest,
    snapValid' = snapValid, snapPos' = snapPos, snapDigest' = snapDigest,
    emittedCount' = emittedCount, emittedExact' = emittedExact, windowGamma' = windowGamma,
    draftTier' = draftTier, draftLen' = draftLen, draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize, lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount, fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen, rpcReconnects' = rpcReconnects, coordGpuMb' = coordGpuMb,
    activeBig' = activeBig, ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted, contCaptures' = contCaptures,
    wavesDone' = wavesDone, tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns, uniqueTopologies' = uniqueTopologies,
  }

  run mutant15FullReplayOnPartialGdnCaughtTest =
    init
      .then(buggyFullReplayOnPartialGdn)
      .expect(not(invFastRecurrentRollbackZeroFullReplay) and not(invAll))

  // Mutant 17: Hardcoding batch/MoE MSL shaders in C headers instead of Scheme kernel/tile-pipeline!
  action buggyHardcodedGraphBatchShaderLeak: bool = all {
    cBatchShaderLeaks' = cBatchShaderLeaks + 1, // BUG: hardcoded MSL batch shader leaked into csrc/!
    cControlPlaneLeaks' = cControlPlaneLeaks,
    fullReplayRollbacks' = fullReplayRollbacks,
    maxAmxAccPerTg' = maxAmxAccPerTg,
    smallBucketThreshold' = smallBucketThreshold,
    phase' = phase, hasRecurrent' = hasRecurrent, kvPos' = kvPos, recurDigest' = recurDigest,
    snapValid' = snapValid, snapPos' = snapPos, snapDigest' = snapDigest,
    emittedCount' = emittedCount, emittedExact' = emittedExact, windowGamma' = windowGamma,
    draftTier' = draftTier, draftLen' = draftLen, draftMatchLen' = draftMatchLen,
    lastBatchSize' = lastBatchSize, lastAccepted' = lastAccepted,
    rollbackCount' = rollbackCount, fullAcceptCount' = fullAcceptCount,
    rpcOpen' = rpcOpen, rpcReconnects' = rpcReconnects, coordGpuMb' = coordGpuMb,
    activeBig' = activeBig, ascentTreeCertified' = ascentTreeCertified,
    emmuKvCompacted' = emmuKvCompacted, contCaptures' = contCaptures,
    wavesDone' = wavesDone, tcpFlushes' = tcpFlushes,
    ascentColdRuns' = ascentColdRuns, uniqueTopologies' = uniqueTopologies,
  }

  run mutant16CControlPlaneLeakCaughtTest =
    init
      .then(buggyCControlPlaneLeak)
      .expect(not(invPureSchemeControlPlaneBoundary) and not(invAll))

  run mutant17HardcodedGraphBatchShaderLeakCaughtTest =
    init
      .then(buggyHardcodedGraphBatchShaderLeak)
      .expect(not(invZeroHardcodedGraphBatchShaders) and not(invAll))

  // Clean end-to-end multi-tier trace: full-accept suffix + partial-accept MTP rollback + B=1 fallback + tree
  run cleanEndToEndDecodeTraceTest =
    init
      .then(proposeDraft("suffix", 4, 4))
      .then(runVerifyBatch)
      .then(commitAndRollback)
      .expect(invAll and fullAcceptCount == 1 and emittedCount == 5)
      .then(proposeDraft("mtp", 6, 2))
      .then(runVerifyBatch)
      .then(commitAndRollback)
      .expect(invAll and rollbackCount == 1 and emittedCount == 8)
      .then(proposeDraft("none", 0, 0))
      .then(runVerifyBatch)
      .then(commitAndRollback)
      .expect(invAll and emittedCount == 9 and kvPos == PROMPT_LEN + 9)
      .then(proposeDraft("tree", 4, 4))
      .then(runVerifyBatch)
      .then(commitAndRollback)
      .expect(invAll and emittedCount == 14)
      .then(proposeDraft("suffix", 1, 1))
      .then(runVerifyBatch)
      .then(commitAndRollback)
      .expect(invAll and phase == "done" and emittedCount == 16 and not(rpcOpen))
}

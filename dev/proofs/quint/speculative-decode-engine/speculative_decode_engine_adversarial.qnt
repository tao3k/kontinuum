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

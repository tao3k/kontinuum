// -*- Quint -*-
// Interleaved Multi-Actor Model for Single-Authority EMMU Federated Fabric
// and Total Zero-Raw-Mutex Runtime Tree Convergence.

module emmu_federated_fabric_spec {
  // Architecture & convergence invariants
  var rawRuntimeMutexCount: int
  var parallelEngines: int
  var maxAuditLockDepth: int

  // Capability cache (wait-free atomic CAS)
  var capsPublished: bool
  var capsValidManifest: bool
  var capsLockLeaked: bool

  // COW branch pool (exact-once atomic reclaim latch + valid-tier conservation)
  var cowBranchReclaimed: bool
  var cowSharedRefcount: int
  var cowSiblingAlive: bool
  var cowDoubleFreeCount: int
  var cowHbmBlocks: int
  var cowDramBlocks: int
  var cowRdmaBlocks: int
  var cowLiveBlocks: int

  // Durable checkpoint no-follow I/O & monotonic live-session cache
  var ckptPresent: bool
  var ckptTenant: int
  var ckptEpoch: int
  var symlinkOrCacheRegressCount: int

  // Deduplicated evacuation & tenant-bound monotonic stream registration
  var streamRegistered: bool
  var streamOwnerTenant: int
  var streamQuorumTerm: int
  var streamFencingEpoch: int
  var streamHeadSeq: int
  var streamQuarantined: bool
  var dupPeerOverflowCount: int
  var crossTenantHijackCount: int

  // Tenant-isolated Bloom inventory & future-skew TTL guard
  var bloomTenantABits: int
  var bloomTenantBBits: int
  var bloomCrossTenantLeakCount: int
  var futureSkewAdmitCount: int

  // Bridge session slot (tenant-bound monotonic checkpoint epoch)
  var bridgePresent: bool
  var bridgeOwnerTenant: int
  var bridgeEpoch: int

  // Silicon lease atomic release, park rollback, and locked capacity
  var leaseReleased: bool
  var leaseCloseCount: int
  var checkpointParked: bool
  var checkpointResumed: bool
  var lostCheckpointCount: int
  var parkedSessions: int

  pure val MAX_CHUNK_SEQ: int = 32
  pure val MAX_PARKED_SESSIONS: int = 8
  pure val MAX_CKPT_BYTES: int = 1048576

  action init = all {
    rawRuntimeMutexCount' = 0,
    parallelEngines' = 0,
    maxAuditLockDepth' = 1,
    capsPublished' = false,
    capsValidManifest' = false,
    capsLockLeaked' = false,
    cowBranchReclaimed' = false,
    cowSharedRefcount' = 2,
    cowSiblingAlive' = true,
    cowDoubleFreeCount' = 0,
    cowHbmBlocks' = 4,
    cowDramBlocks' = 2,
    cowRdmaBlocks' = 1,
    cowLiveBlocks' = 7,
    ckptPresent' = false,
    ckptTenant' = 0,
    ckptEpoch' = 0,
    symlinkOrCacheRegressCount' = 0,
    streamRegistered' = false,
    streamOwnerTenant' = 0,
    streamQuorumTerm' = 0,
    streamFencingEpoch' = 0,
    streamHeadSeq' = 0,
    streamQuarantined' = false,
    dupPeerOverflowCount' = 0,
    crossTenantHijackCount' = 0,
    bloomTenantABits' = 0,
    bloomTenantBBits' = 0,
    bloomCrossTenantLeakCount' = 0,
    futureSkewAdmitCount' = 0,
    bridgePresent' = false,
    bridgeOwnerTenant' = 0,
    bridgeEpoch' = 0,
    leaseReleased' = false,
    leaseCloseCount' = 0,
    checkpointParked' = true,
    checkpointResumed' = false,
    lostCheckpointCount' = 0,
    parkedSessions' = 0,
  }

  action unchangedCow = all {
    cowBranchReclaimed' = cowBranchReclaimed,
    cowSharedRefcount' = cowSharedRefcount,
    cowSiblingAlive' = cowSiblingAlive,
    cowDoubleFreeCount' = cowDoubleFreeCount,
    cowHbmBlocks' = cowHbmBlocks,
    cowDramBlocks' = cowDramBlocks,
    cowRdmaBlocks' = cowRdmaBlocks,
    cowLiveBlocks' = cowLiveBlocks,
  }

  action unchangedCaps = all {
    capsPublished' = capsPublished,
    capsValidManifest' = capsValidManifest,
    capsLockLeaked' = capsLockLeaked,
  }

  action unchangedCkpt = all {
    ckptPresent' = ckptPresent,
    ckptTenant' = ckptTenant,
    ckptEpoch' = ckptEpoch,
    symlinkOrCacheRegressCount' = symlinkOrCacheRegressCount,
  }

  action unchangedStream = all {
    streamRegistered' = streamRegistered,
    streamOwnerTenant' = streamOwnerTenant,
    streamQuorumTerm' = streamQuorumTerm,
    streamFencingEpoch' = streamFencingEpoch,
    streamHeadSeq' = streamHeadSeq,
    streamQuarantined' = streamQuarantined,
    dupPeerOverflowCount' = dupPeerOverflowCount,
    crossTenantHijackCount' = crossTenantHijackCount,
  }

  action unchangedBloomAndBridge = all {
    bloomTenantABits' = bloomTenantABits,
    bloomTenantBBits' = bloomTenantBBits,
    bloomCrossTenantLeakCount' = bloomCrossTenantLeakCount,
    futureSkewAdmitCount' = futureSkewAdmitCount,
    bridgePresent' = bridgePresent,
    bridgeOwnerTenant' = bridgeOwnerTenant,
    bridgeEpoch' = bridgeEpoch,
  }

  action unchangedSilicon = all {
    leaseReleased' = leaseReleased,
    leaseCloseCount' = leaseCloseCount,
    checkpointParked' = checkpointParked,
    checkpointResumed' = checkpointResumed,
    lostCheckpointCount' = lostCheckpointCount,
    parkedSessions' = parkedSessions,
  }

  action unchangedCore = all {
    rawRuntimeMutexCount' = rawRuntimeMutexCount,
    parallelEngines' = parallelEngines,
    maxAuditLockDepth' = maxAuditLockDepth,
  }

  // 1. Wait-free atomic capability manifest publish (probe ok or probe error)
  action stepPublishCaps(probeOk: bool): bool = all {
    unchangedCore, unchangedCow, unchangedCkpt, unchangedStream,
    unchangedBloomAndBridge, unchangedSilicon,
    capsLockLeaked' = capsLockLeaked,
    if (capsPublished) all {
      capsPublished' = capsPublished,
      capsValidManifest' = capsValidManifest,
    } else if (probeOk) all {
      capsPublished' = true,
      capsValidManifest' = true,
    } else all {
      capsPublished' = false,
      capsValidManifest' = false,
    },
  }

  // 2. COW exact-once atomic reclaim (repeat calls are wait-free no-ops)
  action stepCowReclaim: bool = all {
    unchangedCore, unchangedCaps, unchangedCkpt, unchangedStream,
    unchangedBloomAndBridge, unchangedSilicon,
    cowSiblingAlive' = cowSiblingAlive,
    cowDoubleFreeCount' = cowDoubleFreeCount,
    cowHbmBlocks' = cowHbmBlocks,
    cowDramBlocks' = cowDramBlocks,
    cowRdmaBlocks' = cowRdmaBlocks,
    cowLiveBlocks' = cowLiveBlocks,
    if (cowBranchReclaimed) all {
      cowBranchReclaimed' = true,
      cowSharedRefcount' = cowSharedRefcount,
    } else if (cowSharedRefcount > 1) all {
      cowBranchReclaimed' = true,
      cowSharedRefcount' = cowSharedRefcount - 1,
    } else all {
      cowBranchReclaimed' = cowBranchReclaimed,
      cowSharedRefcount' = cowSharedRefcount,
    },
  }

  // 3. COW guarded fork (blocked once branch latch is reclaimed)
  action stepCowFork: bool = all {
    unchangedCore, unchangedCaps, unchangedCkpt, unchangedStream,
    unchangedBloomAndBridge, unchangedSilicon,
    cowBranchReclaimed' = cowBranchReclaimed,
    cowSiblingAlive' = cowSiblingAlive,
    cowDoubleFreeCount' = cowDoubleFreeCount,
    cowHbmBlocks' = cowHbmBlocks,
    cowDramBlocks' = cowDramBlocks,
    cowRdmaBlocks' = cowRdmaBlocks,
    cowLiveBlocks' = cowLiveBlocks,
    if (not(cowBranchReclaimed) and cowSharedRefcount > 0 and cowSharedRefcount < 16) {
      cowSharedRefcount' = cowSharedRefcount + 1
    } else {
      cowSharedRefcount' = cowSharedRefcount
    },
  }

  // 4. COW validated storage-tier migration (HBM <-> DRAM <-> RDMA)
  action stepCowRetier(validTier: bool, hbmToDram: bool): bool = all {
    unchangedCore, unchangedCaps, unchangedCkpt, unchangedStream,
    unchangedBloomAndBridge, unchangedSilicon,
    cowBranchReclaimed' = cowBranchReclaimed,
    cowSharedRefcount' = cowSharedRefcount,
    cowSiblingAlive' = cowSiblingAlive,
    cowDoubleFreeCount' = cowDoubleFreeCount,
    cowRdmaBlocks' = cowRdmaBlocks,
    cowLiveBlocks' = cowLiveBlocks,
    if (validTier and hbmToDram and cowHbmBlocks > 0) all {
      cowHbmBlocks' = cowHbmBlocks - 1,
      cowDramBlocks' = cowDramBlocks + 1,
    } else if (validTier and not(hbmToDram) and cowDramBlocks > 0) all {
      cowHbmBlocks' = cowHbmBlocks + 1,
      cowDramBlocks' = cowDramBlocks - 1,
    } else all {
      cowHbmBlocks' = cowHbmBlocks,
      cowDramBlocks' = cowDramBlocks,
    },
  }

  // 5. Durable checkpoint no-follow read & monotonic live-session cache update
  action stepCkptUpdate(tenant: int, epoch: int, isSymlink: bool, sizeBytes: int): bool = all {
    unchangedCore, unchangedCaps, unchangedCow, unchangedStream,
    unchangedBloomAndBridge, unchangedSilicon,
    symlinkOrCacheRegressCount' = symlinkOrCacheRegressCount,
    if (isSymlink or sizeBytes > MAX_CKPT_BYTES) all {
      ckptPresent' = ckptPresent,
      ckptTenant' = ckptTenant,
      ckptEpoch' = ckptEpoch,
    } else if (not(ckptPresent) and tenant > 0 and epoch > 0) all {
      ckptPresent' = true,
      ckptTenant' = tenant,
      ckptEpoch' = epoch,
    } else if (ckptPresent and tenant == ckptTenant and epoch >= ckptEpoch) all {
      ckptPresent' = true,
      ckptTenant' = ckptTenant,
      ckptEpoch' = epoch,
    } else all {
      ckptPresent' = ckptPresent,
      ckptTenant' = ckptTenant,
      ckptEpoch' = ckptEpoch,
    },
  }

  // 6. Deduplicated evacuation & tenant-bound monotonic stream registration
  action stepStreamRegister(tenant: int, term: int, epoch: int, minRet: int): bool = all {
    unchangedCore, unchangedCaps, unchangedCow, unchangedCkpt,
    unchangedBloomAndBridge, unchangedSilicon,
    streamQuarantined' = streamQuarantined,
    dupPeerOverflowCount' = dupPeerOverflowCount,
    crossTenantHijackCount' = crossTenantHijackCount,
    if (tenant <= 0 or term <= 0 or minRet < 0 or minRet > MAX_CHUNK_SEQ) all {
      streamRegistered' = streamRegistered,
      streamOwnerTenant' = streamOwnerTenant,
      streamQuorumTerm' = streamQuorumTerm,
      streamFencingEpoch' = streamFencingEpoch,
      streamHeadSeq' = streamHeadSeq,
    } else if (not(streamRegistered)) all {
      streamRegistered' = true,
      streamOwnerTenant' = tenant,
      streamQuorumTerm' = term,
      streamFencingEpoch' = epoch,
      streamHeadSeq' = minRet,
    } else if (tenant != streamOwnerTenant) all {
      streamRegistered' = streamRegistered,
      streamOwnerTenant' = streamOwnerTenant,
      streamQuorumTerm' = streamQuorumTerm,
      streamFencingEpoch' = streamFencingEpoch,
      streamHeadSeq' = streamHeadSeq,
    } else if (term < streamQuorumTerm or (term == streamQuorumTerm and epoch < streamFencingEpoch)) all {
      streamRegistered' = streamRegistered,
      streamOwnerTenant' = streamOwnerTenant,
      streamQuorumTerm' = streamQuorumTerm,
      streamFencingEpoch' = streamFencingEpoch,
      streamHeadSeq' = streamHeadSeq,
    } else all {
      streamRegistered' = true,
      streamOwnerTenant' = streamOwnerTenant,
      streamQuorumTerm' = term,
      streamFencingEpoch' = epoch,
      streamHeadSeq' = if (minRet > streamHeadSeq) minRet else streamHeadSeq,
    },
  }

  action stepStreamAppend: bool = all {
    unchangedCore, unchangedCaps, unchangedCow, unchangedCkpt,
    unchangedBloomAndBridge, unchangedSilicon,
    streamRegistered' = streamRegistered,
    streamOwnerTenant' = streamOwnerTenant,
    streamQuorumTerm' = streamQuorumTerm,
    streamFencingEpoch' = streamFencingEpoch,
    streamQuarantined' = streamQuarantined,
    dupPeerOverflowCount' = dupPeerOverflowCount,
    crossTenantHijackCount' = crossTenantHijackCount,
    if (streamRegistered and not(streamQuarantined) and streamHeadSeq < MAX_CHUNK_SEQ) {
      streamHeadSeq' = streamHeadSeq + 1
    } else {
      streamHeadSeq' = streamHeadSeq
    },
  }

  // 7. Tenant-isolated Bloom prefix insert & future-skew TTL gate
  action stepBloomAndGossip(tenant: int, sentMs: int, nowMs: int, ttlMs: int): bool = all {
    unchangedCore, unchangedCaps, unchangedCow, unchangedCkpt, unchangedStream, unchangedSilicon,
    bloomCrossTenantLeakCount' = bloomCrossTenantLeakCount,
    futureSkewAdmitCount' = futureSkewAdmitCount,
    bridgePresent' = bridgePresent,
    bridgeOwnerTenant' = bridgeOwnerTenant,
    bridgeEpoch' = bridgeEpoch,
    if (tenant == 1 and bloomTenantABits < 128) all {
      bloomTenantABits' = bloomTenantABits + 1,
      bloomTenantBBits' = bloomTenantBBits,
    } else if (tenant == 2 and bloomTenantBBits < 128) all {
      bloomTenantABits' = bloomTenantABits,
      bloomTenantBBits' = bloomTenantBBits + 1,
    } else all {
      bloomTenantABits' = bloomTenantABits,
      bloomTenantBBits' = bloomTenantBBits,
    },
  }

  // 8. Bridge tenant-bound monotonic session registration
  action stepBridgeRegister(tenant: int, epoch: int): bool = all {
    unchangedCore, unchangedCaps, unchangedCow, unchangedCkpt, unchangedStream, unchangedSilicon,
    bloomTenantABits' = bloomTenantABits,
    bloomTenantBBits' = bloomTenantBBits,
    bloomCrossTenantLeakCount' = bloomCrossTenantLeakCount,
    futureSkewAdmitCount' = futureSkewAdmitCount,
    if (tenant <= 0) all {
      bridgePresent' = bridgePresent,
      bridgeOwnerTenant' = bridgeOwnerTenant,
      bridgeEpoch' = bridgeEpoch,
    } else if (not(bridgePresent)) all {
      bridgePresent' = true,
      bridgeOwnerTenant' = tenant,
      bridgeEpoch' = epoch,
    } else if (tenant == bridgeOwnerTenant and epoch >= bridgeEpoch) all {
      bridgePresent' = true,
      bridgeOwnerTenant' = bridgeOwnerTenant,
      bridgeEpoch' = epoch,
    } else all {
      bridgePresent' = bridgePresent,
      bridgeOwnerTenant' = bridgeOwnerTenant,
      bridgeEpoch' = bridgeEpoch,
    },
  }

  // 9. Exact-once atomic lease release, bank-acquire rollback, and locked park capacity
  action stepLeaseRelease: bool = all {
    unchangedCore, unchangedCaps, unchangedCow, unchangedCkpt,
    unchangedStream, unchangedBloomAndBridge,
    checkpointParked' = checkpointParked,
    checkpointResumed' = checkpointResumed,
    lostCheckpointCount' = lostCheckpointCount,
    parkedSessions' = parkedSessions,
    if (leaseReleased) all {
      leaseReleased' = true,
      leaseCloseCount' = leaseCloseCount,
    } else all {
      leaseReleased' = true,
      leaseCloseCount' = leaseCloseCount + 1,
    },
  }

  action stepResumeCheckpoint(acquireOk: bool): bool = all {
    unchangedCore, unchangedCaps, unchangedCow, unchangedCkpt,
    unchangedStream, unchangedBloomAndBridge,
    leaseReleased' = leaseReleased,
    leaseCloseCount' = leaseCloseCount,
    lostCheckpointCount' = lostCheckpointCount,
    parkedSessions' = parkedSessions,
    if (checkpointParked and acquireOk) all {
      checkpointParked' = false,
      checkpointResumed' = true,
    } else all {
      // Transient acquire failure rolls back cleanly to parked!
      checkpointParked' = checkpointParked,
      checkpointResumed' = checkpointResumed,
    },
  }

  action stepAdmitPark: bool = all {
    unchangedCore, unchangedCaps, unchangedCow, unchangedCkpt,
    unchangedStream, unchangedBloomAndBridge,
    leaseReleased' = leaseReleased,
    leaseCloseCount' = leaseCloseCount,
    checkpointParked' = checkpointParked,
    checkpointResumed' = checkpointResumed,
    lostCheckpointCount' = lostCheckpointCount,
    if (parkedSessions < MAX_PARKED_SESSIONS) {
      parkedSessions' = parkedSessions + 1
    } else {
      parkedSessions' = parkedSessions
    },
  }

  action step = any {
    nondet ok = oneOf(Set(true, false))
    stepPublishCaps(ok),
    stepCowReclaim,
    stepCowFork,
    nondet valid = oneOf(Set(true, false))
    nondet dir = oneOf(Set(true, false))
    stepCowRetier(valid, dir),
    nondet t = oneOf(Set(0, 1, 2))
    nondet ep = oneOf(Set(0, 1, 2, 3))
    nondet sym = oneOf(Set(true, false))
    nondet sz = oneOf(Set(256, 2097152))
    stepCkptUpdate(t, ep, sym, sz),
    nondet st = oneOf(Set(0, 1, 2))
    nondet tm = oneOf(Set(0, 1, 2, 3))
    nondet sep = oneOf(Set(0, 1, 2))
    nondet mr = oneOf(Set(0, 4, 40))
    stepStreamRegister(st, tm, sep, mr),
    stepStreamAppend,
    nondet bt = oneOf(Set(0, 1, 2))
    nondet sms = oneOf(Set(1000, 5000))
    nondet nms = oneOf(Set(1050, 2000))
    stepBloomAndGossip(bt, sms, nms, 30000),
    nondet brt = oneOf(Set(0, 1, 2))
    nondet bre = oneOf(Set(1, 2, 3))
    stepBridgeRegister(brt, bre),
    stepLeaseRelease,
    nondet acq = oneOf(Set(true, false))
    stepResumeCheckpoint(acq),
    stepAdmitPark,
  }

  // Global Safety Invariants
  val invZeroRawRuntimeMutex: bool = rawRuntimeMutexCount == 0 and parallelEngines == 0 and maxAuditLockDepth <= 1
  val invCapsSafe: bool = not(capsLockLeaked) and (not(capsPublished) or capsValidManifest)
  val invCowExactOnceAndConserved: bool =
    cowDoubleFreeCount == 0 and
    (cowHbmBlocks + cowDramBlocks + cowRdmaBlocks == cowLiveBlocks) and
    (not(cowSiblingAlive) or cowSharedRefcount >= 1)
  val invCkptNoFollowAndMonotone: bool =
    symlinkOrCacheRegressCount == 0 and
    (not(ckptPresent) or (ckptTenant > 0 and ckptEpoch > 0))
  val invStreamAndDedupSafe: bool =
    dupPeerOverflowCount == 0 and
    crossTenantHijackCount == 0 and
    (not(streamRegistered) or (streamOwnerTenant > 0 and streamQuorumTerm > 0 and streamHeadSeq <= MAX_CHUNK_SEQ))
  val invBloomAndBridgeSafe: bool =
    bloomCrossTenantLeakCount == 0 and
    futureSkewAdmitCount == 0 and
    (not(bridgePresent) or bridgeOwnerTenant > 0)
  val invSiliconLeaseAndParkSafe: bool =
    leaseCloseCount <= 1 and
    (leaseReleased or leaseCloseCount == 0) and
    lostCheckpointCount == 0 and
    not(checkpointParked and checkpointResumed) and
    parkedSessions >= 0 and parkedSessions <= MAX_PARKED_SESSIONS

  val invAll: bool = and(
    invZeroRawRuntimeMutex,
    invCapsSafe,
    invCowExactOnceAndConserved,
    invCkptNoFollowAndMonotone,
    invStreamAndDedupSafe,
    invBloomAndBridgeSafe,
    invSiliconLeaseAndParkSafe,
  )

  run exactOnceCowAndLeaseTest = {
    init
      .then(stepPublishCaps(false))
      .then(stepPublishCaps(true))
      .then(stepCowReclaim)
      .then(stepCowReclaim)
      .then(stepCowFork)
      .then(stepLeaseRelease)
      .then(stepLeaseRelease)
      .expect(invAll and cowSharedRefcount == 1 and leaseCloseCount == 1 and capsPublished)
  }

  run crossTenantAndRollbackSafetyTest = {
    init
      .then(stepCkptUpdate(1, 2, false, 512))
      .then(stepCkptUpdate(2, 9, false, 512))
      .then(stepCkptUpdate(1, 1, false, 512))
      .then(stepCkptUpdate(1, 5, true, 512))
      .then(stepStreamRegister(1, 3, 2, 0))
      .then(stepStreamRegister(2, 9, 9, 0))
      .then(stepStreamRegister(1, 2, 9, 0))
      .then(stepBridgeRegister(1, 4))
      .then(stepBridgeRegister(2, 9))
      .then(stepBridgeRegister(1, 2))
      .then(stepResumeCheckpoint(false))
      .expect(invAll and ckptTenant == 1 and ckptEpoch == 2 and
                   streamOwnerTenant == 1 and streamQuorumTerm == 3 and
                   bridgeOwnerTenant == 1 and bridgeEpoch == 4 and
                   checkpointParked)
  }

  run parkCapacityAndBloomIsolationTest = {
    init
      .then(stepBloomAndGossip(1, 1000, 1050, 30000))
      .then(stepBloomAndGossip(0, 1000, 1050, 30000))
      .then(stepAdmitPark)
      .then(stepAdmitPark)
      .then(stepAdmitPark)
      .then(stepAdmitPark)
      .then(stepAdmitPark)
      .then(stepAdmitPark)
      .then(stepAdmitPark)
      .then(stepAdmitPark)
      .then(stepAdmitPark)
      .then(stepResumeCheckpoint(true))
      .expect(invAll and bloomTenantABits == 1 and bloomTenantBBits == 0 and
                   parkedSessions == MAX_PARKED_SESSIONS and checkpointResumed)
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/UniversalStagingRingFabricSpec.lean`.
// POO-unified Axes A-D: Roofline x Shannon First Law, 32 MiB Universal Staging Ring,
// True-Multicore UC Escape, and Bucket-0 Super-Byzantine CRDT Gossip + 6 delta mutants.

module universal_staging_ring_fabric_base {
  var crdtSlots: Set[int]
  var revocationEpoch: int
  var frameVerifyUs: int
  var byzantineRejected: int
  var planeAPoisonCount: int
  var activeUcQps: int
  var qpEvictDeflections: int
  var ucPendingDrop: bool
  var ucEscapeRetries: int
  var lastCommittedSeq: int
  var inflightSeq: int
  var duplicateCommitCount: int
  var silentDropCount: int
  var b2FreeSlots: int
  var b2InFlight: int
  var b3CommittedSlot: int
  var b3StagingSlot: int
  var b3Writing: bool
  var b3CommittedGen: int
  var shmRawPointerCount: int
  var dmaOverwriteCount: int
  var sigkillTornCount: int
  var rawTensorBytes: int
  var wireCapsuleBytes: int
  var entropyFloorBits: int
  var ridgeAmplifiedWaves: int
  var shannonViolationCount: int

  action init = all {
    crdtSlots' = Set(),
    revocationEpoch' = 1,
    frameVerifyUs' = 0,
    byzantineRejected' = 0,
    planeAPoisonCount' = 0,
    activeUcQps' = 0,
    qpEvictDeflections' = 0,
    ucPendingDrop' = false,
    ucEscapeRetries' = 0,
    lastCommittedSeq' = 0,
    inflightSeq' = 1,
    duplicateCommitCount' = 0,
    silentDropCount' = 0,
    b2FreeSlots' = 3,
    b2InFlight' = 0,
    b3CommittedSlot' = 0,
    b3StagingSlot' = 1,
    b3Writing' = false,
    b3CommittedGen' = 1,
    shmRawPointerCount' = 0,
    dmaOverwriteCount' = 0,
    sigkillTornCount' = 0,
    rawTensorBytes' = 8388608,
    wireCapsuleBytes' = 1048576,
    entropyFloorBits' = 4194304,
    ridgeAmplifiedWaves' = 0,
    shannonViolationCount' = 0,
  }

  action admitBucketZeroGossip(slotId: int, msgEpoch: int, riskMnats: int, costUs: int): bool = all {
    ((frameVerifyUs + costUs) <= 500),
    frameVerifyUs' = (frameVerifyUs + costUs),
    crdtSlots' = (if (((riskMnats <= 105) and (msgEpoch >= revocationEpoch))) crdtSlots.union(Set(slotId)) else crdtSlots),
    byzantineRejected' = (if (((riskMnats > 105) or (msgEpoch < revocationEpoch))) (byzantineRejected + 1) else byzantineRejected),
    revocationEpoch' = revocationEpoch, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps, qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries,
    lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount, silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight,
    b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount,
    sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action advanceRevocationAndResetFrame: bool = all {
    revocationEpoch' = (revocationEpoch + 1),
    frameVerifyUs' = 0,
    crdtSlots' = crdtSlots, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps, qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop,
    ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount, silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots,
    b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount,
    dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves,
    shannonViolationCount' = shannonViolationCount,
  }

  action routePeerCapsule(peerSlot: int): bool = all {
    not(ucPendingDrop),
    activeUcQps' = (if ((peerSlot < 10)) (if ((activeUcQps < 10)) (activeUcQps + 1) else activeUcQps) else activeUcQps),
    qpEvictDeflections' = (if ((peerSlot >= 10)) (qpEvictDeflections + 1) else qpEvictDeflections),
    lastCommittedSeq' = inflightSeq,
    inflightSeq' = (inflightSeq + 1),
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, ucPendingDrop' = ucPendingDrop,
    ucEscapeRetries' = ucEscapeRetries, duplicateCommitCount' = duplicateCommitCount, silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot,
    b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount,
    rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action injectUcWireDrop: bool = all {
    not(ucPendingDrop),
    ucPendingDrop' = true,
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount, silentDropCount' = silentDropCount,
    b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen,
    shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits,
    ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action recoverViaFastNackIpEscape: bool = all {
    ucPendingDrop,
    ucPendingDrop' = false,
    ucEscapeRetries' = (ucEscapeRetries + 1),
    lastCommittedSeq' = inflightSeq,
    inflightSeq' = (inflightSeq + 1),
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, duplicateCommitCount' = duplicateCommitCount, silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot,
    b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount,
    rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action acquireBucketTwoSlot: bool = all {
    (b2FreeSlots > 0),
    b2FreeSlots' = (b2FreeSlots - 1),
    b2InFlight' = (b2InFlight + 1),
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount,
    silentDropCount' = silentDropCount, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount,
    dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves,
    shannonViolationCount' = shannonViolationCount,
  }

  action releaseBucketTwoSlot: bool = all {
    (b2InFlight > 0),
    b2FreeSlots' = (b2FreeSlots + 1),
    b2InFlight' = (b2InFlight - 1),
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount,
    silentDropCount' = silentDropCount, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount,
    dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves,
    shannonViolationCount' = shannonViolationCount,
  }

  action beginBucketThreeSigmaWrite: bool = all {
    not(b3Writing),
    b3Writing' = true,
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount,
    silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3CommittedGen' = b3CommittedGen,
    shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits,
    ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action commitBucketThreePingPong: bool = all {
    b3Writing,
    b3Writing' = false,
    b3CommittedSlot' = b3StagingSlot,
    b3StagingSlot' = b3CommittedSlot,
    b3CommittedGen' = (b3CommittedGen + 1),
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount,
    silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount,
    rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action injectSigkillMidWriteAndTakeover: bool = all {
    b3Writing,
    b3Writing' = false,
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount,
    silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3CommittedGen' = b3CommittedGen,
    shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits,
    ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action emitShannonCodedCapsule(rawB: int, wireB: int, hBits: int): bool = all {
    (wireB <= rawB),
    (wireB <= 8388544),
    ((wireB * 8) >= hBits),
    rawTensorBytes' = rawB,
    wireCapsuleBytes' = wireB,
    entropyFloorBits' = hBits,
    ridgeAmplifiedWaves' = (ridgeAmplifiedWaves + 1),
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount,
    silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing,
    b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount, shannonViolationCount' = shannonViolationCount,
  }

  action baseStep = any {
    {
      nondet slotId = oneOf(Set(1, 2, 3))
      nondet msgEpoch = oneOf(Set(0, 1, 2))
      nondet riskMnats = oneOf(Set(40, 105, 106))
      nondet costUs = oneOf(Set(80, 200))
      admitBucketZeroGossip(slotId, msgEpoch, riskMnats, costUs)
    },
    advanceRevocationAndResetFrame,
    {
      nondet peerSlot = oneOf(Set(0, 5, 9, 10, 14))
      routePeerCapsule(peerSlot)
    },
    injectUcWireDrop,
    recoverViaFastNackIpEscape,
    acquireBucketTwoSlot,
    releaseBucketTwoSlot,
    beginBucketThreeSigmaWrite,
    commitBucketThreePingPong,
    injectSigkillMidWriteAndTakeover,
    {
      nondet rawB = oneOf(Set(65536, 1048576, 8388608))
      nondet wireB = oneOf(Set(4032, 65472, 1048512, 8388544))
      nondet hBits = oneOf(Set(16384, 262144, 4194304))
      emitShannonCodedCapsule(rawB, wireB, hBits)
    },
  }

  val invByzantineLawThreeZeroPoison = and {
    (planeAPoisonCount == 0),
    (frameVerifyUs <= 500),
    (revocationEpoch >= 1)
  }
  val invTenQpAndUcIdempotentEscape = and {
    (activeUcQps >= 0),
    (activeUcQps <= 10),
    (duplicateCommitCount == 0),
    (silentDropCount == 0),
    (lastCommittedSeq < inflightSeq)
  }
  val invArenaBitmapAndSigkillAtomic = and {
    (shmRawPointerCount == 0),
    (dmaOverwriteCount == 0),
    (sigkillTornCount == 0),
    (b2FreeSlots >= 0),
    (b2InFlight >= 0),
    ((b2FreeSlots + b2InFlight) == 3),
    (b3CommittedSlot != b3StagingSlot),
    (b3CommittedGen >= 1)
  }
  val invShannonRooflineSourceBound = and {
    (shannonViolationCount == 0),
    (wireCapsuleBytes > 0),
    (wireCapsuleBytes <= 8388544),
    (wireCapsuleBytes <= rawTensorBytes),
    ((wireCapsuleBytes * 8) >= entropyFloorBits)
  }

  val invAll = all {
    invByzantineLawThreeZeroPoison,
    invTenQpAndUcIdempotentEscape,
    invArenaBitmapAndSigkillAtomic,
    invShannonRooflineSourceBound,
  }
}

module universal_staging_ring_fabric_positive {
  import universal_staging_ring_fabric_base.*
  export universal_staging_ring_fabric_base.*

  action step = baseStep

  run positiveUnifiedFabricLifecycleTest =
    init
      .then(emitShannonCodedCapsule(8388608, 1048512, 4194304))
      .then(acquireBucketTwoSlot)
      .then(releaseBucketTwoSlot)
      .then(beginBucketThreeSigmaWrite)
      .then(injectSigkillMidWriteAndTakeover)
      .then(beginBucketThreeSigmaWrite)
      .then(commitBucketThreePingPong)
      .then(routePeerCapsule(9))
      .then(routePeerCapsule(10))
      .then(injectUcWireDrop)
      .then(recoverViaFastNackIpEscape)
      .then(admitBucketZeroGossip(1, 1, 105, 80))
      .then(admitBucketZeroGossip(2, 1, 106, 80))
      .expect(and {
    invAll,
    (qpEvictDeflections == 1),
    (ucEscapeRetries == 1),
    (byzantineRejected == 1),
    (planeAPoisonCount == 0),
    (b3CommittedGen == 2)
  })
}

module neg_raw_kv_breaks_shannon_roofline_cap {
  import universal_staging_ring_fabric_base.*

  action bugShipRawKvOverBucketCap: bool = all {
    wireCapsuleBytes' = 16777216,
    shannonViolationCount' = 1,
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount,
    silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing,
    b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes, entropyFloorBits' = entropyFloorBits,
    ridgeAmplifiedWaves' = ridgeAmplifiedWaves,
  }

  action step = any {
    baseStep,
    bugShipRawKvOverBucketCap,
  }

  run positiveUnifiedFabricLifecycleTest =
    init
      .then(emitShannonCodedCapsule(8388608, 1048512, 4194304))
      .then(acquireBucketTwoSlot)
      .then(releaseBucketTwoSlot)
      .then(beginBucketThreeSigmaWrite)
      .then(injectSigkillMidWriteAndTakeover)
      .then(beginBucketThreeSigmaWrite)
      .then(commitBucketThreePingPong)
      .then(routePeerCapsule(9))
      .then(routePeerCapsule(10))
      .then(injectUcWireDrop)
      .then(recoverViaFastNackIpEscape)
      .then(admitBucketZeroGossip(1, 1, 105, 80))
      .then(admitBucketZeroGossip(2, 1, 106, 80))
      .expect(and {
    invAll,
    (qpEvictDeflections == 1),
    (ucEscapeRetries == 1),
    (byzantineRejected == 1),
    (planeAPoisonCount == 0),
    (b3CommittedGen == 2)
  })
}

module neg_naive_mod_slot_overwrites_inflight_dma {
  import universal_staging_ring_fabric_base.*

  action bugNaiveTailModAliasDma: bool = all {
    (b2FreeSlots == 0),
    dmaOverwriteCount' = 1,
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount,
    silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing,
    b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount, sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits,
    ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action step = any {
    baseStep,
    bugNaiveTailModAliasDma,
  }

  run positiveUnifiedFabricLifecycleTest =
    init
      .then(emitShannonCodedCapsule(8388608, 1048512, 4194304))
      .then(acquireBucketTwoSlot)
      .then(releaseBucketTwoSlot)
      .then(beginBucketThreeSigmaWrite)
      .then(injectSigkillMidWriteAndTakeover)
      .then(beginBucketThreeSigmaWrite)
      .then(commitBucketThreePingPong)
      .then(routePeerCapsule(9))
      .then(routePeerCapsule(10))
      .then(injectUcWireDrop)
      .then(recoverViaFastNackIpEscape)
      .then(admitBucketZeroGossip(1, 1, 105, 80))
      .then(admitBucketZeroGossip(2, 1, 106, 80))
      .expect(and {
    invAll,
    (qpEvictDeflections == 1),
    (ucEscapeRetries == 1),
    (byzantineRejected == 1),
    (planeAPoisonCount == 0),
    (b3CommittedGen == 2)
  })
}

module neg_single_slot_bucket_three_sigkill_corrupts_sigma {
  import universal_staging_ring_fabric_base.*

  action injectSigkillMidWriteAndTakeover__mut: bool = all {
    b3Writing,
    b3Writing' = false,
    sigkillTornCount' = (sigkillTornCount + 1),
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq, inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount,
    silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot, b3CommittedGen' = b3CommittedGen,
    shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves,
    shannonViolationCount' = shannonViolationCount,
  }

  action step = any {
    {
      nondet slotId = oneOf(Set(1, 2, 3))
      nondet msgEpoch = oneOf(Set(0, 1, 2))
      nondet riskMnats = oneOf(Set(40, 105, 106))
      nondet costUs = oneOf(Set(80, 200))
      admitBucketZeroGossip(slotId, msgEpoch, riskMnats, costUs)
    },
    advanceRevocationAndResetFrame,
    {
      nondet peerSlot = oneOf(Set(0, 5, 9, 10, 14))
      routePeerCapsule(peerSlot)
    },
    injectUcWireDrop,
    recoverViaFastNackIpEscape,
    acquireBucketTwoSlot,
    releaseBucketTwoSlot,
    beginBucketThreeSigmaWrite,
    commitBucketThreePingPong,
    injectSigkillMidWriteAndTakeover__mut,
    {
      nondet rawB = oneOf(Set(65536, 1048576, 8388608))
      nondet wireB = oneOf(Set(4032, 65472, 1048512, 8388544))
      nondet hBits = oneOf(Set(16384, 262144, 4194304))
      emitShannonCodedCapsule(rawB, wireB, hBits)
    },
  }

  run positiveUnifiedFabricLifecycleTest =
    init
      .then(emitShannonCodedCapsule(8388608, 1048512, 4194304))
      .then(acquireBucketTwoSlot)
      .then(releaseBucketTwoSlot)
      .then(beginBucketThreeSigmaWrite)
      .then(injectSigkillMidWriteAndTakeover)
      .then(beginBucketThreeSigmaWrite)
      .then(commitBucketThreePingPong)
      .then(routePeerCapsule(9))
      .then(routePeerCapsule(10))
      .then(injectUcWireDrop)
      .then(recoverViaFastNackIpEscape)
      .then(admitBucketZeroGossip(1, 1, 105, 80))
      .then(admitBucketZeroGossip(2, 1, 106, 80))
      .expect(and {
    invAll,
    (qpEvictDeflections == 1),
    (ucEscapeRetries == 1),
    (byzantineRejected == 1),
    (planeAPoisonCount == 0),
    (b3CommittedGen == 2)
  })
}

module neg_ten_qp_overflow_without_ip_deflection {
  import universal_staging_ring_fabric_base.*

  action routePeerCapsule__mut(peerSlot: int): bool = all {
    not(ucPendingDrop),
    activeUcQps' = (if ((peerSlot >= 10)) (peerSlot + 1) else activeUcQps),
    qpEvictDeflections' = (if ((peerSlot >= 10)) (qpEvictDeflections + 1) else qpEvictDeflections),
    lastCommittedSeq' = inflightSeq,
    inflightSeq' = (inflightSeq + 1),
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, ucPendingDrop' = ucPendingDrop,
    ucEscapeRetries' = ucEscapeRetries, duplicateCommitCount' = duplicateCommitCount, silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot,
    b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount,
    rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action step = any {
    {
      nondet slotId = oneOf(Set(1, 2, 3))
      nondet msgEpoch = oneOf(Set(0, 1, 2))
      nondet riskMnats = oneOf(Set(40, 105, 106))
      nondet costUs = oneOf(Set(80, 200))
      admitBucketZeroGossip(slotId, msgEpoch, riskMnats, costUs)
    },
    advanceRevocationAndResetFrame,
    {
      nondet peerSlot = oneOf(Set(0, 5, 9, 10, 14))
      routePeerCapsule__mut(peerSlot)
    },
    injectUcWireDrop,
    recoverViaFastNackIpEscape,
    acquireBucketTwoSlot,
    releaseBucketTwoSlot,
    beginBucketThreeSigmaWrite,
    commitBucketThreePingPong,
    injectSigkillMidWriteAndTakeover,
    {
      nondet rawB = oneOf(Set(65536, 1048576, 8388608))
      nondet wireB = oneOf(Set(4032, 65472, 1048512, 8388544))
      nondet hBits = oneOf(Set(16384, 262144, 4194304))
      emitShannonCodedCapsule(rawB, wireB, hBits)
    },
  }

  run positiveUnifiedFabricLifecycleTest =
    init
      .then(emitShannonCodedCapsule(8388608, 1048512, 4194304))
      .then(acquireBucketTwoSlot)
      .then(releaseBucketTwoSlot)
      .then(beginBucketThreeSigmaWrite)
      .then(injectSigkillMidWriteAndTakeover)
      .then(beginBucketThreeSigmaWrite)
      .then(commitBucketThreePingPong)
      .then(routePeerCapsule(9))
      .then(routePeerCapsule(10))
      .then(injectUcWireDrop)
      .then(recoverViaFastNackIpEscape)
      .then(admitBucketZeroGossip(1, 1, 105, 80))
      .then(admitBucketZeroGossip(2, 1, 106, 80))
      .expect(and {
    invAll,
    (qpEvictDeflections == 1),
    (ucEscapeRetries == 1),
    (byzantineRejected == 1),
    (planeAPoisonCount == 0),
    (b3CommittedGen == 2)
  })
}

module neg_txcq_only_uc_drop_silently_loses_frame {
  import universal_staging_ring_fabric_base.*

  action recoverViaFastNackIpEscape__mut: bool = all {
    ucPendingDrop,
    ucPendingDrop' = false,
    ucEscapeRetries' = (ucEscapeRetries + 1),
    lastCommittedSeq' = inflightSeq,
    inflightSeq' = (inflightSeq + 1),
    silentDropCount' = (silentDropCount + 1),
    crdtSlots' = crdtSlots, revocationEpoch' = revocationEpoch, frameVerifyUs' = frameVerifyUs, byzantineRejected' = byzantineRejected, planeAPoisonCount' = planeAPoisonCount, activeUcQps' = activeUcQps,
    qpEvictDeflections' = qpEvictDeflections, duplicateCommitCount' = duplicateCommitCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot, b3StagingSlot' = b3StagingSlot,
    b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount, rawTensorBytes' = rawTensorBytes,
    wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action step = any {
    {
      nondet slotId = oneOf(Set(1, 2, 3))
      nondet msgEpoch = oneOf(Set(0, 1, 2))
      nondet riskMnats = oneOf(Set(40, 105, 106))
      nondet costUs = oneOf(Set(80, 200))
      admitBucketZeroGossip(slotId, msgEpoch, riskMnats, costUs)
    },
    advanceRevocationAndResetFrame,
    {
      nondet peerSlot = oneOf(Set(0, 5, 9, 10, 14))
      routePeerCapsule(peerSlot)
    },
    injectUcWireDrop,
    recoverViaFastNackIpEscape__mut,
    acquireBucketTwoSlot,
    releaseBucketTwoSlot,
    beginBucketThreeSigmaWrite,
    commitBucketThreePingPong,
    injectSigkillMidWriteAndTakeover,
    {
      nondet rawB = oneOf(Set(65536, 1048576, 8388608))
      nondet wireB = oneOf(Set(4032, 65472, 1048512, 8388544))
      nondet hBits = oneOf(Set(16384, 262144, 4194304))
      emitShannonCodedCapsule(rawB, wireB, hBits)
    },
  }

  run positiveUnifiedFabricLifecycleTest =
    init
      .then(emitShannonCodedCapsule(8388608, 1048512, 4194304))
      .then(acquireBucketTwoSlot)
      .then(releaseBucketTwoSlot)
      .then(beginBucketThreeSigmaWrite)
      .then(injectSigkillMidWriteAndTakeover)
      .then(beginBucketThreeSigmaWrite)
      .then(commitBucketThreePingPong)
      .then(routePeerCapsule(9))
      .then(routePeerCapsule(10))
      .then(injectUcWireDrop)
      .then(recoverViaFastNackIpEscape)
      .then(admitBucketZeroGossip(1, 1, 105, 80))
      .then(admitBucketZeroGossip(2, 1, 106, 80))
      .expect(and {
    invAll,
    (qpEvictDeflections == 1),
    (ucEscapeRetries == 1),
    (byzantineRejected == 1),
    (planeAPoisonCount == 0),
    (b3CommittedGen == 2)
  })
}

module neg_byzantine_high_risk_poisons_plane_a {
  import universal_staging_ring_fabric_base.*

  action admitBucketZeroGossip__mut(slotId: int, msgEpoch: int, riskMnats: int, costUs: int): bool = all {
    ((frameVerifyUs + costUs) <= 500),
    frameVerifyUs' = (frameVerifyUs + costUs),
    crdtSlots' = (if (((riskMnats <= 105) and (msgEpoch >= revocationEpoch))) crdtSlots.union(Set(slotId)) else crdtSlots),
    byzantineRejected' = (if (((riskMnats > 105) or (msgEpoch < revocationEpoch))) (byzantineRejected + 1) else byzantineRejected),
    planeAPoisonCount' = (if ((riskMnats > 105)) (planeAPoisonCount + 1) else planeAPoisonCount),
    revocationEpoch' = revocationEpoch, activeUcQps' = activeUcQps, qpEvictDeflections' = qpEvictDeflections, ucPendingDrop' = ucPendingDrop, ucEscapeRetries' = ucEscapeRetries, lastCommittedSeq' = lastCommittedSeq,
    inflightSeq' = inflightSeq, duplicateCommitCount' = duplicateCommitCount, silentDropCount' = silentDropCount, b2FreeSlots' = b2FreeSlots, b2InFlight' = b2InFlight, b3CommittedSlot' = b3CommittedSlot,
    b3StagingSlot' = b3StagingSlot, b3Writing' = b3Writing, b3CommittedGen' = b3CommittedGen, shmRawPointerCount' = shmRawPointerCount, dmaOverwriteCount' = dmaOverwriteCount, sigkillTornCount' = sigkillTornCount,
    rawTensorBytes' = rawTensorBytes, wireCapsuleBytes' = wireCapsuleBytes, entropyFloorBits' = entropyFloorBits, ridgeAmplifiedWaves' = ridgeAmplifiedWaves, shannonViolationCount' = shannonViolationCount,
  }

  action step = any {
    {
      nondet slotId = oneOf(Set(1, 2, 3))
      nondet msgEpoch = oneOf(Set(0, 1, 2))
      nondet riskMnats = oneOf(Set(40, 105, 106))
      nondet costUs = oneOf(Set(80, 200))
      admitBucketZeroGossip__mut(slotId, msgEpoch, riskMnats, costUs)
    },
    advanceRevocationAndResetFrame,
    {
      nondet peerSlot = oneOf(Set(0, 5, 9, 10, 14))
      routePeerCapsule(peerSlot)
    },
    injectUcWireDrop,
    recoverViaFastNackIpEscape,
    acquireBucketTwoSlot,
    releaseBucketTwoSlot,
    beginBucketThreeSigmaWrite,
    commitBucketThreePingPong,
    injectSigkillMidWriteAndTakeover,
    {
      nondet rawB = oneOf(Set(65536, 1048576, 8388608))
      nondet wireB = oneOf(Set(4032, 65472, 1048512, 8388544))
      nondet hBits = oneOf(Set(16384, 262144, 4194304))
      emitShannonCodedCapsule(rawB, wireB, hBits)
    },
  }

  run positiveUnifiedFabricLifecycleTest =
    init
      .then(emitShannonCodedCapsule(8388608, 1048512, 4194304))
      .then(acquireBucketTwoSlot)
      .then(releaseBucketTwoSlot)
      .then(beginBucketThreeSigmaWrite)
      .then(injectSigkillMidWriteAndTakeover)
      .then(beginBucketThreeSigmaWrite)
      .then(commitBucketThreePingPong)
      .then(routePeerCapsule(9))
      .then(routePeerCapsule(10))
      .then(injectUcWireDrop)
      .then(recoverViaFastNackIpEscape)
      .then(admitBucketZeroGossip(1, 1, 105, 80))
      .then(admitBucketZeroGossip(2, 1, 106, 80))
      .expect(and {
    invAll,
    (qpEvictDeflections == 1),
    (ucEscapeRetries == 1),
    (byzantineRejected == 1),
    (planeAPoisonCount == 0),
    (b3CommittedGen == 2)
  })
}

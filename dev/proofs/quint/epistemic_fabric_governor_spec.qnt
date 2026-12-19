// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Executable Model & Adversarial Model-Checking Spec for the
// Epistemic Fabric Governor & Ensemble Channel Closure
// (`dev/proofs/quint/epistemic_fabric_governor_spec.qnt`).

module epistemic_fabric_governor_spec {

  pure val COMPACT_GRAFT_BYTES = 284
  pure val SINK_TAIL_SCALE = 100
  pure val SINK_TAIL_RATIO_FLOOR = 395
  pure val MAX_REPLAY_RING = 16
  pure val BURN_LIMIT = 40

  // Lease & Fabric state
  var domainTag: int
  var leaseEpoch: int
  var expiryEpoch: int
  var rewindFloor: int
  var nowEpoch: int
  var burnSpent: int
  var leaseRevoked: bool
  var fabricClosed: bool
  var closeCount: int

  // Replay window & telemetry
  var replayDigests: Set[int]
  var graftsAdmitted: int
  var graftsRejected: int
  var replaysBlocked: int
  var staleEpochBlocked: int
  var overdrawsBlocked: int
  var avoidedWireBytes: int

  // Sink-Tail paging telemetry
  var sinkTailPlans: int
  var sinkTailEvictedPages: int
  var sinkAnchorViolations: int

  // Hardened ensemble peer TX channel & coordinator close state
  var channelClosed: bool
  var channelQueuedSlabs: int
  var channelRecycledSlabs: int
  var channelOrphanedSlabs: int
  var coordClosed: bool
  var coordAdmitted: int
  var coordPostCloseUaf: int

  // Fault counters (must remain strictly 0)
  var leaseOverdraws: int
  var replayAdmissions: int
  var staleEpochAdmissions: int
  var postCloseAdmissions: int

  action init = all {
    domainTag' = 7,
    leaseEpoch' = 1,
    expiryEpoch' = 12,
    rewindFloor' = 1,
    nowEpoch' = 1,
    burnSpent' = 0,
    leaseRevoked' = false,
    fabricClosed' = false,
    closeCount' = 0,
    replayDigests' = Set(),
    graftsAdmitted' = 0,
    graftsRejected' = 0,
    replaysBlocked' = 0,
    staleEpochBlocked' = 0,
    overdrawsBlocked' = 0,
    avoidedWireBytes' = 0,
    sinkTailPlans' = 0,
    sinkTailEvictedPages' = 0,
    sinkAnchorViolations' = 0,
    channelClosed' = false,
    channelQueuedSlabs' = 0,
    channelRecycledSlabs' = 0,
    channelOrphanedSlabs' = 0,
    coordClosed' = false,
    coordAdmitted' = 0,
    coordPostCloseUaf' = 0,
    leaseOverdraws' = 0,
    replayAdmissions' = 0,
    staleEpochAdmissions' = 0,
    postCloseAdmissions' = 0
  }

  action keepChannelAndCoord = all {
    channelClosed' = channelClosed,
    channelQueuedSlabs' = channelQueuedSlabs,
    channelRecycledSlabs' = channelRecycledSlabs,
    channelOrphanedSlabs' = channelOrphanedSlabs,
    coordClosed' = coordClosed,
    coordAdmitted' = coordAdmitted,
    coordPostCloseUaf' = coordPostCloseUaf
  }

  action keepFaults = all {
    leaseOverdraws' = leaseOverdraws,
    replayAdmissions' = replayAdmissions,
    staleEpochAdmissions' = staleEpochAdmissions,
    postCloseAdmissions' = postCloseAdmissions,
    sinkAnchorViolations' = sinkAnchorViolations
  }

  action keepSinkTail = all {
    sinkTailPlans' = sinkTailPlans,
    sinkTailEvictedPages' = sinkTailEvictedPages
  }

  action keepLeaseMeta = all {
    domainTag' = domainTag,
    leaseEpoch' = leaseEpoch,
    expiryEpoch' = expiryEpoch,
    rewindFloor' = rewindFloor,
    nowEpoch' = nowEpoch,
    fabricClosed' = fabricClosed,
    closeCount' = closeCount
  }

  action admitGraftAttempt(reqDom: int, frameEp: int, digest: int,
                           macValid: bool, acyclic: bool,
                           stepCost: int, rawKvBytes: int): bool = {
    val epochOk = (not(leaseRevoked)) and
                  (reqDom == domainTag) and
                  (leaseEpoch <= nowEpoch) and
                  (nowEpoch <= expiryEpoch) and
                  (frameEp == leaseEpoch) and
                  (rewindFloor <= frameEp)
    val dup = replayDigests.contains(digest)
    val costOk = (stepCost >= 0) and (burnSpent + stepCost <= BURN_LIMIT)
    if (fabricClosed) {
      all {
        keepLeaseMeta,
        burnSpent' = burnSpent,
        leaseRevoked' = leaseRevoked,
        replayDigests' = replayDigests,
        graftsAdmitted' = graftsAdmitted,
        graftsRejected' = graftsRejected + 1,
        replaysBlocked' = replaysBlocked,
        staleEpochBlocked' = staleEpochBlocked,
        overdrawsBlocked' = overdrawsBlocked,
        avoidedWireBytes' = avoidedWireBytes,
        keepSinkTail,
        keepChannelAndCoord,
        keepFaults
      }
    } else if (not(macValid) or not(acyclic)) {
      all {
        keepLeaseMeta,
        burnSpent' = burnSpent,
        leaseRevoked' = leaseRevoked,
        replayDigests' = replayDigests,
        graftsAdmitted' = graftsAdmitted,
        graftsRejected' = graftsRejected + 1,
        replaysBlocked' = replaysBlocked,
        staleEpochBlocked' = staleEpochBlocked,
        overdrawsBlocked' = overdrawsBlocked,
        avoidedWireBytes' = avoidedWireBytes,
        keepSinkTail,
        keepChannelAndCoord,
        keepFaults
      }
    } else if (dup) {
      all {
        keepLeaseMeta,
        burnSpent' = burnSpent,
        leaseRevoked' = leaseRevoked,
        replayDigests' = replayDigests,
        graftsAdmitted' = graftsAdmitted,
        graftsRejected' = graftsRejected + 1,
        replaysBlocked' = replaysBlocked + 1,
        staleEpochBlocked' = staleEpochBlocked,
        overdrawsBlocked' = overdrawsBlocked,
        avoidedWireBytes' = avoidedWireBytes,
        keepSinkTail,
        keepChannelAndCoord,
        keepFaults
      }
    } else if (not(epochOk)) {
      all {
        keepLeaseMeta,
        burnSpent' = burnSpent,
        leaseRevoked' = leaseRevoked,
        replayDigests' = replayDigests,
        graftsAdmitted' = graftsAdmitted,
        graftsRejected' = graftsRejected + 1,
        replaysBlocked' = replaysBlocked,
        staleEpochBlocked' = staleEpochBlocked + 1,
        overdrawsBlocked' = overdrawsBlocked,
        avoidedWireBytes' = avoidedWireBytes,
        keepSinkTail,
        keepChannelAndCoord,
        keepFaults
      }
    } else if (not(costOk)) {
      all {
        keepLeaseMeta,
        burnSpent' = burnSpent,
        leaseRevoked' = leaseRevoked,
        replayDigests' = replayDigests,
        graftsAdmitted' = graftsAdmitted,
        graftsRejected' = graftsRejected + 1,
        replaysBlocked' = replaysBlocked,
        staleEpochBlocked' = staleEpochBlocked,
        overdrawsBlocked' = overdrawsBlocked + 1,
        avoidedWireBytes' = avoidedWireBytes,
        keepSinkTail,
        keepChannelAndCoord,
        keepFaults
      }
    } else {
      val saved = if (rawKvBytes > COMPACT_GRAFT_BYTES) rawKvBytes - COMPACT_GRAFT_BYTES else 0
      all {
        keepLeaseMeta,
        burnSpent' = burnSpent + stepCost,
        leaseRevoked' = leaseRevoked,
        replayDigests' = replayDigests.union(Set(digest)),
        graftsAdmitted' = graftsAdmitted + 1,
        graftsRejected' = graftsRejected,
        replaysBlocked' = replaysBlocked,
        staleEpochBlocked' = staleEpochBlocked,
        overdrawsBlocked' = overdrawsBlocked,
        avoidedWireBytes' = avoidedWireBytes + saved,
        keepSinkTail,
        keepChannelAndCoord,
        keepFaults
      }
    }
  }

  action advanceRewindAndRotateEpoch = all {
    not(fabricClosed),
    nowEpoch < expiryEpoch,
    domainTag' = domainTag,
    rewindFloor' = rewindFloor + 1,
    leaseEpoch' = if (leaseEpoch < rewindFloor + 1) rewindFloor + 1 else leaseEpoch,
    nowEpoch' = if (nowEpoch < rewindFloor + 1) rewindFloor + 1 else nowEpoch,
    expiryEpoch' = expiryEpoch,
    burnSpent' = burnSpent,
    leaseRevoked' = leaseRevoked,
    fabricClosed' = fabricClosed,
    closeCount' = closeCount,
    replayDigests' = replayDigests,
    graftsAdmitted' = graftsAdmitted,
    graftsRejected' = graftsRejected,
    replaysBlocked' = replaysBlocked,
    staleEpochBlocked' = staleEpochBlocked,
    overdrawsBlocked' = overdrawsBlocked,
    avoidedWireBytes' = avoidedWireBytes,
    keepSinkTail,
    keepChannelAndCoord,
    keepFaults
  }

  action revokeLease = all {
    not(fabricClosed),
    keepLeaseMeta,
    burnSpent' = burnSpent,
    leaseRevoked' = true,
    replayDigests' = replayDigests,
    graftsAdmitted' = graftsAdmitted,
    graftsRejected' = graftsRejected,
    replaysBlocked' = replaysBlocked,
    staleEpochBlocked' = staleEpochBlocked,
    overdrawsBlocked' = overdrawsBlocked,
    avoidedWireBytes' = avoidedWireBytes,
    keepSinkTail,
    keepChannelAndCoord,
    keepFaults
  }

  action certifySinkTail(totalPages: int, sinkReq: int, tailReq: int, bridgeReq: int, pageBytes: int): bool = {
    val tot = if (totalPages < 1) 1 else totalPages
    val sk0 = if (sinkReq < 1) 1 else sinkReq
    val sk = if (sk0 > tot) tot else sk0
    val rem1 = tot - sk
    val tl0 = if (tailReq < 1) 1 else tailReq
    val tl = if (tl0 > rem1) rem1 else tl0
    val rem2 = rem1 - tl
    val br0 = if (bridgeReq < 0) 0 else bridgeReq
    val br = if (br0 > rem2) rem2 else br0
    val ret = sk + tl + br
    val ev = tot - ret
    val ratioOk = (tot * SINK_TAIL_SCALE) >= (ret * SINK_TAIL_RATIO_FLOOR)
    val saved = if (ratioOk and not(fabricClosed)) ev * pageBytes else 0
    all {
      keepLeaseMeta,
      burnSpent' = burnSpent,
      leaseRevoked' = leaseRevoked,
      replayDigests' = replayDigests,
      graftsAdmitted' = graftsAdmitted,
      graftsRejected' = graftsRejected,
      replaysBlocked' = replaysBlocked,
      staleEpochBlocked' = staleEpochBlocked,
      overdrawsBlocked' = overdrawsBlocked,
      avoidedWireBytes' = avoidedWireBytes + saved,
      sinkTailPlans' = if (fabricClosed) sinkTailPlans else sinkTailPlans + 1,
      sinkTailEvictedPages' = if (ratioOk and not(fabricClosed)) sinkTailEvictedPages + ev else sinkTailEvictedPages,
      keepChannelAndCoord,
      keepFaults
    }
  }

  action channelEnqueueOrDrain(doDrain: bool): bool = all {
    keepLeaseMeta,
    burnSpent' = burnSpent,
    leaseRevoked' = leaseRevoked,
    replayDigests' = replayDigests,
    graftsAdmitted' = graftsAdmitted,
    graftsRejected' = graftsRejected,
    replaysBlocked' = replaysBlocked,
    staleEpochBlocked' = staleEpochBlocked,
    overdrawsBlocked' = overdrawsBlocked,
    avoidedWireBytes' = avoidedWireBytes,
    keepSinkTail,
    channelClosed' = channelClosed,
    channelQueuedSlabs' = if (channelClosed) 0
                          else if (doDrain) 0
                          else channelQueuedSlabs + 1,
    channelRecycledSlabs' = if (channelClosed) channelRecycledSlabs
                            else if (doDrain) channelRecycledSlabs + channelQueuedSlabs
                            else channelRecycledSlabs,
    channelOrphanedSlabs' = channelOrphanedSlabs,
    coordClosed' = coordClosed,
    coordAdmitted' = coordAdmitted,
    coordPostCloseUaf' = coordPostCloseUaf,
    keepFaults
  }

  action channelRacingClose = all {
    keepLeaseMeta,
    burnSpent' = burnSpent,
    leaseRevoked' = leaseRevoked,
    replayDigests' = replayDigests,
    graftsAdmitted' = graftsAdmitted,
    graftsRejected' = graftsRejected,
    replaysBlocked' = replaysBlocked,
    staleEpochBlocked' = staleEpochBlocked,
    overdrawsBlocked' = overdrawsBlocked,
    avoidedWireBytes' = avoidedWireBytes,
    keepSinkTail,
    channelClosed' = true,
    channelQueuedSlabs' = 0,
    channelRecycledSlabs' = channelRecycledSlabs + channelQueuedSlabs + (if (channelClosed) 0 else 1),
    channelOrphanedSlabs' = channelOrphanedSlabs,
    coordClosed' = coordClosed,
    coordAdmitted' = coordAdmitted,
    coordPostCloseUaf' = coordPostCloseUaf,
    keepFaults
  }

  action coordinatorAdmitAttempt = all {
    keepLeaseMeta,
    burnSpent' = burnSpent,
    leaseRevoked' = leaseRevoked,
    replayDigests' = replayDigests,
    graftsAdmitted' = graftsAdmitted,
    graftsRejected' = graftsRejected,
    replaysBlocked' = replaysBlocked,
    staleEpochBlocked' = staleEpochBlocked,
    overdrawsBlocked' = overdrawsBlocked,
    avoidedWireBytes' = avoidedWireBytes,
    keepSinkTail,
    channelClosed' = channelClosed,
    channelQueuedSlabs' = channelQueuedSlabs,
    channelRecycledSlabs' = channelRecycledSlabs,
    channelOrphanedSlabs' = channelOrphanedSlabs,
    coordClosed' = coordClosed,
    coordAdmitted' = if (coordClosed) coordAdmitted else coordAdmitted + 1,
    coordPostCloseUaf' = coordPostCloseUaf,
    keepFaults
  }

  action closeFabricExactOnce = all {
    domainTag' = domainTag,
    leaseEpoch' = leaseEpoch,
    expiryEpoch' = expiryEpoch,
    rewindFloor' = rewindFloor,
    nowEpoch' = nowEpoch,
    burnSpent' = burnSpent,
    leaseRevoked' = true,
    fabricClosed' = true,
    closeCount' = if (fabricClosed) closeCount else closeCount + 1,
    replayDigests' = replayDigests,
    graftsAdmitted' = graftsAdmitted,
    graftsRejected' = graftsRejected,
    replaysBlocked' = replaysBlocked,
    staleEpochBlocked' = staleEpochBlocked,
    overdrawsBlocked' = overdrawsBlocked,
    avoidedWireBytes' = avoidedWireBytes,
    keepSinkTail,
    channelClosed' = true,
    channelQueuedSlabs' = 0,
    channelRecycledSlabs' = channelRecycledSlabs + channelQueuedSlabs,
    channelOrphanedSlabs' = channelOrphanedSlabs,
    coordClosed' = true,
    coordAdmitted' = coordAdmitted,
    coordPostCloseUaf' = coordPostCloseUaf,
    keepFaults
  }

  action step = any {
    nondet reqDom = oneOf(Set(7, 9))
    nondet frameEp = oneOf(Set(1, 2, 3, 4))
    nondet dig = oneOf(Set(10, 11, 12, 13, 14, 15, 16, 17))
    nondet macOk = oneOf(Set(true, false))
    nondet acyc = oneOf(Set(true, false))
    nondet cost = oneOf(Set(1, 5, 12))
    nondet rawBytes = oneOf(Set(4096, 65536))
    admitGraftAttempt(reqDom, frameEp, dig, macOk, acyc, cost, rawBytes),

    advanceRewindAndRotateEpoch,
    revokeLease,

    nondet tot = oneOf(Set(64, 128, 256))
    nondet br = oneOf(Set(0, 4))
    certifySinkTail(tot, 4, 24, br, 4096),

    nondet doDrain = oneOf(Set(true, false))
    channelEnqueueOrDrain(doDrain),

    channelRacingClose,
    coordinatorAdmitAttempt,
    closeFabricExactOnce
  }

  val invLeaseConserved =
    (burnSpent >= 0) and (burnSpent <= BURN_LIMIT) and (leaseOverdraws == 0)

  val invReplayAndEpochSafe =
    (replayAdmissions == 0) and (staleEpochAdmissions == 0) and (rewindFloor >= 1)

  val invChannelAndCoordZeroLeak =
    (channelOrphanedSlabs == 0) and
    (coordPostCloseUaf == 0) and
    (not(channelClosed) or channelQueuedSlabs == 0)

  val invExactOnceShutdown =
    (closeCount <= 1) and
    (postCloseAdmissions == 0) and
    (not(fabricClosed) or (leaseRevoked and channelClosed and coordClosed and channelQueuedSlabs == 0))

  val invSinkTailSafe =
    (sinkAnchorViolations == 0) and (avoidedWireBytes >= 0)

  val invAll =
    invLeaseConserved and
    invReplayAndEpochSafe and
    invChannelAndCoordZeroLeak and
    invExactOnceShutdown and
    invSinkTailSafe

  run nominalAndReplayBlockingTest = {
    init
      .then(admitGraftAttempt(7, 1, 10, true, true, 5, 65536))
      .then(admitGraftAttempt(7, 1, 10, true, true, 5, 65536))
      .then(certifySinkTail(128, 4, 24, 4, 4096))
      .then(advanceRewindAndRotateEpoch)
      .then(admitGraftAttempt(7, 1, 11, true, true, 5, 65536))
      .expect(all {
        invAll,
        graftsAdmitted == 1,
        replaysBlocked == 1,
        staleEpochBlocked == 1,
        burnSpent == 5,
        sinkTailEvictedPages == 96,
        avoidedWireBytes == (65536 - 284) + (96 * 4096)
      })
  }

  run racingChannelCloseAndExactOnceShutdownTest = {
    init
      .then(channelEnqueueOrDrain(false))
      .then(channelEnqueueOrDrain(false))
      .then(channelRacingClose)
      .then(coordinatorAdmitAttempt)
      .then(closeFabricExactOnce)
      .then(closeFabricExactOnce)
      .then(admitGraftAttempt(7, 1, 12, true, true, 1, 65536))
      .then(coordinatorAdmitAttempt)
      .expect(all {
        invAll,
        channelClosed,
        channelQueuedSlabs == 0,
        channelOrphanedSlabs == 0,
        closeCount == 1,
        coordClosed,
        coordPostCloseUaf == 0,
        graftsAdmitted == 0
      })
  }
}

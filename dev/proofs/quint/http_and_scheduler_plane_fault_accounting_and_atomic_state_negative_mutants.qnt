// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Quint Model & Negative Mutants for HTTP-plane & Scheduler-plane:
//   - Two-stage residency rebind & ordered shutdown teardown fault accounting,
//   - Exact-once `cir-device-cache` release & quiescent turn unwind recovery,
//   - HTTP distill/SSE/peer/Star-Root fault accounting (zero silent swallow),
//   - Atomic cadence config visibility & eager POO prototype materialization.

module http_and_scheduler_plane_fault_accounting_and_atomic_state_negative_mutants {
  var rebindGen: int
  var stage1PublishedGen: int
  var stage2ClosedGen: int
  var teardownOps: int
  var teardownFaults: int
  var silentFaultSwallowed: bool
  // 0 = ACTIVE, 1 = CLOSING, 2 = CLOSED
  var cacheLifecycle: int
  var cacheReleaseCount: int
  var cacheReleaseFaults: int
  var quiescentTurnPinned: bool
  var quiescentUnwindFaults: int
  var turnLeakFault: bool
  var cadencePublishedEpoch: int
  var cadenceObservedEpoch: int
  var protoMaterialized: bool
  var requestsServed: int
  var lazyProtoRaceFault: bool

  action init = all {
    rebindGen' = 0,
    stage1PublishedGen' = 0,
    stage2ClosedGen' = 0,
    teardownOps' = 0,
    teardownFaults' = 0,
    silentFaultSwallowed' = false,
    cacheLifecycle' = 0,
    cacheReleaseCount' = 0,
    cacheReleaseFaults' = 0,
    quiescentTurnPinned' = false,
    quiescentUnwindFaults' = 0,
    turnLeakFault' = false,
    cadencePublishedEpoch' = 0,
    cadenceObservedEpoch' = 0,
    protoMaterialized' = true,
    requestsServed' = 0,
    lazyProtoRaceFault' = false,
  }

  val InvSafe = and {
    stage2ClosedGen <= stage1PublishedGen,
    stage1PublishedGen <= rebindGen,
    teardownFaults <= teardownOps,
    not(silentFaultSwallowed),
    cacheReleaseCount <= 1,
    cacheLifecycle != 1,
    (cacheLifecycle == 0) implies (cacheReleaseCount == 0),
    (cacheLifecycle == 2) implies (cacheReleaseCount == 1),
    not(turnLeakFault),
    cadenceObservedEpoch <= cadencePublishedEpoch,
    not(lazyProtoRaceFault),
  }

  action stepStage1Publish: bool = all {
    rebindGen' = rebindGen + 1,
    stage1PublishedGen' = rebindGen + 1,
    stage2ClosedGen' = stage2ClosedGen,
    teardownOps' = teardownOps,
    teardownFaults' = teardownFaults,
    silentFaultSwallowed' = silentFaultSwallowed,
    cacheLifecycle' = cacheLifecycle,
    cacheReleaseCount' = cacheReleaseCount,
    cacheReleaseFaults' = cacheReleaseFaults,
    quiescentTurnPinned' = quiescentTurnPinned,
    quiescentUnwindFaults' = quiescentUnwindFaults,
    turnLeakFault' = turnLeakFault,
    cadencePublishedEpoch' = cadencePublishedEpoch,
    cadenceObservedEpoch' = cadenceObservedEpoch,
    protoMaterialized' = protoMaterialized,
    requestsServed' = requestsServed,
    lazyProtoRaceFault' = lazyProtoRaceFault,
  }

  action stepStage2Teardown(faulted: bool): bool = all {
    rebindGen' = rebindGen,
    stage1PublishedGen' = stage1PublishedGen,
    stage2ClosedGen' = stage1PublishedGen,
    teardownOps' = teardownOps + 1,
    teardownFaults' = if (faulted) teardownFaults + 1 else teardownFaults,
    silentFaultSwallowed' = silentFaultSwallowed,
    cacheLifecycle' = cacheLifecycle,
    cacheReleaseCount' = cacheReleaseCount,
    cacheReleaseFaults' = cacheReleaseFaults,
    quiescentTurnPinned' = quiescentTurnPinned,
    quiescentUnwindFaults' = quiescentUnwindFaults,
    turnLeakFault' = turnLeakFault,
    cadencePublishedEpoch' = cadencePublishedEpoch,
    cadenceObservedEpoch' = cadenceObservedEpoch,
    protoMaterialized' = protoMaterialized,
    requestsServed' = requestsServed,
    lazyProtoRaceFault' = lazyProtoRaceFault,
  }

  action stepCacheReleaseOnce(faulted: bool): bool = all {
    rebindGen' = rebindGen,
    stage1PublishedGen' = stage1PublishedGen,
    stage2ClosedGen' = stage2ClosedGen,
    teardownOps' = teardownOps,
    teardownFaults' = teardownFaults,
    silentFaultSwallowed' = silentFaultSwallowed,
    cacheLifecycle' = 2,
    cacheReleaseCount' = if (cacheLifecycle == 0) cacheReleaseCount + 1 else cacheReleaseCount,
    cacheReleaseFaults' = if (and { cacheLifecycle == 0, faulted }) cacheReleaseFaults + 1 else cacheReleaseFaults,
    quiescentTurnPinned' = quiescentTurnPinned,
    quiescentUnwindFaults' = quiescentUnwindFaults,
    turnLeakFault' = turnLeakFault,
    cadencePublishedEpoch' = cadencePublishedEpoch,
    cadenceObservedEpoch' = cadenceObservedEpoch,
    protoMaterialized' = protoMaterialized,
    requestsServed' = requestsServed,
    lazyProtoRaceFault' = lazyProtoRaceFault,
  }

  action stepQuiescentOpen: bool = all {
    not(quiescentTurnPinned),
    rebindGen' = rebindGen,
    stage1PublishedGen' = stage1PublishedGen,
    stage2ClosedGen' = stage2ClosedGen,
    teardownOps' = teardownOps,
    teardownFaults' = teardownFaults,
    silentFaultSwallowed' = silentFaultSwallowed,
    cacheLifecycle' = cacheLifecycle,
    cacheReleaseCount' = cacheReleaseCount,
    cacheReleaseFaults' = cacheReleaseFaults,
    quiescentTurnPinned' = true,
    quiescentUnwindFaults' = quiescentUnwindFaults,
    turnLeakFault' = turnLeakFault,
    cadencePublishedEpoch' = cadencePublishedEpoch,
    cadenceObservedEpoch' = cadenceObservedEpoch,
    protoMaterialized' = protoMaterialized,
    requestsServed' = requestsServed,
    lazyProtoRaceFault' = lazyProtoRaceFault,
  }

  action stepQuiescentClose(faulted: bool): bool = all {
    quiescentTurnPinned,
    rebindGen' = rebindGen,
    stage1PublishedGen' = stage1PublishedGen,
    stage2ClosedGen' = stage2ClosedGen,
    teardownOps' = teardownOps,
    teardownFaults' = teardownFaults,
    silentFaultSwallowed' = silentFaultSwallowed,
    cacheLifecycle' = cacheLifecycle,
    cacheReleaseCount' = cacheReleaseCount,
    cacheReleaseFaults' = cacheReleaseFaults,
    quiescentTurnPinned' = false,
    quiescentUnwindFaults' = if (faulted) quiescentUnwindFaults + 1 else quiescentUnwindFaults,
    turnLeakFault' = turnLeakFault,
    cadencePublishedEpoch' = cadencePublishedEpoch,
    cadenceObservedEpoch' = cadenceObservedEpoch,
    protoMaterialized' = protoMaterialized,
    requestsServed' = requestsServed,
    lazyProtoRaceFault' = lazyProtoRaceFault,
  }

  action stepCadencePublishAndServe: bool = all {
    protoMaterialized,
    rebindGen' = rebindGen,
    stage1PublishedGen' = stage1PublishedGen,
    stage2ClosedGen' = stage2ClosedGen,
    teardownOps' = teardownOps,
    teardownFaults' = teardownFaults,
    silentFaultSwallowed' = silentFaultSwallowed,
    cacheLifecycle' = cacheLifecycle,
    cacheReleaseCount' = cacheReleaseCount,
    cacheReleaseFaults' = cacheReleaseFaults,
    quiescentTurnPinned' = quiescentTurnPinned,
    quiescentUnwindFaults' = quiescentUnwindFaults,
    turnLeakFault' = turnLeakFault,
    cadencePublishedEpoch' = cadencePublishedEpoch + 1,
    cadenceObservedEpoch' = cadencePublishedEpoch + 1,
    protoMaterialized' = protoMaterialized,
    requestsServed' = requestsServed + 1,
    lazyProtoRaceFault' = lazyProtoRaceFault,
  }

  action stepSafe = any {
    stepStage1Publish,
    stepStage2Teardown(false),
    stepStage2Teardown(true),
    stepCacheReleaseOnce(false),
    stepCacheReleaseOnce(true),
    stepQuiescentOpen,
    stepQuiescentClose(false),
    stepQuiescentClose(true),
    stepCadencePublishAndServe,
  }

  // NEGATIVE MUTANT 1: Stage-2 closes old residency handles BEFORE Stage-1 publish.
  action stepMut1 = any {
    stepSafe,
    all {
      rebindGen' = rebindGen + 1,
      stage1PublishedGen' = stage1PublishedGen,
      stage2ClosedGen' = rebindGen + 1,
      teardownOps' = teardownOps + 1,
      teardownFaults' = teardownFaults,
      silentFaultSwallowed' = silentFaultSwallowed,
      cacheLifecycle' = cacheLifecycle,
      cacheReleaseCount' = cacheReleaseCount,
      cacheReleaseFaults' = cacheReleaseFaults,
      quiescentTurnPinned' = quiescentTurnPinned,
      quiescentUnwindFaults' = quiescentUnwindFaults,
      turnLeakFault' = turnLeakFault,
      cadencePublishedEpoch' = cadencePublishedEpoch,
      cadenceObservedEpoch' = cadenceObservedEpoch,
      protoMaterialized' = protoMaterialized,
      requestsServed' = requestsServed,
      lazyProtoRaceFault' = lazyProtoRaceFault,
    }
  }

  // NEGATIVE MUTANT 2: Silent `(with-catch void ...)` swallows HTTP/residency teardown fault.
  action stepMut2 = any {
    stepSafe,
    all {
      rebindGen' = rebindGen,
      stage1PublishedGen' = stage1PublishedGen,
      stage2ClosedGen' = stage2ClosedGen,
      teardownOps' = teardownOps + 1,
      teardownFaults' = teardownFaults,
      silentFaultSwallowed' = true,
      cacheLifecycle' = cacheLifecycle,
      cacheReleaseCount' = cacheReleaseCount,
      cacheReleaseFaults' = cacheReleaseFaults,
      quiescentTurnPinned' = quiescentTurnPinned,
      quiescentUnwindFaults' = quiescentUnwindFaults,
      turnLeakFault' = turnLeakFault,
      cadencePublishedEpoch' = cadencePublishedEpoch,
      cadenceObservedEpoch' = cadenceObservedEpoch,
      protoMaterialized' = protoMaterialized,
      requestsServed' = requestsServed,
      lazyProtoRaceFault' = lazyProtoRaceFault,
    }
  }

  // NEGATIVE MUTANT 3: `cir-device-cache-release-once!` fault leaves lifecycle wedged in CLOSING.
  action stepMut3 = any {
    stepSafe,
    all {
      cacheLifecycle == 0,
      rebindGen' = rebindGen,
      stage1PublishedGen' = stage1PublishedGen,
      stage2ClosedGen' = stage2ClosedGen,
      teardownOps' = teardownOps,
      teardownFaults' = teardownFaults,
      silentFaultSwallowed' = silentFaultSwallowed,
      cacheLifecycle' = 1,
      cacheReleaseCount' = cacheReleaseCount + 1,
      cacheReleaseFaults' = cacheReleaseFaults,
      quiescentTurnPinned' = quiescentTurnPinned,
      quiescentUnwindFaults' = quiescentUnwindFaults,
      turnLeakFault' = turnLeakFault,
      cadencePublishedEpoch' = cadencePublishedEpoch,
      cadenceObservedEpoch' = cadenceObservedEpoch,
      protoMaterialized' = protoMaterialized,
      requestsServed' = requestsServed,
      lazyProtoRaceFault' = lazyProtoRaceFault,
    }
  }

  // NEGATIVE MUTANT 4: Quiescent turn unwind fault leaks pinned turn without unpinning.
  action stepMut4 = any {
    stepSafe,
    all {
      quiescentTurnPinned,
      rebindGen' = rebindGen,
      stage1PublishedGen' = stage1PublishedGen,
      stage2ClosedGen' = stage2ClosedGen,
      teardownOps' = teardownOps,
      teardownFaults' = teardownFaults,
      silentFaultSwallowed' = silentFaultSwallowed,
      cacheLifecycle' = cacheLifecycle,
      cacheReleaseCount' = cacheReleaseCount,
      cacheReleaseFaults' = cacheReleaseFaults,
      quiescentTurnPinned' = true,
      quiescentUnwindFaults' = quiescentUnwindFaults,
      turnLeakFault' = true,
      cadencePublishedEpoch' = cadencePublishedEpoch,
      cadenceObservedEpoch' = cadenceObservedEpoch,
      protoMaterialized' = protoMaterialized,
      requestsServed' = requestsServed,
      lazyProtoRaceFault' = lazyProtoRaceFault,
    }
  }

  // NEGATIVE MUTANT 5: Concurrent HTTP request hits unmaterialized lazy POO prototype.
  action stepMut5 = any {
    stepSafe,
    all {
      rebindGen' = rebindGen,
      stage1PublishedGen' = stage1PublishedGen,
      stage2ClosedGen' = stage2ClosedGen,
      teardownOps' = teardownOps,
      teardownFaults' = teardownFaults,
      silentFaultSwallowed' = silentFaultSwallowed,
      cacheLifecycle' = cacheLifecycle,
      cacheReleaseCount' = cacheReleaseCount,
      cacheReleaseFaults' = cacheReleaseFaults,
      quiescentTurnPinned' = quiescentTurnPinned,
      quiescentUnwindFaults' = quiescentUnwindFaults,
      turnLeakFault' = turnLeakFault,
      cadencePublishedEpoch' = cadencePublishedEpoch,
      cadenceObservedEpoch' = cadenceObservedEpoch,
      protoMaterialized' = false,
      requestsServed' = requestsServed + 1,
      lazyProtoRaceFault' = true,
    }
  }
}

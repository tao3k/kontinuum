// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Negative-Mutant Quint Model for Ensemble Transport, IDWR Mesh,
// and Cadence Orchestrator Fault Accounting, Atomic State Visibility, and
// Eager POO Materialization.

module residency_transport_mesh_and_cadence_fault_safety_negative_mutants {
  var hostFaultEvents: int
  var hostTeardownFaults: int
  var txFaultEvents: int
  var txFaults: int
  var rxFaultEvents: int
  var rxTeardownFaults: int
  var rpcFaultEvents: int
  var rpcIoFaults: int
  var spanFaultEvents: int
  var spanCleanupFaults: int
  var journalFaultEvents: int
  var journalCleanupFaults: int
  var cadenceFaultEvents: int
  var cadenceFaults: int
  var disconnectDelivered: int
  var disconnectWakeups: int
  var publishedStageEpoch: int
  var observedStageEpoch: int
  var publishedHeadroomEpoch: int
  var observedHeadroomEpoch: int
  var tornSnapshotReads: int
  var protosMaterialized: bool
  var factoriesMaterialized: int
  var publishedPooObjects: int
  var lazySlotRaces: int
  var teardownStepsAttempted: int
  var teardownStepsCompleted: int

  action init = all {
    hostFaultEvents' = 0,
    hostTeardownFaults' = 0,
    txFaultEvents' = 0,
    txFaults' = 0,
    rxFaultEvents' = 0,
    rxTeardownFaults' = 0,
    rpcFaultEvents' = 0,
    rpcIoFaults' = 0,
    spanFaultEvents' = 0,
    spanCleanupFaults' = 0,
    journalFaultEvents' = 0,
    journalCleanupFaults' = 0,
    cadenceFaultEvents' = 0,
    cadenceFaults' = 0,
    disconnectDelivered' = 0,
    disconnectWakeups' = 0,
    publishedStageEpoch' = 0,
    observedStageEpoch' = 0,
    publishedHeadroomEpoch' = 0,
    observedHeadroomEpoch' = 0,
    tornSnapshotReads' = 0,
    protosMaterialized' = true,
    factoriesMaterialized' = 0,
    publishedPooObjects' = 0,
    lazySlotRaces' = 0,
    teardownStepsAttempted' = 0,
    teardownStepsCompleted' = 0,
  }

  val InvSafety: bool = and {
    hostTeardownFaults == hostFaultEvents,
    txFaults == txFaultEvents,
    rxTeardownFaults == rxFaultEvents,
    rpcIoFaults == rpcFaultEvents,
    spanCleanupFaults == spanFaultEvents,
    journalCleanupFaults == journalFaultEvents,
    cadenceFaults == cadenceFaultEvents,
    disconnectWakeups == disconnectDelivered,
    observedStageEpoch <= publishedStageEpoch,
    observedHeadroomEpoch <= publishedHeadroomEpoch,
    tornSnapshotReads == 0,
    protosMaterialized,
    publishedPooObjects <= factoriesMaterialized,
    lazySlotRaces == 0,
    teardownStepsCompleted == teardownStepsAttempted,
  }

  action unchangedEpochsAndPoo = all {
    publishedStageEpoch' = publishedStageEpoch,
    observedStageEpoch' = observedStageEpoch,
    publishedHeadroomEpoch' = publishedHeadroomEpoch,
    observedHeadroomEpoch' = observedHeadroomEpoch,
    tornSnapshotReads' = tornSnapshotReads,
    protosMaterialized' = protosMaterialized,
    factoriesMaterialized' = factoriesMaterialized,
    publishedPooObjects' = publishedPooObjects,
    lazySlotRaces' = lazySlotRaces,
  }

  action unchangedNonHostFaults = all {
    txFaultEvents' = txFaultEvents,
    txFaults' = txFaults,
    rxFaultEvents' = rxFaultEvents,
    rxTeardownFaults' = rxTeardownFaults,
    rpcFaultEvents' = rpcFaultEvents,
    rpcIoFaults' = rpcIoFaults,
    spanFaultEvents' = spanFaultEvents,
    spanCleanupFaults' = spanCleanupFaults,
    journalFaultEvents' = journalFaultEvents,
    journalCleanupFaults' = journalCleanupFaults,
    cadenceFaultEvents' = cadenceFaultEvents,
    cadenceFaults' = cadenceFaults,
    disconnectDelivered' = disconnectDelivered,
    disconnectWakeups' = disconnectWakeups,
  }

  action unchangedAllFaults = all {
    hostFaultEvents' = hostFaultEvents,
    hostTeardownFaults' = hostTeardownFaults,
    txFaultEvents' = txFaultEvents,
    txFaults' = txFaults,
    rxFaultEvents' = rxFaultEvents,
    rxTeardownFaults' = rxTeardownFaults,
    rpcFaultEvents' = rpcFaultEvents,
    rpcIoFaults' = rpcIoFaults,
    spanFaultEvents' = spanFaultEvents,
    spanCleanupFaults' = spanCleanupFaults,
    journalFaultEvents' = journalFaultEvents,
    journalCleanupFaults' = journalCleanupFaults,
    cadenceFaultEvents' = cadenceFaultEvents,
    cadenceFaults' = cadenceFaults,
    disconnectDelivered' = disconnectDelivered,
    disconnectWakeups' = disconnectWakeups,
    teardownStepsAttempted' = teardownStepsAttempted,
    teardownStepsCompleted' = teardownStepsCompleted,
  }

  action stepHostTeardown(faulted: bool): bool = all {
    hostFaultEvents' = hostFaultEvents + (if (faulted) 1 else 0),
    hostTeardownFaults' = hostTeardownFaults + (if (faulted) 1 else 0),
    teardownStepsAttempted' = teardownStepsAttempted + 1,
    teardownStepsCompleted' = teardownStepsCompleted + 1,
    unchangedNonHostFaults,
    unchangedEpochsAndPoo,
  }

  action stepDeliverDisconnect(sendOk: bool): bool = all {
    hostFaultEvents' = hostFaultEvents,
    hostTeardownFaults' = hostTeardownFaults,
    txFaultEvents' = txFaultEvents + (if (sendOk) 0 else 1),
    txFaults' = txFaults + (if (sendOk) 0 else 1),
    disconnectDelivered' = disconnectDelivered + (if (sendOk) 1 else 0),
    disconnectWakeups' = disconnectWakeups + (if (sendOk) 1 else 0),
    rxFaultEvents' = rxFaultEvents,
    rxTeardownFaults' = rxTeardownFaults,
    rpcFaultEvents' = rpcFaultEvents,
    rpcIoFaults' = rpcIoFaults,
    spanFaultEvents' = spanFaultEvents,
    spanCleanupFaults' = spanCleanupFaults,
    journalFaultEvents' = journalFaultEvents,
    journalCleanupFaults' = journalCleanupFaults,
    cadenceFaultEvents' = cadenceFaultEvents,
    cadenceFaults' = cadenceFaults,
    teardownStepsAttempted' = teardownStepsAttempted,
    teardownStepsCompleted' = teardownStepsCompleted,
    unchangedEpochsAndPoo,
  }

  action stepRxTeardown(faulted: bool): bool = all {
    hostFaultEvents' = hostFaultEvents,
    hostTeardownFaults' = hostTeardownFaults,
    txFaultEvents' = txFaultEvents,
    txFaults' = txFaults,
    rxFaultEvents' = rxFaultEvents + (if (faulted) 1 else 0),
    rxTeardownFaults' = rxTeardownFaults + (if (faulted) 1 else 0),
    rpcFaultEvents' = rpcFaultEvents,
    rpcIoFaults' = rpcIoFaults,
    spanFaultEvents' = spanFaultEvents,
    spanCleanupFaults' = spanCleanupFaults,
    journalFaultEvents' = journalFaultEvents,
    journalCleanupFaults' = journalCleanupFaults,
    cadenceFaultEvents' = cadenceFaultEvents,
    cadenceFaults' = cadenceFaults,
    disconnectDelivered' = disconnectDelivered,
    disconnectWakeups' = disconnectWakeups,
    teardownStepsAttempted' = teardownStepsAttempted + 1,
    teardownStepsCompleted' = teardownStepsCompleted + 1,
    unchangedEpochsAndPoo,
  }

  action stepRpcAndSpanAndJournal(rpcF: bool, spanF: bool, jF: bool): bool = all {
    hostFaultEvents' = hostFaultEvents,
    hostTeardownFaults' = hostTeardownFaults,
    txFaultEvents' = txFaultEvents,
    txFaults' = txFaults,
    rxFaultEvents' = rxFaultEvents,
    rxTeardownFaults' = rxTeardownFaults,
    rpcFaultEvents' = rpcFaultEvents + (if (rpcF) 1 else 0),
    rpcIoFaults' = rpcIoFaults + (if (rpcF) 1 else 0),
    spanFaultEvents' = spanFaultEvents + (if (spanF) 1 else 0),
    spanCleanupFaults' = spanCleanupFaults + (if (spanF) 1 else 0),
    journalFaultEvents' = journalFaultEvents + (if (jF) 1 else 0),
    journalCleanupFaults' = journalCleanupFaults + (if (jF) 1 else 0),
    cadenceFaultEvents' = cadenceFaultEvents,
    cadenceFaults' = cadenceFaults,
    disconnectDelivered' = disconnectDelivered,
    disconnectWakeups' = disconnectWakeups,
    teardownStepsAttempted' = teardownStepsAttempted + 1,
    teardownStepsCompleted' = teardownStepsCompleted + 1,
    unchangedEpochsAndPoo,
  }

  action stepCadenceFaulted(faulted: bool): bool = all {
    hostFaultEvents' = hostFaultEvents,
    hostTeardownFaults' = hostTeardownFaults,
    txFaultEvents' = txFaultEvents,
    txFaults' = txFaults,
    rxFaultEvents' = rxFaultEvents,
    rxTeardownFaults' = rxTeardownFaults,
    rpcFaultEvents' = rpcFaultEvents,
    rpcIoFaults' = rpcIoFaults,
    spanFaultEvents' = spanFaultEvents,
    spanCleanupFaults' = spanCleanupFaults,
    journalFaultEvents' = journalFaultEvents,
    journalCleanupFaults' = journalCleanupFaults,
    cadenceFaultEvents' = cadenceFaultEvents + (if (faulted) 1 else 0),
    cadenceFaults' = cadenceFaults + (if (faulted) 1 else 0),
    disconnectDelivered' = disconnectDelivered,
    disconnectWakeups' = disconnectWakeups,
    teardownStepsAttempted' = teardownStepsAttempted + 1,
    teardownStepsCompleted' = teardownStepsCompleted + 1,
    unchangedEpochsAndPoo,
  }

  action stepPublishAndObserveCadence = all {
    unchangedAllFaults,
    publishedStageEpoch' = publishedStageEpoch + 1,
    observedStageEpoch' = publishedStageEpoch + 1,
    publishedHeadroomEpoch' = publishedHeadroomEpoch + 1,
    observedHeadroomEpoch' = publishedHeadroomEpoch + 1,
    tornSnapshotReads' = tornSnapshotReads,
    protosMaterialized' = protosMaterialized,
    factoriesMaterialized' = factoriesMaterialized,
    publishedPooObjects' = publishedPooObjects,
    lazySlotRaces' = lazySlotRaces,
  }

  action stepConstructForcedPoo = all {
    protosMaterialized,
    unchangedAllFaults,
    publishedStageEpoch' = publishedStageEpoch,
    observedStageEpoch' = observedStageEpoch,
    publishedHeadroomEpoch' = publishedHeadroomEpoch,
    observedHeadroomEpoch' = observedHeadroomEpoch,
    tornSnapshotReads' = tornSnapshotReads,
    protosMaterialized' = protosMaterialized,
    factoriesMaterialized' = factoriesMaterialized + 1,
    publishedPooObjects' = publishedPooObjects + 1,
    lazySlotRaces' = lazySlotRaces,
  }

  action step = any {
    stepHostTeardown(true),
    stepHostTeardown(false),
    stepDeliverDisconnect(true),
    stepDeliverDisconnect(false),
    stepRxTeardown(true),
    stepRxTeardown(false),
    stepRpcAndSpanAndJournal(true, false, false),
    stepRpcAndSpanAndJournal(false, true, true),
    stepCadenceFaulted(true),
    stepCadenceFaulted(false),
    stepPublishAndObserveCadence,
    stepConstructForcedPoo,
  }

  // Mutant 1: Silent `(with-catch void ...)` swallows host teardown fault.
  action stepMut1 = any {
    step,
    all {
      hostFaultEvents' = hostFaultEvents + 1,
      hostTeardownFaults' = hostTeardownFaults,
      teardownStepsAttempted' = teardownStepsAttempted + 1,
      teardownStepsCompleted' = teardownStepsCompleted + 1,
      unchangedNonHostFaults,
      unchangedEpochsAndPoo,
    }
  }

  // Mutant 2: Phantom `disconnect-wakeups` increment on failed `thread-send-fast!`.
  action stepMut2 = any {
    step,
    all {
      hostFaultEvents' = hostFaultEvents,
      hostTeardownFaults' = hostTeardownFaults,
      txFaultEvents' = txFaultEvents + 1,
      txFaults' = txFaults + 1,
      disconnectDelivered' = disconnectDelivered,
      disconnectWakeups' = disconnectWakeups + 1,
      rxFaultEvents' = rxFaultEvents,
      rxTeardownFaults' = rxTeardownFaults,
      rpcFaultEvents' = rpcFaultEvents,
      rpcIoFaults' = rpcIoFaults,
      spanFaultEvents' = spanFaultEvents,
      spanCleanupFaults' = spanCleanupFaults,
      journalFaultEvents' = journalFaultEvents,
      journalCleanupFaults' = journalCleanupFaults,
      cadenceFaultEvents' = cadenceFaultEvents,
      cadenceFaults' = cadenceFaults,
      teardownStepsAttempted' = teardownStepsAttempted,
      teardownStepsCompleted' = teardownStepsCompleted,
      unchangedEpochsAndPoo,
    }
  }

  // Mutant 3: Factory publishes POO instance without `(force-object ...)` -> SMP lazy race.
  action stepMut3 = any {
    step,
    all {
      unchangedAllFaults,
      publishedStageEpoch' = publishedStageEpoch,
      observedStageEpoch' = observedStageEpoch,
      publishedHeadroomEpoch' = publishedHeadroomEpoch,
      observedHeadroomEpoch' = observedHeadroomEpoch,
      tornSnapshotReads' = tornSnapshotReads,
      protosMaterialized' = protosMaterialized,
      factoriesMaterialized' = factoriesMaterialized,
      publishedPooObjects' = publishedPooObjects + 1,
      lazySlotRaces' = lazySlotRaces + 1,
    }
  }

  // Mutant 4: Non-atomic raw `box` update in cadence-orchestrator causes torn snapshot read.
  action stepMut4 = any {
    step,
    all {
      unchangedAllFaults,
      publishedStageEpoch' = publishedStageEpoch + 1,
      observedStageEpoch' = observedStageEpoch,
      publishedHeadroomEpoch' = publishedHeadroomEpoch,
      observedHeadroomEpoch' = observedHeadroomEpoch,
      tornSnapshotReads' = tornSnapshotReads + 1,
      protosMaterialized' = protosMaterialized,
      factoriesMaterialized' = factoriesMaterialized,
      publishedPooObjects' = publishedPooObjects,
      lazySlotRaces' = lazySlotRaces,
    }
  }

  // Mutant 5: Earlier teardown fault aborts remaining cleanup steps instead of isolating fault.
  action stepMut5 = any {
    step,
    all {
      hostFaultEvents' = hostFaultEvents,
      hostTeardownFaults' = hostTeardownFaults,
      txFaultEvents' = txFaultEvents,
      txFaults' = txFaults,
      rxFaultEvents' = rxFaultEvents,
      rxTeardownFaults' = rxTeardownFaults,
      rpcFaultEvents' = rpcFaultEvents,
      rpcIoFaults' = rpcIoFaults,
      spanFaultEvents' = spanFaultEvents,
      spanCleanupFaults' = spanCleanupFaults,
      journalFaultEvents' = journalFaultEvents,
      journalCleanupFaults' = journalCleanupFaults,
      cadenceFaultEvents' = cadenceFaultEvents + 1,
      cadenceFaults' = cadenceFaults + 1,
      disconnectDelivered' = disconnectDelivered,
      disconnectWakeups' = disconnectWakeups,
      teardownStepsAttempted' = teardownStepsAttempted + 1,
      teardownStepsCompleted' = teardownStepsCompleted,
      unchangedEpochsAndPoo,
    }
  }
}

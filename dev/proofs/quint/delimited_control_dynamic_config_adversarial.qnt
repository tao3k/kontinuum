// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/DelimitedControlDynamicConfigSpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Delimited Control Dynamic Config.

module delimited_control_dynamic_config_adversarial {
  import delimited_control_dynamic_config_spec.* from "./delimited_control_dynamic_config_spec"

  action faultUncommittedPublishedGen: bool = all {
    publishedSnap' = { ...publishedSnap, gen: 99 },
    previousSnap' = previousSnap, unauthorizedRejects' = unauthorizedRejects, committedHistory' = committedHistory, readerObsSnap' = readerObsSnap, readerActive' = readerActive, readerResolvedModel' = readerResolvedModel,
    mutexOwner' = mutexOwner, actorPhase' = actorPhase, inFlight' = inFlight, maxInFlight' = maxInFlight, serializedCount' = serializedCount, disconnectAborts' = disconnectAborts,
    tokensSaved' = tokensSaved, expectedDisconnects' = expectedDisconnects, expectedTokensSaved' = expectedTokensSaved, hibernated' = hibernated, gatewayRunning' = gatewayRunning,
  }

  action faultTornReaderResolvedModel: bool = all {
    readerResolvedModel' = readerResolvedModel.set(1, 99),
    publishedSnap' = publishedSnap, previousSnap' = previousSnap, unauthorizedRejects' = unauthorizedRejects, committedHistory' = committedHistory, readerObsSnap' = readerObsSnap, readerActive' = readerActive,
    mutexOwner' = mutexOwner, actorPhase' = actorPhase, inFlight' = inFlight, maxInFlight' = maxInFlight, serializedCount' = serializedCount, disconnectAborts' = disconnectAborts,
    tokensSaved' = tokensSaved, expectedDisconnects' = expectedDisconnects, expectedTokensSaved' = expectedTokensSaved, hibernated' = hibernated, gatewayRunning' = gatewayRunning,
  }

  action faultAdmissionMutexDoubleEntry: bool = all {
    (mutexOwner == 1),
    inFlight' = 2,
    maxInFlight' = 2,
    publishedSnap' = publishedSnap, previousSnap' = previousSnap, unauthorizedRejects' = unauthorizedRejects, committedHistory' = committedHistory, readerObsSnap' = readerObsSnap, readerActive' = readerActive,
    readerResolvedModel' = readerResolvedModel, mutexOwner' = mutexOwner, actorPhase' = actorPhase, serializedCount' = serializedCount, disconnectAborts' = disconnectAborts, tokensSaved' = tokensSaved,
    expectedDisconnects' = expectedDisconnects, expectedTokensSaved' = expectedTokensSaved, hibernated' = hibernated, gatewayRunning' = gatewayRunning,
  }

  action faultAdmissionEscapeLockLeak: bool = all {
    (mutexOwner == 1),
    inFlight' = 0,
    publishedSnap' = publishedSnap, previousSnap' = previousSnap, unauthorizedRejects' = unauthorizedRejects, committedHistory' = committedHistory, readerObsSnap' = readerObsSnap, readerActive' = readerActive,
    readerResolvedModel' = readerResolvedModel, mutexOwner' = mutexOwner, actorPhase' = actorPhase, maxInFlight' = maxInFlight, serializedCount' = serializedCount, disconnectAborts' = disconnectAborts,
    tokensSaved' = tokensSaved, expectedDisconnects' = expectedDisconnects, expectedTokensSaved' = expectedTokensSaved, hibernated' = hibernated, gatewayRunning' = gatewayRunning,
  }

  action faultLostDisconnectTelemetry: bool = all {
    expectedTokensSaved' = (expectedTokensSaved + 8),
    publishedSnap' = publishedSnap, previousSnap' = previousSnap, unauthorizedRejects' = unauthorizedRejects, committedHistory' = committedHistory, readerObsSnap' = readerObsSnap, readerActive' = readerActive,
    readerResolvedModel' = readerResolvedModel, mutexOwner' = mutexOwner, actorPhase' = actorPhase, inFlight' = inFlight, maxInFlight' = maxInFlight, serializedCount' = serializedCount,
    disconnectAborts' = disconnectAborts, tokensSaved' = tokensSaved, expectedDisconnects' = expectedDisconnects, hibernated' = hibernated, gatewayRunning' = gatewayRunning,
  }

  run delimitedControlFullLifecycleTest =
    init
      .then(readerAcquireSnapshot(1, 99))
      .then(adminCommitCatalogReload(3, Set(2, 3), 512))
      .then(readerAcquireSnapshot(2, 1))
      .then(adminUnauthorizedAttempt)
      .then(adminRollbackCatalog)
      .then(readerCompleteRequest(1))
      .then(readerCompleteRequest(2))
      .then(admissionEnter(1))
      .then(admissionStreamBegin(1))
      .then(admissionExitOrEscapeUnwind(1))
      .then(admissionEnter(2))
      .then(admissionStreamBegin(2))
      .then(admissionDisconnectAbort(2, 16))
      .expect(and {
    safetyInv,
    (publishedSnap.gen == 3),
    (mutexOwner == 0),
    (inFlight == 0),
    (maxInFlight == 1),
    (disconnectAborts == 1),
    (tokensSaved == 16)
  })

  run faultUncommittedPublishedGenRefutedTest =
    init
      .then(faultUncommittedPublishedGen)
      .expect(not(safetyInv))

  run faultTornReaderResolvedModelRefutedTest =
    init
      .then(readerAcquireSnapshot(1, 1))
      .then(faultTornReaderResolvedModel)
      .expect(not(safetyInv))

  run faultAdmissionMutexDoubleEntryRefutedTest =
    init
      .then(admissionEnter(1))
      .then(faultAdmissionMutexDoubleEntry)
      .expect(not(safetyInv))

  run faultAdmissionEscapeLockLeakRefutedTest =
    init
      .then(admissionEnter(1))
      .then(faultAdmissionEscapeLockLeak)
      .expect(not(safetyInv))

  run faultLostDisconnectTelemetryRefutedTest =
    init
      .then(faultLostDisconnectTelemetry)
      .expect(not(safetyInv))
}

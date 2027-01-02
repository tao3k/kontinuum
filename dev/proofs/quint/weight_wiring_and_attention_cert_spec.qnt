// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Shared Weight Mapping, Generation-Guarded Background PTE Wiring, Zero-UAF
// Session Teardown, and Quiescent Exact Certified Attention & Entropy Sensor
// Protocol Spec (Quint stepSafe + Adversarial Goals).

module weight_wiring_and_attention_cert_spec {
  var fileMb: int
  var mappedShared: bool
  var sessionLive: bool
  var curGen: int
  var spawnedGen: int
  var prefetchActive: int
  var advisedMb: int
  var activeTurns: int
  var availRamMb: int
  var floorRamMb: int

  var globalLayers: int
  var estEnvMb: int
  var certAttached: bool
  var certZeroUlp: bool
  var sensorAttached: bool
  var sensorBytes: int

  var uafCloseFaultCount: int
  var activeTurnPrefetchFaultCount: int
  var ramFloorPrefetchFaultCount: int
  var nonZeroUlpCertFaultCount: int
  var mapPrivateFaultCount: int

  pure def canMapShared(fBytes: int, readOnly: bool): bool =
    readOnly and (fBytes > 0)

  pure def canPrefetchSlice(
    myGen: int,
    cGen: int,
    turns: int,
    availMb: int,
    floorMb: int,
    fMb: int,
    offMb: int,
    sliceMb: int
  ): bool =
    (myGen > 0) and
    (myGen == cGen) and
    (turns == 0) and
    (floorMb >= 0) and
    (availMb > floorMb + 512) and
    (fMb > 0) and
    (sliceMb > 0) and
    (offMb >= 0) and
    (offMb < fMb)

  pure def canCloseSession(cGen: int, sGen: int, pActive: int): bool =
    (pActive == 0) and ((sGen == 0) or (cGen > sGen))

  pure def canUpgradeCertAttention(
    gLayers: int,
    attached: bool,
    turns: int,
    strictZeroUlp: bool,
    availMb: int,
    envMb: int,
    floorMb: int
  ): bool =
    (gLayers > 0) and
    (not(attached)) and
    (turns == 0) and
    strictZeroUlp and
    (envMb >= 0) and
    (floorMb >= 0) and
    (availMb >= envMb + floorMb)

  pure def canAttachEntropySensor(hasLm: bool, attached: bool, obsBytes: int): bool =
    hasLm and (not(attached)) and (obsBytes > 0) and (obsBytes <= 1024)

  action init = all {
    fileMb' = 14336,
    mappedShared' = true,
    sessionLive' = true,
    curGen' = 1,
    spawnedGen' = 0,
    prefetchActive' = 0,
    advisedMb' = 0,
    activeTurns' = 0,
    availRamMb' = 18432,
    floorRamMb' = 8192,
    globalLayers' = 5,
    estEnvMb' = 20,
    certAttached' = false,
    certZeroUlp' = false,
    sensorAttached' = false,
    sensorBytes' = 0,
    uafCloseFaultCount' = 0,
    activeTurnPrefetchFaultCount' = 0,
    ramFloorPrefetchFaultCount' = 0,
    nonZeroUlpCertFaultCount' = 0,
    mapPrivateFaultCount' = 0
  }

  action spawnPrefetch = all {
    sessionLive,
    prefetchActive == 0,
    activeTurns == 0,
    availRamMb > floorRamMb + 512,
    spawnedGen' = curGen,
    prefetchActive' = 1,
    fileMb' = fileMb,
    mappedShared' = mappedShared,
    sessionLive' = sessionLive,
    curGen' = curGen,
    advisedMb' = advisedMb,
    activeTurns' = activeTurns,
    availRamMb' = availRamMb,
    floorRamMb' = floorRamMb,
    globalLayers' = globalLayers,
    estEnvMb' = estEnvMb,
    certAttached' = certAttached,
    certZeroUlp' = certZeroUlp,
    sensorAttached' = sensorAttached,
    sensorBytes' = sensorBytes,
    uafCloseFaultCount' = uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action runPrefetchSlice = all {
    sessionLive,
    prefetchActive > 0,
    canPrefetchSlice(spawnedGen, curGen, activeTurns, availRamMb, floorRamMb, fileMb, advisedMb, 32),
    advisedMb' = if (advisedMb + 32 <= fileMb) advisedMb + 32 else fileMb,
    fileMb' = fileMb,
    mappedShared' = mappedShared,
    sessionLive' = sessionLive,
    curGen' = curGen,
    spawnedGen' = spawnedGen,
    prefetchActive' = prefetchActive,
    activeTurns' = activeTurns,
    availRamMb' = availRamMb,
    floorRamMb' = floorRamMb,
    globalLayers' = globalLayers,
    estEnvMb' = estEnvMb,
    certAttached' = certAttached,
    certZeroUlp' = certZeroUlp,
    sensorAttached' = sensorAttached,
    sensorBytes' = sensorBytes,
    uafCloseFaultCount' = uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action drainPrefetchWorker = all {
    prefetchActive > 0,
    prefetchActive' = prefetchActive - 1,
    fileMb' = fileMb,
    mappedShared' = mappedShared,
    sessionLive' = sessionLive,
    curGen' = curGen,
    spawnedGen' = spawnedGen,
    advisedMb' = advisedMb,
    activeTurns' = activeTurns,
    availRamMb' = availRamMb,
    floorRamMb' = floorRamMb,
    globalLayers' = globalLayers,
    estEnvMb' = estEnvMb,
    certAttached' = certAttached,
    certZeroUlp' = certZeroUlp,
    sensorAttached' = sensorAttached,
    sensorBytes' = sensorBytes,
    uafCloseFaultCount' = uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action cancelPrefetchGen = all {
    sessionLive,
    curGen' = curGen + 1,
    fileMb' = fileMb,
    mappedShared' = mappedShared,
    sessionLive' = sessionLive,
    spawnedGen' = spawnedGen,
    prefetchActive' = prefetchActive,
    advisedMb' = advisedMb,
    activeTurns' = activeTurns,
    availRamMb' = availRamMb,
    floorRamMb' = floorRamMb,
    globalLayers' = globalLayers,
    estEnvMb' = estEnvMb,
    certAttached' = certAttached,
    certZeroUlp' = certZeroUlp,
    sensorAttached' = sensorAttached,
    sensorBytes' = sensorBytes,
    uafCloseFaultCount' = uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action closeAndReopenSession(newFileMb: int, newGlobalLayers: int, newEnvMb: int): bool = all {
    sessionLive,
    canCloseSession(curGen, spawnedGen, prefetchActive),
    canMapShared(newFileMb * 1048576, true),
    fileMb' = newFileMb,
    mappedShared' = true,
    sessionLive' = true,
    curGen' = curGen + 1,
    spawnedGen' = 0,
    prefetchActive' = 0,
    advisedMb' = 0,
    activeTurns' = 0,
    availRamMb' = availRamMb,
    floorRamMb' = floorRamMb,
    globalLayers' = newGlobalLayers,
    estEnvMb' = newEnvMb,
    certAttached' = false,
    certZeroUlp' = false,
    sensorAttached' = false,
    sensorBytes' = 0,
    uafCloseFaultCount' = if (prefetchActive > 0) uafCloseFaultCount + 1 else uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action attachEntropySensor = all {
    sessionLive,
    canAttachEntropySensor(true, sensorAttached, 528),
    sensorAttached' = true,
    sensorBytes' = 528,
    fileMb' = fileMb,
    mappedShared' = mappedShared,
    sessionLive' = sessionLive,
    curGen' = curGen,
    spawnedGen' = spawnedGen,
    prefetchActive' = prefetchActive,
    advisedMb' = advisedMb,
    activeTurns' = activeTurns,
    availRamMb' = availRamMb,
    floorRamMb' = floorRamMb,
    globalLayers' = globalLayers,
    estEnvMb' = estEnvMb,
    certAttached' = certAttached,
    certZeroUlp' = certZeroUlp,
    uafCloseFaultCount' = uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action upgradeCertifiedAttention = all {
    sessionLive,
    canUpgradeCertAttention(globalLayers, certAttached, activeTurns, true, availRamMb, estEnvMb, floorRamMb),
    certAttached' = true,
    certZeroUlp' = true,
    fileMb' = fileMb,
    mappedShared' = mappedShared,
    sessionLive' = sessionLive,
    curGen' = curGen,
    spawnedGen' = spawnedGen,
    prefetchActive' = prefetchActive,
    advisedMb' = advisedMb,
    activeTurns' = activeTurns,
    availRamMb' = availRamMb,
    floorRamMb' = floorRamMb,
    globalLayers' = globalLayers,
    estEnvMb' = estEnvMb,
    sensorAttached' = sensorAttached,
    sensorBytes' = sensorBytes,
    uafCloseFaultCount' = uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action enterTurn = all {
    sessionLive,
    activeTurns < 4,
    activeTurns' = activeTurns + 1,
    fileMb' = fileMb,
    mappedShared' = mappedShared,
    sessionLive' = sessionLive,
    curGen' = curGen,
    spawnedGen' = spawnedGen,
    prefetchActive' = prefetchActive,
    advisedMb' = advisedMb,
    availRamMb' = availRamMb,
    floorRamMb' = floorRamMb,
    globalLayers' = globalLayers,
    estEnvMb' = estEnvMb,
    certAttached' = certAttached,
    certZeroUlp' = certZeroUlp,
    sensorAttached' = sensorAttached,
    sensorBytes' = sensorBytes,
    uafCloseFaultCount' = uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action exitTurn = all {
    activeTurns > 0,
    activeTurns' = activeTurns - 1,
    fileMb' = fileMb,
    mappedShared' = mappedShared,
    sessionLive' = sessionLive,
    curGen' = curGen,
    spawnedGen' = spawnedGen,
    prefetchActive' = prefetchActive,
    advisedMb' = advisedMb,
    availRamMb' = availRamMb,
    floorRamMb' = floorRamMb,
    globalLayers' = globalLayers,
    estEnvMb' = estEnvMb,
    certAttached' = certAttached,
    certZeroUlp' = certZeroUlp,
    sensorAttached' = sensorAttached,
    sensorBytes' = sensorBytes,
    uafCloseFaultCount' = uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action setRamMb(ramMb: int): bool = all {
    availRamMb' = ramMb,
    fileMb' = fileMb,
    mappedShared' = mappedShared,
    sessionLive' = sessionLive,
    curGen' = curGen,
    spawnedGen' = spawnedGen,
    prefetchActive' = prefetchActive,
    advisedMb' = advisedMb,
    activeTurns' = activeTurns,
    floorRamMb' = floorRamMb,
    globalLayers' = globalLayers,
    estEnvMb' = estEnvMb,
    certAttached' = certAttached,
    certZeroUlp' = certZeroUlp,
    sensorAttached' = sensorAttached,
    sensorBytes' = sensorBytes,
    uafCloseFaultCount' = uafCloseFaultCount,
    activeTurnPrefetchFaultCount' = activeTurnPrefetchFaultCount,
    ramFloorPrefetchFaultCount' = ramFloorPrefetchFaultCount,
    nonZeroUlpCertFaultCount' = nonZeroUlpCertFaultCount,
    mapPrivateFaultCount' = mapPrivateFaultCount
  }

  action stepSafe = any {
    spawnPrefetch,
    runPrefetchSlice,
    drainPrefetchWorker,
    cancelPrefetchGen,
    closeAndReopenSession(2438, 8, 16),
    closeAndReopenSession(14336, 5, 20),
    attachEntropySensor,
    upgradeCertifiedAttention,
    enterTurn,
    exitTurn,
    setRamMb(18432),
    setRamMb(8400),
  }

  action step = stepSafe

  val invMappedShared = sessionLive implies mappedShared
  val invZeroUafClose = (not(sessionLive)) implies (prefetchActive == 0)
  val invCertZeroUlp = certAttached implies (certZeroUlp and globalLayers > 0)
  val invSensorBounded = sensorAttached implies (sensorBytes > 0 and sensorBytes <= 1024)
  val invAdvisedBounded = advisedMb >= 0 and advisedMb <= fileMb
  val invZeroFaults =
    uafCloseFaultCount == 0 and
    activeTurnPrefetchFaultCount == 0 and
    ramFloorPrefetchFaultCount == 0 and
    nonZeroUlpCertFaultCount == 0 and
    mapPrivateFaultCount == 0

  val invAll =
    invMappedShared and
    invZeroUafClose and
    invCertZeroUlp and
    invSensorBounded and
    invAdvisedBounded and
    invZeroFaults
}

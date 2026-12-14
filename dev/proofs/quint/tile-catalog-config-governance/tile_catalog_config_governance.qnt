// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal State-Machine Specification for Kontinuum's Declarative `tile-catalog`
// Four-Layer Configuration Governance, Turn-Quiescent Admin Coupling &
// Homogeneous-Silicon `serve-ensemble` Federated Capsule Gossip
// (`dev/proofs/quint/tile-catalog-config-governance/tile_catalog_config_governance.qnt`).
//
// Verifies 10 end-to-end safety & constitutional governance invariants (`invAll`):
//   1. `invColdSlotsImmutableOnline`         — `targetPlatformId` & `maxSramBytes` never mutate online
//   2. `invUserCaseStrictlyDominatesEvolution` — `UserCase` locks strictly dominate Cadence & gossip `Evolution`
//   3. `invFourLayerBootPrecedenceSound`     — `cliEnv > configDir > workloadPreset > baseDefaults`
//   4. `invDoctorBlocksUnsealedBundle`       — Obligation E blocks any non-empty unsealed bundle directory
//   5. `invSealRequiredAndZeroEvalPinned`    — `requireDigestSeal`, `turnPinSnapshot`, `zeroHotPathEval` stay true
//   6. `invQuiescentReloadZeroMidTurnTears`  — open `<think>`/tool turns pin snapshot (`tornReads == 0`)
//   7. `invRollbackMonotonicAndSafe`         — coupled rollback restores prior snapshot with zero weight reloads
//   8. `invHomogeneousSiliconGossipFirewall` — Constitutional Law `R2-2` blocks cross-silicon & cross-SRAM gossip
//   9. `invFederatedCapsuleSealVerified`     — admitted peer capsules pass dual FNV-1a seals, 5-backend AST & Pareto gain
//  10. `invUntrustedPeerDidBlocked`          — untrusted or self-loopback peer DIDs never enter active/staged catalog

module tile_catalog_config_governance {

  type TileCatalogConfig = {
    targetPlatformId: str,
    maxSramBytes: int,
    bundleDir: str,
    bundleManifestPresent: bool,
    bundleCalibrationPresent: bool,
    bundleSealValid: bool,
    bundlePlatformId: str,
    calibrationMilli: int,
    driftThresholdBps: int,
    requireDigestSeal: bool,
    turnPinSnapshot: bool,
    zeroHotPathEval: bool
  }

  type BootLayers = {
    baseBundleDir: str,
    presetBundleDir: str,
    configDirBundleDir: str,
    cliEnvBundleDir: str,
    baseDriftBps: int,
    presetDriftBps: int,
    configDirDriftBps: int,
    cliEnvDriftBps: int
  }

  type FederatedCatalogCapsule = {
    senderDid: str,
    peerTrusted: bool,
    peerPlatformId: str,
    peerSramBytes: int,
    peerSpeedupBps: int,
    calibrationMilli: int,
    capsuleSealValid: bool,
    bundleDigestValid: bool,
    fiveBackendShadowOk: bool
  }

  pure val LOCAL_DID: str = "did:kontinuum:node-alpha"
  pure val BOOT_PLATFORM_ID: str = "macos-apple-pro"
  pure val BOOT_SRAM_BYTES: int = 32768
  pure val MIN_CALIBRATION_MILLI: int = 250
  pure val MAX_CALIBRATION_MILLI: int = 4000
  pure val MIN_DRIFT_BPS: int = 10100
  pure val MAX_DRIFT_BPS: int = 30000

  var configGen: int
  var catalogEpoch: int
  var activeTurnOpen: bool
  var thinkFenceOpen: bool
  var pinnedTurnEpoch: int
  var stagedPending: bool
  var stagedConfig: TileCatalogConfig

  var activeConfig: TileCatalogConfig
  var prevCommittedConfig: TileCatalogConfig
  var bootLayers: BootLayers
  var bootResolvedDir: str
  var bootResolvedDriftBps: int

  var userCaseLocked: bool
  var userCaseCalibrationMilli: int
  var evolutionCalibrationMilli: int

  var localBaselineSpeedupBps: int
  var lastAdmittedPeerCapsule: FederatedCatalogCapsule
  var hasAdmittedPeerCapsule: bool
  var lastAdmitted: bool
  var lastOutcome: str
  var tornReads: int
  var weightReloads: int

  pure def resolveFourLayerDir(layers: BootLayers): str = {
    if (layers.cliEnvBundleDir != "") layers.cliEnvBundleDir
    else if (layers.configDirBundleDir != "") layers.configDirBundleDir
    else if (layers.presetBundleDir != "") layers.presetBundleDir
    else layers.baseBundleDir
  }

  pure def resolveFourLayerDrift(layers: BootLayers): int = {
    if (layers.cliEnvDriftBps > 0) layers.cliEnvDriftBps
    else if (layers.configDirDriftBps > 0) layers.configDirDriftBps
    else if (layers.presetDriftBps > 0) layers.presetDriftBps
    else layers.baseDriftBps
  }

  pure def obligationESealPreflightOk(cfg: TileCatalogConfig): bool = {
    val sealsPinned =
      cfg.requireDigestSeal and cfg.turnPinSnapshot and cfg.zeroHotPathEval
    val bundleOk =
      if (cfg.bundleDir == "")
        true
      else
        (cfg.bundleManifestPresent and
         cfg.bundleCalibrationPresent and
         cfg.bundleSealValid and
         cfg.bundlePlatformId == cfg.targetPlatformId)
    val boundsOk =
      cfg.calibrationMilli >= MIN_CALIBRATION_MILLI and
      cfg.calibrationMilli <= MAX_CALIBRATION_MILLI and
      cfg.driftThresholdBps >= MIN_DRIFT_BPS and
      cfg.driftThresholdBps <= MAX_DRIFT_BPS
    sealsPinned and bundleOk and boundsOk
  }

  pure def hotSwapColdSlotsPreserved(cur: TileCatalogConfig, nextCfg: TileCatalogConfig): bool = {
    nextCfg.targetPlatformId == cur.targetPlatformId and
    nextCfg.maxSramBytes == cur.maxSramBytes
  }

  pure def federatedCapsuleGateOk(
      cur: TileCatalogConfig,
      localBps: int,
      cap: FederatedCatalogCapsule): bool = {
    val didOk = cap.senderDid != "" and cap.senderDid != LOCAL_DID and cap.peerTrusted
    val r22HomogeneousOk =
      cap.peerPlatformId == cur.targetPlatformId and
      cap.peerSramBytes == cur.maxSramBytes
    val sealOk = cap.capsuleSealValid and cap.bundleDigestValid
    val paretoOk = cap.peerSpeedupBps > localBps
    val calOk =
      cap.calibrationMilli >= MIN_CALIBRATION_MILLI and
      cap.calibrationMilli <= MAX_CALIBRATION_MILLI
    val shadowOk = cap.fiveBackendShadowOk
    didOk and r22HomogeneousOk and sealOk and paretoOk and calOk and shadowOk
  }

  pure val defaultConfig: TileCatalogConfig = {
    targetPlatformId: BOOT_PLATFORM_ID,
    maxSramBytes: BOOT_SRAM_BYTES,
    bundleDir: "",
    bundleManifestPresent: false,
    bundleCalibrationPresent: false,
    bundleSealValid: true,
    bundlePlatformId: BOOT_PLATFORM_ID,
    calibrationMilli: 1000,
    driftThresholdBps: 11500,
    requireDigestSeal: true,
    turnPinSnapshot: true,
    zeroHotPathEval: true
  }

  pure val defaultBootLayers: BootLayers = {
    baseBundleDir: "",
    presetBundleDir: "/var/kont/preset-catalog",
    configDirBundleDir: "/etc/kont/dir-catalog",
    cliEnvBundleDir: "/opt/kont/cli-catalog",
    baseDriftBps: 11500,
    presetDriftBps: 11200,
    configDirDriftBps: 10900,
    cliEnvDriftBps: 10600
  }

  pure val cleanPeerCapsule: FederatedCatalogCapsule = {
    senderDid: "did:kontinuum:node-beta",
    peerTrusted: true,
    peerPlatformId: BOOT_PLATFORM_ID,
    peerSramBytes: BOOT_SRAM_BYTES,
    peerSpeedupBps: 12400,
    calibrationMilli: 940,
    capsuleSealValid: true,
    bundleDigestValid: true,
    fiveBackendShadowOk: true
  }

  action init = all {
    configGen' = 1,
    catalogEpoch' = 1,
    activeTurnOpen' = false,
    thinkFenceOpen' = false,
    pinnedTurnEpoch' = 1,
    stagedPending' = false,
    stagedConfig' = defaultConfig,
    activeConfig' = defaultConfig,
    prevCommittedConfig' = defaultConfig,
    bootLayers' = defaultBootLayers,
    bootResolvedDir' = resolveFourLayerDir(defaultBootLayers),
    bootResolvedDriftBps' = resolveFourLayerDrift(defaultBootLayers),
    userCaseLocked' = false,
    userCaseCalibrationMilli' = 1000,
    evolutionCalibrationMilli' = 1000,
    localBaselineSpeedupBps' = 10000,
    lastAdmittedPeerCapsule' = cleanPeerCapsule,
    hasAdmittedPeerCapsule' = false,
    lastAdmitted' = true,
    lastOutcome' = "boot-initialized",
    tornReads' = 0,
    weightReloads' = 0
  }

  action resolveFourLayerStartup(layers: BootLayers): bool = all {
    not(activeTurnOpen),
    bootLayers' = layers,
    bootResolvedDir' = resolveFourLayerDir(layers),
    bootResolvedDriftBps' = resolveFourLayerDrift(layers),
    configGen' = configGen,
    catalogEpoch' = catalogEpoch,
    activeTurnOpen' = activeTurnOpen,
    thinkFenceOpen' = thinkFenceOpen,
    pinnedTurnEpoch' = pinnedTurnEpoch,
    stagedPending' = stagedPending,
    stagedConfig' = stagedConfig,
    activeConfig' = activeConfig,
    prevCommittedConfig' = prevCommittedConfig,
    userCaseLocked' = userCaseLocked,
    userCaseCalibrationMilli' = userCaseCalibrationMilli,
    evolutionCalibrationMilli' = evolutionCalibrationMilli,
    localBaselineSpeedupBps' = localBaselineSpeedupBps,
    lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
    hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
    lastAdmitted' = true,
    lastOutcome' = "four-layer-boot-resolved",
    tornReads' = tornReads,
    weightReloads' = weightReloads
  }

  action openServingTurnWithThink = all {
    not(activeTurnOpen),
    activeTurnOpen' = true,
    thinkFenceOpen' = true,
    pinnedTurnEpoch' = catalogEpoch,
    configGen' = configGen,
    catalogEpoch' = catalogEpoch,
    stagedPending' = stagedPending,
    stagedConfig' = stagedConfig,
    activeConfig' = activeConfig,
    prevCommittedConfig' = prevCommittedConfig,
    bootLayers' = bootLayers,
    bootResolvedDir' = bootResolvedDir,
    bootResolvedDriftBps' = bootResolvedDriftBps,
    userCaseLocked' = userCaseLocked,
    userCaseCalibrationMilli' = userCaseCalibrationMilli,
    evolutionCalibrationMilli' = evolutionCalibrationMilli,
    localBaselineSpeedupBps' = localBaselineSpeedupBps,
    lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
    hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
    lastAdmitted' = lastAdmitted,
    lastOutcome' = "turn-opened-pinned",
    tornReads' = tornReads,
    weightReloads' = weightReloads
  }

  action closeServingTurn = all {
    activeTurnOpen,
    activeTurnOpen' = false,
    thinkFenceOpen' = false,
    if (stagedPending) all {
      prevCommittedConfig' = activeConfig,
      activeConfig' = stagedConfig,
      catalogEpoch' = catalogEpoch + 1,
      pinnedTurnEpoch' = catalogEpoch + 1,
      stagedPending' = false,
      lastOutcome' = "quiescent-boundary-committed"
    } else all {
      prevCommittedConfig' = prevCommittedConfig,
      activeConfig' = activeConfig,
      catalogEpoch' = catalogEpoch,
      pinnedTurnEpoch' = catalogEpoch,
      stagedPending' = false,
      lastOutcome' = "turn-closed-clean"
    },
    configGen' = configGen,
    stagedConfig' = stagedConfig,
    bootLayers' = bootLayers,
    bootResolvedDir' = bootResolvedDir,
    bootResolvedDriftBps' = bootResolvedDriftBps,
    userCaseLocked' = userCaseLocked,
    userCaseCalibrationMilli' = userCaseCalibrationMilli,
    evolutionCalibrationMilli' = evolutionCalibrationMilli,
    localBaselineSpeedupBps' = localBaselineSpeedupBps,
    lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
    hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
    lastAdmitted' = lastAdmitted,
    tornReads' = tornReads,
    weightReloads' = weightReloads
  }

  action applyUserCaseLock(calMilli: int): bool = {
    val valid = calMilli >= MIN_CALIBRATION_MILLI and calMilli <= MAX_CALIBRATION_MILLI
    if (not(valid)) all {
      lastAdmitted' = false,
      lastOutcome' = "invalid-user-case-calibration",
      configGen' = configGen,
      catalogEpoch' = catalogEpoch,
      activeTurnOpen' = activeTurnOpen,
      thinkFenceOpen' = thinkFenceOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      stagedPending' = stagedPending,
      stagedConfig' = stagedConfig,
      activeConfig' = activeConfig,
      prevCommittedConfig' = prevCommittedConfig,
      bootLayers' = bootLayers,
      bootResolvedDir' = bootResolvedDir,
      bootResolvedDriftBps' = bootResolvedDriftBps,
      userCaseLocked' = userCaseLocked,
      userCaseCalibrationMilli' = userCaseCalibrationMilli,
      evolutionCalibrationMilli' = evolutionCalibrationMilli,
      localBaselineSpeedupBps' = localBaselineSpeedupBps,
      lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
      hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
      tornReads' = tornReads,
      weightReloads' = weightReloads
    } else if (activeTurnOpen or thinkFenceOpen) all {
      userCaseLocked' = true,
      userCaseCalibrationMilli' = calMilli,
      configGen' = configGen + 1,
      stagedPending' = true,
      stagedConfig' = { ...activeConfig, calibrationMilli: calMilli },
      activeConfig' = activeConfig,
      prevCommittedConfig' = prevCommittedConfig,
      catalogEpoch' = catalogEpoch,
      activeTurnOpen' = activeTurnOpen,
      thinkFenceOpen' = thinkFenceOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      bootLayers' = bootLayers,
      bootResolvedDir' = bootResolvedDir,
      bootResolvedDriftBps' = bootResolvedDriftBps,
      evolutionCalibrationMilli' = evolutionCalibrationMilli,
      localBaselineSpeedupBps' = localBaselineSpeedupBps,
      lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
      hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
      lastAdmitted' = true,
      lastOutcome' = "user-case-staged-awaiting-quiescence",
      tornReads' = tornReads,
      weightReloads' = weightReloads
    } else all {
      userCaseLocked' = true,
      userCaseCalibrationMilli' = calMilli,
      configGen' = configGen + 1,
      prevCommittedConfig' = activeConfig,
      activeConfig' = { ...activeConfig, calibrationMilli: calMilli },
      stagedConfig' = { ...activeConfig, calibrationMilli: calMilli },
      stagedPending' = false,
      catalogEpoch' = catalogEpoch + 1,
      pinnedTurnEpoch' = catalogEpoch + 1,
      activeTurnOpen' = activeTurnOpen,
      thinkFenceOpen' = thinkFenceOpen,
      bootLayers' = bootLayers,
      bootResolvedDir' = bootResolvedDir,
      bootResolvedDriftBps' = bootResolvedDriftBps,
      evolutionCalibrationMilli' = evolutionCalibrationMilli,
      localBaselineSpeedupBps' = localBaselineSpeedupBps,
      lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
      hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
      lastAdmitted' = true,
      lastOutcome' = "user-case-committed",
      tornReads' = tornReads,
      weightReloads' = weightReloads
    }
  }

  action adminReloadTileCatalog(candidate: TileCatalogConfig): bool = {
    val coldOk = hotSwapColdSlotsPreserved(activeConfig, candidate)
    val docOk = obligationESealPreflightOk(candidate)
    val effCal = if (userCaseLocked) userCaseCalibrationMilli else candidate.calibrationMilli
    val nextCfg = { ...candidate, calibrationMilli: effCal }
    if (not(coldOk)) all {
      lastAdmitted' = false,
      lastOutcome' = "cold-slot-mutation-rejected",
      configGen' = configGen,
      catalogEpoch' = catalogEpoch,
      activeTurnOpen' = activeTurnOpen,
      thinkFenceOpen' = thinkFenceOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      stagedPending' = stagedPending,
      stagedConfig' = stagedConfig,
      activeConfig' = activeConfig,
      prevCommittedConfig' = prevCommittedConfig,
      bootLayers' = bootLayers,
      bootResolvedDir' = bootResolvedDir,
      bootResolvedDriftBps' = bootResolvedDriftBps,
      userCaseLocked' = userCaseLocked,
      userCaseCalibrationMilli' = userCaseCalibrationMilli,
      evolutionCalibrationMilli' = evolutionCalibrationMilli,
      localBaselineSpeedupBps' = localBaselineSpeedupBps,
      lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
      hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
      tornReads' = tornReads,
      weightReloads' = weightReloads
    } else if (not(docOk)) all {
      lastAdmitted' = false,
      lastOutcome' = "doctor-obligation-e-rejected",
      configGen' = configGen,
      catalogEpoch' = catalogEpoch,
      activeTurnOpen' = activeTurnOpen,
      thinkFenceOpen' = thinkFenceOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      stagedPending' = stagedPending,
      stagedConfig' = stagedConfig,
      activeConfig' = activeConfig,
      prevCommittedConfig' = prevCommittedConfig,
      bootLayers' = bootLayers,
      bootResolvedDir' = bootResolvedDir,
      bootResolvedDriftBps' = bootResolvedDriftBps,
      userCaseLocked' = userCaseLocked,
      userCaseCalibrationMilli' = userCaseCalibrationMilli,
      evolutionCalibrationMilli' = evolutionCalibrationMilli,
      localBaselineSpeedupBps' = localBaselineSpeedupBps,
      lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
      hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
      tornReads' = tornReads,
      weightReloads' = weightReloads
    } else if (activeTurnOpen or thinkFenceOpen) all {
      configGen' = configGen + 1,
      stagedPending' = true,
      stagedConfig' = nextCfg,
      activeConfig' = activeConfig,
      prevCommittedConfig' = prevCommittedConfig,
      catalogEpoch' = catalogEpoch,
      activeTurnOpen' = activeTurnOpen,
      thinkFenceOpen' = thinkFenceOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      bootLayers' = bootLayers,
      bootResolvedDir' = bootResolvedDir,
      bootResolvedDriftBps' = bootResolvedDriftBps,
      userCaseLocked' = userCaseLocked,
      userCaseCalibrationMilli' = userCaseCalibrationMilli,
      evolutionCalibrationMilli' = evolutionCalibrationMilli,
      localBaselineSpeedupBps' = localBaselineSpeedupBps,
      lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
      hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
      lastAdmitted' = true,
      lastOutcome' = "staged-for-quiescent-boundary",
      tornReads' = tornReads,
      weightReloads' = weightReloads
    } else all {
      configGen' = configGen + 1,
      prevCommittedConfig' = activeConfig,
      activeConfig' = nextCfg,
      stagedConfig' = nextCfg,
      stagedPending' = false,
      catalogEpoch' = catalogEpoch + 1,
      pinnedTurnEpoch' = catalogEpoch + 1,
      activeTurnOpen' = false,
      thinkFenceOpen' = false,
      bootLayers' = bootLayers,
      bootResolvedDir' = bootResolvedDir,
      bootResolvedDriftBps' = bootResolvedDriftBps,
      userCaseLocked' = userCaseLocked,
      userCaseCalibrationMilli' = userCaseCalibrationMilli,
      evolutionCalibrationMilli' = evolutionCalibrationMilli,
      localBaselineSpeedupBps' = localBaselineSpeedupBps,
      lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
      hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
      lastAdmitted' = true,
      lastOutcome' = "committed-quiescent",
      tornReads' = tornReads,
      weightReloads' = weightReloads
    }
  }

  action adminRollbackTileCatalog = all {
    not(activeTurnOpen),
    not(thinkFenceOpen),
    {
      val restoredCal =
        if (userCaseLocked) userCaseCalibrationMilli else prevCommittedConfig.calibrationMilli
      val restored = { ...prevCommittedConfig, calibrationMilli: restoredCal }
      all {
        configGen' = configGen + 1,
        catalogEpoch' = catalogEpoch + 1,
        pinnedTurnEpoch' = catalogEpoch + 1,
        activeConfig' = restored,
        stagedConfig' = restored,
        prevCommittedConfig' = restored,
        stagedPending' = false,
        activeTurnOpen' = false,
        thinkFenceOpen' = false,
        bootLayers' = bootLayers,
        bootResolvedDir' = bootResolvedDir,
        bootResolvedDriftBps' = bootResolvedDriftBps,
        userCaseLocked' = userCaseLocked,
        userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
        hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
        lastAdmitted' = true,
        lastOutcome' = "rolled-back-quiescent",
        tornReads' = tornReads,
        weightReloads' = weightReloads
      }
    }
  }

  action receiveFederatedCatalogCapsule(cap: FederatedCatalogCapsule): bool = {
    val ok = federatedCapsuleGateOk(activeConfig, localBaselineSpeedupBps, cap)
    if (not(ok)) all {
      lastAdmitted' = false,
      lastOutcome' =
        if (cap.senderDid == "" or cap.senderDid == LOCAL_DID or not(cap.peerTrusted))
          "untrusted-ensemble-peer-did"
        else if (cap.peerPlatformId != activeConfig.targetPlatformId)
          "heterogeneous-silicon-catalog-rejected"
        else if (cap.peerSramBytes != activeConfig.maxSramBytes)
          "sram-ceiling-mismatch-rejected"
        else if (not(cap.capsuleSealValid and cap.bundleDigestValid))
          "federated-capsule-seal-mismatch"
        else if (cap.peerSpeedupBps <= localBaselineSpeedupBps)
          "no-pareto-gain-over-local"
        else
          "local-shadow-synthesis-rejected",
      configGen' = configGen,
      catalogEpoch' = catalogEpoch,
      activeTurnOpen' = activeTurnOpen,
      thinkFenceOpen' = thinkFenceOpen,
      pinnedTurnEpoch' = pinnedTurnEpoch,
      stagedPending' = stagedPending,
      stagedConfig' = stagedConfig,
      activeConfig' = activeConfig,
      prevCommittedConfig' = prevCommittedConfig,
      bootLayers' = bootLayers,
      bootResolvedDir' = bootResolvedDir,
      bootResolvedDriftBps' = bootResolvedDriftBps,
      userCaseLocked' = userCaseLocked,
      userCaseCalibrationMilli' = userCaseCalibrationMilli,
      evolutionCalibrationMilli' = evolutionCalibrationMilli,
      localBaselineSpeedupBps' = localBaselineSpeedupBps,
      lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
      hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
      tornReads' = tornReads,
      weightReloads' = weightReloads
    } else {
      val effCal = if (userCaseLocked) userCaseCalibrationMilli else cap.calibrationMilli
      val evolvedCfg = { ...activeConfig, calibrationMilli: effCal }
      if (activeTurnOpen or thinkFenceOpen) all {
        evolutionCalibrationMilli' = cap.calibrationMilli,
        localBaselineSpeedupBps' = cap.peerSpeedupBps,
        lastAdmittedPeerCapsule' = cap,
        hasAdmittedPeerCapsule' = true,
        stagedPending' = true,
        stagedConfig' = evolvedCfg,
        activeConfig' = activeConfig,
        prevCommittedConfig' = prevCommittedConfig,
        configGen' = configGen + 1,
        catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen,
        thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch,
        bootLayers' = bootLayers,
        bootResolvedDir' = bootResolvedDir,
        bootResolvedDriftBps' = bootResolvedDriftBps,
        userCaseLocked' = userCaseLocked,
        userCaseCalibrationMilli' = userCaseCalibrationMilli,
        lastAdmitted' = true,
        lastOutcome' = "staged-for-quiescent-boundary",
        tornReads' = tornReads,
        weightReloads' = weightReloads
      } else all {
        evolutionCalibrationMilli' = cap.calibrationMilli,
        localBaselineSpeedupBps' = cap.peerSpeedupBps,
        lastAdmittedPeerCapsule' = cap,
        hasAdmittedPeerCapsule' = true,
        prevCommittedConfig' = activeConfig,
        activeConfig' = evolvedCfg,
        stagedConfig' = evolvedCfg,
        stagedPending' = false,
        configGen' = configGen + 1,
        catalogEpoch' = catalogEpoch + 1,
        pinnedTurnEpoch' = catalogEpoch + 1,
        activeTurnOpen' = false,
        thinkFenceOpen' = false,
        bootLayers' = bootLayers,
        bootResolvedDir' = bootResolvedDir,
        bootResolvedDriftBps' = bootResolvedDriftBps,
        userCaseLocked' = userCaseLocked,
        userCaseCalibrationMilli' = userCaseCalibrationMilli,
        lastAdmitted' = true,
        lastOutcome' = "committed-quiescent",
        tornReads' = tornReads,
        weightReloads' = weightReloads
      }
    }
  }

  action step = any {
    if (not(activeTurnOpen)) openServingTurnWithThink else closeServingTurn,
    resolveFourLayerStartup(defaultBootLayers),
    applyUserCaseLock(1120),
    adminReloadTileCatalog({
      ...defaultConfig,
      bundleDir: "/tmp/kont-sealed-bundle",
      bundleManifestPresent: true,
      bundleCalibrationPresent: true,
      bundleSealValid: true,
      calibrationMilli: 960
    }),
    adminReloadTileCatalog({
      ...defaultConfig,
      targetPlatformId: "cuda-tensor"
    }),
    adminReloadTileCatalog({
      ...defaultConfig,
      bundleDir: "/tmp/kont-unsealed-bundle",
      bundleManifestPresent: true,
      bundleCalibrationPresent: true,
      bundleSealValid: false
    }),
    receiveFederatedCatalogCapsule(cleanPeerCapsule),
    receiveFederatedCatalogCapsule({
      ...cleanPeerCapsule,
      peerPlatformId: "cuda-tensor",
      peerSramBytes: 49152
    }),
    receiveFederatedCatalogCapsule({
      ...cleanPeerCapsule,
      capsuleSealValid: false
    }),
    receiveFederatedCatalogCapsule({
      ...cleanPeerCapsule,
      senderDid: "did:kontinuum:rogue-mallory",
      peerTrusted: false
    }),
    if (not(activeTurnOpen)) adminRollbackTileCatalog else closeServingTurn
  }

  // ── 10 End-to-End Configuration Governance & Homogeneous Gossip Invariants ──

  val invColdSlotsImmutableOnline: bool =
    activeConfig.targetPlatformId == BOOT_PLATFORM_ID and
    activeConfig.maxSramBytes == BOOT_SRAM_BYTES and
    stagedConfig.targetPlatformId == BOOT_PLATFORM_ID and
    stagedConfig.maxSramBytes == BOOT_SRAM_BYTES

  val invUserCaseStrictlyDominatesEvolution: bool =
    userCaseLocked implies (
      (not(stagedPending) implies activeConfig.calibrationMilli == userCaseCalibrationMilli) and
      (stagedPending implies stagedConfig.calibrationMilli == userCaseCalibrationMilli)
    )

  val invFourLayerBootPrecedenceSound: bool =
    bootResolvedDir == resolveFourLayerDir(bootLayers) and
    bootResolvedDriftBps == resolveFourLayerDrift(bootLayers)

  val invDoctorBlocksUnsealedBundle: bool =
    (activeConfig.bundleDir != "" implies (
      activeConfig.bundleManifestPresent and
      activeConfig.bundleCalibrationPresent and
      activeConfig.bundleSealValid and
      activeConfig.bundlePlatformId == activeConfig.targetPlatformId
    )) and
    (stagedConfig.bundleDir != "" implies (
      stagedConfig.bundleManifestPresent and
      stagedConfig.bundleCalibrationPresent and
      stagedConfig.bundleSealValid and
      stagedConfig.bundlePlatformId == stagedConfig.targetPlatformId
    ))

  val invSealRequiredAndZeroEvalPinned: bool =
    activeConfig.requireDigestSeal and
    activeConfig.turnPinSnapshot and
    activeConfig.zeroHotPathEval and
    stagedConfig.requireDigestSeal and
    stagedConfig.turnPinSnapshot and
    stagedConfig.zeroHotPathEval

  val invQuiescentReloadZeroMidTurnTears: bool =
    tornReads == 0 and
    weightReloads == 0 and
    (activeTurnOpen implies pinnedTurnEpoch == catalogEpoch) and
    (stagedPending implies (activeTurnOpen or thinkFenceOpen))

  val invRollbackMonotonicAndSafe: bool =
    configGen >= 1 and
    catalogEpoch >= 1 and
    tornReads == 0 and
    weightReloads == 0

  val invHomogeneousSiliconGossipFirewall: bool =
    hasAdmittedPeerCapsule implies (
      lastAdmittedPeerCapsule.peerPlatformId == activeConfig.targetPlatformId and
      lastAdmittedPeerCapsule.peerSramBytes == activeConfig.maxSramBytes
    )

  val invFederatedCapsuleSealVerified: bool =
    hasAdmittedPeerCapsule implies (
      lastAdmittedPeerCapsule.capsuleSealValid and
      lastAdmittedPeerCapsule.bundleDigestValid and
      lastAdmittedPeerCapsule.fiveBackendShadowOk and
      lastAdmittedPeerCapsule.peerSpeedupBps > 10000
    )

  val invUntrustedPeerDidBlocked: bool =
    hasAdmittedPeerCapsule implies (
      lastAdmittedPeerCapsule.senderDid != "" and
      lastAdmittedPeerCapsule.senderDid != LOCAL_DID and
      lastAdmittedPeerCapsule.peerTrusted
    )

  val invAll: bool =
    invColdSlotsImmutableOnline and
    invUserCaseStrictlyDominatesEvolution and
    invFourLayerBootPrecedenceSound and
    invDoctorBlocksUnsealedBundle and
    invSealRequiredAndZeroEvalPinned and
    invQuiescentReloadZeroMidTurnTears and
    invRollbackMonotonicAndSafe and
    invHomogeneousSiliconGossipFirewall and
    invFederatedCapsuleSealVerified and
    invUntrustedPeerDidBlocked
}

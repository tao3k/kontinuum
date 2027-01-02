// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// 12-Trace Adversarial Red-Blue Falsification Suite for
// `tile_catalog_config_governance` (`tile_catalog_config_governance_adversarial.qnt`):
//   - Trace 1: Full Four-Layer Boot Precedence + `UserCase > Evolution` Lock +
//              Mid-Turn `<think>` Quiescent Deferral + Homogeneous `serve-ensemble`
//              FNV-1a Capsule Gossip + Coupled Rollback Lifecycle.
//   - Trace 2: Fail-Closed Defense Trace (Online Cold-Slot Mutation, Obligation E
//              Unsealed Bundle, `R2-2` Cross-Silicon `cuda-tensor` Capsule, SRAM
//              Ceiling Mismatch, Tampered FNV-1a Seal, Untrusted Peer DID, and
//              Pareto Regression all rejected deterministically!).
//   - Traces 3..12: 10 targeted fault-injection mutants proving EVERY ONE of the 10
//                   invariants in `invAll` catches its targeted breach.

module tile_catalog_config_governance_adversarial {
  import tile_catalog_config_governance.* from "./tile_catalog_config_governance"

  // 1. Positive E2E Lifecycle: 4-Layer Boot -> UserCase Lock -> Mid-Turn Homogeneous Gossip -> Quiescent Commit -> Rollback
  run happyPathFourLayerQuiescentReloadAndHomogeneousGossipTest =
    init
      .then(resolveFourLayerStartup({
        baseBundleDir: "",
        presetBundleDir: "/var/kont/preset-cat",
        configDirBundleDir: "/etc/kont/dir-cat",
        cliEnvBundleDir: "/opt/kont/cli-cat",
        baseDriftBps: 11500,
        presetDriftBps: 11200,
        configDirDriftBps: 10900,
        cliEnvDriftBps: 0
      }))
      .expect(invAll and bootResolvedDir == "/opt/kont/cli-cat" and bootResolvedDriftBps == 10900)
      .then(applyUserCaseLock(1120))
      .expect(invAll and userCaseLocked and activeConfig.calibrationMilli == 1120)
      .then(openServingTurnWithThink)
      .then(receiveFederatedCatalogCapsule(cleanPeerCapsule))
      .expect(invAll and lastAdmitted and stagedPending and activeTurnOpen and
              stagedConfig.calibrationMilli == 1120 and tornReads == 0 and weightReloads == 0)
      .then(closeServingTurn)
      .expect(invAll and not(stagedPending) and activeConfig.calibrationMilli == 1120 and
              localBaselineSpeedupBps == 12400)
      .then(adminRollbackTileCatalog)
      .expect(invAll and lastOutcome == "rolled-back-quiescent" and tornReads == 0 and weightReloads == 0)

  // 2. Positive Defense Trace: Cold-Slot, Unsealed Bundle, R2-2 Heterogeneous Silicon, Tampered Seal & Rogue Peer Blocked
  run failClosedColdSlotUnsealedBundleAndHeterogeneousGossipBlockedTest =
    init
      // Trap A: Attempt online mutation of cold slot `targetPlatformId`
      .then(adminReloadTileCatalog({ ...defaultConfig, targetPlatformId: "cuda-tensor" }))
      .expect(invAll and not(lastAdmitted) and lastOutcome == "cold-slot-mutation-rejected")
      // Trap B: Obligation E rejects non-empty unsealed bundle directory
      .then(adminReloadTileCatalog({
        ...defaultConfig,
        bundleDir: "/tmp/unsealed-bundle",
        bundleManifestPresent: true,
        bundleCalibrationPresent: true,
        bundleSealValid: false
      }))
      .expect(invAll and not(lastAdmitted) and lastOutcome == "doctor-obligation-e-rejected")
      // Trap C (R2-2): Reject heterogeneous `cuda-tensor` peer capsule
      .then(receiveFederatedCatalogCapsule({ ...cleanPeerCapsule, peerPlatformId: "cuda-tensor" }))
      .expect(invAll and not(lastAdmitted) and lastOutcome == "heterogeneous-silicon-catalog-rejected")
      // Trap D (R2-2): Reject mismatched SRAM ceiling (49152 != 32768)
      .then(receiveFederatedCatalogCapsule({ ...cleanPeerCapsule, peerSramBytes: 49152 }))
      .expect(invAll and not(lastAdmitted) and lastOutcome == "sram-ceiling-mismatch-rejected")
      // Trap E: Reject tampered FNV-1a capsule seal
      .then(receiveFederatedCatalogCapsule({ ...cleanPeerCapsule, capsuleSealValid: false }))
      .expect(invAll and not(lastAdmitted) and lastOutcome == "federated-capsule-seal-mismatch")
      // Trap F: Reject untrusted rogue peer DID
      .then(receiveFederatedCatalogCapsule({
        ...cleanPeerCapsule,
        senderDid: "did:kontinuum:rogue-mallory",
        peerTrusted: false
      }))
      .expect(invAll and not(lastAdmitted) and lastOutcome == "untrusted-ensemble-peer-did")
      // Trap G: Reject non-Pareto regressive speedup (9900 <= 10000)
      .then(receiveFederatedCatalogCapsule({ ...cleanPeerCapsule, peerSpeedupBps: 9900 }))
      .expect(invAll and not(lastAdmitted) and lastOutcome == "no-pareto-gain-over-local")

  // 3. Mutant 1: Online cold-slot silicon mutation admitted -> `invColdSlotsImmutableOnline` caught
  run onlineColdSlotSiliconMutationBypassCaughtTest =
    init
      .then(all {
        activeConfig' = { ...defaultConfig, targetPlatformId: "cuda-tensor", bundlePlatformId: "cuda-tensor" },
        configGen' = configGen, catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen, thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, prevCommittedConfig' = prevCommittedConfig,
        bootLayers' = bootLayers, bootResolvedDir' = bootResolvedDir,
        bootResolvedDriftBps' = bootResolvedDriftBps, userCaseLocked' = userCaseLocked,
        userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
        hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
        lastAdmitted' = true, lastOutcome' = "bypass",
        tornReads' = tornReads, weightReloads' = weightReloads
      })
      .expect(not(invColdSlotsImmutableOnline) and not(invAll))

  // 4. Mutant 2: Evolution / gossip overwrites locked `UserCase` factor -> `invUserCaseStrictlyDominatesEvolution` caught
  run evolutionClobberingUserCaseLockCaughtTest =
    init
      .then(applyUserCaseLock(1150))
      .then(all {
        activeConfig' = { ...activeConfig, calibrationMilli: 880 },
        configGen' = configGen, catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen, thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, prevCommittedConfig' = prevCommittedConfig,
        bootLayers' = bootLayers, bootResolvedDir' = bootResolvedDir,
        bootResolvedDriftBps' = bootResolvedDriftBps, userCaseLocked' = userCaseLocked,
        userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = 880,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
        hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
        lastAdmitted' = true, lastOutcome' = "bypass",
        tornReads' = tornReads, weightReloads' = weightReloads
      })
      .expect(not(invUserCaseStrictlyDominatesEvolution) and not(invAll))

  // 5. Mutant 3: Startup precedence inversion (`preset` overriding `cliEnv`) -> `invFourLayerBootPrecedenceSound` caught
  run fourLayerBootPrecedenceInversionCaughtTest =
    init
      .then(all {
        bootResolvedDir' = "/var/kont/preset-catalog",
        configGen' = configGen, catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen, thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, activeConfig' = activeConfig,
        prevCommittedConfig' = prevCommittedConfig, bootLayers' = bootLayers,
        bootResolvedDriftBps' = bootResolvedDriftBps, userCaseLocked' = userCaseLocked,
        userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
        hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
        lastAdmitted' = true, lastOutcome' = "bypass",
        tornReads' = tornReads, weightReloads' = weightReloads
      })
      .expect(not(invFourLayerBootPrecedenceSound) and not(invAll))

  // 6. Mutant 4: Unsealed on-disk bundle admitted past Obligation E -> `invDoctorBlocksUnsealedBundle` caught
  run unsealedOnDiskBundleBypassCaughtTest =
    init
      .then(all {
        activeConfig' = {
          ...defaultConfig,
          bundleDir: "/tmp/tampered-bundle",
          bundleManifestPresent: true,
          bundleCalibrationPresent: true,
          bundleSealValid: false
        },
        configGen' = configGen, catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen, thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, prevCommittedConfig' = prevCommittedConfig,
        bootLayers' = bootLayers, bootResolvedDir' = bootResolvedDir,
        bootResolvedDriftBps' = bootResolvedDriftBps, userCaseLocked' = userCaseLocked,
        userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
        hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
        lastAdmitted' = true, lastOutcome' = "bypass",
        tornReads' = tornReads, weightReloads' = weightReloads
      })
      .expect(not(invDoctorBlocksUnsealedBundle) and not(invAll))

  // 7. Mutant 5: Disabling `requireDigestSeal` or `zeroHotPathEval` -> `invSealRequiredAndZeroEvalPinned` caught
  run disablingDigestSealOrZeroEvalGuardCaughtTest =
    init
      .then(all {
        activeConfig' = { ...defaultConfig, zeroHotPathEval: false },
        configGen' = configGen, catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen, thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, prevCommittedConfig' = prevCommittedConfig,
        bootLayers' = bootLayers, bootResolvedDir' = bootResolvedDir,
        bootResolvedDriftBps' = bootResolvedDriftBps, userCaseLocked' = userCaseLocked,
        userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
        hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
        lastAdmitted' = true, lastOutcome' = "bypass",
        tornReads' = tornReads, weightReloads' = weightReloads
      })
      .expect(not(invSealRequiredAndZeroEvalPinned) and not(invAll))

  // 8. Mutant 6: Mid-turn immediate catalog swap tearing pinned `<think>` turn -> `invQuiescentReloadZeroMidTurnTears` caught
  run midTurnImmediateSwapTearCaughtTest =
    init
      .then(openServingTurnWithThink)
      .then(all {
        catalogEpoch' = 2,
        pinnedTurnEpoch' = 1,
        tornReads' = 1,
        configGen' = configGen, activeTurnOpen' = activeTurnOpen,
        thinkFenceOpen' = thinkFenceOpen, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, activeConfig' = activeConfig,
        prevCommittedConfig' = prevCommittedConfig, bootLayers' = bootLayers,
        bootResolvedDir' = bootResolvedDir, bootResolvedDriftBps' = bootResolvedDriftBps,
        userCaseLocked' = userCaseLocked, userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
        hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
        lastAdmitted' = true, lastOutcome' = "bypass",
        weightReloads' = weightReloads
      })
      .expect(not(invQuiescentReloadZeroMidTurnTears) and not(invAll))

  // 9. Mutant 7: Rollback triggering full weight reload -> `invRollbackMonotonicAndSafe` caught
  run rollbackTriggeringWeightReloadCaughtTest =
    init
      .then(all {
        weightReloads' = 1,
        configGen' = configGen, catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen, thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, activeConfig' = activeConfig,
        prevCommittedConfig' = prevCommittedConfig, bootLayers' = bootLayers,
        bootResolvedDir' = bootResolvedDir, bootResolvedDriftBps' = bootResolvedDriftBps,
        userCaseLocked' = userCaseLocked, userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmittedPeerCapsule' = lastAdmittedPeerCapsule,
        hasAdmittedPeerCapsule' = hasAdmittedPeerCapsule,
        lastAdmitted' = true, lastOutcome' = "bypass",
        tornReads' = tornReads
      })
      .expect(not(invRollbackMonotonicAndSafe) and not(invAll))

  // 10. Mutant 8 (`R2-2`): Cross-silicon `cuda-tensor` peer capsule admitted -> `invHomogeneousSiliconGossipFirewall` caught
  run heterogeneousSiliconGossipPollutionCaughtTest =
    init
      .then(all {
        lastAdmittedPeerCapsule' = { ...cleanPeerCapsule, peerPlatformId: "cuda-tensor", peerSramBytes: 49152 },
        hasAdmittedPeerCapsule' = true,
        configGen' = configGen, catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen, thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, activeConfig' = activeConfig,
        prevCommittedConfig' = prevCommittedConfig, bootLayers' = bootLayers,
        bootResolvedDir' = bootResolvedDir, bootResolvedDriftBps' = bootResolvedDriftBps,
        userCaseLocked' = userCaseLocked, userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmitted' = true, lastOutcome' = "bypass",
        tornReads' = tornReads, weightReloads' = weightReloads
      })
      .expect(not(invHomogeneousSiliconGossipFirewall) and not(invAll))

  // 11. Mutant 9: Forged FNV-1a capsule seal or failed 5-backend AST admitted -> `invFederatedCapsuleSealVerified` caught
  run tamperedFederatedCapsuleSealBypassCaughtTest =
    init
      .then(all {
        lastAdmittedPeerCapsule' = { ...cleanPeerCapsule, capsuleSealValid: false, fiveBackendShadowOk: false },
        hasAdmittedPeerCapsule' = true,
        configGen' = configGen, catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen, thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, activeConfig' = activeConfig,
        prevCommittedConfig' = prevCommittedConfig, bootLayers' = bootLayers,
        bootResolvedDir' = bootResolvedDir, bootResolvedDriftBps' = bootResolvedDriftBps,
        userCaseLocked' = userCaseLocked, userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmitted' = true, lastOutcome' = "bypass",
        tornReads' = tornReads, weightReloads' = weightReloads
      })
      .expect(not(invFederatedCapsuleSealVerified) and not(invAll))

  // 12. Mutant 10: Unauthenticated / rogue peer DID capsule admitted -> `invUntrustedPeerDidBlocked` caught
  run untrustedPeerDidCapsuleBypassCaughtTest =
    init
      .then(all {
        lastAdmittedPeerCapsule' = { ...cleanPeerCapsule, senderDid: "did:kontinuum:mallory", peerTrusted: false },
        hasAdmittedPeerCapsule' = true,
        configGen' = configGen, catalogEpoch' = catalogEpoch,
        activeTurnOpen' = activeTurnOpen, thinkFenceOpen' = thinkFenceOpen,
        pinnedTurnEpoch' = pinnedTurnEpoch, stagedPending' = stagedPending,
        stagedConfig' = stagedConfig, activeConfig' = activeConfig,
        prevCommittedConfig' = prevCommittedConfig, bootLayers' = bootLayers,
        bootResolvedDir' = bootResolvedDir, bootResolvedDriftBps' = bootResolvedDriftBps,
        userCaseLocked' = userCaseLocked, userCaseCalibrationMilli' = userCaseCalibrationMilli,
        evolutionCalibrationMilli' = evolutionCalibrationMilli,
        localBaselineSpeedupBps' = localBaselineSpeedupBps,
        lastAdmitted' = true, lastOutcome' = "bypass",
        tornReads' = tornReads, weightReloads' = weightReloads
      })
      .expect(not(invUntrustedPeerDidBlocked) and not(invAll))
}

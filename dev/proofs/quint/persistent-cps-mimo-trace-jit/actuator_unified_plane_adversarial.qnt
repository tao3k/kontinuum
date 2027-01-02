// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ActuatorUnifiedPlaneSpec.lean`.
// Red-Blue Adversarial Suite for Decode-Actuator Super32 Hook & Unified Serving Plane.

module actuator_unified_plane_adversarial {
  import actuator_unified_plane.* from "./actuator_unified_plane"

  run positiveActuatorPrefillDecodeSpecRollbackUnwindTest =
    init
      .then(stepAttachSuper32Hook)
      .then(stepActuatorWave(8, true, false))
      .then(stepActuatorWave(1, true, false))
      .then(stepActuatorWave(4, true, false))
      .then(stepActuatorSetPosRollback(128))
      .then(stepActuatorWave(1, false, false))
      .then(stepActuatorWave(1, true, false))
      .then(stepDisableOrUnwindSuper32Hook)
      .expect(and {
    invAll,
    (actuatorRewriteWaves == 2),
    (actuatorBypassWaves == 3),
    (actuatorRollbacks == 1),
    not(rewriterInstalled),
    (activeRewriterId == prevRewriterId)
  })

  run positiveActuatorSwaWrapFallbackWhileGlobalContinuesTest =
    init
      .then(stepAttachSuper32Hook)
      .then(stepActuatorWave(400, true, true))
      .then(stepActuatorWave(1, true, true))
      .then(stepActuatorWave(1, true, false))
      .expect(and {
    invAll,
    (actuatorRewriteWaves == 1),
    (actuatorBypassWaves == 2)
  })

  run positiveUnifiedPlaneFirewallAndCapEnforcementTest =
    init
      .then(stepUnifiedRegisterPeers(0, false, 2, true))
      .then(stepUnifiedRegisterPeers(1, true, 2, true))
      .then(stepUnifiedTriggerTick(1, true, true, 250))
      .then(stepUnifiedRegisterPeers(1, false, 20, true))
      .then(stepUnifiedRegisterPeers(1, false, 3, true))
      .expect(and {
    invAll,
    (registeredPeers == 3),
    (unifiedRejected403 == 3),
    (unifiedRejected400 == 1),
    (unifiedTicksRun == 0)
  })

  run positiveUnifiedPlaneAdaptiveBackoffAndSelfHealTest =
    init
      .then(stepUnifiedRegisterPeers(1, false, 3, true))
      .then(stepUnifiedTriggerTick(1, false, false, 250))
      .then(stepUnifiedTriggerTick(1, false, false, 250))
      .then(stepUnifiedTriggerTick(1, false, true, 250))
      .expect(and {
    invAll,
    (unifiedTicksRun == 3),
    (peerConsecFailures == 0),
    (peerBackoffMs == 0),
    (unifiedSelfHeals == 1),
    (unifiedPoisoned == 0)
  })

  run neg15ActuatorBypassedBatchOrEpochGuardCaughtTest =
    init
      .then(injectUncheckedMutant(10, false, 0, 0, 1, 0, 0, 0))
      .expect((not(invActuatorBatchAndEpochSafe) and not(invAll)))

  run neg16ActuatorLeakedRewriterOnDisableOrErrorCaughtTest =
    init
      .then(injectUncheckedMutant(99, true, 0, 0, 0, 1, 0, 0))
      .expect((not(invActuatorRewriterRestored) and not(invAll)))

  run neg17QuarantinedTenantMutatedPeerRingOrTickCaughtTest =
    init
      .then(injectUncheckedMutant(10, false, 2, 0, 0, 0, 1, 0))
      .expect((not(invUnifiedFirewallSafe) and not(invAll)))

  run neg18UnifiedPlaneExceededPeerCapOrAdmittedPoisonCaughtTest =
    init
      .then(injectUncheckedMutant(10, false, 24, 1, 0, 0, 0, 1))
      .expect((not(invUnifiedPeerCapAndZeroPoison) and not(invAll)))
}

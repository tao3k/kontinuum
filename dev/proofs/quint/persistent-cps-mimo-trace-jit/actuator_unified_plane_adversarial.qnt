// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Red-Blue Adversarial Suite for Decode-Actuator Super32 Hook &
// Unified Serving-Plane Managed Anti-Entropy Lifecycle ([NEG 15..18]).

module actuator_unified_plane_adversarial {
  import actuator_unified_plane.* from "./actuator_unified_plane"

  // ---- 4 Positive End-to-End Lifecycle Tests ----

  run positiveActuatorPrefillDecodeSpecRollbackUnwindTest = {
    init
      .then(stepAttachSuper32Hook)
      // Prefill B=8 strictly bypasses Super32 rewrite
      .then(stepActuatorWave(8, true, false))
      // Decode B=1 syncs envelopes and rewrites
      .then(stepActuatorWave(1, true, false))
      // Speculative verify B=4 strictly bypasses
      .then(stepActuatorWave(4, true, false))
      // Draft rejection rollback bumps compaction epoch
      .then(stepActuatorSetPosRollback(128))
      // Unsynced decode after rollback strictly falls back
      .then(stepActuatorWave(1, false, false))
      // Synced decode after rollback rebuilds and rewrites
      .then(stepActuatorWave(1, true, false))
      // Exception/teardown unwind restores prevRewriterId cleanly
      .then(stepDisableOrUnwindSuper32Hook)
      .expect(
        invAll and
        (actuatorRewriteWaves == 2) and
        (actuatorBypassWaves == 3) and
        (actuatorRollbacks == 1) and
        (not(rewriterInstalled)) and
        (activeRewriterId == prevRewriterId)
      )
  }

  run positiveActuatorSwaWrapFallbackWhileGlobalContinuesTest = {
    init
      .then(stepAttachSuper32Hook)
      // Exceed SWA window (512): 128 + 400 -> 528
      .then(stepActuatorWave(400, true, true))
      // SWA layer strictly falls back even when synced at B=1
      .then(stepActuatorWave(1, true, true))
      // Global layer on same bank continues rewriting cleanly
      .then(stepActuatorWave(1, true, false))
      .expect(
        invAll and
        (actuatorRewriteWaves == 1) and
        (actuatorBypassWaves == 2)
      )
  }

  run positiveUnifiedPlaneFirewallAndCapEnforcementTest = {
    init
      // Zero and quarantined tenants rejected with 403
      .then(stepUnifiedRegisterPeers(0, false, 2, true))
      .then(stepUnifiedRegisterPeers(1, true, 2, true))
      .then(stepUnifiedTriggerTick(1, true, true, 250))
      // Oversized batch (>16) rejected with 400
      .then(stepUnifiedRegisterPeers(1, false, 20, true))
      // Honest tenant registers 3 peers cleanly
      .then(stepUnifiedRegisterPeers(1, false, 3, true))
      .expect(
        invAll and
        (registeredPeers == 3) and
        (unifiedRejected403 == 3) and
        (unifiedRejected400 == 1) and
        (unifiedTicksRun == 0)
      )
  }

  run positiveUnifiedPlaneAdaptiveBackoffAndSelfHealTest = {
    init
      .then(stepUnifiedRegisterPeers(1, false, 3, true))
      // Two partition failures: 250 -> 500 ms
      .then(stepUnifiedTriggerTick(1, false, false, 250))
      .then(stepUnifiedTriggerTick(1, false, false, 250))
      // Recovery: immediate reset to 0 + selfHeal++
      .then(stepUnifiedTriggerTick(1, false, true, 250))
      .expect(
        invAll and
        (unifiedTicksRun == 3) and
        (peerConsecFailures == 0) and
        (peerBackoffMs == 0) and
        (unifiedSelfHeals == 1) and
        (unifiedPoisoned == 0)
      )
  }

  // ---- 4 Red-Team Negative-Control Mutants ([NEG 15..18]) ----

  run neg15ActuatorBypassedBatchOrEpochGuardCaughtTest = {
    init
      .then(injectUncheckedMutant(10, false, 0, 0, 1, 0, 0, 0))
      .expect(not(invActuatorBatchAndEpochSafe) and not(invAll))
  }

  run neg16ActuatorLeakedRewriterOnDisableOrErrorCaughtTest = {
    init
      .then(injectUncheckedMutant(99, true, 0, 0, 0, 1, 0, 0))
      .expect(not(invActuatorRewriterRestored) and not(invAll))
  }

  run neg17QuarantinedTenantMutatedPeerRingOrTickCaughtTest = {
    init
      .then(injectUncheckedMutant(10, false, 2, 0, 0, 0, 1, 0))
      .expect(not(invUnifiedFirewallSafe) and not(invAll))
  }

  run neg18UnifiedPlaneExceededPeerCapOrAdmittedPoisonCaughtTest = {
    init
      .then(injectUncheckedMutant(10, false, 24, 1, 0, 0, 0, 1))
      .expect(not(invUnifiedPeerCapAndZeroPoison) and not(invAll))
  }
}

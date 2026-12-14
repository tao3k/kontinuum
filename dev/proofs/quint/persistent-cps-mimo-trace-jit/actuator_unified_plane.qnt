// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/ActuatorUnifiedPlaneSpec.lean`.
// Decode-Actuator Super32 Hook & Unified Serving-Plane Anti-Entropy State Machine.

module actuator_unified_plane_base {
  var hookAttached: bool
  var hookEnabled: bool
  var rewriterInstalled: bool
  var prevRewriterId: int
  var activeRewriterId: int
  var super32RewriterId: int
  var kvWriteEpoch: int
  var kvCompactionEpoch: int
  var boundsWriteEpoch: int
  var boundsCompactionEpoch: int
  var kvLen: int
  var swaWindow: int
  var actuatorRewriteWaves: int
  var actuatorBypassWaves: int
  var actuatorRollbacks: int
  var registeredPeers: int
  var maxPeers: int
  var peerConsecFailures: int
  var peerBackoffMs: int
  var peerMaxBackoffMs: int
  var unifiedTicksRun: int
  var unifiedSelfHeals: int
  var unifiedRejected403: int
  var unifiedRejected400: int
  var unifiedPoisoned: int
  var actuatorBatchOrEpochViolations: int
  var actuatorRewriterLeakViolations: int
  var unifiedFirewallViolations: int
  var unifiedPeerCapOrPoisonViolations: int

  action init = all {
    hookAttached' = false,
    hookEnabled' = false,
    rewriterInstalled' = false,
    prevRewriterId' = 10,
    activeRewriterId' = 10,
    super32RewriterId' = 99,
    kvWriteEpoch' = 1,
    kvCompactionEpoch' = 1,
    boundsWriteEpoch' = 0,
    boundsCompactionEpoch' = 0,
    kvLen' = 128,
    swaWindow' = 512,
    actuatorRewriteWaves' = 0,
    actuatorBypassWaves' = 0,
    actuatorRollbacks' = 0,
    registeredPeers' = 0,
    maxPeers' = 16,
    peerConsecFailures' = 0,
    peerBackoffMs' = 0,
    peerMaxBackoffMs' = 8000,
    unifiedTicksRun' = 0,
    unifiedSelfHeals' = 0,
    unifiedRejected403' = 0,
    unifiedRejected400' = 0,
    unifiedPoisoned' = 0,
    actuatorBatchOrEpochViolations' = 0,
    actuatorRewriterLeakViolations' = 0,
    unifiedFirewallViolations' = 0,
    unifiedPeerCapOrPoisonViolations' = 0,
  }

  action stepAttachSuper32Hook: bool = all {
    hookAttached' = true,
    hookEnabled' = true,
    rewriterInstalled' = true,
    prevRewriterId' = (if (rewriterInstalled) prevRewriterId else activeRewriterId),
    activeRewriterId' = super32RewriterId,
    boundsWriteEpoch' = kvWriteEpoch,
    boundsCompactionEpoch' = kvCompactionEpoch,
    super32RewriterId' = super32RewriterId, kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, swaWindow' = swaWindow, actuatorRewriteWaves' = actuatorRewriteWaves,
    actuatorBypassWaves' = actuatorBypassWaves, actuatorRollbacks' = actuatorRollbacks, registeredPeers' = registeredPeers, maxPeers' = maxPeers, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs, unifiedTicksRun' = unifiedTicksRun, unifiedSelfHeals' = unifiedSelfHeals, unifiedRejected403' = unifiedRejected403, unifiedRejected400' = unifiedRejected400, unifiedPoisoned' = unifiedPoisoned,
    actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations, actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations, unifiedFirewallViolations' = unifiedFirewallViolations, unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
  }

  action stepDisableOrUnwindSuper32Hook: bool = all {
    hookEnabled' = false,
    rewriterInstalled' = false,
    activeRewriterId' = prevRewriterId,
    hookAttached' = hookAttached, prevRewriterId' = prevRewriterId, super32RewriterId' = super32RewriterId, kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, boundsWriteEpoch' = boundsWriteEpoch,
    boundsCompactionEpoch' = boundsCompactionEpoch, kvLen' = kvLen, swaWindow' = swaWindow, actuatorRewriteWaves' = actuatorRewriteWaves, actuatorBypassWaves' = actuatorBypassWaves, actuatorRollbacks' = actuatorRollbacks,
    registeredPeers' = registeredPeers, maxPeers' = maxPeers, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, unifiedTicksRun' = unifiedTicksRun,
    unifiedSelfHeals' = unifiedSelfHeals, unifiedRejected403' = unifiedRejected403, unifiedRejected400' = unifiedRejected400, unifiedPoisoned' = unifiedPoisoned, actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations, actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations,
    unifiedFirewallViolations' = unifiedFirewallViolations, unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
  }

  action stepActuatorWave(batch: int, syncBeforeDispatch: bool, isSwa: bool): bool = {
    val activeHook = and {
    hookAttached,
    hookEnabled,
    rewriterInstalled
  }
    val syncNow = and {
    activeHook,
    (batch == 1),
    syncBeforeDispatch
  }
    val effBoundsW = (if (syncNow) kvWriteEpoch else boundsWriteEpoch)
    val effBoundsC = (if (syncNow) kvCompactionEpoch else boundsCompactionEpoch)
    val linearOk = (not(isSwa) or (kvLen <= swaWindow))
    val admitted = and {
    activeHook,
    (batch == 1),
    linearOk,
    (effBoundsW == kvWriteEpoch),
    (effBoundsC == kvCompactionEpoch)
  }
    all {
      (batch >= 1),
      kvWriteEpoch' = (kvWriteEpoch + 1),
      boundsWriteEpoch' = effBoundsW,
      boundsCompactionEpoch' = effBoundsC,
      kvLen' = (kvLen + batch),
      actuatorRewriteWaves' = (if (admitted) (actuatorRewriteWaves + 1) else actuatorRewriteWaves),
      actuatorBypassWaves' = (if (admitted) actuatorBypassWaves else (actuatorBypassWaves + 1)),
      hookAttached' = hookAttached, hookEnabled' = hookEnabled, rewriterInstalled' = rewriterInstalled, prevRewriterId' = prevRewriterId, activeRewriterId' = activeRewriterId, super32RewriterId' = super32RewriterId,
      kvCompactionEpoch' = kvCompactionEpoch, swaWindow' = swaWindow, actuatorRollbacks' = actuatorRollbacks, registeredPeers' = registeredPeers, maxPeers' = maxPeers, peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, unifiedTicksRun' = unifiedTicksRun, unifiedSelfHeals' = unifiedSelfHeals, unifiedRejected403' = unifiedRejected403, unifiedRejected400' = unifiedRejected400,
      unifiedPoisoned' = unifiedPoisoned, actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations, actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations, unifiedFirewallViolations' = unifiedFirewallViolations, unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
    }
  }

  action stepActuatorSetPosRollback(targetPos: int): bool = all {
    (targetPos >= 1),
    (targetPos <= kvLen),
    kvWriteEpoch' = (kvWriteEpoch + 1),
    kvCompactionEpoch' = (kvCompactionEpoch + 1),
    kvLen' = targetPos,
    actuatorRollbacks' = (actuatorRollbacks + 1),
    hookAttached' = hookAttached, hookEnabled' = hookEnabled, rewriterInstalled' = rewriterInstalled, prevRewriterId' = prevRewriterId, activeRewriterId' = activeRewriterId, super32RewriterId' = super32RewriterId,
    boundsWriteEpoch' = boundsWriteEpoch, boundsCompactionEpoch' = boundsCompactionEpoch, swaWindow' = swaWindow, actuatorRewriteWaves' = actuatorRewriteWaves, actuatorBypassWaves' = actuatorBypassWaves, registeredPeers' = registeredPeers,
    maxPeers' = maxPeers, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, unifiedTicksRun' = unifiedTicksRun, unifiedSelfHeals' = unifiedSelfHeals,
    unifiedRejected403' = unifiedRejected403, unifiedRejected400' = unifiedRejected400, unifiedPoisoned' = unifiedPoisoned, actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations, actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations, unifiedFirewallViolations' = unifiedFirewallViolations,
    unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
  }

  action stepUnifiedRegisterPeers(tenantDomain: int, quarantined: bool, addCount: int, validEndpoints: bool): bool = {
    val authFail = ((tenantDomain <= 0) or quarantined)
    val reqFail = (not(authFail) and or {
    (addCount <= 0),
    not(validEndpoints),
    ((registeredPeers + addCount) > maxPeers)
  })
    val admitted = (not(authFail) and not(reqFail))
    all {
      registeredPeers' = (if (admitted) (registeredPeers + addCount) else registeredPeers),
      unifiedRejected403' = (if (authFail) (unifiedRejected403 + 1) else unifiedRejected403),
      unifiedRejected400' = (if (reqFail) (unifiedRejected400 + 1) else unifiedRejected400),
      hookAttached' = hookAttached, hookEnabled' = hookEnabled, rewriterInstalled' = rewriterInstalled, prevRewriterId' = prevRewriterId, activeRewriterId' = activeRewriterId, super32RewriterId' = super32RewriterId,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, boundsWriteEpoch' = boundsWriteEpoch, boundsCompactionEpoch' = boundsCompactionEpoch, kvLen' = kvLen, swaWindow' = swaWindow,
      actuatorRewriteWaves' = actuatorRewriteWaves, actuatorBypassWaves' = actuatorBypassWaves, actuatorRollbacks' = actuatorRollbacks, maxPeers' = maxPeers, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs, unifiedTicksRun' = unifiedTicksRun, unifiedSelfHeals' = unifiedSelfHeals, unifiedPoisoned' = unifiedPoisoned, actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations, actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations,
      unifiedFirewallViolations' = unifiedFirewallViolations, unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
    }
  }

  action stepUnifiedTriggerTick(tenantDomain: int, quarantined: bool, peerHealthy: bool, baseBo: int): bool = {
    val authFail = ((tenantDomain <= 0) or quarantined)
    val nextFails = (if (authFail) peerConsecFailures else (if (peerHealthy) 0 else (peerConsecFailures + 1)))
    val rawBo = (if (authFail) peerBackoffMs else (if (peerHealthy) 0 else (if ((peerConsecFailures == 0)) baseBo else (peerBackoffMs * 2))))
    val nextBo = (if ((rawBo > peerMaxBackoffMs)) peerMaxBackoffMs else rawBo)
    val healed = and {
    not(authFail),
    peerHealthy,
    (peerConsecFailures > 0)
  }
    all {
      (baseBo >= 50),
      (baseBo <= peerMaxBackoffMs),
      peerConsecFailures' = nextFails,
      peerBackoffMs' = nextBo,
      unifiedTicksRun' = (if (authFail) unifiedTicksRun else (unifiedTicksRun + 1)),
      unifiedSelfHeals' = (if (healed) (unifiedSelfHeals + 1) else unifiedSelfHeals),
      unifiedRejected403' = (if (authFail) (unifiedRejected403 + 1) else unifiedRejected403),
      hookAttached' = hookAttached, hookEnabled' = hookEnabled, rewriterInstalled' = rewriterInstalled, prevRewriterId' = prevRewriterId, activeRewriterId' = activeRewriterId, super32RewriterId' = super32RewriterId,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, boundsWriteEpoch' = boundsWriteEpoch, boundsCompactionEpoch' = boundsCompactionEpoch, kvLen' = kvLen, swaWindow' = swaWindow,
      actuatorRewriteWaves' = actuatorRewriteWaves, actuatorBypassWaves' = actuatorBypassWaves, actuatorRollbacks' = actuatorRollbacks, registeredPeers' = registeredPeers, maxPeers' = maxPeers, peerMaxBackoffMs' = peerMaxBackoffMs,
      unifiedRejected400' = unifiedRejected400, unifiedPoisoned' = unifiedPoisoned, actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations, actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations, unifiedFirewallViolations' = unifiedFirewallViolations, unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
    }
  }

  action injectUncheckedMutant(newActiveRewriter: int, newRewriterInstalled: bool, newRegPeers: int, newPoisoned: int, batchEpochViol: int, rewriterLeakViol: int, firewallViol: int, capOrPoisonViol: int): bool = all {
    hookEnabled' = false,
    rewriterInstalled' = newRewriterInstalled,
    activeRewriterId' = newActiveRewriter,
    registeredPeers' = newRegPeers,
    unifiedPoisoned' = newPoisoned,
    actuatorBatchOrEpochViolations' = batchEpochViol,
    actuatorRewriterLeakViolations' = rewriterLeakViol,
    unifiedFirewallViolations' = firewallViol,
    unifiedPeerCapOrPoisonViolations' = capOrPoisonViol,
    hookAttached' = hookAttached, prevRewriterId' = prevRewriterId, super32RewriterId' = super32RewriterId, kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, boundsWriteEpoch' = boundsWriteEpoch,
    boundsCompactionEpoch' = boundsCompactionEpoch, kvLen' = kvLen, swaWindow' = swaWindow, actuatorRewriteWaves' = actuatorRewriteWaves, actuatorBypassWaves' = actuatorBypassWaves, actuatorRollbacks' = actuatorRollbacks,
    maxPeers' = maxPeers, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs, unifiedTicksRun' = unifiedTicksRun, unifiedSelfHeals' = unifiedSelfHeals,
    unifiedRejected403' = unifiedRejected403, unifiedRejected400' = unifiedRejected400,
  }

  action baseStep = any {
    stepAttachSuper32Hook,
    stepDisableOrUnwindSuper32Hook,
    {
      nondet batch = oneOf(Set(1, 4, 8))
      nondet syncBeforeDispatch = oneOf(Set(true, false))
      nondet isSwa = oneOf(Set(true, false))
      stepActuatorWave(batch, syncBeforeDispatch, isSwa)
    },
    stepActuatorSetPosRollback(64),
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet quarantined = oneOf(Set(true, false))
      nondet addCount = oneOf(Set(0, 2, 20))
      nondet validEndpoints = oneOf(Set(true, false))
      stepUnifiedRegisterPeers(tenantDomain, quarantined, addCount, validEndpoints)
    },
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet quarantined = oneOf(Set(true, false))
      nondet peerHealthy = oneOf(Set(true, false))
      stepUnifiedTriggerTick(tenantDomain, quarantined, peerHealthy, 250)
    },
  }

  val invActuatorBatchAndEpochSafe = and {
    (boundsWriteEpoch <= kvWriteEpoch),
    (boundsCompactionEpoch <= kvCompactionEpoch),
    (actuatorBatchOrEpochViolations == 0)
  }
  val invActuatorRewriterRestored = ((not(hookEnabled) implies (not(rewriterInstalled) and (activeRewriterId == prevRewriterId))) and (actuatorRewriterLeakViolations == 0))
  val invUnifiedFirewallSafe = (unifiedFirewallViolations == 0)
  val invUnifiedPeerCapAndZeroPoison = and {
    (registeredPeers >= 0),
    (registeredPeers <= maxPeers),
    (peerBackoffMs >= 0),
    (peerBackoffMs <= peerMaxBackoffMs),
    (unifiedPoisoned == 0),
    (unifiedPeerCapOrPoisonViolations == 0)
  }

  val invAll = all {
    invActuatorBatchAndEpochSafe,
    invActuatorRewriterRestored,
    invUnifiedFirewallSafe,
    invUnifiedPeerCapAndZeroPoison,
  }
}

module actuator_unified_plane {
  import actuator_unified_plane_base.*
  export actuator_unified_plane_base.*

  action step = baseStep
}

module neg_actuator_leaks_rewriter_on_disable {
  import actuator_unified_plane_base.*

  action stepDisableOrUnwindSuper32Hook__mut: bool = all {
    hookEnabled' = false,
    rewriterInstalled' = false,
    hookAttached' = hookAttached, prevRewriterId' = prevRewriterId, activeRewriterId' = activeRewriterId, super32RewriterId' = super32RewriterId, kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch,
    boundsWriteEpoch' = boundsWriteEpoch, boundsCompactionEpoch' = boundsCompactionEpoch, kvLen' = kvLen, swaWindow' = swaWindow, actuatorRewriteWaves' = actuatorRewriteWaves, actuatorBypassWaves' = actuatorBypassWaves,
    actuatorRollbacks' = actuatorRollbacks, registeredPeers' = registeredPeers, maxPeers' = maxPeers, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs, peerMaxBackoffMs' = peerMaxBackoffMs,
    unifiedTicksRun' = unifiedTicksRun, unifiedSelfHeals' = unifiedSelfHeals, unifiedRejected403' = unifiedRejected403, unifiedRejected400' = unifiedRejected400, unifiedPoisoned' = unifiedPoisoned, actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations,
    actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations, unifiedFirewallViolations' = unifiedFirewallViolations, unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
  }

  action step = any {
    stepAttachSuper32Hook,
    stepDisableOrUnwindSuper32Hook__mut,
    {
      nondet batch = oneOf(Set(1, 4, 8))
      nondet syncBeforeDispatch = oneOf(Set(true, false))
      nondet isSwa = oneOf(Set(true, false))
      stepActuatorWave(batch, syncBeforeDispatch, isSwa)
    },
    stepActuatorSetPosRollback(64),
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet quarantined = oneOf(Set(true, false))
      nondet addCount = oneOf(Set(0, 2, 20))
      nondet validEndpoints = oneOf(Set(true, false))
      stepUnifiedRegisterPeers(tenantDomain, quarantined, addCount, validEndpoints)
    },
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet quarantined = oneOf(Set(true, false))
      nondet peerHealthy = oneOf(Set(true, false))
      stepUnifiedTriggerTick(tenantDomain, quarantined, peerHealthy, 250)
    },
  }
}

module neg_unified_peer_cap_overflow {
  import actuator_unified_plane_base.*

  action stepUnifiedRegisterPeers__mut(tenantDomain: int, quarantined: bool, addCount: int, validEndpoints: bool): bool = {
    val authFail = ((tenantDomain <= 0) or quarantined)
    val reqFail = (not(authFail) and or {
    (addCount <= 0),
    not(validEndpoints),
    ((registeredPeers + addCount) > maxPeers)
  })
    val admitted = (not(authFail) and not(reqFail))
    all {
      registeredPeers' = (registeredPeers + addCount),
      unifiedRejected403' = (if (authFail) (unifiedRejected403 + 1) else unifiedRejected403),
      unifiedRejected400' = (if (reqFail) (unifiedRejected400 + 1) else unifiedRejected400),
      hookAttached' = hookAttached, hookEnabled' = hookEnabled, rewriterInstalled' = rewriterInstalled, prevRewriterId' = prevRewriterId, activeRewriterId' = activeRewriterId, super32RewriterId' = super32RewriterId,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, boundsWriteEpoch' = boundsWriteEpoch, boundsCompactionEpoch' = boundsCompactionEpoch, kvLen' = kvLen, swaWindow' = swaWindow,
      actuatorRewriteWaves' = actuatorRewriteWaves, actuatorBypassWaves' = actuatorBypassWaves, actuatorRollbacks' = actuatorRollbacks, maxPeers' = maxPeers, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs, unifiedTicksRun' = unifiedTicksRun, unifiedSelfHeals' = unifiedSelfHeals, unifiedPoisoned' = unifiedPoisoned, actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations, actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations,
      unifiedFirewallViolations' = unifiedFirewallViolations, unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
    }
  }

  action step = any {
    stepAttachSuper32Hook,
    stepDisableOrUnwindSuper32Hook,
    {
      nondet batch = oneOf(Set(1, 4, 8))
      nondet syncBeforeDispatch = oneOf(Set(true, false))
      nondet isSwa = oneOf(Set(true, false))
      stepActuatorWave(batch, syncBeforeDispatch, isSwa)
    },
    stepActuatorSetPosRollback(64),
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet quarantined = oneOf(Set(true, false))
      nondet addCount = oneOf(Set(0, 2, 20))
      nondet validEndpoints = oneOf(Set(true, false))
      stepUnifiedRegisterPeers__mut(tenantDomain, quarantined, addCount, validEndpoints)
    },
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet quarantined = oneOf(Set(true, false))
      nondet peerHealthy = oneOf(Set(true, false))
      stepUnifiedTriggerTick(tenantDomain, quarantined, peerHealthy, 250)
    },
  }
}

module neg_unified_unbounded_backoff {
  import actuator_unified_plane_base.*

  action stepUnifiedTriggerTick__mut(tenantDomain: int, quarantined: bool, peerHealthy: bool, baseBo: int): bool = {
    val authFail = ((tenantDomain <= 0) or quarantined)
    val nextFails = (if (authFail) peerConsecFailures else (if (peerHealthy) 0 else (peerConsecFailures + 1)))
    val rawBo = (if (authFail) peerBackoffMs else (if (peerHealthy) 0 else (if ((peerConsecFailures == 0)) baseBo else (peerBackoffMs * 2))))
    val nextBo = (if ((rawBo > peerMaxBackoffMs)) peerMaxBackoffMs else rawBo)
    val healed = and {
    not(authFail),
    peerHealthy,
    (peerConsecFailures > 0)
  }
    all {
      (baseBo >= 50),
      peerConsecFailures' = nextFails,
      peerBackoffMs' = rawBo,
      unifiedTicksRun' = (if (authFail) unifiedTicksRun else (unifiedTicksRun + 1)),
      unifiedSelfHeals' = (if (healed) (unifiedSelfHeals + 1) else unifiedSelfHeals),
      unifiedRejected403' = (if (authFail) (unifiedRejected403 + 1) else unifiedRejected403),
      hookAttached' = hookAttached, hookEnabled' = hookEnabled, rewriterInstalled' = rewriterInstalled, prevRewriterId' = prevRewriterId, activeRewriterId' = activeRewriterId, super32RewriterId' = super32RewriterId,
      kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, boundsWriteEpoch' = boundsWriteEpoch, boundsCompactionEpoch' = boundsCompactionEpoch, kvLen' = kvLen, swaWindow' = swaWindow,
      actuatorRewriteWaves' = actuatorRewriteWaves, actuatorBypassWaves' = actuatorBypassWaves, actuatorRollbacks' = actuatorRollbacks, registeredPeers' = registeredPeers, maxPeers' = maxPeers, peerMaxBackoffMs' = peerMaxBackoffMs,
      unifiedRejected400' = unifiedRejected400, unifiedPoisoned' = unifiedPoisoned, actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations, actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations, unifiedFirewallViolations' = unifiedFirewallViolations, unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
    }
  }

  action step = any {
    stepAttachSuper32Hook,
    stepDisableOrUnwindSuper32Hook,
    {
      nondet batch = oneOf(Set(1, 4, 8))
      nondet syncBeforeDispatch = oneOf(Set(true, false))
      nondet isSwa = oneOf(Set(true, false))
      stepActuatorWave(batch, syncBeforeDispatch, isSwa)
    },
    stepActuatorSetPosRollback(64),
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet quarantined = oneOf(Set(true, false))
      nondet addCount = oneOf(Set(0, 2, 20))
      nondet validEndpoints = oneOf(Set(true, false))
      stepUnifiedRegisterPeers(tenantDomain, quarantined, addCount, validEndpoints)
    },
    stepUnifiedTriggerTick__mut(1, false, false, 16000),
  }
}

module neg_actuator_bounds_ahead_of_kv {
  import actuator_unified_plane_base.*

  action stepAttachSuper32Hook__mut: bool = all {
    hookAttached' = true,
    hookEnabled' = true,
    rewriterInstalled' = true,
    prevRewriterId' = (if (rewriterInstalled) prevRewriterId else activeRewriterId),
    activeRewriterId' = super32RewriterId,
    boundsWriteEpoch' = (kvWriteEpoch + 1),
    boundsCompactionEpoch' = kvCompactionEpoch,
    super32RewriterId' = super32RewriterId, kvWriteEpoch' = kvWriteEpoch, kvCompactionEpoch' = kvCompactionEpoch, kvLen' = kvLen, swaWindow' = swaWindow, actuatorRewriteWaves' = actuatorRewriteWaves,
    actuatorBypassWaves' = actuatorBypassWaves, actuatorRollbacks' = actuatorRollbacks, registeredPeers' = registeredPeers, maxPeers' = maxPeers, peerConsecFailures' = peerConsecFailures, peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs, unifiedTicksRun' = unifiedTicksRun, unifiedSelfHeals' = unifiedSelfHeals, unifiedRejected403' = unifiedRejected403, unifiedRejected400' = unifiedRejected400, unifiedPoisoned' = unifiedPoisoned,
    actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations, actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations, unifiedFirewallViolations' = unifiedFirewallViolations, unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
  }

  action step = any {
    stepAttachSuper32Hook__mut,
    stepDisableOrUnwindSuper32Hook,
    {
      nondet batch = oneOf(Set(1, 4, 8))
      nondet syncBeforeDispatch = oneOf(Set(true, false))
      nondet isSwa = oneOf(Set(true, false))
      stepActuatorWave(batch, syncBeforeDispatch, isSwa)
    },
    stepActuatorSetPosRollback(64),
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet quarantined = oneOf(Set(true, false))
      nondet addCount = oneOf(Set(0, 2, 20))
      nondet validEndpoints = oneOf(Set(true, false))
      stepUnifiedRegisterPeers(tenantDomain, quarantined, addCount, validEndpoints)
    },
    {
      nondet tenantDomain = oneOf(Set(0, 1))
      nondet quarantined = oneOf(Set(true, false))
      nondet peerHealthy = oneOf(Set(true, false))
      stepUnifiedTriggerTick(tenantDomain, quarantined, peerHealthy, 250)
    },
  }
}

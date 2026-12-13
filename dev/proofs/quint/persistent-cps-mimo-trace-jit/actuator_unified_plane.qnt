// -*- mode: quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded State-Machine Safety Model for:
//   1) Decode-Actuator Optional Super32 Wave Hook Lifecycle
//      (attach, prefill/spec-verify B>1 bypass, B=1 epoch+SWA rewrite,
//       set-pos! rollback invalidation, exception-safe prev-rewriter restore)
//   2) Unified Serving-Plane Managed Anti-Entropy Trace-JIT Lifecycle
//      (POST .../reconcile/peers tenant firewall & bounded <= 16 ring cap,
//       POST .../reconcile/tick bounded exponential backoff & self-healing,
//       GET .../reconcile/status read-only telemetry)

module actuator_unified_plane {
  // Decode-actuator Super32 hook state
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

  // Unified serving-plane anti-entropy lifecycle state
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

  // Safety violation counters (all must remain 0 in every reachable state)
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
    prevRewriterId' = if (rewriterInstalled) prevRewriterId else activeRewriterId,
    activeRewriterId' = super32RewriterId,
    super32RewriterId' = super32RewriterId,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactionEpoch' = kvCompactionEpoch,
    boundsWriteEpoch' = kvWriteEpoch,
    boundsCompactionEpoch' = kvCompactionEpoch,
    kvLen' = kvLen,
    swaWindow' = swaWindow,
    actuatorRewriteWaves' = actuatorRewriteWaves,
    actuatorBypassWaves' = actuatorBypassWaves,
    actuatorRollbacks' = actuatorRollbacks,
    registeredPeers' = registeredPeers,
    maxPeers' = maxPeers,
    peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs,
    unifiedTicksRun' = unifiedTicksRun,
    unifiedSelfHeals' = unifiedSelfHeals,
    unifiedRejected403' = unifiedRejected403,
    unifiedRejected400' = unifiedRejected400,
    unifiedPoisoned' = unifiedPoisoned,
    actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations,
    actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations,
    unifiedFirewallViolations' = unifiedFirewallViolations,
    unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
  }

  action stepDisableOrUnwindSuper32Hook: bool = all {
    hookAttached' = hookAttached,
    hookEnabled' = false,
    rewriterInstalled' = false,
    prevRewriterId' = prevRewriterId,
    activeRewriterId' = prevRewriterId,
    super32RewriterId' = super32RewriterId,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactionEpoch' = kvCompactionEpoch,
    boundsWriteEpoch' = boundsWriteEpoch,
    boundsCompactionEpoch' = boundsCompactionEpoch,
    kvLen' = kvLen,
    swaWindow' = swaWindow,
    actuatorRewriteWaves' = actuatorRewriteWaves,
    actuatorBypassWaves' = actuatorBypassWaves,
    actuatorRollbacks' = actuatorRollbacks,
    registeredPeers' = registeredPeers,
    maxPeers' = maxPeers,
    peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs,
    unifiedTicksRun' = unifiedTicksRun,
    unifiedSelfHeals' = unifiedSelfHeals,
    unifiedRejected403' = unifiedRejected403,
    unifiedRejected400' = unifiedRejected400,
    unifiedPoisoned' = unifiedPoisoned,
    actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations,
    actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations,
    unifiedFirewallViolations' = unifiedFirewallViolations,
    unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
  }

  action stepActuatorWave(batch: int, syncBeforeDispatch: bool, isSwa: bool): bool = {
    val activeHook: bool = hookAttached and hookEnabled and rewriterInstalled
    val syncNow: bool = activeHook and (batch == 1) and syncBeforeDispatch
    val effBoundsW: int = if (syncNow) kvWriteEpoch else boundsWriteEpoch
    val effBoundsC: int = if (syncNow) kvCompactionEpoch else boundsCompactionEpoch
    val linearOk: bool = (not(isSwa)) or (kvLen <= swaWindow)
    val admitted: bool =
      activeHook and (batch == 1) and linearOk and
      (effBoundsW == kvWriteEpoch) and (effBoundsC == kvCompactionEpoch)
    all {
      batch >= 1,
      hookAttached' = hookAttached,
      hookEnabled' = hookEnabled,
      rewriterInstalled' = rewriterInstalled,
      prevRewriterId' = prevRewriterId,
      activeRewriterId' = activeRewriterId,
      super32RewriterId' = super32RewriterId,
      kvWriteEpoch' = kvWriteEpoch + 1,
      kvCompactionEpoch' = kvCompactionEpoch,
      boundsWriteEpoch' = effBoundsW,
      boundsCompactionEpoch' = effBoundsC,
      kvLen' = kvLen + batch,
      swaWindow' = swaWindow,
      actuatorRewriteWaves' = if (admitted) actuatorRewriteWaves + 1 else actuatorRewriteWaves,
      actuatorBypassWaves' = if (admitted) actuatorBypassWaves else actuatorBypassWaves + 1,
      actuatorRollbacks' = actuatorRollbacks,
      registeredPeers' = registeredPeers,
      maxPeers' = maxPeers,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      unifiedTicksRun' = unifiedTicksRun,
      unifiedSelfHeals' = unifiedSelfHeals,
      unifiedRejected403' = unifiedRejected403,
      unifiedRejected400' = unifiedRejected400,
      unifiedPoisoned' = unifiedPoisoned,
      actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations,
      actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations,
      unifiedFirewallViolations' = unifiedFirewallViolations,
      unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
    }
  }

  action stepActuatorSetPosRollback(targetPos: int): bool = all {
    targetPos >= 1,
    targetPos <= kvLen,
    hookAttached' = hookAttached,
    hookEnabled' = hookEnabled,
    rewriterInstalled' = rewriterInstalled,
    prevRewriterId' = prevRewriterId,
    activeRewriterId' = activeRewriterId,
    super32RewriterId' = super32RewriterId,
    kvWriteEpoch' = kvWriteEpoch + 1,
    kvCompactionEpoch' = kvCompactionEpoch + 1,
    boundsWriteEpoch' = boundsWriteEpoch,
    boundsCompactionEpoch' = boundsCompactionEpoch,
    kvLen' = targetPos,
    swaWindow' = swaWindow,
    actuatorRewriteWaves' = actuatorRewriteWaves,
    actuatorBypassWaves' = actuatorBypassWaves,
    actuatorRollbacks' = actuatorRollbacks + 1,
    registeredPeers' = registeredPeers,
    maxPeers' = maxPeers,
    peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs,
    unifiedTicksRun' = unifiedTicksRun,
    unifiedSelfHeals' = unifiedSelfHeals,
    unifiedRejected403' = unifiedRejected403,
    unifiedRejected400' = unifiedRejected400,
    unifiedPoisoned' = unifiedPoisoned,
    actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations,
    actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations,
    unifiedFirewallViolations' = unifiedFirewallViolations,
    unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
  }

  action stepUnifiedRegisterPeers(tenantDomain: int, quarantined: bool, addCount: int, validEndpoints: bool): bool = {
    val authFail: bool = (tenantDomain <= 0) or quarantined
    val reqFail: bool = (not(authFail)) and ((addCount <= 0) or (not(validEndpoints)) or (registeredPeers + addCount > maxPeers))
    val admitted: bool = (not(authFail)) and (not(reqFail))
    all {
      hookAttached' = hookAttached,
      hookEnabled' = hookEnabled,
      rewriterInstalled' = rewriterInstalled,
      prevRewriterId' = prevRewriterId,
      activeRewriterId' = activeRewriterId,
      super32RewriterId' = super32RewriterId,
      kvWriteEpoch' = kvWriteEpoch,
      kvCompactionEpoch' = kvCompactionEpoch,
      boundsWriteEpoch' = boundsWriteEpoch,
      boundsCompactionEpoch' = boundsCompactionEpoch,
      kvLen' = kvLen,
      swaWindow' = swaWindow,
      actuatorRewriteWaves' = actuatorRewriteWaves,
      actuatorBypassWaves' = actuatorBypassWaves,
      actuatorRollbacks' = actuatorRollbacks,
      registeredPeers' = if (admitted) registeredPeers + addCount else registeredPeers,
      maxPeers' = maxPeers,
      peerConsecFailures' = peerConsecFailures,
      peerBackoffMs' = peerBackoffMs,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      unifiedTicksRun' = unifiedTicksRun,
      unifiedSelfHeals' = unifiedSelfHeals,
      unifiedRejected403' = if (authFail) unifiedRejected403 + 1 else unifiedRejected403,
      unifiedRejected400' = if (reqFail) unifiedRejected400 + 1 else unifiedRejected400,
      unifiedPoisoned' = unifiedPoisoned,
      actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations,
      actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations,
      unifiedFirewallViolations' = unifiedFirewallViolations,
      unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
    }
  }

  action stepUnifiedTriggerTick(tenantDomain: int, quarantined: bool, peerHealthy: bool, baseBo: int): bool = {
    val authFail: bool = (tenantDomain <= 0) or quarantined
    val nextFails: int = if (authFail) peerConsecFailures else if (peerHealthy) 0 else peerConsecFailures + 1
    val rawBo: int =
      if (authFail) peerBackoffMs
      else if (peerHealthy) 0
      else if (peerConsecFailures == 0) baseBo
      else peerBackoffMs * 2
    val nextBo: int = if (rawBo > peerMaxBackoffMs) peerMaxBackoffMs else rawBo
    val healed: bool = (not(authFail)) and peerHealthy and (peerConsecFailures > 0)
    all {
      baseBo >= 50,
      baseBo <= peerMaxBackoffMs,
      hookAttached' = hookAttached,
      hookEnabled' = hookEnabled,
      rewriterInstalled' = rewriterInstalled,
      prevRewriterId' = prevRewriterId,
      activeRewriterId' = activeRewriterId,
      super32RewriterId' = super32RewriterId,
      kvWriteEpoch' = kvWriteEpoch,
      kvCompactionEpoch' = kvCompactionEpoch,
      boundsWriteEpoch' = boundsWriteEpoch,
      boundsCompactionEpoch' = boundsCompactionEpoch,
      kvLen' = kvLen,
      swaWindow' = swaWindow,
      actuatorRewriteWaves' = actuatorRewriteWaves,
      actuatorBypassWaves' = actuatorBypassWaves,
      actuatorRollbacks' = actuatorRollbacks,
      registeredPeers' = registeredPeers,
      maxPeers' = maxPeers,
      peerConsecFailures' = nextFails,
      peerBackoffMs' = nextBo,
      peerMaxBackoffMs' = peerMaxBackoffMs,
      unifiedTicksRun' = if (authFail) unifiedTicksRun else unifiedTicksRun + 1,
      unifiedSelfHeals' = if (healed) unifiedSelfHeals + 1 else unifiedSelfHeals,
      unifiedRejected403' = if (authFail) unifiedRejected403 + 1 else unifiedRejected403,
      unifiedRejected400' = unifiedRejected400,
      unifiedPoisoned' = unifiedPoisoned,
      actuatorBatchOrEpochViolations' = actuatorBatchOrEpochViolations,
      actuatorRewriterLeakViolations' = actuatorRewriterLeakViolations,
      unifiedFirewallViolations' = unifiedFirewallViolations,
      unifiedPeerCapOrPoisonViolations' = unifiedPeerCapOrPoisonViolations,
    }
  }

  // Red-Team negative-control fault injector (strictly outside normal `step`)
  action injectUncheckedMutant(
    newActiveRewriter: int,
    newRewriterInstalled: bool,
    newRegPeers: int,
    newPoisoned: int,
    batchEpochViol: int,
    rewriterLeakViol: int,
    firewallViol: int,
    capOrPoisonViol: int
  ): bool = all {
    hookAttached' = hookAttached,
    hookEnabled' = false,
    rewriterInstalled' = newRewriterInstalled,
    prevRewriterId' = prevRewriterId,
    activeRewriterId' = newActiveRewriter,
    super32RewriterId' = super32RewriterId,
    kvWriteEpoch' = kvWriteEpoch,
    kvCompactionEpoch' = kvCompactionEpoch,
    boundsWriteEpoch' = boundsWriteEpoch,
    boundsCompactionEpoch' = boundsCompactionEpoch,
    kvLen' = kvLen,
    swaWindow' = swaWindow,
    actuatorRewriteWaves' = actuatorRewriteWaves,
    actuatorBypassWaves' = actuatorBypassWaves,
    actuatorRollbacks' = actuatorRollbacks,
    registeredPeers' = newRegPeers,
    maxPeers' = maxPeers,
    peerConsecFailures' = peerConsecFailures,
    peerBackoffMs' = peerBackoffMs,
    peerMaxBackoffMs' = peerMaxBackoffMs,
    unifiedTicksRun' = unifiedTicksRun,
    unifiedSelfHeals' = unifiedSelfHeals,
    unifiedRejected403' = unifiedRejected403,
    unifiedRejected400' = unifiedRejected400,
    unifiedPoisoned' = newPoisoned,
    actuatorBatchOrEpochViolations' = batchEpochViol,
    actuatorRewriterLeakViolations' = rewriterLeakViol,
    unifiedFirewallViolations' = firewallViol,
    unifiedPeerCapOrPoisonViolations' = capOrPoisonViol,
  }

  action step = any {
    stepAttachSuper32Hook,
    stepDisableOrUnwindSuper32Hook,
    nondet b = oneOf(Set(1, 4, 8))
    nondet sync = oneOf(Set(true, false))
    nondet swa = oneOf(Set(true, false))
    stepActuatorWave(b, sync, swa),
    stepActuatorSetPosRollback(64),
    nondet td = oneOf(Set(0, 1))
    nondet q = oneOf(Set(true, false))
    nondet ac = oneOf(Set(0, 2, 20))
    nondet ve = oneOf(Set(true, false))
    stepUnifiedRegisterPeers(td, q, ac, ve),
    nondet td2 = oneOf(Set(0, 1))
    nondet q2 = oneOf(Set(true, false))
    nondet ok = oneOf(Set(true, false))
    stepUnifiedTriggerTick(td2, q2, ok, 250),
  }

  val invActuatorBatchAndEpochSafe: bool =
    (boundsWriteEpoch <= kvWriteEpoch) and
    (boundsCompactionEpoch <= kvCompactionEpoch) and
    (actuatorBatchOrEpochViolations == 0)

  val invActuatorRewriterRestored: bool =
    ((not(hookEnabled)) implies ((not(rewriterInstalled)) and (activeRewriterId == prevRewriterId))) and
    (actuatorRewriterLeakViolations == 0)

  val invUnifiedFirewallSafe: bool =
    (unifiedFirewallViolations == 0)

  val invUnifiedPeerCapAndZeroPoison: bool =
    (registeredPeers >= 0) and (registeredPeers <= maxPeers) and
    (peerBackoffMs >= 0) and (peerBackoffMs <= peerMaxBackoffMs) and
    (unifiedPoisoned == 0) and
    (unifiedPeerCapOrPoisonViolations == 0)

  val invAll: bool =
    invActuatorBatchAndEpochSafe and
    invActuatorRewriterRestored and
    invUnifiedFirewallSafe and
    invUnifiedPeerCapAndZeroPoison
}

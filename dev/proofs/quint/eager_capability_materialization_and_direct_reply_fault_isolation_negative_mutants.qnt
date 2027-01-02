// Eager Capability Prototype Materialization and Fault-Isolated Direct-Reply
// Callback Observability Red-Blue Model.
//
// Positive model (`stepSafe`) satisfies `InvSafe` across all bounded runs.
// Five adversarial negative mutants (`stepMut1..stepMut5`) MUST violate `InvSafe`:
//   - stepMut1: Publish capability prototype without eager slot materialization
//   - stepMut2: Static default host port prototype stays cold and races across threads
//   - stepMut3: Scoped override prototype bound without eager materialization
//   - stepMut4: Direct-reply callback exception silently swallowed (0 fault count)
//   - stepMut5: Direct-reply callback exception escapes and kills wire receiver loop

module eager_capability_materialization_and_direct_reply_fault_isolation_negative_mutants {
  var capMaterialized: bool
  var capPublished: bool
  var defaultProtosMaterialized: bool
  var overrideMaterialized: bool
  var slotRaceFaults: int

  var rxLoopAlive: bool
  var callbackFaultsRaised: int
  var callbackFaultsObserved: int
  var callbackFaultsSilenced: int

  val InvSafe = and {
    (not(capPublished) or capMaterialized),
    defaultProtosMaterialized,
    overrideMaterialized,
    slotRaceFaults == 0,
    rxLoopAlive,
    callbackFaultsSilenced == 0,
    callbackFaultsObserved == callbackFaultsRaised
  }

  action init = all {
    capMaterialized' = true,
    capPublished' = true,
    defaultProtosMaterialized' = true,
    overrideMaterialized' = true,
    slotRaceFaults' = 0,
    rxLoopAlive' = true,
    callbackFaultsRaised' = 0,
    callbackFaultsObserved' = 0,
    callbackFaultsSilenced' = 0
  }

  action publishMaterializedCap = all {
    capMaterialized' = true,
    capPublished' = true,
    defaultProtosMaterialized' = defaultProtosMaterialized,
    overrideMaterialized' = true,
    slotRaceFaults' = slotRaceFaults,
    rxLoopAlive' = rxLoopAlive,
    callbackFaultsRaised' = callbackFaultsRaised,
    callbackFaultsObserved' = callbackFaultsObserved,
    callbackFaultsSilenced' = callbackFaultsSilenced
  }

  action concurrentMultiThreadCapRead = all {
    capMaterialized' = capMaterialized,
    capPublished' = capPublished,
    defaultProtosMaterialized' = defaultProtosMaterialized,
    overrideMaterialized' = overrideMaterialized,
    slotRaceFaults' = if (and(and(capMaterialized, defaultProtosMaterialized), overrideMaterialized)) slotRaceFaults else slotRaceFaults + 1,
    rxLoopAlive' = rxLoopAlive,
    callbackFaultsRaised' = callbackFaultsRaised,
    callbackFaultsObserved' = callbackFaultsObserved,
    callbackFaultsSilenced' = callbackFaultsSilenced
  }

  action directReplyCallbackFaultObserved = all {
    capMaterialized' = capMaterialized,
    capPublished' = capPublished,
    defaultProtosMaterialized' = defaultProtosMaterialized,
    overrideMaterialized' = overrideMaterialized,
    slotRaceFaults' = slotRaceFaults,
    rxLoopAlive' = rxLoopAlive,
    callbackFaultsRaised' = callbackFaultsRaised + 1,
    callbackFaultsObserved' = callbackFaultsObserved + 1,
    callbackFaultsSilenced' = callbackFaultsSilenced
  }

  action stepSafe = any {
    publishMaterializedCap,
    concurrentMultiThreadCapRead,
    directReplyCallbackFaultObserved
  }

  // NEG 1: Register or update capability prototype without eager slot materialization
  action mutPublishUnmaterializedCap = all {
    capMaterialized' = false,
    capPublished' = true,
    defaultProtosMaterialized' = defaultProtosMaterialized,
    overrideMaterialized' = overrideMaterialized,
    slotRaceFaults' = slotRaceFaults,
    rxLoopAlive' = rxLoopAlive,
    callbackFaultsRaised' = callbackFaultsRaised,
    callbackFaultsObserved' = callbackFaultsObserved,
    callbackFaultsSilenced' = callbackFaultsSilenced
  }

  action stepMut1 = any {
    stepSafe,
    mutPublishUnmaterializedCap
  }

  // NEG 2: Static default host port prototype stays lazy at load and races across threads
  action mutColdDefaultProtoRace = all {
    capMaterialized' = capMaterialized,
    capPublished' = capPublished,
    defaultProtosMaterialized' = false,
    overrideMaterialized' = overrideMaterialized,
    slotRaceFaults' = slotRaceFaults + 1,
    rxLoopAlive' = rxLoopAlive,
    callbackFaultsRaised' = callbackFaultsRaised,
    callbackFaultsObserved' = callbackFaultsObserved,
    callbackFaultsSilenced' = callbackFaultsSilenced
  }

  action stepMut2 = any {
    stepSafe,
    mutColdDefaultProtoRace
  }

  // NEG 3: Scoped capability override bound without eager slot materialization
  action mutUnmaterializedScopedOverride = all {
    capMaterialized' = capMaterialized,
    capPublished' = capPublished,
    defaultProtosMaterialized' = defaultProtosMaterialized,
    overrideMaterialized' = false,
    slotRaceFaults' = slotRaceFaults,
    rxLoopAlive' = rxLoopAlive,
    callbackFaultsRaised' = callbackFaultsRaised,
    callbackFaultsObserved' = callbackFaultsObserved,
    callbackFaultsSilenced' = callbackFaultsSilenced
  }

  action stepMut3 = any {
    stepSafe,
    mutUnmaterializedScopedOverride
  }

  // NEG 4: DirectReplyPeer callback exception silently swallowed with `with-catch void`
  action mutSilentCallbackSwallow = all {
    capMaterialized' = capMaterialized,
    capPublished' = capPublished,
    defaultProtosMaterialized' = defaultProtosMaterialized,
    overrideMaterialized' = overrideMaterialized,
    slotRaceFaults' = slotRaceFaults,
    rxLoopAlive' = rxLoopAlive,
    callbackFaultsRaised' = callbackFaultsRaised + 1,
    callbackFaultsObserved' = callbackFaultsObserved,
    callbackFaultsSilenced' = callbackFaultsSilenced + 1
  }

  action stepMut4 = any {
    stepSafe,
    mutSilentCallbackSwallow
  }

  // NEG 5: DirectReplyPeer callback exception escapes uncaught and kills wire receiver thread
  action mutUncaughtCallbackKillsRxLoop = all {
    capMaterialized' = capMaterialized,
    capPublished' = capPublished,
    defaultProtosMaterialized' = defaultProtosMaterialized,
    overrideMaterialized' = overrideMaterialized,
    slotRaceFaults' = slotRaceFaults,
    rxLoopAlive' = false,
    callbackFaultsRaised' = callbackFaultsRaised + 1,
    callbackFaultsObserved' = callbackFaultsObserved + 1,
    callbackFaultsSilenced' = callbackFaultsSilenced
  }

  action stepMut5 = any {
    stepSafe,
    mutUncaughtCallbackKillsRxLoop
  }
}

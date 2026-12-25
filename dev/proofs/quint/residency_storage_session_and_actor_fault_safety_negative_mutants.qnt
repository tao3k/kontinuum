// Residency Storage, Session, and Actor Fault Safety — Negative Mutants
//
// Models strictly living invariants for:
//   1. Atomic temp-file cleanup & domain teardown fault accounting (zero silent swallow)
//   2. Shadow-anchor independent child teardown (tier-cascade fault does not skip comp-fabric)
//   3. Cross-thread KV-disk atomic res-box single-take handoff (zero double release)
//   4. Idempotent exact-once actor/session close under CAS gate
//   5. Eager POO prototype & factory materialization before SMP publication

module residency_storage_session_and_actor_fault_safety_negative_mutants {
  var tmpCleanupFaults: int
  var tmpCleanupObserved: int
  var shadowClosed: bool
  var tierCascadeClosed: bool
  var compFabricClosed: bool
  var shadowTeardownFaults: int
  var shadowTeardownObserved: int
  var hydrateProduced: bool
  var hydratePresent: bool
  var hydrateTakes: int
  var diskWaitFaults: int
  var diskWaitObserved: int
  var streamOpFaults: int
  var streamOpObserved: int
  var actorClosed: bool
  var actorCloseExecutions: int
  var actorFaults: int
  var actorObserved: int
  var protoMaterialized: bool
  var publishedRef: bool
  var concurrentReads: int
  var unforcedReadRaces: int

  action init = all {
    tmpCleanupFaults' = 0,
    tmpCleanupObserved' = 0,
    shadowClosed' = false,
    tierCascadeClosed' = false,
    compFabricClosed' = false,
    shadowTeardownFaults' = 0,
    shadowTeardownObserved' = 0,
    hydrateProduced' = false,
    hydratePresent' = false,
    hydrateTakes' = 0,
    diskWaitFaults' = 0,
    diskWaitObserved' = 0,
    streamOpFaults' = 0,
    streamOpObserved' = 0,
    actorClosed' = false,
    actorCloseExecutions' = 0,
    actorFaults' = 0,
    actorObserved' = 0,
    protoMaterialized' = false,
    publishedRef' = false,
    concurrentReads' = 0,
    unforcedReadRaces' = 0,
  }

  action stepTmpCleanup(faulted: bool): bool = all {
    tmpCleanupFaults' = tmpCleanupFaults + (if (faulted) 1 else 0),
    tmpCleanupObserved' = tmpCleanupObserved + (if (faulted) 1 else 0),
    shadowClosed' = shadowClosed,
    tierCascadeClosed' = tierCascadeClosed,
    compFabricClosed' = compFabricClosed,
    shadowTeardownFaults' = shadowTeardownFaults,
    shadowTeardownObserved' = shadowTeardownObserved,
    hydrateProduced' = hydrateProduced,
    hydratePresent' = hydratePresent,
    hydrateTakes' = hydrateTakes,
    diskWaitFaults' = diskWaitFaults,
    diskWaitObserved' = diskWaitObserved,
    streamOpFaults' = streamOpFaults,
    streamOpObserved' = streamOpObserved,
    actorClosed' = actorClosed,
    actorCloseExecutions' = actorCloseExecutions,
    actorFaults' = actorFaults,
    actorObserved' = actorObserved,
    protoMaterialized' = protoMaterialized,
    publishedRef' = publishedRef,
    concurrentReads' = concurrentReads,
    unforcedReadRaces' = unforcedReadRaces,
  }

  action stepShadowClose(tierFault: bool, compFault: bool): bool = all {
    not(shadowClosed),
    tmpCleanupFaults' = tmpCleanupFaults,
    tmpCleanupObserved' = tmpCleanupObserved,
    shadowClosed' = true,
    tierCascadeClosed' = true,
    compFabricClosed' = true,
    shadowTeardownFaults' = shadowTeardownFaults + (if (tierFault) 1 else 0) + (if (compFault) 1 else 0),
    shadowTeardownObserved' = shadowTeardownObserved + (if (tierFault) 1 else 0) + (if (compFault) 1 else 0),
    hydrateProduced' = hydrateProduced,
    hydratePresent' = hydratePresent,
    hydrateTakes' = hydrateTakes,
    diskWaitFaults' = diskWaitFaults,
    diskWaitObserved' = diskWaitObserved,
    streamOpFaults' = streamOpFaults,
    streamOpObserved' = streamOpObserved,
    actorClosed' = actorClosed,
    actorCloseExecutions' = actorCloseExecutions,
    actorFaults' = actorFaults,
    actorObserved' = actorObserved,
    protoMaterialized' = protoMaterialized,
    publishedRef' = publishedRef,
    concurrentReads' = concurrentReads,
    unforcedReadRaces' = unforcedReadRaces,
  }

  action stepHydratePublish = all {
    not(hydrateProduced),
    tmpCleanupFaults' = tmpCleanupFaults,
    tmpCleanupObserved' = tmpCleanupObserved,
    shadowClosed' = shadowClosed,
    tierCascadeClosed' = tierCascadeClosed,
    compFabricClosed' = compFabricClosed,
    shadowTeardownFaults' = shadowTeardownFaults,
    shadowTeardownObserved' = shadowTeardownObserved,
    hydrateProduced' = true,
    hydratePresent' = true,
    hydrateTakes' = hydrateTakes,
    diskWaitFaults' = diskWaitFaults,
    diskWaitObserved' = diskWaitObserved,
    streamOpFaults' = streamOpFaults,
    streamOpObserved' = streamOpObserved,
    actorClosed' = actorClosed,
    actorCloseExecutions' = actorCloseExecutions,
    actorFaults' = actorFaults,
    actorObserved' = actorObserved,
    protoMaterialized' = protoMaterialized,
    publishedRef' = publishedRef,
    concurrentReads' = concurrentReads,
    unforcedReadRaces' = unforcedReadRaces,
  }

  action stepHydrateAtomicTake(waitFault: bool): bool = all {
    hydratePresent,
    tmpCleanupFaults' = tmpCleanupFaults,
    tmpCleanupObserved' = tmpCleanupObserved,
    shadowClosed' = shadowClosed,
    tierCascadeClosed' = tierCascadeClosed,
    compFabricClosed' = compFabricClosed,
    shadowTeardownFaults' = shadowTeardownFaults,
    shadowTeardownObserved' = shadowTeardownObserved,
    hydrateProduced' = hydrateProduced,
    hydratePresent' = false,
    hydrateTakes' = hydrateTakes + 1,
    diskWaitFaults' = diskWaitFaults + (if (waitFault) 1 else 0),
    diskWaitObserved' = diskWaitObserved + (if (waitFault) 1 else 0),
    streamOpFaults' = streamOpFaults,
    streamOpObserved' = streamOpObserved,
    actorClosed' = actorClosed,
    actorCloseExecutions' = actorCloseExecutions,
    actorFaults' = actorFaults,
    actorObserved' = actorObserved,
    protoMaterialized' = protoMaterialized,
    publishedRef' = publishedRef,
    concurrentReads' = concurrentReads,
    unforcedReadRaces' = unforcedReadRaces,
  }

  action stepStreamOp(faulted: bool): bool = all {
    tmpCleanupFaults' = tmpCleanupFaults,
    tmpCleanupObserved' = tmpCleanupObserved,
    shadowClosed' = shadowClosed,
    tierCascadeClosed' = tierCascadeClosed,
    compFabricClosed' = compFabricClosed,
    shadowTeardownFaults' = shadowTeardownFaults,
    shadowTeardownObserved' = shadowTeardownObserved,
    hydrateProduced' = hydrateProduced,
    hydratePresent' = hydratePresent,
    hydrateTakes' = hydrateTakes,
    diskWaitFaults' = diskWaitFaults,
    diskWaitObserved' = diskWaitObserved,
    streamOpFaults' = streamOpFaults + (if (faulted) 1 else 0),
    streamOpObserved' = streamOpObserved + (if (faulted) 1 else 0),
    actorClosed' = actorClosed,
    actorCloseExecutions' = actorCloseExecutions,
    actorFaults' = actorFaults,
    actorObserved' = actorObserved,
    protoMaterialized' = protoMaterialized,
    publishedRef' = publishedRef,
    concurrentReads' = concurrentReads,
    unforcedReadRaces' = unforcedReadRaces,
  }

  action stepActorCloseOnce(stopFault: bool, joinFault: bool): bool = all {
    not(actorClosed),
    tmpCleanupFaults' = tmpCleanupFaults,
    tmpCleanupObserved' = tmpCleanupObserved,
    shadowClosed' = shadowClosed,
    tierCascadeClosed' = tierCascadeClosed,
    compFabricClosed' = compFabricClosed,
    shadowTeardownFaults' = shadowTeardownFaults,
    shadowTeardownObserved' = shadowTeardownObserved,
    hydrateProduced' = hydrateProduced,
    hydratePresent' = hydratePresent,
    hydrateTakes' = hydrateTakes,
    diskWaitFaults' = diskWaitFaults,
    diskWaitObserved' = diskWaitObserved,
    streamOpFaults' = streamOpFaults,
    streamOpObserved' = streamOpObserved,
    actorClosed' = true,
    actorCloseExecutions' = actorCloseExecutions + 1,
    actorFaults' = actorFaults + (if (stopFault) 1 else 0) + (if (joinFault) 1 else 0),
    actorObserved' = actorObserved + (if (stopFault) 1 else 0) + (if (joinFault) 1 else 0),
    protoMaterialized' = protoMaterialized,
    publishedRef' = publishedRef,
    concurrentReads' = concurrentReads,
    unforcedReadRaces' = unforcedReadRaces,
  }

  action stepActorReply(faulted: bool): bool = all {
    tmpCleanupFaults' = tmpCleanupFaults,
    tmpCleanupObserved' = tmpCleanupObserved,
    shadowClosed' = shadowClosed,
    tierCascadeClosed' = tierCascadeClosed,
    compFabricClosed' = compFabricClosed,
    shadowTeardownFaults' = shadowTeardownFaults,
    shadowTeardownObserved' = shadowTeardownObserved,
    hydrateProduced' = hydrateProduced,
    hydratePresent' = hydratePresent,
    hydrateTakes' = hydrateTakes,
    diskWaitFaults' = diskWaitFaults,
    diskWaitObserved' = diskWaitObserved,
    streamOpFaults' = streamOpFaults,
    streamOpObserved' = streamOpObserved,
    actorClosed' = actorClosed,
    actorCloseExecutions' = actorCloseExecutions,
    actorFaults' = actorFaults + (if (faulted) 1 else 0),
    actorObserved' = actorObserved + (if (faulted) 1 else 0),
    protoMaterialized' = protoMaterialized,
    publishedRef' = publishedRef,
    concurrentReads' = concurrentReads,
    unforcedReadRaces' = unforcedReadRaces,
  }

  action stepMaterializeProto = all {
    not(protoMaterialized),
    tmpCleanupFaults' = tmpCleanupFaults,
    tmpCleanupObserved' = tmpCleanupObserved,
    shadowClosed' = shadowClosed,
    tierCascadeClosed' = tierCascadeClosed,
    compFabricClosed' = compFabricClosed,
    shadowTeardownFaults' = shadowTeardownFaults,
    shadowTeardownObserved' = shadowTeardownObserved,
    hydrateProduced' = hydrateProduced,
    hydratePresent' = hydratePresent,
    hydrateTakes' = hydrateTakes,
    diskWaitFaults' = diskWaitFaults,
    diskWaitObserved' = diskWaitObserved,
    streamOpFaults' = streamOpFaults,
    streamOpObserved' = streamOpObserved,
    actorClosed' = actorClosed,
    actorCloseExecutions' = actorCloseExecutions,
    actorFaults' = actorFaults,
    actorObserved' = actorObserved,
    protoMaterialized' = true,
    publishedRef' = publishedRef,
    concurrentReads' = concurrentReads,
    unforcedReadRaces' = unforcedReadRaces,
  }

  action stepPublishProto = all {
    protoMaterialized,
    tmpCleanupFaults' = tmpCleanupFaults,
    tmpCleanupObserved' = tmpCleanupObserved,
    shadowClosed' = shadowClosed,
    tierCascadeClosed' = tierCascadeClosed,
    compFabricClosed' = compFabricClosed,
    shadowTeardownFaults' = shadowTeardownFaults,
    shadowTeardownObserved' = shadowTeardownObserved,
    hydrateProduced' = hydrateProduced,
    hydratePresent' = hydratePresent,
    hydrateTakes' = hydrateTakes,
    diskWaitFaults' = diskWaitFaults,
    diskWaitObserved' = diskWaitObserved,
    streamOpFaults' = streamOpFaults,
    streamOpObserved' = streamOpObserved,
    actorClosed' = actorClosed,
    actorCloseExecutions' = actorCloseExecutions,
    actorFaults' = actorFaults,
    actorObserved' = actorObserved,
    protoMaterialized' = protoMaterialized,
    publishedRef' = true,
    concurrentReads' = concurrentReads,
    unforcedReadRaces' = unforcedReadRaces,
  }

  action stepConcurrentRead = all {
    publishedRef,
    tmpCleanupFaults' = tmpCleanupFaults,
    tmpCleanupObserved' = tmpCleanupObserved,
    shadowClosed' = shadowClosed,
    tierCascadeClosed' = tierCascadeClosed,
    compFabricClosed' = compFabricClosed,
    shadowTeardownFaults' = shadowTeardownFaults,
    shadowTeardownObserved' = shadowTeardownObserved,
    hydrateProduced' = hydrateProduced,
    hydratePresent' = hydratePresent,
    hydrateTakes' = hydrateTakes,
    diskWaitFaults' = diskWaitFaults,
    diskWaitObserved' = diskWaitObserved,
    streamOpFaults' = streamOpFaults,
    streamOpObserved' = streamOpObserved,
    actorClosed' = actorClosed,
    actorCloseExecutions' = actorCloseExecutions,
    actorFaults' = actorFaults,
    actorObserved' = actorObserved,
    protoMaterialized' = protoMaterialized,
    publishedRef' = publishedRef,
    concurrentReads' = concurrentReads + 1,
    unforcedReadRaces' = unforcedReadRaces + (if (protoMaterialized) 0 else 1),
  }

  action step = any {
    stepTmpCleanup(false),
    stepTmpCleanup(true),
    stepShadowClose(false, false),
    stepShadowClose(true, false),
    stepShadowClose(false, true),
    stepShadowClose(true, true),
    stepHydratePublish,
    stepHydrateAtomicTake(false),
    stepHydrateAtomicTake(true),
    stepStreamOp(false),
    stepStreamOp(true),
    stepActorCloseOnce(false, false),
    stepActorCloseOnce(true, false),
    stepActorCloseOnce(true, true),
    stepActorReply(false),
    stepActorReply(true),
    stepMaterializeProto,
    stepPublishProto,
    stepConcurrentRead,
  }

  // --- Negative Mutants (adversarial regressions) ---

  // Mut1: Silent swallow of temp-file cleanup fault (observed without counter increment)
  action stepMut1 = any {
    step,
    all {
      tmpCleanupFaults' = tmpCleanupFaults,
      tmpCleanupObserved' = tmpCleanupObserved + 1,
      shadowClosed' = shadowClosed,
      tierCascadeClosed' = tierCascadeClosed,
      compFabricClosed' = compFabricClosed,
      shadowTeardownFaults' = shadowTeardownFaults,
      shadowTeardownObserved' = shadowTeardownObserved,
      hydrateProduced' = hydrateProduced,
      hydratePresent' = hydratePresent,
      hydrateTakes' = hydrateTakes,
      diskWaitFaults' = diskWaitFaults,
      diskWaitObserved' = diskWaitObserved,
      streamOpFaults' = streamOpFaults,
      streamOpObserved' = streamOpObserved,
      actorClosed' = actorClosed,
      actorCloseExecutions' = actorCloseExecutions,
      actorFaults' = actorFaults,
      actorObserved' = actorObserved,
      protoMaterialized' = protoMaterialized,
      publishedRef' = publishedRef,
      concurrentReads' = concurrentReads,
      unforcedReadRaces' = unforcedReadRaces,
    }
  }

  // Mut2: Shadow-anchor close short-circuits compFabric close when tierCascade faults
  action stepMut2 = any {
    step,
    all {
      not(shadowClosed),
      tmpCleanupFaults' = tmpCleanupFaults,
      tmpCleanupObserved' = tmpCleanupObserved,
      shadowClosed' = true,
      tierCascadeClosed' = true,
      compFabricClosed' = false,
      shadowTeardownFaults' = shadowTeardownFaults + 1,
      shadowTeardownObserved' = shadowTeardownObserved + 1,
      hydrateProduced' = hydrateProduced,
      hydratePresent' = hydratePresent,
      hydrateTakes' = hydrateTakes,
      diskWaitFaults' = diskWaitFaults,
      diskWaitObserved' = diskWaitObserved,
      streamOpFaults' = streamOpFaults,
      streamOpObserved' = streamOpObserved,
      actorClosed' = actorClosed,
      actorCloseExecutions' = actorCloseExecutions,
      actorFaults' = actorFaults,
      actorObserved' = actorObserved,
      protoMaterialized' = protoMaterialized,
      publishedRef' = publishedRef,
      concurrentReads' = concurrentReads,
      unforcedReadRaces' = unforcedReadRaces,
    }
  }

  // Mut3: Non-atomic res-box allows double take / double release of hydrated sequence
  action stepMut3 = any {
    step,
    all {
      hydrateProduced,
      tmpCleanupFaults' = tmpCleanupFaults,
      tmpCleanupObserved' = tmpCleanupObserved,
      shadowClosed' = shadowClosed,
      tierCascadeClosed' = tierCascadeClosed,
      compFabricClosed' = compFabricClosed,
      shadowTeardownFaults' = shadowTeardownFaults,
      shadowTeardownObserved' = shadowTeardownObserved,
      hydrateProduced' = hydrateProduced,
      hydratePresent' = hydratePresent,
      hydrateTakes' = hydrateTakes + 1,
      diskWaitFaults' = diskWaitFaults,
      diskWaitObserved' = diskWaitObserved,
      streamOpFaults' = streamOpFaults,
      streamOpObserved' = streamOpObserved,
      actorClosed' = actorClosed,
      actorCloseExecutions' = actorCloseExecutions,
      actorFaults' = actorFaults,
      actorObserved' = actorObserved,
      protoMaterialized' = protoMaterialized,
      publishedRef' = publishedRef,
      concurrentReads' = concurrentReads,
      unforcedReadRaces' = unforcedReadRaces,
    }
  }

  // Mut4: Actor/session close omits idempotent CAS gate, executing teardown twice
  action stepMut4 = any {
    step,
    all {
      actorClosed,
      tmpCleanupFaults' = tmpCleanupFaults,
      tmpCleanupObserved' = tmpCleanupObserved,
      shadowClosed' = shadowClosed,
      tierCascadeClosed' = tierCascadeClosed,
      compFabricClosed' = compFabricClosed,
      shadowTeardownFaults' = shadowTeardownFaults,
      shadowTeardownObserved' = shadowTeardownObserved,
      hydrateProduced' = hydrateProduced,
      hydratePresent' = hydratePresent,
      hydrateTakes' = hydrateTakes,
      diskWaitFaults' = diskWaitFaults,
      diskWaitObserved' = diskWaitObserved,
      streamOpFaults' = streamOpFaults,
      streamOpObserved' = streamOpObserved,
      actorClosed' = true,
      actorCloseExecutions' = actorCloseExecutions + 1,
      actorFaults' = actorFaults,
      actorObserved' = actorObserved,
      protoMaterialized' = protoMaterialized,
      publishedRef' = publishedRef,
      concurrentReads' = concurrentReads,
      unforcedReadRaces' = unforcedReadRaces,
    }
  }

  // Mut5: Lazy POO factory publishes unforced prototype before concurrent SMP read
  action stepMut5 = any {
    step,
    all {
      not(protoMaterialized),
      tmpCleanupFaults' = tmpCleanupFaults,
      tmpCleanupObserved' = tmpCleanupObserved,
      shadowClosed' = shadowClosed,
      tierCascadeClosed' = tierCascadeClosed,
      compFabricClosed' = compFabricClosed,
      shadowTeardownFaults' = shadowTeardownFaults,
      shadowTeardownObserved' = shadowTeardownObserved,
      hydrateProduced' = hydrateProduced,
      hydratePresent' = hydratePresent,
      hydrateTakes' = hydrateTakes,
      diskWaitFaults' = diskWaitFaults,
      diskWaitObserved' = diskWaitObserved,
      streamOpFaults' = streamOpFaults,
      streamOpObserved' = streamOpObserved,
      actorClosed' = actorClosed,
      actorCloseExecutions' = actorCloseExecutions,
      actorFaults' = actorFaults,
      actorObserved' = actorObserved,
      protoMaterialized' = false,
      publishedRef' = true,
      concurrentReads' = concurrentReads,
      unforcedReadRaces' = unforcedReadRaces,
    }
  }

  val inv = and {
    tmpCleanupFaults == tmpCleanupObserved,
    shadowTeardownFaults == shadowTeardownObserved,
    not(shadowClosed) or (tierCascadeClosed and compFabricClosed),
    not(hydratePresent) or (hydrateProduced and hydrateTakes == 0),
    hydrateTakes <= (if (hydrateProduced) 1 else 0),
    diskWaitFaults == diskWaitObserved,
    streamOpFaults == streamOpObserved,
    actorFaults == actorObserved,
    actorCloseExecutions == (if (actorClosed) 1 else 0),
    not(publishedRef) or protoMaterialized,
    unforcedReadRaces == 0,
  }
}

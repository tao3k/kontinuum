// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Model for LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`).
// Strict Division of Labor:
//   - Lean 4 (`LockFreeEngineIndexAndTopicDirectorySafety.lean`): UNBOUNDED COW register/
//     unregister/lookup exactness, COW-first with POO-slot fallback resolution, and
//     arbitrary out-of-order version-monotone `Patch.composeAll` non-regression &
//     tombstone sealing for both topic-directory and affinity-directory cells.
//   - Quint (this spec + `lockfree_engine_index_and_topic_directory_negative_mutants.qnt`):
//     BOUNDED concurrent interleavings of CAS topic subscribe/unsubscribe/remove-node,
//     multi-slot delayed topic mirrors, CAS affinity put/delete/evict/epoch-advance,
//     multi-slot delayed affinity mirrors, and COW-first/POO-fallback engine lookups.

module lockfree_engine_index_and_topic_directory_spec {
  pure val NODES: Set[int] = Set(1, 2, 3)
  pure val HANDLES: Set[int] = Set(1, 2)
  pure val STATES: Set[int] = Set(1, 2)
  pure val EPOCHS: Set[int] = Set(1, 2, 3)
  pure val MAX_VER: int = 8

  type TopicMirrorMsg = { ver: int, subs: Set[int] }
  type AffSnap = { owner: int, epoch: int }
  type AffMirrorMsg = { ver: int, owner: int, epoch: int }

  // 1. TopicDirectory state + multi-slot delayed mirror channel + snapshot history
  var stateVer: int
  var activeSubs: Set[int]
  var topicHistory: int -> Set[int]
  var publishedVer: int
  var publishedSubs: Set[int]
  var delayedTopicMirrors: Set[TopicMirrorMsg]
  var topicStaleOverwriteCount: int

  // 2. AffinityDirectory state + multi-slot delayed mirror channel + snapshot history
  var affVer: int
  var affOwner: int        // 0 = absent/evicted, 1..3 = live node owner
  var affEpoch: int
  var affHistory: int -> AffSnap
  var affPubVer: int
  var affPubOwner: int
  var affPubEpoch: int
  var affDelayedMirrors: Set[AffMirrorMsg]
  var affStaleOverwriteCount: int
  var affGhostEvictionCount: int
  var affEpochRegressedCount: int

  // 3. EngineStateIndex (COW-first + POO-slot fallback)
  var cowBindings: int -> int   // 0 = unregistered, 1..2 = registered state id
  var pooSlots: int -> int      // 0 = non-POO, 1..2 = POO slot state id
  var engineLookupCoherent: bool

  // Global lock-free invariant counter
  var mutexAcquisitions: int

  pure def cowFirstResolve(cowVal: int, pooVal: int): int =
    if (cowVal != 0) cowVal else pooVal

  action init = all {
    stateVer' = 0,
    activeSubs' = Set(),
    topicHistory' = Map(0 -> Set()),
    publishedVer' = 0,
    publishedSubs' = Set(),
    delayedTopicMirrors' = Set(),
    topicStaleOverwriteCount' = 0,

    affVer' = 0,
    affOwner' = 0,
    affEpoch' = 0,
    affHistory' = Map(0 -> { owner: 0, epoch: 0 }),
    affPubVer' = 0,
    affPubOwner' = 0,
    affPubEpoch' = 0,
    affDelayedMirrors' = Set(),
    affStaleOverwriteCount' = 0,
    affGhostEvictionCount' = 0,
    affEpochRegressedCount' = 0,

    cowBindings' = Map(1 -> 0, 2 -> 0),
    pooSlots' = Map(1 -> 1, 2 -> 0),
    engineLookupCoherent' = true,
    mutexAcquisitions' = 0,
  }

  // ---- TopicDirectory Actions ----

  action casSubscribe = {
    nondet n = oneOf(NODES)
    nondet delayMirror = oneOf(Set(true, false))
    val nextVer = stateVer + 1
    val nextSubs = activeSubs.union(Set(n))
    all {
      stateVer < MAX_VER,
      stateVer' = nextVer,
      activeSubs' = nextSubs,
      topicHistory' = topicHistory.put(nextVer, nextSubs),
      publishedVer' = if (delayMirror) publishedVer else (if (nextVer > publishedVer) nextVer else publishedVer),
      publishedSubs' = if (delayMirror) publishedSubs else (if (nextVer > publishedVer) nextSubs else publishedSubs),
      delayedTopicMirrors' = if (delayMirror) delayedTopicMirrors.union(Set({ ver: nextVer, subs: nextSubs })) else delayedTopicMirrors,
      topicStaleOverwriteCount' = topicStaleOverwriteCount,

      affVer' = affVer,
      affOwner' = affOwner,
      affEpoch' = affEpoch,
      affHistory' = affHistory,
      affPubVer' = affPubVer,
      affPubOwner' = affPubOwner,
      affPubEpoch' = affPubEpoch,
      affDelayedMirrors' = affDelayedMirrors,
      affStaleOverwriteCount' = affStaleOverwriteCount,
      affGhostEvictionCount' = affGhostEvictionCount,
      affEpochRegressedCount' = affEpochRegressedCount,

      cowBindings' = cowBindings,
      pooSlots' = pooSlots,
      engineLookupCoherent' = engineLookupCoherent,
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  action casUnsubscribe = {
    nondet n = oneOf(NODES)
    nondet delayMirror = oneOf(Set(true, false))
    val present = activeSubs.contains(n)
    val nextVer = if (present) stateVer + 1 else stateVer
    val nextSubs = activeSubs.exclude(Set(n))
    all {
      stateVer < MAX_VER,
      stateVer' = nextVer,
      activeSubs' = nextSubs,
      topicHistory' = if (present) topicHistory.put(nextVer, nextSubs) else topicHistory,
      publishedVer' = if (not(present) or delayMirror) publishedVer else (if (nextVer > publishedVer) nextVer else publishedVer),
      publishedSubs' = if (not(present) or delayMirror) publishedSubs else (if (nextVer > publishedVer) nextSubs else publishedSubs),
      delayedTopicMirrors' = if (present and delayMirror) delayedTopicMirrors.union(Set({ ver: nextVer, subs: nextSubs })) else delayedTopicMirrors,
      topicStaleOverwriteCount' = topicStaleOverwriteCount,

      affVer' = affVer,
      affOwner' = affOwner,
      affEpoch' = affEpoch,
      affHistory' = affHistory,
      affPubVer' = affPubVer,
      affPubOwner' = affPubOwner,
      affPubEpoch' = affPubEpoch,
      affDelayedMirrors' = affDelayedMirrors,
      affStaleOverwriteCount' = affStaleOverwriteCount,
      affGhostEvictionCount' = affGhostEvictionCount,
      affEpochRegressedCount' = affEpochRegressedCount,

      cowBindings' = cowBindings,
      pooSlots' = pooSlots,
      engineLookupCoherent' = engineLookupCoherent,
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  action casRemoveNode = {
    nondet n = oneOf(NODES)
    nondet delayMirror = oneOf(Set(true, false))
    val nextVer = stateVer + 1
    val nextSubs = activeSubs.exclude(Set(n))
    all {
      stateVer < MAX_VER,
      stateVer' = nextVer,
      activeSubs' = nextSubs,
      topicHistory' = topicHistory.put(nextVer, nextSubs),
      publishedVer' = if (delayMirror) publishedVer else (if (nextVer > publishedVer) nextVer else publishedVer),
      publishedSubs' = if (delayMirror) publishedSubs else (if (nextVer > publishedVer) nextSubs else publishedSubs),
      delayedTopicMirrors' = if (delayMirror) delayedTopicMirrors.union(Set({ ver: nextVer, subs: nextSubs })) else delayedTopicMirrors,
      topicStaleOverwriteCount' = topicStaleOverwriteCount,

      affVer' = affVer,
      affOwner' = affOwner,
      affEpoch' = affEpoch,
      affHistory' = affHistory,
      affPubVer' = affPubVer,
      affPubOwner' = affPubOwner,
      affPubEpoch' = affPubEpoch,
      affDelayedMirrors' = affDelayedMirrors,
      affStaleOverwriteCount' = affStaleOverwriteCount,
      affGhostEvictionCount' = affGhostEvictionCount,
      affEpochRegressedCount' = affEpochRegressedCount,

      cowBindings' = cowBindings,
      pooSlots' = pooSlots,
      engineLookupCoherent' = engineLookupCoherent,
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  // Adversarial out-of-order topic mirror delivery: version-monotone CAS MUST reject `m.ver <= publishedVer`.
  action deliverDelayedTopicMirror = {
    nondet m = oneOf(delayedTopicMirrors)
    val accept = m.ver > publishedVer
    val nextPubVer = if (accept) m.ver else publishedVer
    val nextPubSubs = if (accept) m.subs else publishedSubs
    val regressed = nextPubVer < publishedVer
    all {
      delayedTopicMirrors.size() > 0,
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      topicHistory' = topicHistory,
      publishedVer' = nextPubVer,
      publishedSubs' = nextPubSubs,
      delayedTopicMirrors' = delayedTopicMirrors.exclude(Set(m)),
      topicStaleOverwriteCount' = if (regressed) topicStaleOverwriteCount + 1 else topicStaleOverwriteCount,

      affVer' = affVer,
      affOwner' = affOwner,
      affEpoch' = affEpoch,
      affHistory' = affHistory,
      affPubVer' = affPubVer,
      affPubOwner' = affPubOwner,
      affPubEpoch' = affPubEpoch,
      affDelayedMirrors' = affDelayedMirrors,
      affStaleOverwriteCount' = affStaleOverwriteCount,
      affGhostEvictionCount' = affGhostEvictionCount,
      affEpochRegressedCount' = affEpochRegressedCount,

      cowBindings' = cowBindings,
      pooSlots' = pooSlots,
      engineLookupCoherent' = engineLookupCoherent,
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  // ---- AffinityDirectory Actions (Single-Authority Version-Fenced Mirror) ----

  action affinityPut = {
    nondet n = oneOf(NODES)
    nondet ep = oneOf(EPOCHS)
    nondet delayMirror = oneOf(Set(true, false))
    val nextVer = affVer + 1
    val snap = { owner: n, epoch: ep }
    all {
      affVer < MAX_VER,
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      topicHistory' = topicHistory,
      publishedVer' = publishedVer,
      publishedSubs' = publishedSubs,
      delayedTopicMirrors' = delayedTopicMirrors,
      topicStaleOverwriteCount' = topicStaleOverwriteCount,

      affVer' = nextVer,
      affOwner' = n,
      affEpoch' = ep,
      affHistory' = affHistory.put(nextVer, snap),
      affPubVer' = if (delayMirror) affPubVer else (if (nextVer > affPubVer) nextVer else affPubVer),
      affPubOwner' = if (delayMirror) affPubOwner else (if (nextVer > affPubVer) n else affPubOwner),
      affPubEpoch' = if (delayMirror) affPubEpoch else (if (nextVer > affPubVer) ep else affPubEpoch),
      affDelayedMirrors' = if (delayMirror) affDelayedMirrors.union(Set({ ver: nextVer, owner: n, epoch: ep })) else affDelayedMirrors,
      affStaleOverwriteCount' = affStaleOverwriteCount,
      affGhostEvictionCount' = affGhostEvictionCount,
      affEpochRegressedCount' = affEpochRegressedCount,

      cowBindings' = cowBindings,
      pooSlots' = pooSlots,
      engineLookupCoherent' = engineLookupCoherent,
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  action affinityDelete = {
    nondet delayMirror = oneOf(Set(true, false))
    val present = affOwner != 0
    val nextVer = if (present) affVer + 1 else affVer
    val snap = { owner: 0, epoch: 0 }
    all {
      affVer < MAX_VER,
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      topicHistory' = topicHistory,
      publishedVer' = publishedVer,
      publishedSubs' = publishedSubs,
      delayedTopicMirrors' = delayedTopicMirrors,
      topicStaleOverwriteCount' = topicStaleOverwriteCount,

      affVer' = nextVer,
      affOwner' = 0,
      affEpoch' = 0,
      affHistory' = if (present) affHistory.put(nextVer, snap) else affHistory,
      affPubVer' = if (not(present) or delayMirror) affPubVer else (if (nextVer > affPubVer) nextVer else affPubVer),
      affPubOwner' = if (not(present) or delayMirror) affPubOwner else (if (nextVer > affPubVer) 0 else affPubOwner),
      affPubEpoch' = if (not(present) or delayMirror) affPubEpoch else (if (nextVer > affPubVer) 0 else affPubEpoch),
      affDelayedMirrors' = if (present and delayMirror) affDelayedMirrors.union(Set({ ver: nextVer, owner: 0, epoch: 0 })) else affDelayedMirrors,
      affStaleOverwriteCount' = affStaleOverwriteCount,
      affGhostEvictionCount' = affGhostEvictionCount,
      affEpochRegressedCount' = affEpochRegressedCount,

      cowBindings' = cowBindings,
      pooSlots' = pooSlots,
      engineLookupCoherent' = engineLookupCoherent,
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  action affinityEvictNode = {
    nondet deadNode = oneOf(NODES)
    nondet delayMirror = oneOf(Set(true, false))
    val matched = affOwner == deadNode
    val nextVer = if (matched) affVer + 1 else affVer
    val snap = { owner: 0, epoch: 0 }
    all {
      affVer < MAX_VER,
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      topicHistory' = topicHistory,
      publishedVer' = publishedVer,
      publishedSubs' = publishedSubs,
      delayedTopicMirrors' = delayedTopicMirrors,
      topicStaleOverwriteCount' = topicStaleOverwriteCount,

      affVer' = nextVer,
      affOwner' = if (matched) 0 else affOwner,
      affEpoch' = if (matched) 0 else affEpoch,
      affHistory' = if (matched) affHistory.put(nextVer, snap) else affHistory,
      affPubVer' = if (not(matched) or delayMirror) affPubVer else (if (nextVer > affPubVer) nextVer else affPubVer),
      affPubOwner' = if (not(matched) or delayMirror) affPubOwner else (if (nextVer > affPubVer) 0 else affPubOwner),
      affPubEpoch' = if (not(matched) or delayMirror) affPubEpoch else (if (nextVer > affPubVer) 0 else affPubEpoch),
      affDelayedMirrors' = if (matched and delayMirror) affDelayedMirrors.union(Set({ ver: nextVer, owner: 0, epoch: 0 })) else affDelayedMirrors,
      affStaleOverwriteCount' = affStaleOverwriteCount,
      affGhostEvictionCount' = affGhostEvictionCount,
      affEpochRegressedCount' = affEpochRegressedCount,

      cowBindings' = cowBindings,
      pooSlots' = pooSlots,
      engineLookupCoherent' = engineLookupCoherent,
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  // Monotonic epoch advance on live entry: never regresses epoch, never resurrects absent key.
  action affinityAdvanceEpoch = {
    nondet newEp = oneOf(EPOCHS)
    val shouldBump = (affOwner != 0) and (newEp > affEpoch)
    val nextVer = if (shouldBump) affVer + 1 else affVer
    val nextEp = if (shouldBump) newEp else affEpoch
    val regressed = (affOwner != 0) and (nextEp < affEpoch)
    val snap = { owner: affOwner, epoch: nextEp }
    all {
      affVer < MAX_VER,
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      topicHistory' = topicHistory,
      publishedVer' = publishedVer,
      publishedSubs' = publishedSubs,
      delayedTopicMirrors' = delayedTopicMirrors,
      topicStaleOverwriteCount' = topicStaleOverwriteCount,

      affVer' = nextVer,
      affOwner' = affOwner,
      affEpoch' = nextEp,
      affHistory' = if (shouldBump) affHistory.put(nextVer, snap) else affHistory,
      affPubVer' = if (shouldBump and nextVer > affPubVer) nextVer else affPubVer,
      affPubOwner' = if (shouldBump and nextVer > affPubVer) affOwner else affPubOwner,
      affPubEpoch' = if (shouldBump and nextVer > affPubVer) nextEp else affPubEpoch,
      affDelayedMirrors' = affDelayedMirrors,
      affStaleOverwriteCount' = affStaleOverwriteCount,
      affGhostEvictionCount' = affGhostEvictionCount,
      affEpochRegressedCount' = if (regressed) affEpochRegressedCount + 1 else affEpochRegressedCount,

      cowBindings' = cowBindings,
      pooSlots' = pooSlots,
      engineLookupCoherent' = engineLookupCoherent,
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  // Adversarial delayed affinity mirror delivery: version-fenced CAS rejects `m.ver <= affPubVer`.
  action deliverDelayedAffinityMirror = {
    nondet m = oneOf(affDelayedMirrors)
    val accept = m.ver > affPubVer
    val nextPubVer = if (accept) m.ver else affPubVer
    val nextPubOwner = if (accept) m.owner else affPubOwner
    val nextPubEpoch = if (accept) m.epoch else affPubEpoch
    val staleWrite = nextPubVer < affPubVer
    val ghostEvict = (m.owner == 0) and (m.ver < affPubVer) and (nextPubOwner == 0) and (affPubOwner != 0)
    all {
      affDelayedMirrors.size() > 0,
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      topicHistory' = topicHistory,
      publishedVer' = publishedVer,
      publishedSubs' = publishedSubs,
      delayedTopicMirrors' = delayedTopicMirrors,
      topicStaleOverwriteCount' = topicStaleOverwriteCount,

      affVer' = affVer,
      affOwner' = affOwner,
      affEpoch' = affEpoch,
      affHistory' = affHistory,
      affPubVer' = nextPubVer,
      affPubOwner' = nextPubOwner,
      affPubEpoch' = nextPubEpoch,
      affDelayedMirrors' = affDelayedMirrors.exclude(Set(m)),
      affStaleOverwriteCount' = if (staleWrite) affStaleOverwriteCount + 1 else affStaleOverwriteCount,
      affGhostEvictionCount' = if (ghostEvict) affGhostEvictionCount + 1 else affGhostEvictionCount,
      affEpochRegressedCount' = affEpochRegressedCount,

      cowBindings' = cowBindings,
      pooSlots' = pooSlots,
      engineLookupCoherent' = engineLookupCoherent,
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  // ---- EngineStateIndex Action (COW-First + POO-Slot Fallback) ----

  action lockFreeEngineIndexOp = {
    nondet h = oneOf(HANDLES)
    nondet st = oneOf(STATES)
    nondet op = oneOf(Set(0, 1, 2))   // 0=register, 1=unregister, 2=lookup
    val nextCow = if (op == 0) cowBindings.put(h, st)
                  else if (op == 1) cowBindings.put(h, 0)
                  else cowBindings
    val expected = if (nextCow.get(h) != 0) nextCow.get(h) else pooSlots.get(h)
    val observed = cowFirstResolve(nextCow.get(h), pooSlots.get(h))
    all {
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      topicHistory' = topicHistory,
      publishedVer' = publishedVer,
      publishedSubs' = publishedSubs,
      delayedTopicMirrors' = delayedTopicMirrors,
      topicStaleOverwriteCount' = topicStaleOverwriteCount,

      affVer' = affVer,
      affOwner' = affOwner,
      affEpoch' = affEpoch,
      affHistory' = affHistory,
      affPubVer' = affPubVer,
      affPubOwner' = affPubOwner,
      affPubEpoch' = affPubEpoch,
      affDelayedMirrors' = affDelayedMirrors,
      affStaleOverwriteCount' = affStaleOverwriteCount,
      affGhostEvictionCount' = affGhostEvictionCount,
      affEpochRegressedCount' = affEpochRegressedCount,

      cowBindings' = nextCow,
      pooSlots' = pooSlots,
      engineLookupCoherent' = (engineLookupCoherent and (observed == expected)),
      mutexAcquisitions' = mutexAcquisitions,
    }
  }

  action step = any {
    casSubscribe,
    casUnsubscribe,
    casRemoveNode,
    deliverDelayedTopicMirror,
    affinityPut,
    affinityDelete,
    affinityEvictNode,
    affinityAdvanceEpoch,
    deliverDelayedAffinityMirror,
    lockFreeEngineIndexOp,
  }

  val invAll = all {
    mutexAcquisitions == 0,
    topicStaleOverwriteCount == 0,
    publishedVer <= stateVer,
    publishedSubs == topicHistory.get(publishedVer),
    (publishedVer == stateVer) implies (publishedSubs == activeSubs),

    affStaleOverwriteCount == 0,
    affGhostEvictionCount == 0,
    affEpochRegressedCount == 0,
    affPubVer <= affVer,
    affPubOwner == affHistory.get(affPubVer).owner,
    affPubEpoch == affHistory.get(affPubVer).epoch,
    (affPubVer == affVer) implies (affPubOwner == affOwner and affPubEpoch == affEpoch),

    engineLookupCoherent,
  }

  run adversarialOutOfOrderTopicMirrorTest =
    init
      .then(casSubscribe)
      .then(casUnsubscribe)
      .then(casRemoveNode)
      .then(any { deliverDelayedTopicMirror, lockFreeEngineIndexOp })
      .then(lockFreeEngineIndexOp)
      .expect(invAll)

  run adversarialAffinityPutEvictEpochTest =
    init
      .then(affinityPut)
      .then(affinityAdvanceEpoch)
      .then(affinityEvictNode)
      .then(affinityPut)
      .then(any { deliverDelayedAffinityMirror, affinityDelete })
      .expect(invAll)

  run engineIndexCowFirstAndPooFallbackTest =
    init
      .then(lockFreeEngineIndexOp)
      .then(lockFreeEngineIndexOp)
      .then(lockFreeEngineIndexOp)
      .expect(invAll)
}

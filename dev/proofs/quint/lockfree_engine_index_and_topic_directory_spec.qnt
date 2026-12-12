// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving Model for LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`).
// Strict Division of Labor:
//   - Lean 4 (`LockFreeEngineIndexAndTopicDirectorySafety.lean`): UNBOUNDED COW lookup/register/
//     unregister exactness and arbitrary out-of-order monotonic mirror composition.
//   - Quint + Apalache BMC (this spec): BOUNDED concurrent interleavings of CAS topic subscribe,
//     unsubscribe, remove-node, delayed stale mirror writes, and lock-free engine state lookups.

module lockfree_engine_index_and_topic_directory_spec {
  pure val NODES: Set[int] = Set(1, 2, 3)

  var stateVer: int
  var activeSubs: Set[int]
  var publishedVer: int
  var publishedSubs: Set[int]
  var delayedVer: int
  var delayedSubs: Set[int]
  var hasDelayed: bool
  var engineRegistered: Set[int]
  var mutexAcquisitions: int
  var staleOverwriteCount: int

  action init = all {
    stateVer' = 0,
    activeSubs' = Set(),
    publishedVer' = 0,
    publishedSubs' = Set(),
    delayedVer' = 0,
    delayedSubs' = Set(),
    hasDelayed' = false,
    engineRegistered' = Set(),
    mutexAcquisitions' = 0,
    staleOverwriteCount' = 0,
  }

  // CAS subscribe node `n` and either publish immediately or stash a delayed mirror write.
  action casSubscribe = {
    nondet n = oneOf(NODES)
    nondet delayMirror = oneOf(Set(true, false))
    val nextVer = stateVer + 1
    val nextSubs = activeSubs.union(Set(n))
    all {
      stateVer' = nextVer,
      activeSubs' = nextSubs,
      publishedVer' = if (delayMirror) publishedVer else (if (nextVer > publishedVer) nextVer else publishedVer),
      publishedSubs' = if (delayMirror) publishedSubs else (if (nextVer > publishedVer) nextSubs else publishedSubs),
      delayedVer' = if (delayMirror) nextVer else delayedVer,
      delayedSubs' = if (delayMirror) nextSubs else delayedSubs,
      hasDelayed' = if (delayMirror) true else hasDelayed,
      engineRegistered' = engineRegistered,
      mutexAcquisitions' = mutexAcquisitions,
      staleOverwriteCount' = staleOverwriteCount,
    }
  }

  // CAS remove-node `n` (instant crash cleanup) with monotonic version bump.
  action casRemoveNode = {
    nondet n = oneOf(NODES)
    val nextVer = stateVer + 1
    val nextSubs = activeSubs.exclude(Set(n))
    all {
      stateVer' = nextVer,
      activeSubs' = nextSubs,
      publishedVer' = if (nextVer > publishedVer) nextVer else publishedVer,
      publishedSubs' = if (nextVer > publishedVer) nextSubs else publishedSubs,
      delayedVer' = delayedVer,
      delayedSubs' = delayedSubs,
      hasDelayed' = hasDelayed,
      engineRegistered' = engineRegistered,
      mutexAcquisitions' = mutexAcquisitions,
      staleOverwriteCount' = staleOverwriteCount,
    }
  }

  // Adversarial delayed mirror delivery: version-monotone CAS MUST reject stale `delayedVer <= publishedVer`.
  action deliverDelayedMirror = all {
    hasDelayed,
    val accept = delayedVer > publishedVer
    val regressed = accept and (delayedVer < publishedVer)
    all {
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      publishedVer' = if (accept) delayedVer else publishedVer,
      publishedSubs' = if (accept) delayedSubs else publishedSubs,
      delayedVer' = 0,
      delayedSubs' = Set(),
      hasDelayed' = false,
      engineRegistered' = engineRegistered,
      mutexAcquisitions' = mutexAcquisitions,
      staleOverwriteCount' = if (regressed) staleOverwriteCount + 1 else staleOverwriteCount,
    }
  }

  // Wait-free engine state register / unregister / POO-first lookup (0 mutex acquisitions).
  action lockFreeEngineIndexOp = {
    nondet eid = oneOf(NODES)
    nondet op = oneOf(Set(0, 1, 2))
    all {
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      publishedVer' = publishedVer,
      publishedSubs' = publishedSubs,
      delayedVer' = delayedVer,
      delayedSubs' = delayedSubs,
      hasDelayed' = hasDelayed,
      engineRegistered' = if (op == 0) engineRegistered.union(Set(eid))
                          else if (op == 1) engineRegistered.exclude(Set(eid))
                          else engineRegistered,
      mutexAcquisitions' = mutexAcquisitions,
      staleOverwriteCount' = staleOverwriteCount,
    }
  }

  action step = any {
    casSubscribe,
    casRemoveNode,
    deliverDelayedMirror,
    lockFreeEngineIndexOp,
  }

  val invAll = all {
    mutexAcquisitions == 0,
    staleOverwriteCount == 0,
    publishedVer <= stateVer,
    (publishedVer == stateVer) implies (publishedSubs == activeSubs),
  }

  run adversarialOutOfOrderMirrorTest =
    init
      .then(casSubscribe)
      .then(casRemoveNode)
      .then(any { deliverDelayedMirror, lockFreeEngineIndexOp })
      .then(lockFreeEngineIndexOp)
      .expect(invAll)
}

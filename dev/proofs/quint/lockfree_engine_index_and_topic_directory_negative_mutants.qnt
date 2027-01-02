// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Surgical Single-Fault Negative Mutant Suite for LockFreeEngineIndexAndTopicDirectory (`REQ-DELC-67`).
// Every mutant injects ONE real concurrency or lookup bug; Quint MUST refute `invAll` (`[NEG-CAUGHT]`):
//   1. `neg_topic_unfenced_stale_mirror`          — omits `m.ver > publishedVer` guard on delayed topic mirror.
//   2. `neg_topic_torn_mirror_publish`            — publishes `m.ver` without updating `publishedSubs` (torn write).
//   3. `neg_affinity_split_brain_put_evict`       — unfenced delayed affinity `put` overwrites newer eviction tombstone.
//   4. `neg_affinity_toctou_evict_deletes_fresh`  — TOCTOU eviction unconditionally deletes a newer healthy-node `put`.
//   5. `neg_affinity_epoch_regression`            — omits `newEp > affEpoch` monotonicity guard in `affinityAdvanceEpoch`.
//   6. `neg_engine_index_stale_poo_overrides_cow` — stale POO slot overrides an explicit COW registration.

module neg_topic_unfenced_stale_mirror {
  var stateVer: int
  var activeSubs: Set[int]
  var topicHistory: int -> Set[int]
  var publishedVer: int
  var publishedSubs: Set[int]
  var delayedVer: int
  var delayedSubs: Set[int]
  var hasDelayed: bool
  var topicStaleOverwriteCount: int

  action init = all {
    stateVer' = 0,
    activeSubs' = Set(),
    topicHistory' = Map(0 -> Set()),
    publishedVer' = 0,
    publishedSubs' = Set(),
    delayedVer' = 0,
    delayedSubs' = Set(),
    hasDelayed' = false,
    topicStaleOverwriteCount' = 0,
  }

  // Subscribe node 1 and delay its mirror (ver 1), then remove node 1 immediately (ver 2).
  action subscribeDelayed = all {
    stateVer == 0,
    stateVer' = 1,
    activeSubs' = Set(1),
    topicHistory' = topicHistory.put(1, Set(1)),
    publishedVer' = publishedVer,
    publishedSubs' = publishedSubs,
    delayedVer' = 1,
    delayedSubs' = Set(1),
    hasDelayed' = true,
    topicStaleOverwriteCount' = topicStaleOverwriteCount,
  }

  action removeImmediate = all {
    stateVer == 1,
    stateVer' = 2,
    activeSubs' = Set(),
    topicHistory' = topicHistory.put(2, Set()),
    publishedVer' = 2,
    publishedSubs' = Set(),
    delayedVer' = delayedVer,
    delayedSubs' = delayedSubs,
    hasDelayed' = hasDelayed,
    topicStaleOverwriteCount' = topicStaleOverwriteCount,
  }

  // BUG: omits `delayedVer > publishedVer` version fence!
  action buggyDeliverDelayedMirror = all {
    hasDelayed,
    publishedVer == 2,
    val nextVer = delayedVer
    val regressed = nextVer < publishedVer
    all {
      stateVer' = stateVer,
      activeSubs' = activeSubs,
      topicHistory' = topicHistory,
      publishedVer' = nextVer,
      publishedSubs' = delayedSubs,
      delayedVer' = 0,
      delayedSubs' = Set(),
      hasDelayed' = false,
      topicStaleOverwriteCount' = if (regressed) topicStaleOverwriteCount + 1 else topicStaleOverwriteCount,
    }
  }

  action step = any { subscribeDelayed, removeImmediate, buggyDeliverDelayedMirror }

  val invAll = all {
    topicStaleOverwriteCount == 0,
    publishedVer <= stateVer,
    publishedSubs == topicHistory.get(publishedVer),
  }
}

module neg_topic_torn_mirror_publish {
  var stateVer: int
  var activeSubs: Set[int]
  var topicHistory: int -> Set[int]
  var publishedVer: int
  var publishedSubs: Set[int]

  action init = all {
    stateVer' = 0,
    activeSubs' = Set(),
    topicHistory' = Map(0 -> Set()),
    publishedVer' = 0,
    publishedSubs' = Set(),
  }

  // BUG: publishes new version 1 while leaving old `publishedSubs = Set()` (torn ver/payload write).
  action buggyTornSubscribe = all {
    stateVer == 0,
    stateVer' = 1,
    activeSubs' = Set(1),
    topicHistory' = topicHistory.put(1, Set(1)),
    publishedVer' = 1,
    publishedSubs' = publishedSubs,
  }

  action step = buggyTornSubscribe

  val invAll = all {
    publishedVer <= stateVer,
    publishedSubs == topicHistory.get(publishedVer),
    (publishedVer == stateVer) implies (publishedSubs == activeSubs),
  }
}

module neg_affinity_split_brain_put_evict {
  type AffSnap = { owner: int, epoch: int }

  var affVer: int
  var affOwner: int
  var affEpoch: int
  var affHistory: int -> AffSnap
  var affPubVer: int
  var affPubOwner: int
  var affPubEpoch: int
  var hasDelayedPut: bool
  var delayedPutVer: int
  var delayedPutOwner: int
  var delayedPutEpoch: int
  var affStaleOverwriteCount: int

  action init = all {
    affVer' = 0,
    affOwner' = 0,
    affEpoch' = 0,
    affHistory' = Map(0 -> { owner: 0, epoch: 0 }),
    affPubVer' = 0,
    affPubOwner' = 0,
    affPubEpoch' = 0,
    hasDelayedPut' = false,
    delayedPutVer' = 0,
    delayedPutOwner' = 0,
    delayedPutEpoch' = 0,
    affStaleOverwriteCount' = 0,
  }

  action putDelayed = all {
    affVer == 0,
    affVer' = 1,
    affOwner' = 1,
    affEpoch' = 1,
    affHistory' = affHistory.put(1, { owner: 1, epoch: 1 }),
    affPubVer' = affPubVer,
    affPubOwner' = affPubOwner,
    affPubEpoch' = affPubEpoch,
    hasDelayedPut' = true,
    delayedPutVer' = 1,
    delayedPutOwner' = 1,
    delayedPutEpoch' = 1,
    affStaleOverwriteCount' = affStaleOverwriteCount,
  }

  action evictNode1 = all {
    affVer == 1,
    affVer' = 2,
    affOwner' = 0,
    affEpoch' = 0,
    affHistory' = affHistory.put(2, { owner: 0, epoch: 0 }),
    affPubVer' = 2,
    affPubOwner' = 0,
    affPubEpoch' = 0,
    hasDelayedPut' = hasDelayedPut,
    delayedPutVer' = delayedPutVer,
    delayedPutOwner' = delayedPutOwner,
    delayedPutEpoch' = delayedPutEpoch,
    affStaleOverwriteCount' = affStaleOverwriteCount,
  }

  // BUG (pre-fix split-brain): delayed `put` writes `prefix-ct` without `ver > affPubVer` fence,
  // resurrecting dead node 1 after eviction at ver 2!
  action buggyUnfencedPutWrite = all {
    hasDelayedPut,
    affPubVer == 2,
    val regressed = delayedPutVer < affPubVer
    all {
      affVer' = affVer,
      affOwner' = affOwner,
      affEpoch' = affEpoch,
      affHistory' = affHistory,
      affPubVer' = delayedPutVer,
      affPubOwner' = delayedPutOwner,
      affPubEpoch' = delayedPutEpoch,
      hasDelayedPut' = false,
      delayedPutVer' = 0,
      delayedPutOwner' = 0,
      delayedPutEpoch' = 0,
      affStaleOverwriteCount' = if (regressed) affStaleOverwriteCount + 1 else affStaleOverwriteCount,
    }
  }

  action step = any { putDelayed, evictNode1, buggyUnfencedPutWrite }

  val invAll = all {
    affStaleOverwriteCount == 0,
    affPubVer <= affVer,
    affPubOwner == affHistory.get(affPubVer).owner,
  }
}

module neg_affinity_toctou_evict_deletes_fresh {
  type AffSnap = { owner: int, epoch: int }

  var affVer: int
  var affOwner: int
  var affEpoch: int
  var affHistory: int -> AffSnap
  var affPubVer: int
  var affPubOwner: int
  var affPubEpoch: int
  var hasDelayedEvict: bool
  var delayedEvictVer: int
  var affGhostEvictionCount: int

  action init = all {
    affVer' = 0,
    affOwner' = 0,
    affEpoch' = 0,
    affHistory' = Map(0 -> { owner: 0, epoch: 0 }),
    affPubVer' = 0,
    affPubOwner' = 0,
    affPubEpoch' = 0,
    hasDelayedEvict' = false,
    delayedEvictVer' = 0,
    affGhostEvictionCount' = 0,
  }

  action putNode1 = all {
    affVer == 0,
    affVer' = 1,
    affOwner' = 1,
    affEpoch' = 1,
    affHistory' = affHistory.put(1, { owner: 1, epoch: 1 }),
    affPubVer' = 1,
    affPubOwner' = 1,
    affPubEpoch' = 1,
    hasDelayedEvict' = false,
    delayedEvictVer' = 0,
    affGhostEvictionCount' = 0,
  }

  // Eviction observes node 1 at ver 2, but pauses before deleting `prefix-ct`.
  action evictNode1Starts = all {
    affVer == 1,
    affVer' = 2,
    affOwner' = 0,
    affEpoch' = 0,
    affHistory' = affHistory.put(2, { owner: 0, epoch: 0 }),
    affPubVer' = affPubVer,
    affPubOwner' = affPubOwner,
    affPubEpoch' = affPubEpoch,
    hasDelayedEvict' = true,
    delayedEvictVer' = 2,
    affGhostEvictionCount' = affGhostEvictionCount,
  }

  // Healthy node 2 installs fresh binding at ver 3.
  action putFreshHealthyNode2 = all {
    affVer == 2,
    affVer' = 3,
    affOwner' = 2,
    affEpoch' = 2,
    affHistory' = affHistory.put(3, { owner: 2, epoch: 2 }),
    affPubVer' = 3,
    affPubOwner' = 2,
    affPubEpoch' = 2,
    hasDelayedEvict' = hasDelayedEvict,
    delayedEvictVer' = delayedEvictVer,
    affGhostEvictionCount' = affGhostEvictionCount,
  }

  // BUG (pre-fix TOCTOU): delayed eviction unconditionally deletes `prefix-ct` without
  // checking `delayedEvictVer > affPubVer`, wiping healthy node 2's fresh entry!
  action buggyUnfencedEvictDelete = all {
    hasDelayedEvict,
    affPubVer == 3,
    val ghost = (delayedEvictVer < affPubVer) and (affPubOwner != 0)
    all {
      affVer' = affVer,
      affOwner' = affOwner,
      affEpoch' = affEpoch,
      affHistory' = affHistory,
      affPubVer' = affPubVer,
      affPubOwner' = 0,
      affPubEpoch' = 0,
      hasDelayedEvict' = false,
      delayedEvictVer' = 0,
      affGhostEvictionCount' = if (ghost) affGhostEvictionCount + 1 else affGhostEvictionCount,
    }
  }

  action step = any { putNode1, evictNode1Starts, putFreshHealthyNode2, buggyUnfencedEvictDelete }

  val invAll = all {
    affGhostEvictionCount == 0,
    affPubOwner == affHistory.get(affPubVer).owner,
  }
}

module neg_affinity_epoch_regression {
  var affOwner: int
  var affEpoch: int
  var affEpochRegressedCount: int

  action init = all {
    affOwner' = 1,
    affEpoch' = 3,
    affEpochRegressedCount' = 0,
  }

  // BUG: omits `newEp > affEpoch` monotonicity guard and overwrites epoch 3 with 1!
  action buggyAdvanceEpoch = all {
    val newEp = 1
    val regressed = newEp < affEpoch
    all {
      affOwner' = affOwner,
      affEpoch' = newEp,
      affEpochRegressedCount' = if (regressed) affEpochRegressedCount + 1 else affEpochRegressedCount,
    }
  }

  action step = buggyAdvanceEpoch

  val invAll = (affEpochRegressedCount == 0)
}

module neg_engine_index_stale_poo_overrides_cow {
  var cowVal: int
  var pooVal: int
  var engineLookupCoherent: bool

  action init = all {
    cowVal' = 0,
    pooVal' = 1,
    engineLookupCoherent' = true,
  }

  // BUG: explicit COW registration sets `cowVal = 2`, but broken POO-first lookup
  // still returns stale `pooVal = 1` instead of `2`!
  action buggyRegisterAndLookup = all {
    val nextCow = 2
    val expected = if (nextCow != 0) nextCow else pooVal
    val buggyObserved = if (pooVal != 0) pooVal else nextCow
    all {
      cowVal' = nextCow,
      pooVal' = pooVal,
      engineLookupCoherent' = (engineLookupCoherent and (buggyObserved == expected)),
    }
  }

  action step = buggyRegisterAndLookup

  val invAll = engineLookupCoherent
}

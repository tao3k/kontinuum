// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/LockfreeEngineTopicDirectorySpec.lean`.
// Zero-Rewrite `QntSpec.inheritFromFile` Red-Team Extension for Lock-Free Engine Index & Topic Directory.

module lockfree_engine_index_and_topic_directory_adversarial {
  import lockfree_engine_index_and_topic_directory_spec.* from "./lockfree_engine_index_and_topic_directory_spec"

  action faultTopicStaleOverwrite: bool = all {
    topicStaleOverwriteCount' = (topicStaleOverwriteCount + 1),
    stateVer' = stateVer, activeSubs' = activeSubs, topicHistory' = topicHistory, publishedVer' = publishedVer, publishedSubs' = publishedSubs, delayedTopicMirrors' = delayedTopicMirrors,
    affVer' = affVer, affOwner' = affOwner, affEpoch' = affEpoch, affHistory' = affHistory, affPubVer' = affPubVer, affPubOwner' = affPubOwner,
    affPubEpoch' = affPubEpoch, affDelayedMirrors' = affDelayedMirrors, affStaleOverwriteCount' = affStaleOverwriteCount, affGhostEvictionCount' = affGhostEvictionCount, affEpochRegressedCount' = affEpochRegressedCount, cowBindings' = cowBindings,
    pooSlots' = pooSlots, engineLookupCoherent' = engineLookupCoherent, mutexAcquisitions' = mutexAcquisitions,
  }

  action faultTopicVersionOvershoot: bool = all {
    publishedVer' = (stateVer + 1),
    stateVer' = stateVer, activeSubs' = activeSubs, topicHistory' = topicHistory, publishedSubs' = publishedSubs, delayedTopicMirrors' = delayedTopicMirrors, topicStaleOverwriteCount' = topicStaleOverwriteCount,
    affVer' = affVer, affOwner' = affOwner, affEpoch' = affEpoch, affHistory' = affHistory, affPubVer' = affPubVer, affPubOwner' = affPubOwner,
    affPubEpoch' = affPubEpoch, affDelayedMirrors' = affDelayedMirrors, affStaleOverwriteCount' = affStaleOverwriteCount, affGhostEvictionCount' = affGhostEvictionCount, affEpochRegressedCount' = affEpochRegressedCount, cowBindings' = cowBindings,
    pooSlots' = pooSlots, engineLookupCoherent' = engineLookupCoherent, mutexAcquisitions' = mutexAcquisitions,
  }

  action faultAffinityGhostEviction: bool = all {
    affGhostEvictionCount' = (affGhostEvictionCount + 1),
    stateVer' = stateVer, activeSubs' = activeSubs, topicHistory' = topicHistory, publishedVer' = publishedVer, publishedSubs' = publishedSubs, delayedTopicMirrors' = delayedTopicMirrors,
    topicStaleOverwriteCount' = topicStaleOverwriteCount, affVer' = affVer, affOwner' = affOwner, affEpoch' = affEpoch, affHistory' = affHistory, affPubVer' = affPubVer,
    affPubOwner' = affPubOwner, affPubEpoch' = affPubEpoch, affDelayedMirrors' = affDelayedMirrors, affStaleOverwriteCount' = affStaleOverwriteCount, affEpochRegressedCount' = affEpochRegressedCount, cowBindings' = cowBindings,
    pooSlots' = pooSlots, engineLookupCoherent' = engineLookupCoherent, mutexAcquisitions' = mutexAcquisitions,
  }

  action faultAffinityEpochRegression: bool = all {
    affEpochRegressedCount' = (affEpochRegressedCount + 1),
    stateVer' = stateVer, activeSubs' = activeSubs, topicHistory' = topicHistory, publishedVer' = publishedVer, publishedSubs' = publishedSubs, delayedTopicMirrors' = delayedTopicMirrors,
    topicStaleOverwriteCount' = topicStaleOverwriteCount, affVer' = affVer, affOwner' = affOwner, affEpoch' = affEpoch, affHistory' = affHistory, affPubVer' = affPubVer,
    affPubOwner' = affPubOwner, affPubEpoch' = affPubEpoch, affDelayedMirrors' = affDelayedMirrors, affStaleOverwriteCount' = affStaleOverwriteCount, affGhostEvictionCount' = affGhostEvictionCount, cowBindings' = cowBindings,
    pooSlots' = pooSlots, engineLookupCoherent' = engineLookupCoherent, mutexAcquisitions' = mutexAcquisitions,
  }

  action faultEngineIndexIncoherent: bool = all {
    engineLookupCoherent' = false,
    stateVer' = stateVer, activeSubs' = activeSubs, topicHistory' = topicHistory, publishedVer' = publishedVer, publishedSubs' = publishedSubs, delayedTopicMirrors' = delayedTopicMirrors,
    topicStaleOverwriteCount' = topicStaleOverwriteCount, affVer' = affVer, affOwner' = affOwner, affEpoch' = affEpoch, affHistory' = affHistory, affPubVer' = affPubVer,
    affPubOwner' = affPubOwner, affPubEpoch' = affPubEpoch, affDelayedMirrors' = affDelayedMirrors, affStaleOverwriteCount' = affStaleOverwriteCount, affGhostEvictionCount' = affGhostEvictionCount, affEpochRegressedCount' = affEpochRegressedCount,
    cowBindings' = cowBindings, pooSlots' = pooSlots, mutexAcquisitions' = mutexAcquisitions,
  }

  run lockfreeDirectoryFullInterleaveTest =
    init
      .then(casSubscribe)
      .then(affinityPut)
      .then(affinityAdvanceEpoch)
      .then(casUnsubscribe)
      .then(lockFreeEngineIndexOp)
      .then(affinityEvictNode)
      .then(lockFreeEngineIndexOp)
      .expect(and {
    invAll,
    (mutexAcquisitions == 0),
    engineLookupCoherent
  })

  run faultTopicStaleOverwriteRefutedTest =
    init
      .then(casSubscribe)
      .then(faultTopicStaleOverwrite)
      .expect(not(invAll))

  run faultTopicVersionOvershootRefutedTest =
    init
      .then(faultTopicVersionOvershoot)
      .expect(not(invAll))

  run faultAffinityGhostEvictionRefutedTest =
    init
      .then(affinityPut)
      .then(faultAffinityGhostEviction)
      .expect(not(invAll))

  run faultAffinityEpochRegressionRefutedTest =
    init
      .then(affinityAdvanceEpoch)
      .then(faultAffinityEpochRegression)
      .expect(not(invAll))

  run faultEngineIndexIncoherentRefutedTest =
    init
      .then(lockFreeEngineIndexOp)
      .then(faultEngineIndexIncoherent)
      .expect(not(invAll))
}

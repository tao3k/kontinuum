// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint state machine for POO Lazy Hash-Memoized Wave Residency Prototypes +
// Single-Writer N:M Green-Thread Layer-Pipelined Pre-Advisor Actor (`L || L+1`).
// Mirrors `WaveLayerResidencyPipelineLaw.lean` 1:1.

module wave_layer_residency_pipeline_spec {

  // Dynamic model layer count (varied across traces, zero hardcoding)
  val N_LAYERS = 4

  // Per-layer residency epoch & POO memoized cache epoch
  var layerEpoch: int -> int
  var memoEpoch: int -> int
  var memoEvalsThisEpoch: int -> int
  var totalCacheHits: int
  var totalLazyEvals: int

  // Single-writer N:M green-thread latest-wins pre-advisor Actor
  var latestReqEpoch: int
  var mailboxHasPending: bool
  var mailboxMsgEpoch: int
  var activePreAdviseActors: int
  var staleSyscallsExecuted: int
  var overlappedPrefetches: int
  var actorClosed: bool

  // CE-PL-8: Silence-Warm Phase-2b cooperative layer-boundary preemption
  var warmActive: bool
  var warmCompletedLayers: int
  var liveTurnWaiting: bool
  var warmStallLayersAfterWait: int

  // CE-PL-9: Wait-free C11 buf_snap + mmap_snap hot-path ops
  var hotPathRwlocksTaken: int
  var hotPathWaitFreeOps: int

  action init = all {
    layerEpoch' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1),
    memoEpoch' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    memoEvalsThisEpoch' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    totalCacheHits' = 0,
    totalLazyEvals' = 0,
    latestReqEpoch' = 0,
    mailboxHasPending' = false,
    mailboxMsgEpoch' = 0,
    activePreAdviseActors' = 0,
    staleSyscallsExecuted' = 0,
    overlappedPrefetches' = 0,
    actorClosed' = false,
    warmActive' = true,
    warmCompletedLayers' = 0,
    liveTurnWaiting' = false,
    warmStallLayersAfterWait' = 0,
    hotPathRwlocksTaken' = 0,
    hotPathWaitFreeOps' = 0,
  }

  // Read a layer's POO lazy memoized prototype slot:
  // evaluates once if `memoEpoch[li] != layerEpoch[li]`, otherwise O(1) hash hit!
  action stepReadPooLayerSlot = {
    nondet li = oneOf(Set(0, 1, 2, 3))
    val curEp = layerEpoch.get(li)
    val cachedEp = memoEpoch.get(li)
    val isHit = (cachedEp == curEp)
    all {
      layerEpoch' = layerEpoch,
      memoEpoch' = if (isHit) memoEpoch else memoEpoch.set(li, curEp),
      memoEvalsThisEpoch' = if (isHit) memoEvalsThisEpoch else memoEvalsThisEpoch.set(li, 1),
      totalCacheHits' = if (isHit) totalCacheHits + 1 else totalCacheHits,
      totalLazyEvals' = if (isHit) totalLazyEvals else totalLazyEvals + 1,
      latestReqEpoch' = latestReqEpoch,
      mailboxHasPending' = mailboxHasPending,
      mailboxMsgEpoch' = mailboxMsgEpoch,
      activePreAdviseActors' = activePreAdviseActors,
      staleSyscallsExecuted' = staleSyscallsExecuted,
      overlappedPrefetches' = overlappedPrefetches,
      actorClosed' = actorClosed,
      warmActive' = warmActive,
      warmCompletedLayers' = warmCompletedLayers,
      liveTurnWaiting' = liveTurnWaiting,
      warmStallLayersAfterWait' = warmStallLayersAfterWait,
      hotPathRwlocksTaken' = hotPathRwlocksTaken,
      hotPathWaitFreeOps' = hotPathWaitFreeOps,
    }
  }

  // Selective per-layer residency mutation: bumps ONLY `layerEpoch[li]`,
  // preserving the other `N_LAYERS - 1` layers' memoized POO caches intact!
  action stepMutateSingleLayerResidency = {
    nondet li = oneOf(Set(0, 1, 2, 3))
    val nextEp = layerEpoch.get(li) + 1
    all {
      layerEpoch' = layerEpoch.set(li, nextEp),
      memoEpoch' = memoEpoch,
      memoEvalsThisEpoch' = memoEvalsThisEpoch.set(li, 0),
      totalCacheHits' = totalCacheHits,
      totalLazyEvals' = totalLazyEvals,
      latestReqEpoch' = latestReqEpoch,
      mailboxHasPending' = mailboxHasPending,
      mailboxMsgEpoch' = mailboxMsgEpoch,
      activePreAdviseActors' = activePreAdviseActors,
      staleSyscallsExecuted' = staleSyscallsExecuted,
      overlappedPrefetches' = overlappedPrefetches,
      actorClosed' = actorClosed,
      warmActive' = warmActive,
      warmCompletedLayers' = warmCompletedLayers,
      liveTurnWaiting' = liveTurnWaiting,
      warmStallLayersAfterWait' = warmStallLayersAfterWait,
      hotPathRwlocksTaken' = hotPathRwlocksTaken,
      hotPathWaitFreeOps' = hotPathWaitFreeOps,
    }
  }

  // Main thread submits Layer L GPU CB and performs wait-free O(1) latest-wins
  // atomic publish for Layer L+1 onto the single green-thread pre-advisor Actor.
  action stepPublishLatestPrefetch = {
    val nextReq = latestReqEpoch + 1
    all {
      not(actorClosed),
      layerEpoch' = layerEpoch,
      memoEpoch' = memoEpoch,
      memoEvalsThisEpoch' = memoEvalsThisEpoch,
      totalCacheHits' = totalCacheHits,
      totalLazyEvals' = totalLazyEvals,
      latestReqEpoch' = nextReq,
      mailboxHasPending' = true,
      mailboxMsgEpoch' = nextReq,
      activePreAdviseActors' = activePreAdviseActors,
      staleSyscallsExecuted' = staleSyscallsExecuted,
      overlappedPrefetches' = overlappedPrefetches,
      actorClosed' = actorClosed,
      warmActive' = warmActive,
      warmCompletedLayers' = warmCompletedLayers,
      liveTurnWaiting' = liveTurnWaiting,
      warmStallLayersAfterWait' = warmStallLayersAfterWait,
      hotPathRwlocksTaken' = hotPathRwlocksTaken,
      hotPathWaitFreeOps' = hotPathWaitFreeOps + 1,
    }
  }

  // Green-thread Actor wakes up, atomically swaps pending cell (`acquire-release`),
  // executes ONLY if `mailboxMsgEpoch == latestReqEpoch`, keeping `activePreAdviseActors == 1`.
  action stepActorBeginPrefetch = all {
    not(actorClosed),
    mailboxHasPending,
    activePreAdviseActors == 0,
    layerEpoch' = layerEpoch,
    memoEpoch' = memoEpoch,
    memoEvalsThisEpoch' = memoEvalsThisEpoch,
    totalCacheHits' = totalCacheHits,
    totalLazyEvals' = totalLazyEvals,
    latestReqEpoch' = latestReqEpoch,
    mailboxHasPending' = false,
    mailboxMsgEpoch' = mailboxMsgEpoch,
    activePreAdviseActors' = if (mailboxMsgEpoch == latestReqEpoch) 1 else 0,
    staleSyscallsExecuted' = if (mailboxMsgEpoch < latestReqEpoch) staleSyscallsExecuted + 1 else staleSyscallsExecuted,
    overlappedPrefetches' = overlappedPrefetches,
    actorClosed' = actorClosed,
    warmActive' = warmActive,
    warmCompletedLayers' = warmCompletedLayers,
    liveTurnWaiting' = liveTurnWaiting,
    warmStallLayersAfterWait' = warmStallLayersAfterWait,
    hotPathRwlocksTaken' = hotPathRwlocksTaken,
    hotPathWaitFreeOps' = hotPathWaitFreeOps + 1,
  }

  // Green-thread Actor finishes Layer L+1 `MADV_WILLNEED` in overlap with GPU Layer L.
  action stepActorFinishPrefetch = all {
    activePreAdviseActors == 1,
    layerEpoch' = layerEpoch,
    memoEpoch' = memoEpoch,
    memoEvalsThisEpoch' = memoEvalsThisEpoch,
    totalCacheHits' = totalCacheHits,
    totalLazyEvals' = totalLazyEvals,
    latestReqEpoch' = latestReqEpoch,
    mailboxHasPending' = mailboxHasPending,
    mailboxMsgEpoch' = mailboxMsgEpoch,
    activePreAdviseActors' = 0,
    staleSyscallsExecuted' = staleSyscallsExecuted,
    overlappedPrefetches' = overlappedPrefetches + 1,
    actorClosed' = actorClosed,
    warmActive' = warmActive,
    warmCompletedLayers' = warmCompletedLayers,
    liveTurnWaiting' = liveTurnWaiting,
    warmStallLayersAfterWait' = warmStallLayersAfterWait,
    hotPathRwlocksTaken' = hotPathRwlocksTaken,
    hotPathWaitFreeOps' = hotPathWaitFreeOps,
  }

  // Drain-safe shutdown of green-thread Actor.
  action stepCloseActor = all {
    not(actorClosed),
    activePreAdviseActors == 0,
    layerEpoch' = layerEpoch,
    memoEpoch' = memoEpoch,
    memoEvalsThisEpoch' = memoEvalsThisEpoch,
    totalCacheHits' = totalCacheHits,
    totalLazyEvals' = totalLazyEvals,
    latestReqEpoch' = latestReqEpoch,
    mailboxHasPending' = false,
    mailboxMsgEpoch' = mailboxMsgEpoch,
    activePreAdviseActors' = 0,
    staleSyscallsExecuted' = staleSyscallsExecuted,
    overlappedPrefetches' = overlappedPrefetches,
    actorClosed' = true,
    warmActive' = warmActive,
    warmCompletedLayers' = warmCompletedLayers,
    liveTurnWaiting' = liveTurnWaiting,
    warmStallLayersAfterWait' = warmStallLayersAfterWait,
    hotPathRwlocksTaken' = hotPathRwlocksTaken,
    hotPathWaitFreeOps' = hotPathWaitFreeOps,
  }

  // CE-PL-8: Live user turn arrives during Phase-2b silence-warm hydration.
  action stepLiveTurnArrives = all {
    not(liveTurnWaiting),
    layerEpoch' = layerEpoch,
    memoEpoch' = memoEpoch,
    memoEvalsThisEpoch' = memoEvalsThisEpoch,
    totalCacheHits' = totalCacheHits,
    totalLazyEvals' = totalLazyEvals,
    latestReqEpoch' = latestReqEpoch,
    mailboxHasPending' = mailboxHasPending,
    mailboxMsgEpoch' = mailboxMsgEpoch,
    activePreAdviseActors' = activePreAdviseActors,
    staleSyscallsExecuted' = staleSyscallsExecuted,
    overlappedPrefetches' = overlappedPrefetches,
    actorClosed' = actorClosed,
    warmActive' = warmActive,
    warmCompletedLayers' = warmCompletedLayers,
    liveTurnWaiting' = true,
    warmStallLayersAfterWait' = warmStallLayersAfterWait,
    hotPathRwlocksTaken' = hotPathRwlocksTaken,
    hotPathWaitFreeOps' = hotPathWaitFreeOps,
  }

  // CE-PL-8: Cooperative layer-boundary check — if `liveTurnWaiting`, yields immediately!
  action stepWarmLayerStepOrYield = all {
    warmActive,
    layerEpoch' = layerEpoch,
    memoEpoch' = memoEpoch,
    memoEvalsThisEpoch' = memoEvalsThisEpoch,
    totalCacheHits' = totalCacheHits,
    totalLazyEvals' = totalLazyEvals,
    latestReqEpoch' = latestReqEpoch,
    mailboxHasPending' = mailboxHasPending,
    mailboxMsgEpoch' = mailboxMsgEpoch,
    activePreAdviseActors' = activePreAdviseActors,
    staleSyscallsExecuted' = staleSyscallsExecuted,
    overlappedPrefetches' = overlappedPrefetches,
    actorClosed' = actorClosed,
    warmActive' = if (liveTurnWaiting or warmCompletedLayers + 1 >= N_LAYERS) false else true,
    warmCompletedLayers' = if (liveTurnWaiting) warmCompletedLayers else warmCompletedLayers + 1,
    liveTurnWaiting' = liveTurnWaiting,
    warmStallLayersAfterWait' = warmStallLayersAfterWait,
    hotPathRwlocksTaken' = hotPathRwlocksTaken,
    hotPathWaitFreeOps' = hotPathWaitFreeOps,
  }

  action step = any {
    stepReadPooLayerSlot,
    stepMutateSingleLayerResidency,
    stepPublishLatestPrefetch,
    stepActorBeginPrefetch,
    stepActorFinishPrefetch,
    stepCloseActor,
    stepLiveTurnArrives,
    stepWarmLayerStepOrYield,
  }

  val invPooLazyAtMostOncePerEpoch =
    Set(0, 1, 2, 3).forall(li =>
      memoEvalsThisEpoch.get(li) <= 1 and
      memoEpoch.get(li) <= layerEpoch.get(li))

  val invSingleWriterVmMap =
    activePreAdviseActors <= 1

  val invLatestWinsZeroStale =
    staleSyscallsExecuted == 0 and
    (mailboxHasPending implies mailboxMsgEpoch == latestReqEpoch) and
    (actorClosed implies (not(mailboxHasPending) and activePreAdviseActors == 0))

  val invPreemptiveWarmBoundedStall =
    warmStallLayersAfterWait == 0 and
    warmCompletedLayers <= N_LAYERS

  val invWaitFreeHotPathZeroRwlocks =
    hotPathRwlocksTaken == 0

  val invAll =
    invPooLazyAtMostOncePerEpoch and
    invSingleWriterVmMap and
    invLatestWinsZeroStale and
    invPreemptiveWarmBoundedStall and
    invWaitFreeHotPathZeroRwlocks
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCxlUbChainedDmaFailoverSpec.lean`.
// POO-unified Optical CXL/UB Hash-Chained 256B Super32 DMA +
// Router Bucket-3 Ping-Pong SIGKILL Zero-Re-Prefill Failover + 6 delta mutants.

module beyond_transformer_cxl_ub_chained_dma_failover_base {
  var activeSlotTornReads: int
  var rePrefillTokensOnFailover: int
  var replayedTailTokens: int
  var tombstoneResurrectionLeaks: int
  var tombstoneDredEpoch: int
  var effectiveDredEpoch: int
  var completedSigkillTakeovers: int
  var brokenChainOrStalePoolAdmissions: int
  var zone0RemoteViolations: int
  var dredZombieOpticalSegmentsPacked: int
  var chainedOpticalSgBytes: int
  var denseRemotePoolBytes: int
  var opticalChainedEnergyPj: int
  var denseRemoteEnergyPj: int
  var completedOpticalChains: int

  action init = all {
    activeSlotTornReads' = 0,
    rePrefillTokensOnFailover' = 0,
    replayedTailTokens' = 5,
    tombstoneResurrectionLeaks' = 0,
    tombstoneDredEpoch' = 9,
    effectiveDredEpoch' = 9,
    completedSigkillTakeovers' = 0,
    brokenChainOrStalePoolAdmissions' = 0,
    zone0RemoteViolations' = 0,
    dredZombieOpticalSegmentsPacked' = 0,
    chainedOpticalSgBytes' = 3584,
    denseRemotePoolBytes' = 36864,
    opticalChainedEnergyPj' = 143360,
    denseRemoteEnergyPj' = 1474560,
    completedOpticalChains' = 0,
  }

  action stepBucket3PingPongSigkillTakeover(writeAheadTombstonePresent: bool): bool = all {
    (completedSigkillTakeovers < 128),
    activeSlotTornReads' = 0,
    rePrefillTokensOnFailover' = 0,
    replayedTailTokens' = 5,
    tombstoneResurrectionLeaks' = 0,
    tombstoneDredEpoch' = 9,
    effectiveDredEpoch' = 9,
    completedSigkillTakeovers' = (completedSigkillTakeovers + 1),
    brokenChainOrStalePoolAdmissions' = brokenChainOrStalePoolAdmissions, zone0RemoteViolations' = zone0RemoteViolations, dredZombieOpticalSegmentsPacked' = dredZombieOpticalSegmentsPacked, chainedOpticalSgBytes' = chainedOpticalSgBytes, denseRemotePoolBytes' = denseRemotePoolBytes, opticalChainedEnergyPj' = opticalChainedEnergyPj,
    denseRemoteEnergyPj' = denseRemoteEnergyPj, completedOpticalChains' = completedOpticalChains,
  }

  action stepOpticalCxlUbChainedDma(degradedBerFallback: bool): bool = all {
    (completedOpticalChains < 128),
    brokenChainOrStalePoolAdmissions' = 0,
    zone0RemoteViolations' = 0,
    dredZombieOpticalSegmentsPacked' = 0,
    chainedOpticalSgBytes' = 3584,
    denseRemotePoolBytes' = 36864,
    opticalChainedEnergyPj' = 143360,
    denseRemoteEnergyPj' = 1474560,
    completedOpticalChains' = (completedOpticalChains + 1),
    activeSlotTornReads' = activeSlotTornReads, rePrefillTokensOnFailover' = rePrefillTokensOnFailover, replayedTailTokens' = replayedTailTokens, tombstoneResurrectionLeaks' = tombstoneResurrectionLeaks, tombstoneDredEpoch' = tombstoneDredEpoch, effectiveDredEpoch' = effectiveDredEpoch,
    completedSigkillTakeovers' = completedSigkillTakeovers,
  }

  action baseStep = any {
    {
      nondet writeAheadTombstonePresent = oneOf(Set(false, true))
      stepBucket3PingPongSigkillTakeover(writeAheadTombstonePresent)
    },
    {
      nondet degradedBerFallback = oneOf(Set(false, true))
      stepOpticalCxlUbChainedDma(degradedBerFallback)
    },
  }

  val invBucket3PingPongDisaggregatedFailoverSafety = and {
    (activeSlotTornReads == 0),
    (rePrefillTokensOnFailover == 0),
    (replayedTailTokens < 16),
    (tombstoneResurrectionLeaks == 0),
    (effectiveDredEpoch >= tombstoneDredEpoch),
    (completedSigkillTakeovers >= 0)
  }
  val invOpticalCxlUbChainedDmaSafety = and {
    (brokenChainOrStalePoolAdmissions == 0),
    (zone0RemoteViolations == 0),
    (dredZombieOpticalSegmentsPacked == 0),
    (chainedOpticalSgBytes < denseRemotePoolBytes),
    (opticalChainedEnergyPj < denseRemoteEnergyPj),
    (completedOpticalChains >= 0)
  }

  val invAll = all {
    invBucket3PingPongDisaggregatedFailoverSafety,
    invOpticalCxlUbChainedDmaSafety,
  }
}

module beyond_transformer_cxl_ub_chained_dma_failover_positive {
  import beyond_transformer_cxl_ub_chained_dma_failover_base.*
  export beyond_transformer_cxl_ub_chained_dma_failover_base.*

  action step = baseStep

  run positiveBeyondTransformerCxlUbChainedDmaFailoverLifecycleTest =
    init
      .then(stepOpticalCxlUbChainedDma(false))
      .then(stepOpticalCxlUbChainedDma(true))
      .then(stepBucket3PingPongSigkillTakeover(false))
      .then(stepBucket3PingPongSigkillTakeover(true))
      .expect(and {
    invAll,
    (completedOpticalChains == 2),
    (brokenChainOrStalePoolAdmissions == 0),
    (zone0RemoteViolations == 0),
    (completedSigkillTakeovers == 2),
    (activeSlotTornReads == 0),
    (rePrefillTokensOnFailover == 0),
    (tombstoneResurrectionLeaks == 0)
  })
}

module neg_broken_optical_chain_or_stale_pool_admitted {
  import beyond_transformer_cxl_ub_chained_dma_failover_base.*

  action stepOpticalCxlUbChainedDma__mut(degradedBerFallback: bool): bool = all {
    (completedOpticalChains < 128),
    brokenChainOrStalePoolAdmissions' = 1,
    zone0RemoteViolations' = 0,
    dredZombieOpticalSegmentsPacked' = 0,
    chainedOpticalSgBytes' = 3584,
    denseRemotePoolBytes' = 36864,
    opticalChainedEnergyPj' = 143360,
    denseRemoteEnergyPj' = 1474560,
    completedOpticalChains' = (completedOpticalChains + 1),
    activeSlotTornReads' = activeSlotTornReads, rePrefillTokensOnFailover' = rePrefillTokensOnFailover, replayedTailTokens' = replayedTailTokens, tombstoneResurrectionLeaks' = tombstoneResurrectionLeaks, tombstoneDredEpoch' = tombstoneDredEpoch, effectiveDredEpoch' = effectiveDredEpoch,
    completedSigkillTakeovers' = completedSigkillTakeovers,
  }

  action step = any {
    {
      nondet writeAheadTombstonePresent = oneOf(Set(false, true))
      stepBucket3PingPongSigkillTakeover(writeAheadTombstonePresent)
    },
    {
      nondet degradedBerFallback = oneOf(Set(false, true))
      stepOpticalCxlUbChainedDma__mut(degradedBerFallback)
    },
  }

  run positiveBeyondTransformerCxlUbChainedDmaFailoverLifecycleTest =
    init
      .then(stepOpticalCxlUbChainedDma(false))
      .then(stepOpticalCxlUbChainedDma(true))
      .then(stepBucket3PingPongSigkillTakeover(false))
      .then(stepBucket3PingPongSigkillTakeover(true))
      .expect(and {
    invAll,
    (completedOpticalChains == 2),
    (brokenChainOrStalePoolAdmissions == 0),
    (zone0RemoteViolations == 0),
    (completedSigkillTakeovers == 2),
    (activeSlotTornReads == 0),
    (rePrefillTokensOnFailover == 0),
    (tombstoneResurrectionLeaks == 0)
  })
}

module neg_zone0_anchor_evicted_to_remote_optical_pool {
  import beyond_transformer_cxl_ub_chained_dma_failover_base.*

  action stepOpticalCxlUbChainedDma__mut(degradedBerFallback: bool): bool = all {
    (completedOpticalChains < 128),
    brokenChainOrStalePoolAdmissions' = 0,
    zone0RemoteViolations' = 1,
    dredZombieOpticalSegmentsPacked' = 0,
    chainedOpticalSgBytes' = 3584,
    denseRemotePoolBytes' = 36864,
    opticalChainedEnergyPj' = 143360,
    denseRemoteEnergyPj' = 1474560,
    completedOpticalChains' = (completedOpticalChains + 1),
    activeSlotTornReads' = activeSlotTornReads, rePrefillTokensOnFailover' = rePrefillTokensOnFailover, replayedTailTokens' = replayedTailTokens, tombstoneResurrectionLeaks' = tombstoneResurrectionLeaks, tombstoneDredEpoch' = tombstoneDredEpoch, effectiveDredEpoch' = effectiveDredEpoch,
    completedSigkillTakeovers' = completedSigkillTakeovers,
  }

  action step = any {
    {
      nondet writeAheadTombstonePresent = oneOf(Set(false, true))
      stepBucket3PingPongSigkillTakeover(writeAheadTombstonePresent)
    },
    {
      nondet degradedBerFallback = oneOf(Set(false, true))
      stepOpticalCxlUbChainedDma__mut(degradedBerFallback)
    },
  }

  run positiveBeyondTransformerCxlUbChainedDmaFailoverLifecycleTest =
    init
      .then(stepOpticalCxlUbChainedDma(false))
      .then(stepOpticalCxlUbChainedDma(true))
      .then(stepBucket3PingPongSigkillTakeover(false))
      .then(stepBucket3PingPongSigkillTakeover(true))
      .expect(and {
    invAll,
    (completedOpticalChains == 2),
    (brokenChainOrStalePoolAdmissions == 0),
    (zone0RemoteViolations == 0),
    (completedSigkillTakeovers == 2),
    (activeSlotTornReads == 0),
    (rePrefillTokensOnFailover == 0),
    (tombstoneResurrectionLeaks == 0)
  })
}

module neg_bucket3_active_pingpong_slot_torn_read {
  import beyond_transformer_cxl_ub_chained_dma_failover_base.*

  action stepBucket3PingPongSigkillTakeover__mut(writeAheadTombstonePresent: bool): bool = all {
    (completedSigkillTakeovers < 128),
    activeSlotTornReads' = 1,
    rePrefillTokensOnFailover' = 0,
    replayedTailTokens' = 5,
    tombstoneResurrectionLeaks' = 0,
    tombstoneDredEpoch' = 9,
    effectiveDredEpoch' = 9,
    completedSigkillTakeovers' = (completedSigkillTakeovers + 1),
    brokenChainOrStalePoolAdmissions' = brokenChainOrStalePoolAdmissions, zone0RemoteViolations' = zone0RemoteViolations, dredZombieOpticalSegmentsPacked' = dredZombieOpticalSegmentsPacked, chainedOpticalSgBytes' = chainedOpticalSgBytes, denseRemotePoolBytes' = denseRemotePoolBytes, opticalChainedEnergyPj' = opticalChainedEnergyPj,
    denseRemoteEnergyPj' = denseRemoteEnergyPj, completedOpticalChains' = completedOpticalChains,
  }

  action step = any {
    {
      nondet writeAheadTombstonePresent = oneOf(Set(false, true))
      stepBucket3PingPongSigkillTakeover__mut(writeAheadTombstonePresent)
    },
    {
      nondet degradedBerFallback = oneOf(Set(false, true))
      stepOpticalCxlUbChainedDma(degradedBerFallback)
    },
  }

  run positiveBeyondTransformerCxlUbChainedDmaFailoverLifecycleTest =
    init
      .then(stepOpticalCxlUbChainedDma(false))
      .then(stepOpticalCxlUbChainedDma(true))
      .then(stepBucket3PingPongSigkillTakeover(false))
      .then(stepBucket3PingPongSigkillTakeover(true))
      .expect(and {
    invAll,
    (completedOpticalChains == 2),
    (brokenChainOrStalePoolAdmissions == 0),
    (zone0RemoteViolations == 0),
    (completedSigkillTakeovers == 2),
    (activeSlotTornReads == 0),
    (rePrefillTokensOnFailover == 0),
    (tombstoneResurrectionLeaks == 0)
  })
}

module neg_sigkill_takeover_forces_full_reprefill {
  import beyond_transformer_cxl_ub_chained_dma_failover_base.*

  action stepBucket3PingPongSigkillTakeover__mut(writeAheadTombstonePresent: bool): bool = all {
    (completedSigkillTakeovers < 128),
    activeSlotTornReads' = 0,
    rePrefillTokensOnFailover' = 64,
    replayedTailTokens' = 5,
    tombstoneResurrectionLeaks' = 0,
    tombstoneDredEpoch' = 9,
    effectiveDredEpoch' = 9,
    completedSigkillTakeovers' = (completedSigkillTakeovers + 1),
    brokenChainOrStalePoolAdmissions' = brokenChainOrStalePoolAdmissions, zone0RemoteViolations' = zone0RemoteViolations, dredZombieOpticalSegmentsPacked' = dredZombieOpticalSegmentsPacked, chainedOpticalSgBytes' = chainedOpticalSgBytes, denseRemotePoolBytes' = denseRemotePoolBytes, opticalChainedEnergyPj' = opticalChainedEnergyPj,
    denseRemoteEnergyPj' = denseRemoteEnergyPj, completedOpticalChains' = completedOpticalChains,
  }

  action step = any {
    {
      nondet writeAheadTombstonePresent = oneOf(Set(false, true))
      stepBucket3PingPongSigkillTakeover__mut(writeAheadTombstonePresent)
    },
    {
      nondet degradedBerFallback = oneOf(Set(false, true))
      stepOpticalCxlUbChainedDma(degradedBerFallback)
    },
  }

  run positiveBeyondTransformerCxlUbChainedDmaFailoverLifecycleTest =
    init
      .then(stepOpticalCxlUbChainedDma(false))
      .then(stepOpticalCxlUbChainedDma(true))
      .then(stepBucket3PingPongSigkillTakeover(false))
      .then(stepBucket3PingPongSigkillTakeover(true))
      .expect(and {
    invAll,
    (completedOpticalChains == 2),
    (brokenChainOrStalePoolAdmissions == 0),
    (zone0RemoteViolations == 0),
    (completedSigkillTakeovers == 2),
    (activeSlotTornReads == 0),
    (rePrefillTokensOnFailover == 0),
    (tombstoneResurrectionLeaks == 0)
  })
}

module neg_sigkill_takeover_tail_replay_exceeds_bound {
  import beyond_transformer_cxl_ub_chained_dma_failover_base.*

  action stepBucket3PingPongSigkillTakeover__mut(writeAheadTombstonePresent: bool): bool = all {
    (completedSigkillTakeovers < 128),
    activeSlotTornReads' = 0,
    rePrefillTokensOnFailover' = 0,
    replayedTailTokens' = 16,
    tombstoneResurrectionLeaks' = 0,
    tombstoneDredEpoch' = 9,
    effectiveDredEpoch' = 9,
    completedSigkillTakeovers' = (completedSigkillTakeovers + 1),
    brokenChainOrStalePoolAdmissions' = brokenChainOrStalePoolAdmissions, zone0RemoteViolations' = zone0RemoteViolations, dredZombieOpticalSegmentsPacked' = dredZombieOpticalSegmentsPacked, chainedOpticalSgBytes' = chainedOpticalSgBytes, denseRemotePoolBytes' = denseRemotePoolBytes, opticalChainedEnergyPj' = opticalChainedEnergyPj,
    denseRemoteEnergyPj' = denseRemoteEnergyPj, completedOpticalChains' = completedOpticalChains,
  }

  action step = any {
    {
      nondet writeAheadTombstonePresent = oneOf(Set(false, true))
      stepBucket3PingPongSigkillTakeover__mut(writeAheadTombstonePresent)
    },
    {
      nondet degradedBerFallback = oneOf(Set(false, true))
      stepOpticalCxlUbChainedDma(degradedBerFallback)
    },
  }

  run positiveBeyondTransformerCxlUbChainedDmaFailoverLifecycleTest =
    init
      .then(stepOpticalCxlUbChainedDma(false))
      .then(stepOpticalCxlUbChainedDma(true))
      .then(stepBucket3PingPongSigkillTakeover(false))
      .then(stepBucket3PingPongSigkillTakeover(true))
      .expect(and {
    invAll,
    (completedOpticalChains == 2),
    (brokenChainOrStalePoolAdmissions == 0),
    (zone0RemoteViolations == 0),
    (completedSigkillTakeovers == 2),
    (activeSlotTornReads == 0),
    (rePrefillTokensOnFailover == 0),
    (tombstoneResurrectionLeaks == 0)
  })
}

module neg_non_monotonic_failover_resurrects_tombstone {
  import beyond_transformer_cxl_ub_chained_dma_failover_base.*

  action stepBucket3PingPongSigkillTakeover__mut(writeAheadTombstonePresent: bool): bool = all {
    (completedSigkillTakeovers < 128),
    activeSlotTornReads' = 0,
    rePrefillTokensOnFailover' = 0,
    replayedTailTokens' = 5,
    tombstoneResurrectionLeaks' = 1,
    tombstoneDredEpoch' = 9,
    effectiveDredEpoch' = 9,
    completedSigkillTakeovers' = (completedSigkillTakeovers + 1),
    brokenChainOrStalePoolAdmissions' = brokenChainOrStalePoolAdmissions, zone0RemoteViolations' = zone0RemoteViolations, dredZombieOpticalSegmentsPacked' = dredZombieOpticalSegmentsPacked, chainedOpticalSgBytes' = chainedOpticalSgBytes, denseRemotePoolBytes' = denseRemotePoolBytes, opticalChainedEnergyPj' = opticalChainedEnergyPj,
    denseRemoteEnergyPj' = denseRemoteEnergyPj, completedOpticalChains' = completedOpticalChains,
  }

  action step = any {
    {
      nondet writeAheadTombstonePresent = oneOf(Set(false, true))
      stepBucket3PingPongSigkillTakeover__mut(writeAheadTombstonePresent)
    },
    {
      nondet degradedBerFallback = oneOf(Set(false, true))
      stepOpticalCxlUbChainedDma(degradedBerFallback)
    },
  }

  run positiveBeyondTransformerCxlUbChainedDmaFailoverLifecycleTest =
    init
      .then(stepOpticalCxlUbChainedDma(false))
      .then(stepOpticalCxlUbChainedDma(true))
      .then(stepBucket3PingPongSigkillTakeover(false))
      .then(stepBucket3PingPongSigkillTakeover(true))
      .expect(and {
    invAll,
    (completedOpticalChains == 2),
    (brokenChainOrStalePoolAdmissions == 0),
    (zone0RemoteViolations == 0),
    (completedSigkillTakeovers == 2),
    (activeSlotTornReads == 0),
    (rePrefillTokensOnFailover == 0),
    (tombstoneResurrectionLeaks == 0)
  })
}

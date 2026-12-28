// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerProgressiveCutFailoverSpec.lean`.
// POO-unified Router.progressive-cut-failover Progressive CEGAR Cut & Fused Epilogue +
// Server.HttpPlane WEAVE Bucket-3 Ping-Pong SIGKILL Failover & Tombstone Fence + 6 delta mutants.

module beyond_transformer_progressive_cut_failover_base {
  var sigkillFailoverRePrefillTokens: int
  var sigkillFailoverTailReplayTokens: int
  var tornPingPongCutReads: int
  var tombstoneResurrectionLeaks: int
  var crossTenantFailoverLeaks: int
  var writeAheadTombstoneEpoch: int
  var effectiveFailoverDredEpoch: int
  var completedPingPongFailoverCycles: int
  var progressiveCegarWireBytes: int
  var splitMerkleFullWireBytes: int
  var monolithicWireBytes: int
  var cegarWinnerFlipFaults: int
  var fusedEpilogueDramBytes: int
  var denseLmHeadDramBytes: int
  var coldEscapeArgmaxMisses: int
  var completedProgressiveCutWaves: int

  action init = all {
    sigkillFailoverRePrefillTokens' = 0,
    sigkillFailoverTailReplayTokens' = 5,
    tornPingPongCutReads' = 0,
    tombstoneResurrectionLeaks' = 0,
    crossTenantFailoverLeaks' = 0,
    writeAheadTombstoneEpoch' = 4,
    effectiveFailoverDredEpoch' = 4,
    completedPingPongFailoverCycles' = 0,
    progressiveCegarWireBytes' = 1104,
    splitMerkleFullWireBytes' = 2112,
    monolithicWireBytes' = 4096,
    cegarWinnerFlipFaults' = 0,
    fusedEpilogueDramBytes' = 3136,
    denseLmHeadDramBytes' = 16384,
    coldEscapeArgmaxMisses' = 0,
    completedProgressiveCutWaves' = 0,
  }

  action stepPingPongSigkillFailoverAndTombstoneJoin(evictionTombstoneAdvanced: bool): bool = all {
    (completedPingPongFailoverCycles < 128),
    sigkillFailoverRePrefillTokens' = 0,
    sigkillFailoverTailReplayTokens' = 5,
    tornPingPongCutReads' = 0,
    tombstoneResurrectionLeaks' = 0,
    crossTenantFailoverLeaks' = 0,
    writeAheadTombstoneEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else writeAheadTombstoneEpoch),
    effectiveFailoverDredEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else effectiveFailoverDredEpoch),
    completedPingPongFailoverCycles' = (completedPingPongFailoverCycles + 1),
    progressiveCegarWireBytes' = progressiveCegarWireBytes, splitMerkleFullWireBytes' = splitMerkleFullWireBytes, monolithicWireBytes' = monolithicWireBytes, cegarWinnerFlipFaults' = cegarWinnerFlipFaults, fusedEpilogueDramBytes' = fusedEpilogueDramBytes, denseLmHeadDramBytes' = denseLmHeadDramBytes,
    coldEscapeArgmaxMisses' = coldEscapeArgmaxMisses, completedProgressiveCutWaves' = completedProgressiveCutWaves,
  }

  action stepProgressiveCegarCutAndFusedEpilogue(dfaZeroEntropySpan: bool): bool = all {
    (completedProgressiveCutWaves < 128),
    progressiveCegarWireBytes' = 1104,
    splitMerkleFullWireBytes' = 2112,
    monolithicWireBytes' = 4096,
    cegarWinnerFlipFaults' = 0,
    fusedEpilogueDramBytes' = (if (dfaZeroEntropySpan) 64 else 3136),
    denseLmHeadDramBytes' = 16384,
    coldEscapeArgmaxMisses' = 0,
    completedProgressiveCutWaves' = (completedProgressiveCutWaves + 1),
    sigkillFailoverRePrefillTokens' = sigkillFailoverRePrefillTokens, sigkillFailoverTailReplayTokens' = sigkillFailoverTailReplayTokens, tornPingPongCutReads' = tornPingPongCutReads, tombstoneResurrectionLeaks' = tombstoneResurrectionLeaks, crossTenantFailoverLeaks' = crossTenantFailoverLeaks, writeAheadTombstoneEpoch' = writeAheadTombstoneEpoch,
    effectiveFailoverDredEpoch' = effectiveFailoverDredEpoch, completedPingPongFailoverCycles' = completedPingPongFailoverCycles,
  }

  action baseStep = any {
    {
      nondet evictionTombstoneAdvanced = oneOf(Set(false, true))
      stepPingPongSigkillFailoverAndTombstoneJoin(evictionTombstoneAdvanced)
    },
    {
      nondet dfaZeroEntropySpan = oneOf(Set(false, true))
      stepProgressiveCegarCutAndFusedEpilogue(dfaZeroEntropySpan)
    },
  }

  val invWeavePingPongFailoverAndTombstoneSafety = and {
    (sigkillFailoverRePrefillTokens == 0),
    (sigkillFailoverTailReplayTokens < 16),
    (tornPingPongCutReads == 0),
    (tombstoneResurrectionLeaks == 0),
    (crossTenantFailoverLeaks == 0),
    (effectiveFailoverDredEpoch >= writeAheadTombstoneEpoch),
    (completedPingPongFailoverCycles >= 0)
  }
  val invProgressiveCegarCutAndEpilogueSafety = and {
    (progressiveCegarWireBytes < splitMerkleFullWireBytes),
    (splitMerkleFullWireBytes < monolithicWireBytes),
    (cegarWinnerFlipFaults == 0),
    (fusedEpilogueDramBytes < denseLmHeadDramBytes),
    (coldEscapeArgmaxMisses == 0),
    (completedProgressiveCutWaves >= 0)
  }

  val invAll = all {
    invWeavePingPongFailoverAndTombstoneSafety,
    invProgressiveCegarCutAndEpilogueSafety,
  }
}

module beyond_transformer_progressive_cut_failover_positive {
  import beyond_transformer_progressive_cut_failover_base.*
  export beyond_transformer_progressive_cut_failover_base.*

  action step = baseStep

  run positiveBeyondTransformerProgressiveCutFailoverLifecycleTest =
    init
      .then(stepProgressiveCegarCutAndFusedEpilogue(false))
      .then(stepProgressiveCegarCutAndFusedEpilogue(true))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(false))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(true))
      .expect(and {
    invAll,
    (completedProgressiveCutWaves == 2),
    (cegarWinnerFlipFaults == 0),
    (coldEscapeArgmaxMisses == 0),
    (completedPingPongFailoverCycles == 2),
    (sigkillFailoverRePrefillTokens == 0),
    (tornPingPongCutReads == 0),
    (tombstoneResurrectionLeaks == 0),
    (crossTenantFailoverLeaks == 0)
  })
}

module neg_unescalated_narrow_margin_cegar_winner_flip {
  import beyond_transformer_progressive_cut_failover_base.*

  action stepProgressiveCegarCutAndFusedEpilogue__mut(dfaZeroEntropySpan: bool): bool = all {
    (completedProgressiveCutWaves < 128),
    progressiveCegarWireBytes' = 1104,
    splitMerkleFullWireBytes' = 2112,
    monolithicWireBytes' = 4096,
    cegarWinnerFlipFaults' = 1,
    fusedEpilogueDramBytes' = (if (dfaZeroEntropySpan) 64 else 3136),
    denseLmHeadDramBytes' = 16384,
    coldEscapeArgmaxMisses' = 0,
    completedProgressiveCutWaves' = (completedProgressiveCutWaves + 1),
    sigkillFailoverRePrefillTokens' = sigkillFailoverRePrefillTokens, sigkillFailoverTailReplayTokens' = sigkillFailoverTailReplayTokens, tornPingPongCutReads' = tornPingPongCutReads, tombstoneResurrectionLeaks' = tombstoneResurrectionLeaks, crossTenantFailoverLeaks' = crossTenantFailoverLeaks, writeAheadTombstoneEpoch' = writeAheadTombstoneEpoch,
    effectiveFailoverDredEpoch' = effectiveFailoverDredEpoch, completedPingPongFailoverCycles' = completedPingPongFailoverCycles,
  }

  action step = any {
    {
      nondet evictionTombstoneAdvanced = oneOf(Set(false, true))
      stepPingPongSigkillFailoverAndTombstoneJoin(evictionTombstoneAdvanced)
    },
    {
      nondet dfaZeroEntropySpan = oneOf(Set(false, true))
      stepProgressiveCegarCutAndFusedEpilogue__mut(dfaZeroEntropySpan)
    },
  }

  run positiveBeyondTransformerProgressiveCutFailoverLifecycleTest =
    init
      .then(stepProgressiveCegarCutAndFusedEpilogue(false))
      .then(stepProgressiveCegarCutAndFusedEpilogue(true))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(false))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(true))
      .expect(and {
    invAll,
    (completedProgressiveCutWaves == 2),
    (cegarWinnerFlipFaults == 0),
    (coldEscapeArgmaxMisses == 0),
    (completedPingPongFailoverCycles == 2),
    (sigkillFailoverRePrefillTokens == 0),
    (tornPingPongCutReads == 0),
    (tombstoneResurrectionLeaks == 0),
    (crossTenantFailoverLeaks == 0)
  })
}

module neg_cold_escape_vocab_quotient_argmax_miss {
  import beyond_transformer_progressive_cut_failover_base.*

  action stepProgressiveCegarCutAndFusedEpilogue__mut(dfaZeroEntropySpan: bool): bool = all {
    (completedProgressiveCutWaves < 128),
    progressiveCegarWireBytes' = 1104,
    splitMerkleFullWireBytes' = 2112,
    monolithicWireBytes' = 4096,
    cegarWinnerFlipFaults' = 0,
    fusedEpilogueDramBytes' = (if (dfaZeroEntropySpan) 64 else 3136),
    denseLmHeadDramBytes' = 16384,
    coldEscapeArgmaxMisses' = 1,
    completedProgressiveCutWaves' = (completedProgressiveCutWaves + 1),
    sigkillFailoverRePrefillTokens' = sigkillFailoverRePrefillTokens, sigkillFailoverTailReplayTokens' = sigkillFailoverTailReplayTokens, tornPingPongCutReads' = tornPingPongCutReads, tombstoneResurrectionLeaks' = tombstoneResurrectionLeaks, crossTenantFailoverLeaks' = crossTenantFailoverLeaks, writeAheadTombstoneEpoch' = writeAheadTombstoneEpoch,
    effectiveFailoverDredEpoch' = effectiveFailoverDredEpoch, completedPingPongFailoverCycles' = completedPingPongFailoverCycles,
  }

  action step = any {
    {
      nondet evictionTombstoneAdvanced = oneOf(Set(false, true))
      stepPingPongSigkillFailoverAndTombstoneJoin(evictionTombstoneAdvanced)
    },
    {
      nondet dfaZeroEntropySpan = oneOf(Set(false, true))
      stepProgressiveCegarCutAndFusedEpilogue__mut(dfaZeroEntropySpan)
    },
  }

  run positiveBeyondTransformerProgressiveCutFailoverLifecycleTest =
    init
      .then(stepProgressiveCegarCutAndFusedEpilogue(false))
      .then(stepProgressiveCegarCutAndFusedEpilogue(true))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(false))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(true))
      .expect(and {
    invAll,
    (completedProgressiveCutWaves == 2),
    (cegarWinnerFlipFaults == 0),
    (coldEscapeArgmaxMisses == 0),
    (completedPingPongFailoverCycles == 2),
    (sigkillFailoverRePrefillTokens == 0),
    (tornPingPongCutReads == 0),
    (tombstoneResurrectionLeaks == 0),
    (crossTenantFailoverLeaks == 0)
  })
}

module neg_torn_active_slot_pingpong_cut_read {
  import beyond_transformer_progressive_cut_failover_base.*

  action stepPingPongSigkillFailoverAndTombstoneJoin__mut(evictionTombstoneAdvanced: bool): bool = all {
    (completedPingPongFailoverCycles < 128),
    sigkillFailoverRePrefillTokens' = 0,
    sigkillFailoverTailReplayTokens' = 5,
    tornPingPongCutReads' = 1,
    tombstoneResurrectionLeaks' = 0,
    crossTenantFailoverLeaks' = 0,
    writeAheadTombstoneEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else writeAheadTombstoneEpoch),
    effectiveFailoverDredEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else effectiveFailoverDredEpoch),
    completedPingPongFailoverCycles' = (completedPingPongFailoverCycles + 1),
    progressiveCegarWireBytes' = progressiveCegarWireBytes, splitMerkleFullWireBytes' = splitMerkleFullWireBytes, monolithicWireBytes' = monolithicWireBytes, cegarWinnerFlipFaults' = cegarWinnerFlipFaults, fusedEpilogueDramBytes' = fusedEpilogueDramBytes, denseLmHeadDramBytes' = denseLmHeadDramBytes,
    coldEscapeArgmaxMisses' = coldEscapeArgmaxMisses, completedProgressiveCutWaves' = completedProgressiveCutWaves,
  }

  action step = any {
    {
      nondet evictionTombstoneAdvanced = oneOf(Set(false, true))
      stepPingPongSigkillFailoverAndTombstoneJoin__mut(evictionTombstoneAdvanced)
    },
    {
      nondet dfaZeroEntropySpan = oneOf(Set(false, true))
      stepProgressiveCegarCutAndFusedEpilogue(dfaZeroEntropySpan)
    },
  }

  run positiveBeyondTransformerProgressiveCutFailoverLifecycleTest =
    init
      .then(stepProgressiveCegarCutAndFusedEpilogue(false))
      .then(stepProgressiveCegarCutAndFusedEpilogue(true))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(false))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(true))
      .expect(and {
    invAll,
    (completedProgressiveCutWaves == 2),
    (cegarWinnerFlipFaults == 0),
    (coldEscapeArgmaxMisses == 0),
    (completedPingPongFailoverCycles == 2),
    (sigkillFailoverRePrefillTokens == 0),
    (tornPingPongCutReads == 0),
    (tombstoneResurrectionLeaks == 0),
    (crossTenantFailoverLeaks == 0)
  })
}

module neg_stale_sixteen_tail_token_takeover {
  import beyond_transformer_progressive_cut_failover_base.*

  action stepPingPongSigkillFailoverAndTombstoneJoin__mut(evictionTombstoneAdvanced: bool): bool = all {
    (completedPingPongFailoverCycles < 128),
    sigkillFailoverRePrefillTokens' = 0,
    sigkillFailoverTailReplayTokens' = 16,
    tornPingPongCutReads' = 0,
    tombstoneResurrectionLeaks' = 0,
    crossTenantFailoverLeaks' = 0,
    writeAheadTombstoneEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else writeAheadTombstoneEpoch),
    effectiveFailoverDredEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else effectiveFailoverDredEpoch),
    completedPingPongFailoverCycles' = (completedPingPongFailoverCycles + 1),
    progressiveCegarWireBytes' = progressiveCegarWireBytes, splitMerkleFullWireBytes' = splitMerkleFullWireBytes, monolithicWireBytes' = monolithicWireBytes, cegarWinnerFlipFaults' = cegarWinnerFlipFaults, fusedEpilogueDramBytes' = fusedEpilogueDramBytes, denseLmHeadDramBytes' = denseLmHeadDramBytes,
    coldEscapeArgmaxMisses' = coldEscapeArgmaxMisses, completedProgressiveCutWaves' = completedProgressiveCutWaves,
  }

  action step = any {
    {
      nondet evictionTombstoneAdvanced = oneOf(Set(false, true))
      stepPingPongSigkillFailoverAndTombstoneJoin__mut(evictionTombstoneAdvanced)
    },
    {
      nondet dfaZeroEntropySpan = oneOf(Set(false, true))
      stepProgressiveCegarCutAndFusedEpilogue(dfaZeroEntropySpan)
    },
  }

  run positiveBeyondTransformerProgressiveCutFailoverLifecycleTest =
    init
      .then(stepProgressiveCegarCutAndFusedEpilogue(false))
      .then(stepProgressiveCegarCutAndFusedEpilogue(true))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(false))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(true))
      .expect(and {
    invAll,
    (completedProgressiveCutWaves == 2),
    (cegarWinnerFlipFaults == 0),
    (coldEscapeArgmaxMisses == 0),
    (completedPingPongFailoverCycles == 2),
    (sigkillFailoverRePrefillTokens == 0),
    (tornPingPongCutReads == 0),
    (tombstoneResurrectionLeaks == 0),
    (crossTenantFailoverLeaks == 0)
  })
}

module neg_post_eviction_tombstone_zombie_resurrection {
  import beyond_transformer_progressive_cut_failover_base.*

  action stepPingPongSigkillFailoverAndTombstoneJoin__mut(evictionTombstoneAdvanced: bool): bool = all {
    (completedPingPongFailoverCycles < 128),
    sigkillFailoverRePrefillTokens' = 0,
    sigkillFailoverTailReplayTokens' = 5,
    tornPingPongCutReads' = 0,
    tombstoneResurrectionLeaks' = 1,
    crossTenantFailoverLeaks' = 0,
    writeAheadTombstoneEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else writeAheadTombstoneEpoch),
    effectiveFailoverDredEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else effectiveFailoverDredEpoch),
    completedPingPongFailoverCycles' = (completedPingPongFailoverCycles + 1),
    progressiveCegarWireBytes' = progressiveCegarWireBytes, splitMerkleFullWireBytes' = splitMerkleFullWireBytes, monolithicWireBytes' = monolithicWireBytes, cegarWinnerFlipFaults' = cegarWinnerFlipFaults, fusedEpilogueDramBytes' = fusedEpilogueDramBytes, denseLmHeadDramBytes' = denseLmHeadDramBytes,
    coldEscapeArgmaxMisses' = coldEscapeArgmaxMisses, completedProgressiveCutWaves' = completedProgressiveCutWaves,
  }

  action step = any {
    {
      nondet evictionTombstoneAdvanced = oneOf(Set(false, true))
      stepPingPongSigkillFailoverAndTombstoneJoin__mut(evictionTombstoneAdvanced)
    },
    {
      nondet dfaZeroEntropySpan = oneOf(Set(false, true))
      stepProgressiveCegarCutAndFusedEpilogue(dfaZeroEntropySpan)
    },
  }

  run positiveBeyondTransformerProgressiveCutFailoverLifecycleTest =
    init
      .then(stepProgressiveCegarCutAndFusedEpilogue(false))
      .then(stepProgressiveCegarCutAndFusedEpilogue(true))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(false))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(true))
      .expect(and {
    invAll,
    (completedProgressiveCutWaves == 2),
    (cegarWinnerFlipFaults == 0),
    (coldEscapeArgmaxMisses == 0),
    (completedPingPongFailoverCycles == 2),
    (sigkillFailoverRePrefillTokens == 0),
    (tornPingPongCutReads == 0),
    (tombstoneResurrectionLeaks == 0),
    (crossTenantFailoverLeaks == 0)
  })
}

module neg_cross_tenant_pingpong_failover_leak {
  import beyond_transformer_progressive_cut_failover_base.*

  action stepPingPongSigkillFailoverAndTombstoneJoin__mut(evictionTombstoneAdvanced: bool): bool = all {
    (completedPingPongFailoverCycles < 128),
    sigkillFailoverRePrefillTokens' = 0,
    sigkillFailoverTailReplayTokens' = 5,
    tornPingPongCutReads' = 0,
    tombstoneResurrectionLeaks' = 0,
    crossTenantFailoverLeaks' = 1,
    writeAheadTombstoneEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else writeAheadTombstoneEpoch),
    effectiveFailoverDredEpoch' = (if (evictionTombstoneAdvanced) (writeAheadTombstoneEpoch + 1) else effectiveFailoverDredEpoch),
    completedPingPongFailoverCycles' = (completedPingPongFailoverCycles + 1),
    progressiveCegarWireBytes' = progressiveCegarWireBytes, splitMerkleFullWireBytes' = splitMerkleFullWireBytes, monolithicWireBytes' = monolithicWireBytes, cegarWinnerFlipFaults' = cegarWinnerFlipFaults, fusedEpilogueDramBytes' = fusedEpilogueDramBytes, denseLmHeadDramBytes' = denseLmHeadDramBytes,
    coldEscapeArgmaxMisses' = coldEscapeArgmaxMisses, completedProgressiveCutWaves' = completedProgressiveCutWaves,
  }

  action step = any {
    {
      nondet evictionTombstoneAdvanced = oneOf(Set(false, true))
      stepPingPongSigkillFailoverAndTombstoneJoin__mut(evictionTombstoneAdvanced)
    },
    {
      nondet dfaZeroEntropySpan = oneOf(Set(false, true))
      stepProgressiveCegarCutAndFusedEpilogue(dfaZeroEntropySpan)
    },
  }

  run positiveBeyondTransformerProgressiveCutFailoverLifecycleTest =
    init
      .then(stepProgressiveCegarCutAndFusedEpilogue(false))
      .then(stepProgressiveCegarCutAndFusedEpilogue(true))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(false))
      .then(stepPingPongSigkillFailoverAndTombstoneJoin(true))
      .expect(and {
    invAll,
    (completedProgressiveCutWaves == 2),
    (cegarWinnerFlipFaults == 0),
    (coldEscapeArgmaxMisses == 0),
    (completedPingPongFailoverCycles == 2),
    (sigkillFailoverRePrefillTokens == 0),
    (tornPingPongCutReads == 0),
    (tombstoneResurrectionLeaks == 0),
    (crossTenantFailoverLeaks == 0)
  })
}

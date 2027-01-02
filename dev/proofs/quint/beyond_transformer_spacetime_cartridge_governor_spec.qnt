// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerSpacetimeCartridgeGovernorSpec.lean`.
// POO-unified Router.spacetime-cartridge-governor Bellman Spacetime Thinking & Ephemeral CoT KV +
// Server.HttpPlane WEAVE Bucket-1 E_univ Zero-Wave Cartridge & Tombstone Fence + 6 delta mutants.

module beyond_transformer_spacetime_cartridge_governor_base {
  var steadyStateCartridgeWakes: int
  var steadyStateL0Bytes: int
  var confirmTurnBytes: int
  var exploreDenseBytes: int
  var crossArchEisoCartridgeLeaks: int
  var taintedCartridgeGraduations: int
  var postDredOrTombstoneStaleL0Hits: int
  var writeAheadSessionTombstoneEpoch: int
  var effectiveCartridgeDredEpoch: int
  var completedCartridgeSelfAccelCycles: int
  var exactLosslessEarlyCloseFaults: int
  var gdnRoCoordinateDriftFaults: int
  var retractedThinkActiveBleedFaults: int
  var spineSubdepthMoeBytes: int
  var fullDepthMoeBytes: int
  var certifiedThinkWaves: int
  var unboundedThinkWaves: int
  var completedSpacetimeThinkTurns: int

  action init = all {
    steadyStateCartridgeWakes' = 0,
    steadyStateL0Bytes' = 64,
    confirmTurnBytes' = 32768,
    exploreDenseBytes' = 65536,
    crossArchEisoCartridgeLeaks' = 0,
    taintedCartridgeGraduations' = 0,
    postDredOrTombstoneStaleL0Hits' = 0,
    writeAheadSessionTombstoneEpoch' = 3,
    effectiveCartridgeDredEpoch' = 3,
    completedCartridgeSelfAccelCycles' = 0,
    exactLosslessEarlyCloseFaults' = 0,
    gdnRoCoordinateDriftFaults' = 0,
    retractedThinkActiveBleedFaults' = 0,
    spineSubdepthMoeBytes' = 8192,
    fullDepthMoeBytes' = 16384,
    certifiedThinkWaves' = 34,
    unboundedThinkWaves' = 130,
    completedSpacetimeThinkTurns' = 0,
  }

  action stepBucket1CartridgeGraduationAndTombstoneFence(dredOrTombstoneRetracted: bool): bool = all {
    (completedCartridgeSelfAccelCycles < 128),
    steadyStateCartridgeWakes' = 0,
    steadyStateL0Bytes' = 64,
    confirmTurnBytes' = 32768,
    exploreDenseBytes' = 65536,
    crossArchEisoCartridgeLeaks' = 0,
    taintedCartridgeGraduations' = 0,
    postDredOrTombstoneStaleL0Hits' = 0,
    writeAheadSessionTombstoneEpoch' = (if (dredOrTombstoneRetracted) (writeAheadSessionTombstoneEpoch + 1) else writeAheadSessionTombstoneEpoch),
    effectiveCartridgeDredEpoch' = (if (dredOrTombstoneRetracted) (writeAheadSessionTombstoneEpoch + 1) else effectiveCartridgeDredEpoch),
    completedCartridgeSelfAccelCycles' = (completedCartridgeSelfAccelCycles + 1),
    exactLosslessEarlyCloseFaults' = exactLosslessEarlyCloseFaults, gdnRoCoordinateDriftFaults' = gdnRoCoordinateDriftFaults, retractedThinkActiveBleedFaults' = retractedThinkActiveBleedFaults, spineSubdepthMoeBytes' = spineSubdepthMoeBytes, fullDepthMoeBytes' = fullDepthMoeBytes, certifiedThinkWaves' = certifiedThinkWaves,
    unboundedThinkWaves' = unboundedThinkWaves, completedSpacetimeThinkTurns' = completedSpacetimeThinkTurns,
  }

  action stepSpacetimeThinkingAndCotKvIsolation(exactLosslessMode: bool): bool = all {
    (completedSpacetimeThinkTurns < 128),
    exactLosslessEarlyCloseFaults' = 0,
    gdnRoCoordinateDriftFaults' = 0,
    retractedThinkActiveBleedFaults' = 0,
    spineSubdepthMoeBytes' = 8192,
    fullDepthMoeBytes' = 16384,
    certifiedThinkWaves' = 34,
    unboundedThinkWaves' = 130,
    completedSpacetimeThinkTurns' = (completedSpacetimeThinkTurns + 1),
    steadyStateCartridgeWakes' = steadyStateCartridgeWakes, steadyStateL0Bytes' = steadyStateL0Bytes, confirmTurnBytes' = confirmTurnBytes, exploreDenseBytes' = exploreDenseBytes, crossArchEisoCartridgeLeaks' = crossArchEisoCartridgeLeaks, taintedCartridgeGraduations' = taintedCartridgeGraduations,
    postDredOrTombstoneStaleL0Hits' = postDredOrTombstoneStaleL0Hits, writeAheadSessionTombstoneEpoch' = writeAheadSessionTombstoneEpoch, effectiveCartridgeDredEpoch' = effectiveCartridgeDredEpoch, completedCartridgeSelfAccelCycles' = completedCartridgeSelfAccelCycles,
  }

  action baseStep = any {
    {
      nondet dredOrTombstoneRetracted = oneOf(Set(false, true))
      stepBucket1CartridgeGraduationAndTombstoneFence(dredOrTombstoneRetracted)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepSpacetimeThinkingAndCotKvIsolation(exactLosslessMode)
    },
  }

  val invWeaveBucket1CartridgeAndTombstoneSafety = and {
    (steadyStateCartridgeWakes == 0),
    (steadyStateL0Bytes < confirmTurnBytes),
    (confirmTurnBytes < exploreDenseBytes),
    (crossArchEisoCartridgeLeaks == 0),
    (taintedCartridgeGraduations == 0),
    (postDredOrTombstoneStaleL0Hits == 0),
    (effectiveCartridgeDredEpoch >= writeAheadSessionTombstoneEpoch),
    (completedCartridgeSelfAccelCycles >= 0)
  }
  val invSpacetimeThinkingAndCotKvSafety = and {
    (exactLosslessEarlyCloseFaults == 0),
    (gdnRoCoordinateDriftFaults == 0),
    (retractedThinkActiveBleedFaults == 0),
    (spineSubdepthMoeBytes < fullDepthMoeBytes),
    (certifiedThinkWaves < unboundedThinkWaves),
    (completedSpacetimeThinkTurns >= 0)
  }

  val invAll = all {
    invWeaveBucket1CartridgeAndTombstoneSafety,
    invSpacetimeThinkingAndCotKvSafety,
  }
}

module beyond_transformer_spacetime_cartridge_governor_positive {
  import beyond_transformer_spacetime_cartridge_governor_base.*
  export beyond_transformer_spacetime_cartridge_governor_base.*

  action step = baseStep

  run positiveBeyondTransformerSpacetimeCartridgeGovernorLifecycleTest =
    init
      .then(stepSpacetimeThinkingAndCotKvIsolation(true))
      .then(stepSpacetimeThinkingAndCotKvIsolation(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(true))
      .expect(and {
    invAll,
    (completedSpacetimeThinkTurns == 2),
    (exactLosslessEarlyCloseFaults == 0),
    (gdnRoCoordinateDriftFaults == 0),
    (retractedThinkActiveBleedFaults == 0),
    (completedCartridgeSelfAccelCycles == 2),
    (steadyStateCartridgeWakes == 0),
    (crossArchEisoCartridgeLeaks == 0),
    (taintedCartridgeGraduations == 0),
    (postDredOrTombstoneStaleL0Hits == 0)
  })
}

module neg_exact_lossless_firewall_early_close_breach {
  import beyond_transformer_spacetime_cartridge_governor_base.*

  action stepSpacetimeThinkingAndCotKvIsolation__mut(exactLosslessMode: bool): bool = all {
    (completedSpacetimeThinkTurns < 128),
    exactLosslessEarlyCloseFaults' = 1,
    gdnRoCoordinateDriftFaults' = 0,
    retractedThinkActiveBleedFaults' = 0,
    spineSubdepthMoeBytes' = 8192,
    fullDepthMoeBytes' = 16384,
    certifiedThinkWaves' = 34,
    unboundedThinkWaves' = 130,
    completedSpacetimeThinkTurns' = (completedSpacetimeThinkTurns + 1),
    steadyStateCartridgeWakes' = steadyStateCartridgeWakes, steadyStateL0Bytes' = steadyStateL0Bytes, confirmTurnBytes' = confirmTurnBytes, exploreDenseBytes' = exploreDenseBytes, crossArchEisoCartridgeLeaks' = crossArchEisoCartridgeLeaks, taintedCartridgeGraduations' = taintedCartridgeGraduations,
    postDredOrTombstoneStaleL0Hits' = postDredOrTombstoneStaleL0Hits, writeAheadSessionTombstoneEpoch' = writeAheadSessionTombstoneEpoch, effectiveCartridgeDredEpoch' = effectiveCartridgeDredEpoch, completedCartridgeSelfAccelCycles' = completedCartridgeSelfAccelCycles,
  }

  action step = any {
    {
      nondet dredOrTombstoneRetracted = oneOf(Set(false, true))
      stepBucket1CartridgeGraduationAndTombstoneFence(dredOrTombstoneRetracted)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepSpacetimeThinkingAndCotKvIsolation__mut(exactLosslessMode)
    },
  }

  run positiveBeyondTransformerSpacetimeCartridgeGovernorLifecycleTest =
    init
      .then(stepSpacetimeThinkingAndCotKvIsolation(true))
      .then(stepSpacetimeThinkingAndCotKvIsolation(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(true))
      .expect(and {
    invAll,
    (completedSpacetimeThinkTurns == 2),
    (exactLosslessEarlyCloseFaults == 0),
    (gdnRoCoordinateDriftFaults == 0),
    (retractedThinkActiveBleedFaults == 0),
    (completedCartridgeSelfAccelCycles == 2),
    (steadyStateCartridgeWakes == 0),
    (crossArchEisoCartridgeLeaks == 0),
    (taintedCartridgeGraduations == 0),
    (postDredOrTombstoneStaleL0Hits == 0)
  })
}

module neg_unfrozen_latent_loop_gdn_ro_coord_drift {
  import beyond_transformer_spacetime_cartridge_governor_base.*

  action stepSpacetimeThinkingAndCotKvIsolation__mut(exactLosslessMode: bool): bool = all {
    (completedSpacetimeThinkTurns < 128),
    exactLosslessEarlyCloseFaults' = 0,
    gdnRoCoordinateDriftFaults' = 1,
    retractedThinkActiveBleedFaults' = 0,
    spineSubdepthMoeBytes' = 8192,
    fullDepthMoeBytes' = 16384,
    certifiedThinkWaves' = 34,
    unboundedThinkWaves' = 130,
    completedSpacetimeThinkTurns' = (completedSpacetimeThinkTurns + 1),
    steadyStateCartridgeWakes' = steadyStateCartridgeWakes, steadyStateL0Bytes' = steadyStateL0Bytes, confirmTurnBytes' = confirmTurnBytes, exploreDenseBytes' = exploreDenseBytes, crossArchEisoCartridgeLeaks' = crossArchEisoCartridgeLeaks, taintedCartridgeGraduations' = taintedCartridgeGraduations,
    postDredOrTombstoneStaleL0Hits' = postDredOrTombstoneStaleL0Hits, writeAheadSessionTombstoneEpoch' = writeAheadSessionTombstoneEpoch, effectiveCartridgeDredEpoch' = effectiveCartridgeDredEpoch, completedCartridgeSelfAccelCycles' = completedCartridgeSelfAccelCycles,
  }

  action step = any {
    {
      nondet dredOrTombstoneRetracted = oneOf(Set(false, true))
      stepBucket1CartridgeGraduationAndTombstoneFence(dredOrTombstoneRetracted)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepSpacetimeThinkingAndCotKvIsolation__mut(exactLosslessMode)
    },
  }

  run positiveBeyondTransformerSpacetimeCartridgeGovernorLifecycleTest =
    init
      .then(stepSpacetimeThinkingAndCotKvIsolation(true))
      .then(stepSpacetimeThinkingAndCotKvIsolation(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(true))
      .expect(and {
    invAll,
    (completedSpacetimeThinkTurns == 2),
    (exactLosslessEarlyCloseFaults == 0),
    (gdnRoCoordinateDriftFaults == 0),
    (retractedThinkActiveBleedFaults == 0),
    (completedCartridgeSelfAccelCycles == 2),
    (steadyStateCartridgeWakes == 0),
    (crossArchEisoCartridgeLeaks == 0),
    (taintedCartridgeGraduations == 0),
    (postDredOrTombstoneStaleL0Hits == 0)
  })
}

module neg_retracted_think_span_active_query_bleed {
  import beyond_transformer_spacetime_cartridge_governor_base.*

  action stepSpacetimeThinkingAndCotKvIsolation__mut(exactLosslessMode: bool): bool = all {
    (completedSpacetimeThinkTurns < 128),
    exactLosslessEarlyCloseFaults' = 0,
    gdnRoCoordinateDriftFaults' = 0,
    retractedThinkActiveBleedFaults' = 1,
    spineSubdepthMoeBytes' = 8192,
    fullDepthMoeBytes' = 16384,
    certifiedThinkWaves' = 34,
    unboundedThinkWaves' = 130,
    completedSpacetimeThinkTurns' = (completedSpacetimeThinkTurns + 1),
    steadyStateCartridgeWakes' = steadyStateCartridgeWakes, steadyStateL0Bytes' = steadyStateL0Bytes, confirmTurnBytes' = confirmTurnBytes, exploreDenseBytes' = exploreDenseBytes, crossArchEisoCartridgeLeaks' = crossArchEisoCartridgeLeaks, taintedCartridgeGraduations' = taintedCartridgeGraduations,
    postDredOrTombstoneStaleL0Hits' = postDredOrTombstoneStaleL0Hits, writeAheadSessionTombstoneEpoch' = writeAheadSessionTombstoneEpoch, effectiveCartridgeDredEpoch' = effectiveCartridgeDredEpoch, completedCartridgeSelfAccelCycles' = completedCartridgeSelfAccelCycles,
  }

  action step = any {
    {
      nondet dredOrTombstoneRetracted = oneOf(Set(false, true))
      stepBucket1CartridgeGraduationAndTombstoneFence(dredOrTombstoneRetracted)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepSpacetimeThinkingAndCotKvIsolation__mut(exactLosslessMode)
    },
  }

  run positiveBeyondTransformerSpacetimeCartridgeGovernorLifecycleTest =
    init
      .then(stepSpacetimeThinkingAndCotKvIsolation(true))
      .then(stepSpacetimeThinkingAndCotKvIsolation(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(true))
      .expect(and {
    invAll,
    (completedSpacetimeThinkTurns == 2),
    (exactLosslessEarlyCloseFaults == 0),
    (gdnRoCoordinateDriftFaults == 0),
    (retractedThinkActiveBleedFaults == 0),
    (completedCartridgeSelfAccelCycles == 2),
    (steadyStateCartridgeWakes == 0),
    (crossArchEisoCartridgeLeaks == 0),
    (taintedCartridgeGraduations == 0),
    (postDredOrTombstoneStaleL0Hits == 0)
  })
}

module neg_cross_arch_raw_kv_eiso_cartridge_leak {
  import beyond_transformer_spacetime_cartridge_governor_base.*

  action stepBucket1CartridgeGraduationAndTombstoneFence__mut(dredOrTombstoneRetracted: bool): bool = all {
    (completedCartridgeSelfAccelCycles < 128),
    steadyStateCartridgeWakes' = 0,
    steadyStateL0Bytes' = 64,
    confirmTurnBytes' = 32768,
    exploreDenseBytes' = 65536,
    crossArchEisoCartridgeLeaks' = 1,
    taintedCartridgeGraduations' = 0,
    postDredOrTombstoneStaleL0Hits' = 0,
    writeAheadSessionTombstoneEpoch' = (if (dredOrTombstoneRetracted) (writeAheadSessionTombstoneEpoch + 1) else writeAheadSessionTombstoneEpoch),
    effectiveCartridgeDredEpoch' = (if (dredOrTombstoneRetracted) (writeAheadSessionTombstoneEpoch + 1) else effectiveCartridgeDredEpoch),
    completedCartridgeSelfAccelCycles' = (completedCartridgeSelfAccelCycles + 1),
    exactLosslessEarlyCloseFaults' = exactLosslessEarlyCloseFaults, gdnRoCoordinateDriftFaults' = gdnRoCoordinateDriftFaults, retractedThinkActiveBleedFaults' = retractedThinkActiveBleedFaults, spineSubdepthMoeBytes' = spineSubdepthMoeBytes, fullDepthMoeBytes' = fullDepthMoeBytes, certifiedThinkWaves' = certifiedThinkWaves,
    unboundedThinkWaves' = unboundedThinkWaves, completedSpacetimeThinkTurns' = completedSpacetimeThinkTurns,
  }

  action step = any {
    {
      nondet dredOrTombstoneRetracted = oneOf(Set(false, true))
      stepBucket1CartridgeGraduationAndTombstoneFence__mut(dredOrTombstoneRetracted)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepSpacetimeThinkingAndCotKvIsolation(exactLosslessMode)
    },
  }

  run positiveBeyondTransformerSpacetimeCartridgeGovernorLifecycleTest =
    init
      .then(stepSpacetimeThinkingAndCotKvIsolation(true))
      .then(stepSpacetimeThinkingAndCotKvIsolation(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(true))
      .expect(and {
    invAll,
    (completedSpacetimeThinkTurns == 2),
    (exactLosslessEarlyCloseFaults == 0),
    (gdnRoCoordinateDriftFaults == 0),
    (retractedThinkActiveBleedFaults == 0),
    (completedCartridgeSelfAccelCycles == 2),
    (steadyStateCartridgeWakes == 0),
    (crossArchEisoCartridgeLeaks == 0),
    (taintedCartridgeGraduations == 0),
    (postDredOrTombstoneStaleL0Hits == 0)
  })
}

module neg_tainted_ancestor_cartridge_graduation {
  import beyond_transformer_spacetime_cartridge_governor_base.*

  action stepBucket1CartridgeGraduationAndTombstoneFence__mut(dredOrTombstoneRetracted: bool): bool = all {
    (completedCartridgeSelfAccelCycles < 128),
    steadyStateCartridgeWakes' = 0,
    steadyStateL0Bytes' = 64,
    confirmTurnBytes' = 32768,
    exploreDenseBytes' = 65536,
    crossArchEisoCartridgeLeaks' = 0,
    taintedCartridgeGraduations' = 1,
    postDredOrTombstoneStaleL0Hits' = 0,
    writeAheadSessionTombstoneEpoch' = (if (dredOrTombstoneRetracted) (writeAheadSessionTombstoneEpoch + 1) else writeAheadSessionTombstoneEpoch),
    effectiveCartridgeDredEpoch' = (if (dredOrTombstoneRetracted) (writeAheadSessionTombstoneEpoch + 1) else effectiveCartridgeDredEpoch),
    completedCartridgeSelfAccelCycles' = (completedCartridgeSelfAccelCycles + 1),
    exactLosslessEarlyCloseFaults' = exactLosslessEarlyCloseFaults, gdnRoCoordinateDriftFaults' = gdnRoCoordinateDriftFaults, retractedThinkActiveBleedFaults' = retractedThinkActiveBleedFaults, spineSubdepthMoeBytes' = spineSubdepthMoeBytes, fullDepthMoeBytes' = fullDepthMoeBytes, certifiedThinkWaves' = certifiedThinkWaves,
    unboundedThinkWaves' = unboundedThinkWaves, completedSpacetimeThinkTurns' = completedSpacetimeThinkTurns,
  }

  action step = any {
    {
      nondet dredOrTombstoneRetracted = oneOf(Set(false, true))
      stepBucket1CartridgeGraduationAndTombstoneFence__mut(dredOrTombstoneRetracted)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepSpacetimeThinkingAndCotKvIsolation(exactLosslessMode)
    },
  }

  run positiveBeyondTransformerSpacetimeCartridgeGovernorLifecycleTest =
    init
      .then(stepSpacetimeThinkingAndCotKvIsolation(true))
      .then(stepSpacetimeThinkingAndCotKvIsolation(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(true))
      .expect(and {
    invAll,
    (completedSpacetimeThinkTurns == 2),
    (exactLosslessEarlyCloseFaults == 0),
    (gdnRoCoordinateDriftFaults == 0),
    (retractedThinkActiveBleedFaults == 0),
    (completedCartridgeSelfAccelCycles == 2),
    (steadyStateCartridgeWakes == 0),
    (crossArchEisoCartridgeLeaks == 0),
    (taintedCartridgeGraduations == 0),
    (postDredOrTombstoneStaleL0Hits == 0)
  })
}

module neg_post_tombstone_or_dred_stale_l0_hit {
  import beyond_transformer_spacetime_cartridge_governor_base.*

  action stepBucket1CartridgeGraduationAndTombstoneFence__mut(dredOrTombstoneRetracted: bool): bool = all {
    (completedCartridgeSelfAccelCycles < 128),
    steadyStateCartridgeWakes' = 0,
    steadyStateL0Bytes' = 64,
    confirmTurnBytes' = 32768,
    exploreDenseBytes' = 65536,
    crossArchEisoCartridgeLeaks' = 0,
    taintedCartridgeGraduations' = 0,
    postDredOrTombstoneStaleL0Hits' = 1,
    writeAheadSessionTombstoneEpoch' = (if (dredOrTombstoneRetracted) (writeAheadSessionTombstoneEpoch + 1) else writeAheadSessionTombstoneEpoch),
    effectiveCartridgeDredEpoch' = (if (dredOrTombstoneRetracted) (writeAheadSessionTombstoneEpoch + 1) else effectiveCartridgeDredEpoch),
    completedCartridgeSelfAccelCycles' = (completedCartridgeSelfAccelCycles + 1),
    exactLosslessEarlyCloseFaults' = exactLosslessEarlyCloseFaults, gdnRoCoordinateDriftFaults' = gdnRoCoordinateDriftFaults, retractedThinkActiveBleedFaults' = retractedThinkActiveBleedFaults, spineSubdepthMoeBytes' = spineSubdepthMoeBytes, fullDepthMoeBytes' = fullDepthMoeBytes, certifiedThinkWaves' = certifiedThinkWaves,
    unboundedThinkWaves' = unboundedThinkWaves, completedSpacetimeThinkTurns' = completedSpacetimeThinkTurns,
  }

  action step = any {
    {
      nondet dredOrTombstoneRetracted = oneOf(Set(false, true))
      stepBucket1CartridgeGraduationAndTombstoneFence__mut(dredOrTombstoneRetracted)
    },
    {
      nondet exactLosslessMode = oneOf(Set(false, true))
      stepSpacetimeThinkingAndCotKvIsolation(exactLosslessMode)
    },
  }

  run positiveBeyondTransformerSpacetimeCartridgeGovernorLifecycleTest =
    init
      .then(stepSpacetimeThinkingAndCotKvIsolation(true))
      .then(stepSpacetimeThinkingAndCotKvIsolation(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(false))
      .then(stepBucket1CartridgeGraduationAndTombstoneFence(true))
      .expect(and {
    invAll,
    (completedSpacetimeThinkTurns == 2),
    (exactLosslessEarlyCloseFaults == 0),
    (gdnRoCoordinateDriftFaults == 0),
    (retractedThinkActiveBleedFaults == 0),
    (completedCartridgeSelfAccelCycles == 2),
    (steadyStateCartridgeWakes == 0),
    (crossArchEisoCartridgeLeaks == 0),
    (taintedCartridgeGraduations == 0),
    (postDredOrTombstoneStaleL0Hits == 0)
  })
}

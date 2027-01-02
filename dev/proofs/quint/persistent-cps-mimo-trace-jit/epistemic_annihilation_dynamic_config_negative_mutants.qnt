// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Red-Blue Model for `EpistemicAnnihilationConfigDomain`:
//   - Positive model (`epistemic_config_positive`): verifies coupled admission
//     (`epistemic-annihilation x tile-catalog`), cold-slot immutability under
//     hot-reload, optimistic bundle-digest CAS conflict rejection, wait-free
//     atomic snapshot publication, and live `spec-wave-cascade` Trace-JIT gating.
//   - 4 surgical single-fault negative mutants:
//       1. `neg_cps_sram_exceeds_tile_catalog_ceiling`
//       2. `neg_hot_swap_mutates_cold_sram_slot_live`
//       3. `neg_quotient_active_without_idempotence_or_kl_bound`
//       4. `neg_trace_jit_disabled_still_emits_drafts_or_low_k`

module epistemic_config_core {
  // Quotient policy enum: 0 = off, 1 = whitespace-punct, 2 = strict-alnum
  pure val Q_OFF = 0
  pure val Q_WS_PUNCT = 1
  pure val Q_STRICT_ALNUM = 2

  var tileSramCeiling: int
  var activeGen: int
  var bundleDigest: int
  var snapshotGen: int

  // Active `epistemic-annihilation` domain state
  var super32Enabled: bool
  var super32CutoffMilli: int
  var cpsFfnEnabled: bool
  var cpsSramBudget: int
  var initCpsSramBudget: int
  var mimoEnabled: bool
  var mimoMaxStreams: int
  var mimoFreezeEos: bool
  var quotientPolicy: int
  var quotientKlMilli: int
  var requireZeroUlp: bool
  var requireIdempotent: bool
  var traceJitEnabled: bool
  var traceJitMinSess: int
  var traceJitMaxCand: int

  // Live cascade telemetry
  var cascadeTraceJitDrafts: int
  var cascadeTraceJitMutatedWhileDisabled: bool

  pure def coupledAdmissible(
    s32Cut: int,
    cpsSram: int,
    tileCeil: int,
    mimoK: int,
    freezeEos: bool,
    qPol: int,
    qKl: int,
    reqZeroUlp: bool,
    reqIdem: bool,
    tjMinSess: int,
    tjMaxCand: int
  ): bool = and {
    reqZeroUlp,
    reqIdem,
    freezeEos,
    s32Cut >= 18020,
    cpsSram >= 8192,
    cpsSram <= tileCeil,
    mimoK >= 1,
    mimoK <= 32,
    qPol >= Q_OFF,
    qPol <= Q_STRICT_ALNUM,
    qKl >= 0,
    qKl <= 250,
    tjMinSess >= 2,
    tjMaxCand >= 16,
    tjMaxCand <= 4096
  }

  action initSafe = all {
    tileSramCeiling' = 32768,
    activeGen' = 1,
    bundleDigest' = 1001,
    snapshotGen' = 1,
    super32Enabled' = false,
    super32CutoffMilli' = 18020,
    cpsFfnEnabled' = false,
    cpsSramBudget' = 24576,
    initCpsSramBudget' = 24576,
    mimoEnabled' = false,
    mimoMaxStreams' = 8,
    mimoFreezeEos' = true,
    quotientPolicy' = Q_OFF,
    quotientKlMilli' = 50,
    requireZeroUlp' = true,
    requireIdempotent' = true,
    traceJitEnabled' = false,
    traceJitMinSess' = 2,
    traceJitMaxCand' = 1024,
    cascadeTraceJitDrafts' = 0,
    cascadeTraceJitMutatedWhileDisabled' = false
  }

  action hotReloadSafe(
    expectedDigest: int,
    newS32: bool,
    newS32Cut: int,
    newCps: bool,
    newCpsSram: int,
    newMimo: bool,
    newMimoK: int,
    newFreeze: bool,
    newQPol: int,
    newQKl: int,
    newReqZero: bool,
    newReqIdem: bool,
    newTjEn: bool,
    newTjMinSess: int,
    newTjMaxCand: int
  ): bool = {
    val casOk = (expectedDigest == bundleDigest)
    val coldChanged = (newCpsSram != cpsSramBudget)
    val admitOk = coupledAdmissible(
      newS32Cut, newCpsSram, tileSramCeiling,
      newMimoK, newFreeze, newQPol, newQKl,
      newReqZero, newReqIdem, newTjMinSess, newTjMaxCand
    )
    if (casOk and not(coldChanged) and admitOk) all {
      tileSramCeiling' = tileSramCeiling,
      activeGen' = activeGen + 1,
      bundleDigest' = bundleDigest + 1,
      snapshotGen' = activeGen + 1,
      super32Enabled' = newS32,
      super32CutoffMilli' = newS32Cut,
      cpsFfnEnabled' = newCps,
      cpsSramBudget' = newCpsSram,
      initCpsSramBudget' = initCpsSramBudget,
      mimoEnabled' = newMimo,
      mimoMaxStreams' = newMimoK,
      mimoFreezeEos' = newFreeze,
      quotientPolicy' = newQPol,
      quotientKlMilli' = newQKl,
      requireZeroUlp' = newReqZero,
      requireIdempotent' = newReqIdem,
      traceJitEnabled' = newTjEn,
      traceJitMinSess' = newTjMinSess,
      traceJitMaxCand' = newTjMaxCand,
      cascadeTraceJitDrafts' = cascadeTraceJitDrafts,
      cascadeTraceJitMutatedWhileDisabled' = cascadeTraceJitMutatedWhileDisabled
    } else all {
      tileSramCeiling' = tileSramCeiling,
      activeGen' = activeGen,
      bundleDigest' = bundleDigest,
      snapshotGen' = snapshotGen,
      super32Enabled' = super32Enabled,
      super32CutoffMilli' = super32CutoffMilli,
      cpsFfnEnabled' = cpsFfnEnabled,
      cpsSramBudget' = cpsSramBudget,
      initCpsSramBudget' = initCpsSramBudget,
      mimoEnabled' = mimoEnabled,
      mimoMaxStreams' = mimoMaxStreams,
      mimoFreezeEos' = mimoFreezeEos,
      quotientPolicy' = quotientPolicy,
      quotientKlMilli' = quotientKlMilli,
      requireZeroUlp' = requireZeroUlp,
      requireIdempotent' = requireIdempotent,
      traceJitEnabled' = traceJitEnabled,
      traceJitMinSess' = traceJitMinSess,
      traceJitMaxCand' = traceJitMaxCand,
      cascadeTraceJitDrafts' = cascadeTraceJitDrafts,
      cascadeTraceJitMutatedWhileDisabled' = cascadeTraceJitMutatedWhileDisabled
    }
  }

  action cascadeWaveStepSafe: bool = all {
    tileSramCeiling' = tileSramCeiling,
    activeGen' = activeGen,
    bundleDigest' = bundleDigest,
    snapshotGen' = snapshotGen,
    super32Enabled' = super32Enabled,
    super32CutoffMilli' = super32CutoffMilli,
    cpsFfnEnabled' = cpsFfnEnabled,
    cpsSramBudget' = cpsSramBudget,
    initCpsSramBudget' = initCpsSramBudget,
    mimoEnabled' = mimoEnabled,
    mimoMaxStreams' = mimoMaxStreams,
    mimoFreezeEos' = mimoFreezeEos,
    quotientPolicy' = quotientPolicy,
    quotientKlMilli' = quotientKlMilli,
    requireZeroUlp' = requireZeroUlp,
    requireIdempotent' = requireIdempotent,
    traceJitEnabled' = traceJitEnabled,
    traceJitMinSess' = traceJitMinSess,
    traceJitMaxCand' = traceJitMaxCand,
    cascadeTraceJitDrafts' = if (traceJitEnabled) cascadeTraceJitDrafts + 4 else cascadeTraceJitDrafts,
    cascadeTraceJitMutatedWhileDisabled' = cascadeTraceJitMutatedWhileDisabled
  }

  // Core invariants
  val invCpsSramWithinTileCeiling =
    cpsSramBudget >= 8192 and cpsSramBudget <= tileSramCeiling

  val invColdSlotImmutableUnderHotSwap =
    cpsSramBudget == initCpsSramBudget

  val invQuotientSafety =
    (quotientPolicy == Q_OFF) or (requireIdempotent and quotientKlMilli <= 250)

  val invSuper32AndMimoSafety =
    requireZeroUlp and super32CutoffMilli >= 18020 and
    mimoMaxStreams >= 1 and mimoMaxStreams <= 32 and mimoFreezeEos

  val invCascadeTraceJitGate =
    not(cascadeTraceJitMutatedWhileDisabled) and
    traceJitMinSess >= 2 and
    traceJitMaxCand >= 16 and traceJitMaxCand <= 4096

  val invSnapshotMonotone =
    activeGen >= 1 and snapshotGen == activeGen

  val invAll = and {
    invCpsSramWithinTileCeiling,
    invColdSlotImmutableUnderHotSwap,
    invQuotientSafety,
    invSuper32AndMimoSafety,
    invCascadeTraceJitGate,
    invSnapshotMonotone
  }
}

module epistemic_config_positive {
  import epistemic_config_core.*

  action init = initSafe

  action step = any {
    // Valid hot-reload enabling RFC-0005 verified preset
    hotReloadSafe(bundleDigest, true, 18020, true, 24576, true, 16, true, Q_WS_PUNCT, 40, true, true, true, 3, 1024),
    // Valid hot-reload returning to baseline off
    hotReloadSafe(bundleDigest, false, 18020, false, 24576, false, 8, true, Q_OFF, 0, true, true, false, 2, 512),
    // Stale CAS digest attempt (must be rejected with zero mutation)
    hotReloadSafe(bundleDigest - 1, true, 18020, true, 24576, true, 16, true, Q_WS_PUNCT, 40, true, true, true, 3, 1024),
    // Cold-slot mutation attempt (must be rejected with zero mutation)
    hotReloadSafe(bundleDigest, true, 18020, true, 32768, true, 16, true, Q_WS_PUNCT, 40, true, true, true, 3, 1024),
    // Invalid unsafe cutoff / KL / k-anon attempt (must be rejected)
    hotReloadSafe(bundleDigest, true, 12000, true, 24576, true, 16, true, Q_WS_PUNCT, 900, true, false, true, 1, 1024),
    // Live cascade wave step
    cascadeWaveStepSafe
  }

  run positiveLifecycleTest =
    initSafe
      .then(hotReloadSafe(1001, true, 18020, true, 24576, true, 16, true, Q_WS_PUNCT, 40, true, true, true, 3, 1024))
      .then(cascadeWaveStepSafe)
      .then(hotReloadSafe(1002, true, 18020, true, 32768, true, 16, true, Q_WS_PUNCT, 40, true, true, true, 3, 1024))
      .then(hotReloadSafe(1001, false, 18020, false, 24576, false, 8, true, Q_OFF, 0, true, true, false, 2, 512))
      .expect(invAll and activeGen == 2 and cascadeTraceJitDrafts == 4)
}

// Negative Mutant 1: Omits coupled `cpsSramBudget <= tileSramCeiling` check
module neg_cps_sram_exceeds_tile_catalog_ceiling {
  import epistemic_config_core.*

  action init = initSafe

  action step = all {
    tileSramCeiling' = 16384,
    activeGen' = activeGen + 1,
    bundleDigest' = bundleDigest + 1,
    snapshotGen' = activeGen + 1,
    super32Enabled' = super32Enabled,
    super32CutoffMilli' = super32CutoffMilli,
    cpsFfnEnabled' = true,
    cpsSramBudget' = 24576,
    initCpsSramBudget' = initCpsSramBudget,
    mimoEnabled' = mimoEnabled,
    mimoMaxStreams' = mimoMaxStreams,
    mimoFreezeEos' = mimoFreezeEos,
    quotientPolicy' = quotientPolicy,
    quotientKlMilli' = quotientKlMilli,
    requireZeroUlp' = requireZeroUlp,
    requireIdempotent' = requireIdempotent,
    traceJitEnabled' = traceJitEnabled,
    traceJitMinSess' = traceJitMinSess,
    traceJitMaxCand' = traceJitMaxCand,
    cascadeTraceJitDrafts' = cascadeTraceJitDrafts,
    cascadeTraceJitMutatedWhileDisabled' = cascadeTraceJitMutatedWhileDisabled
  }
}

// Negative Mutant 2: Allows hot-reloading cold slot `cpsSramBudget` while live
module neg_hot_swap_mutates_cold_sram_slot_live {
  import epistemic_config_core.*

  action init = initSafe

  action step = all {
    tileSramCeiling' = tileSramCeiling,
    activeGen' = activeGen + 1,
    bundleDigest' = bundleDigest + 1,
    snapshotGen' = activeGen + 1,
    super32Enabled' = super32Enabled,
    super32CutoffMilli' = super32CutoffMilli,
    cpsFfnEnabled' = true,
    cpsSramBudget' = 32768,
    initCpsSramBudget' = initCpsSramBudget,
    mimoEnabled' = mimoEnabled,
    mimoMaxStreams' = mimoMaxStreams,
    mimoFreezeEos' = mimoFreezeEos,
    quotientPolicy' = quotientPolicy,
    quotientKlMilli' = quotientKlMilli,
    requireZeroUlp' = requireZeroUlp,
    requireIdempotent' = requireIdempotent,
    traceJitEnabled' = traceJitEnabled,
    traceJitMinSess' = traceJitMinSess,
    traceJitMaxCand' = traceJitMaxCand,
    cascadeTraceJitDrafts' = cascadeTraceJitDrafts,
    cascadeTraceJitMutatedWhileDisabled' = cascadeTraceJitMutatedWhileDisabled
  }
}

// Negative Mutant 3: Admits active quotient policy with `requireIdempotent = false` and excessive KL
module neg_quotient_active_without_idempotence_or_kl_bound {
  import epistemic_config_core.*

  action init = initSafe

  action step = all {
    tileSramCeiling' = tileSramCeiling,
    activeGen' = activeGen + 1,
    bundleDigest' = bundleDigest + 1,
    snapshotGen' = activeGen + 1,
    super32Enabled' = super32Enabled,
    super32CutoffMilli' = super32CutoffMilli,
    cpsFfnEnabled' = cpsFfnEnabled,
    cpsSramBudget' = cpsSramBudget,
    initCpsSramBudget' = initCpsSramBudget,
    mimoEnabled' = mimoEnabled,
    mimoMaxStreams' = mimoMaxStreams,
    mimoFreezeEos' = mimoFreezeEos,
    quotientPolicy' = Q_WS_PUNCT,
    quotientKlMilli' = 600,
    requireZeroUlp' = requireZeroUlp,
    requireIdempotent' = false,
    traceJitEnabled' = traceJitEnabled,
    traceJitMinSess' = traceJitMinSess,
    traceJitMaxCand' = traceJitMaxCand,
    cascadeTraceJitDrafts' = cascadeTraceJitDrafts,
    cascadeTraceJitMutatedWhileDisabled' = cascadeTraceJitMutatedWhileDisabled
  }
}

// Negative Mutant 4: Cascade ignores `traceJitEnabled = false` and emits/mutates Trace-JIT
module neg_trace_jit_disabled_still_emits_drafts_or_low_k {
  import epistemic_config_core.*

  action init = initSafe

  action step = all {
    tileSramCeiling' = tileSramCeiling,
    activeGen' = activeGen,
    bundleDigest' = bundleDigest,
    snapshotGen' = snapshotGen,
    super32Enabled' = super32Enabled,
    super32CutoffMilli' = super32CutoffMilli,
    cpsFfnEnabled' = cpsFfnEnabled,
    cpsSramBudget' = cpsSramBudget,
    initCpsSramBudget' = initCpsSramBudget,
    mimoEnabled' = mimoEnabled,
    mimoMaxStreams' = mimoMaxStreams,
    mimoFreezeEos' = mimoFreezeEos,
    quotientPolicy' = quotientPolicy,
    quotientKlMilli' = quotientKlMilli,
    requireZeroUlp' = requireZeroUlp,
    requireIdempotent' = requireIdempotent,
    traceJitEnabled' = false,
    traceJitMinSess' = 1,
    traceJitMaxCand' = traceJitMaxCand,
    cascadeTraceJitDrafts' = cascadeTraceJitDrafts + 4,
    cascadeTraceJitMutatedWhileDisabled' = true
  }
}

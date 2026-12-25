// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsZeroReprefillFocalPrewarmSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_zero_reprefill_focal_prewarm_base {
  var workspaceMounted: int
  var zeroReprefillHops: int
  var emmuSlabZeroReprefillHops: int
  var gdnFallbackHops: int
  var prewarmedWidths: int
  var mconeWavesZeroRecompile: int
  var unalignedTailLeakErr: int
  var spineOrFocalOverlapErr: int
  var unsafeGdnDirectErr: int
  var unsafeSwaWindowBleedErr: int
  var prewarmKvMutateErr: int
  var zombieOrDrafterBleedErr: int
  var coldRecompileOrStaleErr: int

  action init = all {
    workspaceMounted' = 0,
    zeroReprefillHops' = 0,
    emmuSlabZeroReprefillHops' = 0,
    gdnFallbackHops' = 0,
    prewarmedWidths' = 0,
    mconeWavesZeroRecompile' = 0,
    unalignedTailLeakErr' = 0,
    spineOrFocalOverlapErr' = 0,
    unsafeGdnDirectErr' = 0,
    unsafeSwaWindowBleedErr' = 0,
    prewarmKvMutateErr' = 0,
    zombieOrDrafterBleedErr' = 0,
    coldRecompileOrStaleErr' = 0,
  }

  action actMountAlignedResidentWorkspace: bool = all {
    (workspaceMounted < 8),
    workspaceMounted' = (workspaceMounted + 1),
    zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile, unalignedTailLeakErr' = unalignedTailLeakErr,
    spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action actExecuteZeroReprefillFocalHop: bool = all {
    (workspaceMounted >= 1),
    (zeroReprefillHops < 24),
    zeroReprefillHops' = (zeroReprefillHops + 1),
    workspaceMounted' = workspaceMounted, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile, unalignedTailLeakErr' = unalignedTailLeakErr,
    spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action actExecuteEmmuSlabZeroReprefillHop: bool = all {
    (workspaceMounted >= 1),
    (emmuSlabZeroReprefillHops < 24),
    emmuSlabZeroReprefillHops' = (emmuSlabZeroReprefillHops + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile, unalignedTailLeakErr' = unalignedTailLeakErr,
    spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action actExecuteGdnIsolatedFallbackHop: bool = all {
    (workspaceMounted >= 1),
    (gdnFallbackHops < 16),
    gdnFallbackHops' = (gdnFallbackHops + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile, unalignedTailLeakErr' = unalignedTailLeakErr,
    spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action actPrewarmMconeAntichainWidths: bool = all {
    (prewarmedWidths < 16),
    prewarmedWidths' = (prewarmedWidths + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, mconeWavesZeroRecompile' = mconeWavesZeroRecompile, unalignedTailLeakErr' = unalignedTailLeakErr,
    spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action actExecuteZeroRecompileMconeWave: bool = all {
    (prewarmedWidths >= 1),
    (mconeWavesZeroRecompile < 24),
    mconeWavesZeroRecompile' = (mconeWavesZeroRecompile + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, unalignedTailLeakErr' = unalignedTailLeakErr,
    spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action baseStep = any {
    actMountAlignedResidentWorkspace,
    actExecuteZeroReprefillFocalHop,
    actExecuteEmmuSlabZeroReprefillHop,
    actExecuteGdnIsolatedFallbackHop,
    actPrewarmMconeAntichainWidths,
    actExecuteZeroRecompileMconeWave,
  }

  val invLaw20ZeroUnalignedPartialTailLeak = (unalignedTailLeakErr == 0)
  val invLaw20ZeroSpineOrFocalMaskOverlap = (spineOrFocalOverlapErr == 0)
  val invLaw20ZeroUnsafeGdnDirectSwitch = (unsafeGdnDirectErr == 0)
  val invLaw20ZeroUnsafeSwaWindowBleed = (unsafeSwaWindowBleedErr == 0)
  val invLaw20ZeroPrewarmKvMutationOrDummyDecode = (prewarmKvMutateErr == 0)
  val invLaw20ZeroZombieOrDrafterSiblingBleed = (zombieOrDrafterBleedErr == 0)
  val invLaw20ZeroColdWaveRecompileOrStaleBank = (coldRecompileOrStaleErr == 0)
  val invLaw20ZeroReprefillAndPrewarmProgressBounds = and {
    (workspaceMounted >= 0),
    (zeroReprefillHops >= 0),
    (emmuSlabZeroReprefillHops >= 0),
    (gdnFallbackHops >= 0),
    (prewarmedWidths >= 0),
    (mconeWavesZeroRecompile >= 0)
  }

  val invAll = all {
    invLaw20ZeroUnalignedPartialTailLeak,
    invLaw20ZeroSpineOrFocalMaskOverlap,
    invLaw20ZeroUnsafeGdnDirectSwitch,
    invLaw20ZeroUnsafeSwaWindowBleed,
    invLaw20ZeroPrewarmKvMutationOrDummyDecode,
    invLaw20ZeroZombieOrDrafterSiblingBleed,
    invLaw20ZeroColdWaveRecompileOrStaleBank,
    invLaw20ZeroReprefillAndPrewarmProgressBounds,
  }
}

module ics_zero_reprefill_focal_prewarm_spec {
  import ics_zero_reprefill_focal_prewarm_base.*
  export ics_zero_reprefill_focal_prewarm_base.*

  action step = baseStep

  run positiveZeroReprefillFocalPrewarmTest =
    init
      .then(actMountAlignedResidentWorkspace)
      .expect(and {
    (workspaceMounted == 1),
    invAll
  })
      .then(actExecuteZeroReprefillFocalHop)
      .then(actExecuteZeroReprefillFocalHop)
      .expect(and {
    (zeroReprefillHops == 2),
    invAll
  })
      .then(actExecuteEmmuSlabZeroReprefillHop)
      .expect(and {
    (emmuSlabZeroReprefillHops == 1),
    invAll
  })
      .then(actExecuteGdnIsolatedFallbackHop)
      .expect(and {
    (gdnFallbackHops == 1),
    invAll
  })
      .then(actPrewarmMconeAntichainWidths)
      .expect(and {
    (prewarmedWidths == 1),
    invAll
  })
      .then(actExecuteZeroRecompileMconeWave)
      .expect(and {
    (mconeWavesZeroRecompile == 1),
    invAll
  })
}

module neg1_unaligned_resident_span_leaks_into_partial_tail {
  import ics_zero_reprefill_focal_prewarm_base.*

  action buggyMountUnalignedSiblingIntoPartialTail: bool = all {
    (unalignedTailLeakErr == 0),
    unalignedTailLeakErr' = (unalignedTailLeakErr + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile,
    spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action step = any {
    baseStep,
    buggyMountUnalignedSiblingIntoPartialTail,
  }
}

module neg2_focal_switch_excludes_spine0_or_focal_block {
  import ics_zero_reprefill_focal_prewarm_base.*

  action buggyExcludeSpine0OrFocalBlockOnSwitch: bool = all {
    (spineOrFocalOverlapErr == 0),
    spineOrFocalOverlapErr' = (spineOrFocalOverlapErr + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile,
    unalignedTailLeakErr' = unalignedTailLeakErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action step = any {
    baseStep,
    buggyExcludeSpine0OrFocalBlockOnSwitch,
  }
}

module neg3_direct_zero_reprefill_applied_on_recurrent_gdn {
  import ics_zero_reprefill_focal_prewarm_base.*

  action buggyApplyDirectSuper32SwitchOverDirtyGdn: bool = all {
    (unsafeGdnDirectErr == 0),
    unsafeGdnDirectErr' = (unsafeGdnDirectErr + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile,
    unalignedTailLeakErr' = unalignedTailLeakErr, spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action step = any {
    baseStep,
    buggyApplyDirectSuper32SwitchOverDirtyGdn,
  }
}

module neg4_mcone_prewarm_mutates_kv_pos_or_dummy_decodes {
  import ics_zero_reprefill_focal_prewarm_base.*

  action buggyPrewarmMutatesKvPosOrEmitsDummyDecode: bool = all {
    (prewarmKvMutateErr == 0),
    prewarmKvMutateErr' = (prewarmKvMutateErr + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile,
    unalignedTailLeakErr' = unalignedTailLeakErr, spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action step = any {
    baseStep,
    buggyPrewarmMutatesKvPosOrEmitsDummyDecode,
  }
}

module neg5_zombie_mounted_or_sibling_seeded_into_drafter {
  import ics_zero_reprefill_focal_prewarm_base.*

  action buggyMountZombieOrSeedExcludedSiblingIntoDrafter: bool = all {
    (zombieOrDrafterBleedErr == 0),
    zombieOrDrafterBleedErr' = (zombieOrDrafterBleedErr + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile,
    unalignedTailLeakErr' = unalignedTailLeakErr, spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action step = any {
    baseStep,
    buggyMountZombieOrSeedExcludedSiblingIntoDrafter,
  }
}

module neg6_prewarmed_wave0_recompiles_or_reuses_stale_bank {
  import ics_zero_reprefill_focal_prewarm_base.*

  action buggyWave0ColdTapeRecompileOrStaleGdnBankReuse: bool = all {
    (coldRecompileOrStaleErr == 0),
    coldRecompileOrStaleErr' = (coldRecompileOrStaleErr + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile,
    unalignedTailLeakErr' = unalignedTailLeakErr, spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, unsafeSwaWindowBleedErr' = unsafeSwaWindowBleedErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr,
  }

  action step = any {
    baseStep,
    buggyWave0ColdTapeRecompileOrStaleGdnBankReuse,
  }
}

module neg7_super32_direct_switch_inside_swa_window {
  import ics_zero_reprefill_focal_prewarm_base.*

  action buggyApplyGlobalOnlySuper32MaskInsideSwaWindow: bool = all {
    (unsafeSwaWindowBleedErr == 0),
    unsafeSwaWindowBleedErr' = (unsafeSwaWindowBleedErr + 1),
    workspaceMounted' = workspaceMounted, zeroReprefillHops' = zeroReprefillHops, emmuSlabZeroReprefillHops' = emmuSlabZeroReprefillHops, gdnFallbackHops' = gdnFallbackHops, prewarmedWidths' = prewarmedWidths, mconeWavesZeroRecompile' = mconeWavesZeroRecompile,
    unalignedTailLeakErr' = unalignedTailLeakErr, spineOrFocalOverlapErr' = spineOrFocalOverlapErr, unsafeGdnDirectErr' = unsafeGdnDirectErr, prewarmKvMutateErr' = prewarmKvMutateErr, zombieOrDrafterBleedErr' = zombieOrDrafterBleedErr, coldRecompileOrStaleErr' = coldRecompileOrStaleErr,
  }

  action step = any {
    baseStep,
    buggyApplyGlobalOnlySuper32MaskInsideSwaWindow,
  }
}

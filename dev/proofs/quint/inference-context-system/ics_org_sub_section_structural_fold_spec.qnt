// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgSubSectionStructuralFoldSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_org_sub_section_structural_fold_base {
  var corpusEpoch: int
  var rawSectionBytes: int
  var renderedBytes: int
  var summaryLossBytes: int
  var hasDeclarativeProse: int
  var activeFoldMask: int
  var queryNeedsBlock: int
  var mountedLen: int
  var lcpReused: int
  var gdnLiveSlots: int
  var tokCacheEpoch: int
  var tokCacheEntries: int
  var spineDroppedErr: int
  var silentOmissionErr: int
  var proseStarvedErr: int
  var lcpFoldAliasErr: int
  var lcpEpochReuseErr: int
  var tokCacheStaleErr: int
  var drafterFenceErr: int
  var gdnLeakErr: int

  action init = all {
    corpusEpoch' = 1,
    rawSectionBytes' = 1715,
    renderedBytes' = 0,
    summaryLossBytes' = 0,
    hasDeclarativeProse' = 1,
    activeFoldMask' = 0,
    queryNeedsBlock' = 0,
    mountedLen' = 0,
    lcpReused' = 0,
    gdnLiveSlots' = 0,
    tokCacheEpoch' = 1,
    tokCacheEntries' = 0,
    spineDroppedErr' = 0,
    silentOmissionErr' = 0,
    proseStarvedErr' = 0,
    lcpFoldAliasErr' = 0,
    lcpEpochReuseErr' = 0,
    tokCacheStaleErr' = 0,
    drafterFenceErr' = 0,
    gdnLeakErr' = 0,
  }

  action mountFoldedProseSection: bool = all {
    (summaryLossBytes == 0),
    rawSectionBytes' = 1715,
    renderedBytes' = 175,
    summaryLossBytes' = 0,
    hasDeclarativeProse' = 1,
    activeFoldMask' = 0,
    queryNeedsBlock' = 0,
    mountedLen' = 1,
    lcpReused' = 0,
    gdnLiveSlots' = 1,
    tokCacheEpoch' = corpusEpoch,
    tokCacheEntries' = (tokCacheEntries + 1),
    corpusEpoch' = corpusEpoch, spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr,
    tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action queryTriggeredAutoUnfold: bool = all {
    (mountedLen >= 1),
    (summaryLossBytes == 0),
    rawSectionBytes' = 1715,
    renderedBytes' = 1580,
    summaryLossBytes' = 0,
    hasDeclarativeProse' = 1,
    activeFoldMask' = 2,
    queryNeedsBlock' = 1,
    mountedLen' = 1,
    lcpReused' = 0,
    gdnLiveSlots' = 1,
    tokCacheEpoch' = corpusEpoch,
    tokCacheEntries' = (tokCacheEntries + 1),
    corpusEpoch' = corpusEpoch, spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr,
    tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action mountProseStarvedSection: bool = all {
    (summaryLossBytes == 0),
    rawSectionBytes' = 640,
    renderedBytes' = 640,
    summaryLossBytes' = 0,
    hasDeclarativeProse' = 0,
    activeFoldMask' = 1,
    queryNeedsBlock' = 0,
    mountedLen' = 1,
    lcpReused' = 0,
    gdnLiveSlots' = 1,
    tokCacheEpoch' = corpusEpoch,
    tokCacheEntries' = (tokCacheEntries + 1),
    corpusEpoch' = corpusEpoch, spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr,
    tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action mountLcpSameMaskDelta: bool = all {
    (mountedLen >= 1),
    (mountedLen < 4),
    (summaryLossBytes == 0),
    lcpReused' = mountedLen,
    mountedLen' = (mountedLen + 1),
    gdnLiveSlots' = (mountedLen + 1),
    tokCacheEpoch' = corpusEpoch,
    tokCacheEntries' = (tokCacheEntries + 1),
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, hasDeclarativeProse' = hasDeclarativeProse, activeFoldMask' = activeFoldMask,
    queryNeedsBlock' = queryNeedsBlock, spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr,
    tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action lookupTokCacheHit: bool = all {
    (mountedLen >= 1),
    (tokCacheEpoch == corpusEpoch),
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, hasDeclarativeProse' = hasDeclarativeProse, activeFoldMask' = activeFoldMask,
    queryNeedsBlock' = queryNeedsBlock, mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, tokCacheEpoch' = tokCacheEpoch, tokCacheEntries' = tokCacheEntries,
    spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr, tokCacheStaleErr' = tokCacheStaleErr,
    drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action reloadCorpusBumpEpoch: bool = all {
    (summaryLossBytes == 0),
    corpusEpoch' = (corpusEpoch + 1),
    mountedLen' = 0,
    lcpReused' = 0,
    gdnLiveSlots' = 0,
    tokCacheEpoch' = (corpusEpoch + 1),
    tokCacheEntries' = 0,
    queryNeedsBlock' = 0,
    hasDeclarativeProse' = 1,
    activeFoldMask' = 0,
    rawSectionBytes' = 1715,
    renderedBytes' = 0,
    summaryLossBytes' = summaryLossBytes, spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr,
    tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action releaseAllPrefixSlots: bool = all {
    (summaryLossBytes == 0),
    mountedLen' = 0,
    lcpReused' = 0,
    gdnLiveSlots' = 0,
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, hasDeclarativeProse' = hasDeclarativeProse, activeFoldMask' = activeFoldMask,
    queryNeedsBlock' = queryNeedsBlock, tokCacheEpoch' = tokCacheEpoch, tokCacheEntries' = tokCacheEntries, spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr,
    lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr, tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action baseStep = any {
    mountFoldedProseSection,
    queryTriggeredAutoUnfold,
    mountProseStarvedSection,
    mountLcpSameMaskDelta,
    lookupTokCacheHit,
    reloadCorpusBumpEpoch,
    releaseAllPrefixSlots,
  }

  val sfLosslessFoldAndUnfoldInv = and {
    (summaryLossBytes == 0),
    (renderedBytes <= rawSectionBytes),
    ((queryNeedsBlock == 1) implies (activeFoldMask >= 1)),
    ((hasDeclarativeProse == 0) implies (activeFoldMask >= 1))
  }
  val sfLcpAndTokCacheConservationInv = and {
    (lcpReused <= mountedLen),
    (gdnLiveSlots == mountedLen),
    ((tokCacheEntries > 0) implies (tokCacheEpoch == corpusEpoch))
  }
  val zeroSfFaultsInv = and {
    (spineDroppedErr == 0),
    (silentOmissionErr == 0),
    (proseStarvedErr == 0),
    (lcpFoldAliasErr == 0),
    (lcpEpochReuseErr == 0),
    (tokCacheStaleErr == 0),
    (drafterFenceErr == 0),
    (gdnLeakErr == 0)
  }

  val invAll = all {
    sfLosslessFoldAndUnfoldInv,
    sfLcpAndTokCacheConservationInv,
    zeroSfFaultsInv,
  }
}

module ics_org_sub_section_structural_fold_spec {
  import ics_org_sub_section_structural_fold_base.*
  export ics_org_sub_section_structural_fold_base.*

  action step = baseStep

  run happyPathOrgSubSectionStructuralFoldRun =
    init
      .then(mountFoldedProseSection)
      .then(mountLcpSameMaskDelta)
      .then(lookupTokCacheHit)
      .then(queryTriggeredAutoUnfold)
      .then(mountProseStarvedSection)
      .then(reloadCorpusBumpEpoch)
      .then(mountFoldedProseSection)
      .then(releaseAllPrefixSlots)
      .expect(and {
    (summaryLossBytes == 0),
    (renderedBytes <= rawSectionBytes),
    (corpusEpoch == 2),
    (mountedLen == 0),
    (gdnLiveSlots == 0),
    (spineDroppedErr == 0),
    (silentOmissionErr == 0),
    (proseStarvedErr == 0),
    (lcpFoldAliasErr == 0),
    (lcpEpochReuseErr == 0),
    (tokCacheStaleErr == 0),
    (drafterFenceErr == 0),
    (gdnLeakErr == 0)
  })
}

module neg1_lossy_spine_segment_dropped_during_fold {
  import ics_org_sub_section_structural_fold_base.*

  action bugDropSpineSegment: bool = all {
    true,
    summaryLossBytes' = 42,
    spineDroppedErr' = 1,
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, hasDeclarativeProse' = hasDeclarativeProse, activeFoldMask' = activeFoldMask, queryNeedsBlock' = queryNeedsBlock,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, tokCacheEpoch' = tokCacheEpoch, tokCacheEntries' = tokCacheEntries, silentOmissionErr' = silentOmissionErr,
    proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr, tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action step = any {
    baseStep,
    bugDropSpineSegment,
  }
}

module neg2_silent_omission_query_matches_folded_child_block {
  import ics_org_sub_section_structural_fold_base.*

  action bugSilentQueryOmission: bool = all {
    true,
    queryNeedsBlock' = 1,
    activeFoldMask' = 0,
    silentOmissionErr' = 1,
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, hasDeclarativeProse' = hasDeclarativeProse, mountedLen' = mountedLen,
    lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, tokCacheEpoch' = tokCacheEpoch, tokCacheEntries' = tokCacheEntries, spineDroppedErr' = spineDroppedErr, proseStarvedErr' = proseStarvedErr,
    lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr, tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action step = any {
    baseStep,
    bugSilentQueryOmission,
  }
}

module neg3_prose_starved_section_folds_only_content_block {
  import ics_org_sub_section_structural_fold_base.*

  action bugFoldProseStarvedContent: bool = all {
    true,
    hasDeclarativeProse' = 0,
    activeFoldMask' = 0,
    proseStarvedErr' = 1,
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, queryNeedsBlock' = queryNeedsBlock, mountedLen' = mountedLen,
    lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, tokCacheEpoch' = tokCacheEpoch, tokCacheEntries' = tokCacheEntries, spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr,
    lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr, tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action step = any {
    baseStep,
    bugFoldProseStarvedContent,
  }
}

module neg4_lcp_reuses_folded_kv_across_fold_mask_change {
  import ics_org_sub_section_structural_fold_base.*

  action bugLcpAliasFoldMask: bool = all {
    true,
    lcpFoldAliasErr' = 1,
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, hasDeclarativeProse' = hasDeclarativeProse, activeFoldMask' = activeFoldMask,
    queryNeedsBlock' = queryNeedsBlock, mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, tokCacheEpoch' = tokCacheEpoch, tokCacheEntries' = tokCacheEntries,
    spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr, lcpEpochReuseErr' = lcpEpochReuseErr, tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr,
    gdnLeakErr' = gdnLeakErr,
  }

  action step = any {
    baseStep,
    bugLcpAliasFoldMask,
  }
}

module neg5_lcp_reuses_section_across_bumped_corpus_epoch {
  import ics_org_sub_section_structural_fold_base.*

  action bugLcpReuseStaleEpoch: bool = all {
    true,
    lcpEpochReuseErr' = 1,
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, hasDeclarativeProse' = hasDeclarativeProse, activeFoldMask' = activeFoldMask,
    queryNeedsBlock' = queryNeedsBlock, mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, tokCacheEpoch' = tokCacheEpoch, tokCacheEntries' = tokCacheEntries,
    spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr,
    gdnLeakErr' = gdnLeakErr,
  }

  action step = any {
    baseStep,
    bugLcpReuseStaleEpoch,
  }
}

module neg6_section_tok_cache_hits_across_stale_epoch {
  import ics_org_sub_section_structural_fold_base.*

  action bugTokCacheStaleEpochHit: bool = all {
    true,
    tokCacheEntries' = 2,
    tokCacheEpoch' = 0,
    tokCacheStaleErr' = 1,
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, hasDeclarativeProse' = hasDeclarativeProse, activeFoldMask' = activeFoldMask,
    queryNeedsBlock' = queryNeedsBlock, mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr,
    proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr, drafterFenceErr' = drafterFenceErr, gdnLeakErr' = gdnLeakErr,
  }

  action step = any {
    baseStep,
    bugTokCacheStaleEpochHit,
  }
}

module neg7_defeated_or_foreign_unfolded_section_admitted_to_drafter {
  import ics_org_sub_section_structural_fold_base.*

  action bugAdmitDefeatedUnfolded: bool = all {
    true,
    drafterFenceErr' = 1,
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, hasDeclarativeProse' = hasDeclarativeProse, activeFoldMask' = activeFoldMask,
    queryNeedsBlock' = queryNeedsBlock, mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, tokCacheEpoch' = tokCacheEpoch, tokCacheEntries' = tokCacheEntries,
    spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr, proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr, tokCacheStaleErr' = tokCacheStaleErr,
    gdnLeakErr' = gdnLeakErr,
  }

  action step = any {
    baseStep,
    bugAdmitDefeatedUnfolded,
  }
}

module neg8_gdn_prefix_slot_leaked_on_fold_mask_break {
  import ics_org_sub_section_structural_fold_base.*

  action bugLeakGdnSlotOnFoldBreak: bool = all {
    true,
    mountedLen' = 1,
    gdnLiveSlots' = 2,
    gdnLeakErr' = 1,
    corpusEpoch' = corpusEpoch, rawSectionBytes' = rawSectionBytes, renderedBytes' = renderedBytes, summaryLossBytes' = summaryLossBytes, hasDeclarativeProse' = hasDeclarativeProse, activeFoldMask' = activeFoldMask,
    queryNeedsBlock' = queryNeedsBlock, lcpReused' = lcpReused, tokCacheEpoch' = tokCacheEpoch, tokCacheEntries' = tokCacheEntries, spineDroppedErr' = spineDroppedErr, silentOmissionErr' = silentOmissionErr,
    proseStarvedErr' = proseStarvedErr, lcpFoldAliasErr' = lcpFoldAliasErr, lcpEpochReuseErr' = lcpEpochReuseErr, tokCacheStaleErr' = tokCacheStaleErr, drafterFenceErr' = drafterFenceErr,
  }

  action step = any {
    baseStep,
    bugLeakGdnSlotOnFoldBreak,
  }
}

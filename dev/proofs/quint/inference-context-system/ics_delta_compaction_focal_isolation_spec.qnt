// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsDeltaCompactionFocalIsolationSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_delta_compaction_focal_isolation_base {
  var deltaChainDepth: int
  var compactionCount: int
  var focalIsolatedQueries: int
  var super32FocalMasksApplied: int
  var baseRewriteErr: int
  var zombieOrLossErr: int
  var unorderedRefOrParentErr: int
  var siblingBleedOrPromptErr: int
  var destructiveSiblingErr: int
  var spineOrFocalMaskOverlapErr: int

  action init = all {
    deltaChainDepth' = 0,
    compactionCount' = 0,
    focalIsolatedQueries' = 0,
    super32FocalMasksApplied' = 0,
    baseRewriteErr' = 0,
    zombieOrLossErr' = 0,
    unorderedRefOrParentErr' = 0,
    siblingBleedOrPromptErr' = 0,
    destructiveSiblingErr' = 0,
    spineOrFocalMaskOverlapErr' = 0,
  }

  action actAppendDeltaChunk: bool = all {
    (deltaChainDepth < 24),
    deltaChainDepth' = (deltaChainDepth + 1),
    compactionCount' = compactionCount, focalIsolatedQueries' = focalIsolatedQueries, super32FocalMasksApplied' = super32FocalMasksApplied, baseRewriteErr' = baseRewriteErr, zombieOrLossErr' = zombieOrLossErr, unorderedRefOrParentErr' = unorderedRefOrParentErr,
    siblingBleedOrPromptErr' = siblingBleedOrPromptErr, destructiveSiblingErr' = destructiveSiblingErr, spineOrFocalMaskOverlapErr' = spineOrFocalMaskOverlapErr,
  }

  action actCompactDeltaChainToOne: bool = all {
    (deltaChainDepth >= 2),
    (compactionCount < 16),
    deltaChainDepth' = 1,
    compactionCount' = (compactionCount + 1),
    focalIsolatedQueries' = focalIsolatedQueries, super32FocalMasksApplied' = super32FocalMasksApplied, baseRewriteErr' = baseRewriteErr, zombieOrLossErr' = zombieOrLossErr, unorderedRefOrParentErr' = unorderedRefOrParentErr, siblingBleedOrPromptErr' = siblingBleedOrPromptErr,
    destructiveSiblingErr' = destructiveSiblingErr, spineOrFocalMaskOverlapErr' = spineOrFocalMaskOverlapErr,
  }

  action actExecuteFocalIsolatedQuery: bool = all {
    (deltaChainDepth >= 1),
    (focalIsolatedQueries < 16),
    focalIsolatedQueries' = (focalIsolatedQueries + 1),
    deltaChainDepth' = deltaChainDepth, compactionCount' = compactionCount, super32FocalMasksApplied' = super32FocalMasksApplied, baseRewriteErr' = baseRewriteErr, zombieOrLossErr' = zombieOrLossErr, unorderedRefOrParentErr' = unorderedRefOrParentErr,
    siblingBleedOrPromptErr' = siblingBleedOrPromptErr, destructiveSiblingErr' = destructiveSiblingErr, spineOrFocalMaskOverlapErr' = spineOrFocalMaskOverlapErr,
  }

  action actApplySuper32FocalMask: bool = all {
    (focalIsolatedQueries >= 1),
    (super32FocalMasksApplied < 16),
    super32FocalMasksApplied' = (super32FocalMasksApplied + 1),
    deltaChainDepth' = deltaChainDepth, compactionCount' = compactionCount, focalIsolatedQueries' = focalIsolatedQueries, baseRewriteErr' = baseRewriteErr, zombieOrLossErr' = zombieOrLossErr, unorderedRefOrParentErr' = unorderedRefOrParentErr,
    siblingBleedOrPromptErr' = siblingBleedOrPromptErr, destructiveSiblingErr' = destructiveSiblingErr, spineOrFocalMaskOverlapErr' = spineOrFocalMaskOverlapErr,
  }

  action baseStep = any {
    actAppendDeltaChunk,
    actCompactDeltaChainToOne,
    actExecuteFocalIsolatedQuery,
    actApplySuper32FocalMask,
  }

  val invLaw19ZeroHistoricalBaseRewriteOnCompact = (baseRewriteErr == 0)
  val invLaw19ZeroZombieRevivalOrSummaryLoss = (zombieOrLossErr == 0)
  val invLaw19ZeroUnorderedRefOrBrokenParent = (unorderedRefOrParentErr == 0)
  val invLaw19ZeroSiblingBleedOrPromptInjection = (siblingBleedOrPromptErr == 0)
  val invLaw19ZeroDestructiveSiblingMutation = (destructiveSiblingErr == 0)
  val invLaw19ZeroSpineOrFocalMaskOverlap = (spineOrFocalMaskOverlapErr == 0)
  val invLaw19CompactionAndFocalProgressBounds = and {
    (deltaChainDepth >= 0),
    (compactionCount >= 0),
    (focalIsolatedQueries >= 0),
    (super32FocalMasksApplied >= 0)
  }

  val invAll = all {
    invLaw19ZeroHistoricalBaseRewriteOnCompact,
    invLaw19ZeroZombieRevivalOrSummaryLoss,
    invLaw19ZeroUnorderedRefOrBrokenParent,
    invLaw19ZeroSiblingBleedOrPromptInjection,
    invLaw19ZeroDestructiveSiblingMutation,
    invLaw19ZeroSpineOrFocalMaskOverlap,
    invLaw19CompactionAndFocalProgressBounds,
  }
}

module ics_delta_compaction_focal_isolation_spec {
  import ics_delta_compaction_focal_isolation_base.*
  export ics_delta_compaction_focal_isolation_base.*

  action step = baseStep

  run positiveDeltaCompactionFocalIsolationTest =
    init
      .then(actAppendDeltaChunk)
      .then(actAppendDeltaChunk)
      .expect(and {
    (deltaChainDepth == 2),
    invAll
  })
      .then(actCompactDeltaChainToOne)
      .expect(and {
    (deltaChainDepth == 1),
    (compactionCount == 1),
    invAll
  })
      .then(actExecuteFocalIsolatedQuery)
      .expect(and {
    (focalIsolatedQueries == 1),
    invAll
  })
      .then(actApplySuper32FocalMask)
      .expect(and {
    (super32FocalMasksApplied == 1),
    invAll
  })
}

module neg1_historical_base_mutated_during_compaction {
  import ics_delta_compaction_focal_isolation_base.*

  action buggyMutateImmutableBaseDuringDeltaCompaction: bool = all {
    (baseRewriteErr == 0),
    baseRewriteErr' = (baseRewriteErr + 1),
    deltaChainDepth' = deltaChainDepth, compactionCount' = compactionCount, focalIsolatedQueries' = focalIsolatedQueries, super32FocalMasksApplied' = super32FocalMasksApplied, zombieOrLossErr' = zombieOrLossErr, unorderedRefOrParentErr' = unorderedRefOrParentErr,
    siblingBleedOrPromptErr' = siblingBleedOrPromptErr, destructiveSiblingErr' = destructiveSiblingErr, spineOrFocalMaskOverlapErr' = spineOrFocalMaskOverlapErr,
  }

  action step = any {
    baseStep,
    buggyMutateImmutableBaseDuringDeltaCompaction,
  }
}

module neg2_compaction_revives_zombie_or_loses_verbatim {
  import ics_delta_compaction_focal_isolation_base.*

  action buggyReviveDefeatedZombieOrDropVerbatimOnCompact: bool = all {
    (zombieOrLossErr == 0),
    zombieOrLossErr' = (zombieOrLossErr + 1),
    deltaChainDepth' = deltaChainDepth, compactionCount' = compactionCount, focalIsolatedQueries' = focalIsolatedQueries, super32FocalMasksApplied' = super32FocalMasksApplied, baseRewriteErr' = baseRewriteErr, unorderedRefOrParentErr' = unorderedRefOrParentErr,
    siblingBleedOrPromptErr' = siblingBleedOrPromptErr, destructiveSiblingErr' = destructiveSiblingErr, spineOrFocalMaskOverlapErr' = spineOrFocalMaskOverlapErr,
  }

  action step = any {
    baseStep,
    buggyReviveDefeatedZombieOrDropVerbatimOnCompact,
  }
}

module neg3_compaction_ref_swap_before_children_or_bad_parent {
  import ics_delta_compaction_focal_isolation_base.*

  action buggySwapRefBeforeChildCommitOrBreakParentCid: bool = all {
    (unorderedRefOrParentErr == 0),
    unorderedRefOrParentErr' = (unorderedRefOrParentErr + 1),
    deltaChainDepth' = deltaChainDepth, compactionCount' = compactionCount, focalIsolatedQueries' = focalIsolatedQueries, super32FocalMasksApplied' = super32FocalMasksApplied, baseRewriteErr' = baseRewriteErr, zombieOrLossErr' = zombieOrLossErr,
    siblingBleedOrPromptErr' = siblingBleedOrPromptErr, destructiveSiblingErr' = destructiveSiblingErr, spineOrFocalMaskOverlapErr' = spineOrFocalMaskOverlapErr,
  }

  action step = any {
    baseStep,
    buggySwapRefBeforeChildCommitOrBreakParentCid,
  }
}

module neg4_focal_query_leaks_sibling_or_injects_prompt {
  import ics_delta_compaction_focal_isolation_base.*

  action buggyLeakUnrelatedSiblingAnchorOrInjectPrompt: bool = all {
    (siblingBleedOrPromptErr == 0),
    siblingBleedOrPromptErr' = (siblingBleedOrPromptErr + 1),
    deltaChainDepth' = deltaChainDepth, compactionCount' = compactionCount, focalIsolatedQueries' = focalIsolatedQueries, super32FocalMasksApplied' = super32FocalMasksApplied, baseRewriteErr' = baseRewriteErr, zombieOrLossErr' = zombieOrLossErr,
    unorderedRefOrParentErr' = unorderedRefOrParentErr, destructiveSiblingErr' = destructiveSiblingErr, spineOrFocalMaskOverlapErr' = spineOrFocalMaskOverlapErr,
  }

  action step = any {
    baseStep,
    buggyLeakUnrelatedSiblingAnchorOrInjectPrompt,
  }
}

module neg5_focal_isolation_destructively_defeats_sibling {
  import ics_delta_compaction_focal_isolation_base.*

  action buggyPersistentlyDefeatIsolatedSiblingAnchor: bool = all {
    (destructiveSiblingErr == 0),
    destructiveSiblingErr' = (destructiveSiblingErr + 1),
    deltaChainDepth' = deltaChainDepth, compactionCount' = compactionCount, focalIsolatedQueries' = focalIsolatedQueries, super32FocalMasksApplied' = super32FocalMasksApplied, baseRewriteErr' = baseRewriteErr, zombieOrLossErr' = zombieOrLossErr,
    unorderedRefOrParentErr' = unorderedRefOrParentErr, siblingBleedOrPromptErr' = siblingBleedOrPromptErr, spineOrFocalMaskOverlapErr' = spineOrFocalMaskOverlapErr,
  }

  action step = any {
    baseStep,
    buggyPersistentlyDefeatIsolatedSiblingAnchor,
  }
}

module neg6_super32_mask_excludes_spine0_or_focal_block {
  import ics_delta_compaction_focal_isolation_base.*

  action buggyExcludeSpineBlock0OrFocalTargetInSuper32: bool = all {
    (spineOrFocalMaskOverlapErr == 0),
    spineOrFocalMaskOverlapErr' = (spineOrFocalMaskOverlapErr + 1),
    deltaChainDepth' = deltaChainDepth, compactionCount' = compactionCount, focalIsolatedQueries' = focalIsolatedQueries, super32FocalMasksApplied' = super32FocalMasksApplied, baseRewriteErr' = baseRewriteErr, zombieOrLossErr' = zombieOrLossErr,
    unorderedRefOrParentErr' = unorderedRefOrParentErr, siblingBleedOrPromptErr' = siblingBleedOrPromptErr, destructiveSiblingErr' = destructiveSiblingErr,
  }

  action step = any {
    baseStep,
    buggyExcludeSpineBlock0OrFocalTargetInSuper32,
  }
}

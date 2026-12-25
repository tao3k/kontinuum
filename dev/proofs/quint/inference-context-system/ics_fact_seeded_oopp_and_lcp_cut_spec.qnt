// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsFactSeededOoppAndLcpCutSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_fact_seeded_oopp_and_lcp_cut_base {
  var mountedLen: int
  var lcpReused: int
  var gdnLiveSlots: int
  var cutAdmitted: int
  var staleInCut: int
  var enableThinking: int
  var emptyThoughtDelta: int
  var focalFactsIndexed: int
  var cutIndexPasses: int
  var hwCap: int
  var treeNodes: int
  var missStreak: int
  var circuitOpen: int
  var unverifiedSpliced: int
  var lcpMutatedErr: int
  var lcpDefeatedErr: int
  var thinkBypassErr: int
  var staleBypassErr: int
  var factFenceErr: int
  var treeBoundsErr: int
  var zeroUlpBypassErr: int
  var circuitIgnoreErr: int

  action init = all {
    mountedLen' = 0,
    lcpReused' = 0,
    gdnLiveSlots' = 0,
    cutAdmitted' = 0,
    staleInCut' = 0,
    enableThinking' = 0,
    emptyThoughtDelta' = 0,
    focalFactsIndexed' = 0,
    cutIndexPasses' = 0,
    hwCap' = 8,
    treeNodes' = 1,
    missStreak' = 0,
    circuitOpen' = 0,
    unverifiedSpliced' = 0,
    lcpMutatedErr' = 0,
    lcpDefeatedErr' = 0,
    thinkBypassErr' = 0,
    staleBypassErr' = 0,
    factFenceErr' = 0,
    treeBoundsErr' = 0,
    zeroUlpBypassErr' = 0,
    circuitIgnoreErr' = 0,
  }

  action mountFreshCut: bool = all {
    (unverifiedSpliced == 0),
    mountedLen' = 1,
    lcpReused' = 0,
    gdnLiveSlots' = 1,
    cutAdmitted' = 1,
    staleInCut' = 0,
    emptyThoughtDelta' = 0,
    cutIndexPasses' = 1,
    treeNodes' = 1,
    missStreak' = 0,
    circuitOpen' = 0,
    enableThinking' = enableThinking, focalFactsIndexed' = focalFactsIndexed, hwCap' = hwCap, unverifiedSpliced' = unverifiedSpliced, lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr,
    thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action mountLcpDeltaCut: bool = all {
    (mountedLen >= 1),
    (mountedLen < 4),
    (cutAdmitted == 1),
    (staleInCut == 0),
    lcpReused' = mountedLen,
    mountedLen' = (mountedLen + 1),
    gdnLiveSlots' = (mountedLen + 1),
    cutIndexPasses' = 1,
    emptyThoughtDelta' = 0,
    treeNodes' = 1,
    missStreak' = 0,
    circuitOpen' = 0,
    cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking, focalFactsIndexed' = focalFactsIndexed, hwCap' = hwCap, unverifiedSpliced' = unverifiedSpliced,
    lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr,
    zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action toggleEnableThinking: bool = all {
    (unverifiedSpliced == 0),
    enableThinking' = (if ((enableThinking == 0)) 1 else 0),
    emptyThoughtDelta' = 0,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, focalFactsIndexed' = focalFactsIndexed,
    cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, treeNodes' = treeNodes, missStreak' = missStreak, circuitOpen' = circuitOpen, unverifiedSpliced' = unverifiedSpliced,
    lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr,
    zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action applyGroundedEmptyThoughtClosure: bool = all {
    (cutAdmitted == 1),
    (staleInCut == 0),
    (enableThinking == 0),
    emptyThoughtDelta' = 3,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    focalFactsIndexed' = focalFactsIndexed, cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, treeNodes' = treeNodes, missStreak' = missStreak, circuitOpen' = circuitOpen,
    unverifiedSpliced' = unverifiedSpliced, lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr,
    treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action seedDefeatFencedFocalFacts: bool = all {
    (cutAdmitted == 1),
    (staleInCut == 0),
    focalFactsIndexed' = 4,
    cutIndexPasses' = 1,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    emptyThoughtDelta' = emptyThoughtDelta, hwCap' = hwCap, treeNodes' = treeNodes, missStreak' = missStreak, circuitOpen' = circuitOpen, unverifiedSpliced' = unverifiedSpliced,
    lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr,
    zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action runFactSkeletonWaveHit: bool = all {
    (circuitOpen == 0),
    (focalFactsIndexed >= 1),
    (hwCap >= 8),
    treeNodes' = 8,
    missStreak' = 0,
    circuitOpen' = 0,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    emptyThoughtDelta' = emptyThoughtDelta, focalFactsIndexed' = focalFactsIndexed, cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, unverifiedSpliced' = unverifiedSpliced, lcpMutatedErr' = lcpMutatedErr,
    lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr,
    circuitIgnoreErr' = circuitIgnoreErr,
  }

  action runFactSkeletonWaveMiss: bool = all {
    (circuitOpen == 0),
    (hwCap >= 4),
    missStreak' = (missStreak + 1),
    circuitOpen' = (if (((missStreak + 1) >= 2)) 1 else 0),
    treeNodes' = (if (((missStreak + 1) >= 2)) 1 else 4),
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    emptyThoughtDelta' = emptyThoughtDelta, focalFactsIndexed' = focalFactsIndexed, cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, unverifiedSpliced' = unverifiedSpliced, lcpMutatedErr' = lcpMutatedErr,
    lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr,
    circuitIgnoreErr' = circuitIgnoreErr,
  }

  action resetOnDefeatOrReload: bool = all {
    (unverifiedSpliced == 0),
    mountedLen' = 0,
    lcpReused' = 0,
    gdnLiveSlots' = 0,
    cutAdmitted' = 0,
    staleInCut' = 0,
    emptyThoughtDelta' = 0,
    focalFactsIndexed' = 0,
    cutIndexPasses' = 0,
    treeNodes' = 1,
    missStreak' = 0,
    circuitOpen' = 0,
    enableThinking' = enableThinking, hwCap' = hwCap, unverifiedSpliced' = unverifiedSpliced, lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr,
    staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action baseStep = any {
    mountFreshCut,
    mountLcpDeltaCut,
    toggleEnableThinking,
    applyGroundedEmptyThoughtClosure,
    seedDefeatFencedFocalFacts,
    runFactSkeletonWaveHit,
    runFactSkeletonWaveMiss,
    resetOnDefeatOrReload,
  }

  val fgLcpCutAndEmptyThoughtInv = and {
    (lcpReused <= mountedLen),
    (gdnLiveSlots == mountedLen),
    (cutIndexPasses <= 1),
    ((enableThinking == 1) implies (emptyThoughtDelta == 0)),
    ((staleInCut > 0) implies (emptyThoughtDelta == 0)),
    ((cutAdmitted == 0) implies (emptyThoughtDelta == 0))
  }
  val fgFactTreeAndMaxwellCircuitInv = and {
    (treeNodes >= 1),
    (treeNodes <= hwCap),
    ((circuitOpen == 1) implies (treeNodes == 1)),
    ((missStreak >= 2) implies (circuitOpen == 1)),
    (unverifiedSpliced == 0)
  }
  val zeroFgFaultsInv = and {
    (lcpMutatedErr == 0),
    (lcpDefeatedErr == 0),
    (thinkBypassErr == 0),
    (staleBypassErr == 0),
    (factFenceErr == 0),
    (treeBoundsErr == 0),
    (zeroUlpBypassErr == 0),
    (circuitIgnoreErr == 0)
  }

  val invAll = all {
    fgLcpCutAndEmptyThoughtInv,
    fgFactTreeAndMaxwellCircuitInv,
    zeroFgFaultsInv,
  }
}

module ics_fact_seeded_oopp_and_lcp_cut_spec {
  import ics_fact_seeded_oopp_and_lcp_cut_base.*
  export ics_fact_seeded_oopp_and_lcp_cut_base.*

  action step = baseStep

  run happyPathFactSeededOoppAndLcpCutRun =
    init
      .then(mountFreshCut)
      .then(seedDefeatFencedFocalFacts)
      .then(applyGroundedEmptyThoughtClosure)
      .then(runFactSkeletonWaveHit)
      .then(mountLcpDeltaCut)
      .then(seedDefeatFencedFocalFacts)
      .then(runFactSkeletonWaveMiss)
      .then(runFactSkeletonWaveMiss)
      .expect(and {
    (mountedLen == 2),
    (lcpReused == 1),
    (gdnLiveSlots == 2),
    (cutIndexPasses <= 1),
    (circuitOpen == 1),
    (treeNodes == 1),
    (unverifiedSpliced == 0),
    (lcpMutatedErr == 0),
    (lcpDefeatedErr == 0),
    (thinkBypassErr == 0),
    (staleBypassErr == 0),
    (factFenceErr == 0),
    (treeBoundsErr == 0),
    (zeroUlpBypassErr == 0),
    (circuitIgnoreErr == 0)
  })
}

module neg1_lcp_reuses_mutated_digest_section {
  import ics_fact_seeded_oopp_and_lcp_cut_base.*

  action bugLcpReuseMutatedDigest: bool = all {
    true,
    lcpMutatedErr' = 1,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    emptyThoughtDelta' = emptyThoughtDelta, focalFactsIndexed' = focalFactsIndexed, cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, treeNodes' = treeNodes, missStreak' = missStreak,
    circuitOpen' = circuitOpen, unverifiedSpliced' = unverifiedSpliced, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr,
    treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action step = any {
    baseStep,
    bugLcpReuseMutatedDigest,
  }
}

module neg2_lcp_reuses_defeated_or_shadowed_section {
  import ics_fact_seeded_oopp_and_lcp_cut_base.*

  action bugLcpReuseDefeatedSection: bool = all {
    true,
    lcpDefeatedErr' = 1,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    emptyThoughtDelta' = emptyThoughtDelta, focalFactsIndexed' = focalFactsIndexed, cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, treeNodes' = treeNodes, missStreak' = missStreak,
    circuitOpen' = circuitOpen, unverifiedSpliced' = unverifiedSpliced, lcpMutatedErr' = lcpMutatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr,
    treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action step = any {
    baseStep,
    bugLcpReuseDefeatedSection,
  }
}

module neg3_empty_thought_bypass_when_thinking_enabled {
  import ics_fact_seeded_oopp_and_lcp_cut_base.*

  action bugBypassWhileThinkingEnabled: bool = all {
    true,
    enableThinking' = 1,
    emptyThoughtDelta' = 3,
    thinkBypassErr' = 1,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, focalFactsIndexed' = focalFactsIndexed,
    cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, treeNodes' = treeNodes, missStreak' = missStreak, circuitOpen' = circuitOpen, unverifiedSpliced' = unverifiedSpliced,
    lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr,
    circuitIgnoreErr' = circuitIgnoreErr,
  }

  action step = any {
    baseStep,
    bugBypassWhileThinkingEnabled,
  }
}

module neg4_empty_thought_bypass_with_stale_cut {
  import ics_fact_seeded_oopp_and_lcp_cut_base.*

  action bugBypassWithStaleCut: bool = all {
    true,
    staleInCut' = 1,
    emptyThoughtDelta' = 3,
    staleBypassErr' = 1,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, enableThinking' = enableThinking, focalFactsIndexed' = focalFactsIndexed,
    cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, treeNodes' = treeNodes, missStreak' = missStreak, circuitOpen' = circuitOpen, unverifiedSpliced' = unverifiedSpliced,
    lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr,
    circuitIgnoreErr' = circuitIgnoreErr,
  }

  action step = any {
    baseStep,
    bugBypassWithStaleCut,
  }
}

module neg5_defeated_or_foreign_fact_admitted_to_skeleton {
  import ics_fact_seeded_oopp_and_lcp_cut_base.*

  action bugAdmitDefeatedOrForeignFact: bool = all {
    true,
    factFenceErr' = 1,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    emptyThoughtDelta' = emptyThoughtDelta, focalFactsIndexed' = focalFactsIndexed, cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, treeNodes' = treeNodes, missStreak' = missStreak,
    circuitOpen' = circuitOpen, unverifiedSpliced' = unverifiedSpliced, lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr,
    treeBoundsErr' = treeBoundsErr, zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action step = any {
    baseStep,
    bugAdmitDefeatedOrForeignFact,
  }
}

module neg6_fact_tree_exceeds_hw_cap_or_invalid_parent {
  import ics_fact_seeded_oopp_and_lcp_cut_base.*

  action bugTreeExceedsHwCap: bool = all {
    true,
    treeNodes' = (hwCap + 1),
    treeBoundsErr' = 1,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    emptyThoughtDelta' = emptyThoughtDelta, focalFactsIndexed' = focalFactsIndexed, cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, missStreak' = missStreak, circuitOpen' = circuitOpen,
    unverifiedSpliced' = unverifiedSpliced, lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr,
    zeroUlpBypassErr' = zeroUlpBypassErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action step = any {
    baseStep,
    bugTreeExceedsHwCap,
  }
}

module neg7_unverified_fact_draft_spliced_without_target_match {
  import ics_fact_seeded_oopp_and_lcp_cut_base.*

  action bugSpliceUnverifiedDraft: bool = all {
    true,
    unverifiedSpliced' = 1,
    zeroUlpBypassErr' = 1,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    emptyThoughtDelta' = emptyThoughtDelta, focalFactsIndexed' = focalFactsIndexed, cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, treeNodes' = treeNodes, missStreak' = missStreak,
    circuitOpen' = circuitOpen, lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr,
    treeBoundsErr' = treeBoundsErr, circuitIgnoreErr' = circuitIgnoreErr,
  }

  action step = any {
    baseStep,
    bugSpliceUnverifiedDraft,
  }
}

module neg8_fact_skeleton_ignores_maxwell_circuit_breaker {
  import ics_fact_seeded_oopp_and_lcp_cut_base.*

  action bugIgnoreMaxwellCircuit: bool = all {
    true,
    circuitOpen' = 1,
    treeNodes' = 8,
    circuitIgnoreErr' = 1,
    mountedLen' = mountedLen, lcpReused' = lcpReused, gdnLiveSlots' = gdnLiveSlots, cutAdmitted' = cutAdmitted, staleInCut' = staleInCut, enableThinking' = enableThinking,
    emptyThoughtDelta' = emptyThoughtDelta, focalFactsIndexed' = focalFactsIndexed, cutIndexPasses' = cutIndexPasses, hwCap' = hwCap, missStreak' = missStreak, unverifiedSpliced' = unverifiedSpliced,
    lcpMutatedErr' = lcpMutatedErr, lcpDefeatedErr' = lcpDefeatedErr, thinkBypassErr' = thinkBypassErr, staleBypassErr' = staleBypassErr, factFenceErr' = factFenceErr, treeBoundsErr' = treeBoundsErr,
    zeroUlpBypassErr' = zeroUlpBypassErr,
  }

  action step = any {
    baseStep,
    bugIgnoreMaxwellCircuit,
  }
}

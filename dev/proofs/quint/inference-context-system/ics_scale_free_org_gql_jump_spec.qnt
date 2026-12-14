// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsScaleFreeOrgGqlJumpSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_scale_free_org_gql_jump_base {
  pure val ACTIVE_NODE_CAP = 8

  var totalOrgNodes: int
  var totalRawBytes: int
  var retainedRawBytes: int
  var totalGqlEdges: int
  var retainedGqlEdges: int
  var activeMountedNodes: int
  var c4Ranks: int -> int
  var gqlEdges: Set[(int, int)]
  var implicitTargetHit: bool
  var extraLlmIndexCalls: int
  var maxwellViolations: int
  var lossyCompressionCount: int
  var uncertifiedKvMountCount: int
  var severedCoRefCount: int
  var cycleWritebackCount: int
  var badHotTriggerAdmitCount: int

  pure def strictKvWitnessOk(gqlMatched: bool, sameWeights: bool, sameCut: bool, sameOrigin: bool, bpeSeamOk: bool, discourseOk: bool): bool =
    and {
    gqlMatched,
    sameWeights,
    sameCut,
    sameOrigin,
    bpeSeamOk,
    discourseOk
  }

  pure def coRefIntact(ant: int, pro: int, cutPos: int): bool =
    ((cutPos <= ant) or (pro < cutPos))

  action init = all {
    totalOrgNodes' = 3,
    totalRawBytes' = 3000,
    retainedRawBytes' = 3000,
    totalGqlEdges' = 2,
    retainedGqlEdges' = 2,
    activeMountedNodes' = 2,
    c4Ranks' = Map(0 -> 0, 1 -> 1, 2 -> 2),
    gqlEdges' = Set((0, 1), (1, 2)),
    implicitTargetHit' = true,
    extraLlmIndexCalls' = 0,
    maxwellViolations' = 0,
    lossyCompressionCount' = 0,
    uncertifiedKvMountCount' = 0,
    severedCoRefCount' = 0,
    cycleWritebackCount' = 0,
    badHotTriggerAdmitCount' = 0,
  }

  action actIngestLosslessOrgDiscourseBlock(nodeBytes: int, ant: int, pro: int, cutPos: int, l0CstCost: int, l1PiggybackCost: int, savedWork: int): bool = all {
    (nodeBytes > 0),
    (ant < pro),
    val boundaryOk = coRefIntact(ant, pro, cutPos)
    val maxwellOk = ((l0CstCost + l1PiggybackCost) < savedWork)
    val newId = totalOrgNodes
    val admit = (boundaryOk and maxwellOk)
    all {
      totalOrgNodes' = (if (admit) (totalOrgNodes + 1) else totalOrgNodes),
      totalRawBytes' = (if (admit) (totalRawBytes + nodeBytes) else totalRawBytes),
      retainedRawBytes' = (if (admit) (retainedRawBytes + nodeBytes) else retainedRawBytes),
      totalGqlEdges' = (if (admit) (totalGqlEdges + 1) else totalGqlEdges),
      retainedGqlEdges' = (if (admit) (retainedGqlEdges + 1) else retainedGqlEdges),
      c4Ranks' = (if (admit) c4Ranks.put(newId, newId) else c4Ranks),
      gqlEdges' = (if (admit) gqlEdges.union(Set(((newId - 1), newId))) else gqlEdges),
      activeMountedNodes' = activeMountedNodes, implicitTargetHit' = implicitTargetHit, extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations,
      lossyCompressionCount' = lossyCompressionCount, uncertifiedKvMountCount' = uncertifiedKvMountCount, severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
      badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
    },
  }

  action actDualChannelJumpAndWriteback(gqlHit: bool, pyrWakeHit: bool, mountCount: int, src: int, dst: int): bool = all {
    src.in(c4Ranks.keys()),
    dst.in(c4Ranks.keys()),
    (mountCount >= 1),
    (mountCount <= ACTIVE_NODE_CAP),
    val joinedHit = (gqlHit or pyrWakeHit)
    val canWriteEdge = ((pyrWakeHit and (c4Ranks.get(src) < c4Ranks.get(dst))) and not(gqlEdges.contains((src, dst))))
    all {
      implicitTargetHit' = joinedHit,
      activeMountedNodes' = (if (joinedHit) mountCount else activeMountedNodes),
      gqlEdges' = (if (canWriteEdge) gqlEdges.union(Set((src, dst))) else gqlEdges),
      totalGqlEdges' = (if (canWriteEdge) (totalGqlEdges + 1) else totalGqlEdges),
      retainedGqlEdges' = (if (canWriteEdge) (retainedGqlEdges + 1) else retainedGqlEdges),
      totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes, retainedRawBytes' = retainedRawBytes, c4Ranks' = c4Ranks,
      extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations, lossyCompressionCount' = lossyCompressionCount, uncertifiedKvMountCount' = uncertifiedKvMountCount,
      severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount, badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
    },
  }

  action actMountJumpedKvStrict(gqlMatched: bool, sameWeights: bool, sameCut: bool, sameOrigin: bool, bpeSeamOk: bool, discourseOk: bool, newActiveNodes: int): bool = all {
    (newActiveNodes >= 1),
    (newActiveNodes <= ACTIVE_NODE_CAP),
    val adm = strictKvWitnessOk(gqlMatched, sameWeights, sameCut, sameOrigin, bpeSeamOk, discourseOk)
    all {
      activeMountedNodes' = (if (adm) newActiveNodes else activeMountedNodes),
      totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes, retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
      retainedGqlEdges' = retainedGqlEdges, c4Ranks' = c4Ranks, gqlEdges' = gqlEdges, implicitTargetHit' = implicitTargetHit,
      extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations, lossyCompressionCount' = lossyCompressionCount, uncertifiedKvMountCount' = uncertifiedKvMountCount,
      severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount, badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
    },
  }

  action actHotModelR1TriggerPropose(highSurprisal: bool, repairChoices: int, src: int, dst: int, ascentConsistent: bool, sideChannelIsolated: bool, semanticBackboneCost: int, savedWork: int): bool = {
    val srcExists = src.in(c4Ranks.keys())
    val dstExists = dst.in(c4Ranks.keys())
    val endorsed = and {
    highSurprisal,
    (repairChoices <= 1),
    srcExists,
    dstExists,
    (if ((srcExists and dstExists)) (c4Ranks.get(src) < c4Ranks.get(dst)) else false),
    ascentConsistent,
    sideChannelIsolated,
    (semanticBackboneCost < savedWork),
    not(gqlEdges.contains((src, dst)))
  }
    all {
      gqlEdges' = (if (endorsed) gqlEdges.union(Set((src, dst))) else gqlEdges),
      totalGqlEdges' = (if (endorsed) (totalGqlEdges + 1) else totalGqlEdges),
      retainedGqlEdges' = (if (endorsed) (retainedGqlEdges + 1) else retainedGqlEdges),
      totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes, retainedRawBytes' = retainedRawBytes, activeMountedNodes' = activeMountedNodes,
      c4Ranks' = c4Ranks, implicitTargetHit' = implicitTargetHit, extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations,
      lossyCompressionCount' = lossyCompressionCount, uncertifiedKvMountCount' = uncertifiedKvMountCount, severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
      badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
    }
  }

  action actBuggyLossySummarize: bool = all {
    retainedRawBytes' = (retainedRawBytes / 2),
    retainedGqlEdges' = (if ((retainedGqlEdges > 0)) (retainedGqlEdges - 1) else 0),
    lossyCompressionCount' = (lossyCompressionCount + 1),
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes, totalGqlEdges' = totalGqlEdges, activeMountedNodes' = activeMountedNodes,
    c4Ranks' = c4Ranks, gqlEdges' = gqlEdges, implicitTargetHit' = implicitTargetHit, extraLlmIndexCalls' = extraLlmIndexCalls,
    maxwellViolations' = maxwellViolations, uncertifiedKvMountCount' = uncertifiedKvMountCount, severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
    badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  action actBuggyGqlOnlyMissProse: bool = all {
    implicitTargetHit' = false,
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes, retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes, c4Ranks' = c4Ranks, gqlEdges' = gqlEdges,
    extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations, lossyCompressionCount' = lossyCompressionCount, uncertifiedKvMountCount' = uncertifiedKvMountCount,
    severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount, badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  action actBuggyUncertifiedGqlKvMount: bool = all {
    uncertifiedKvMountCount' = (uncertifiedKvMountCount + 1),
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes, retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes, c4Ranks' = c4Ranks, gqlEdges' = gqlEdges,
    implicitTargetHit' = implicitTargetHit, extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations, lossyCompressionCount' = lossyCompressionCount,
    severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount, badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  action actBuggySeverCoRef: bool = all {
    severedCoRefCount' = (severedCoRefCount + 1),
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes, retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes, c4Ranks' = c4Ranks, gqlEdges' = gqlEdges,
    implicitTargetHit' = implicitTargetHit, extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations, lossyCompressionCount' = lossyCompressionCount,
    uncertifiedKvMountCount' = uncertifiedKvMountCount, cycleWritebackCount' = cycleWritebackCount, badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  action actBuggyHeavyLlmGraphRagIndex: bool = all {
    extraLlmIndexCalls' = (extraLlmIndexCalls + 1),
    maxwellViolations' = (maxwellViolations + 1),
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes, retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes, c4Ranks' = c4Ranks, gqlEdges' = gqlEdges,
    implicitTargetHit' = implicitTargetHit, lossyCompressionCount' = lossyCompressionCount, uncertifiedKvMountCount' = uncertifiedKvMountCount, severedCoRefCount' = severedCoRefCount,
    cycleWritebackCount' = cycleWritebackCount, badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  action actBuggyAdmitUnendorsedHotTrigger: bool = all {
    badHotTriggerAdmitCount' = (badHotTriggerAdmitCount + 1),
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes, retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes, c4Ranks' = c4Ranks, gqlEdges' = gqlEdges,
    implicitTargetHit' = implicitTargetHit, extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations, lossyCompressionCount' = lossyCompressionCount,
    uncertifiedKvMountCount' = uncertifiedKvMountCount, severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
  }

  action baseStep = any {
    actIngestLosslessOrgDiscourseBlock(2048, 10, 40, 64, 15, 25, 1000),
    actIngestLosslessOrgDiscourseBlock(2048, 10, 40, 25, 15, 25, 1000),
    actIngestLosslessOrgDiscourseBlock(2048, 10, 40, 64, 800, 500, 1000),
    actDualChannelJumpAndWriteback(true, false, 4, 0, 2),
    actDualChannelJumpAndWriteback(false, true, 6, 0, 2),
    actDualChannelJumpAndWriteback(false, true, 6, 2, 0),
    actMountJumpedKvStrict(true, true, true, true, true, true, 5),
    actMountJumpedKvStrict(true, true, true, false, true, true, 5),
    actHotModelR1TriggerPropose(true, 0, 0, 2, true, true, 20, 1000),
    actHotModelR1TriggerPropose(true, 1, 0, 2, true, true, 20, 1000),
    actHotModelR1TriggerPropose(true, 2, 0, 2, true, true, 20, 1000),
    actHotModelR1TriggerPropose(true, 0, 0, 99, true, true, 20, 1000),
    actHotModelR1TriggerPropose(true, 0, 2, 0, true, true, 20, 1000),
  }

  val invZeroLossOrgAndGql = and {
    (lossyCompressionCount == 0),
    (retainedRawBytes == totalRawBytes),
    (retainedGqlEdges == totalGqlEdges)
  }
  val invScaleFreeBoundedGpuWorkingSet = (activeMountedNodes <= ACTIVE_NODE_CAP)
  val invDualChannelZeroMissAndSccZero = and {
    implicitTargetHit,
    (cycleWritebackCount == 0),
    gqlEdges.forall(e => (c4Ranks.get(e._1) < c4Ranks.get(e._2)))
  }
  val invCertifiedKvAndDiscourseCoherence = ((uncertifiedKvMountCount == 0) and (severedCoRefCount == 0))
  val invZeroLlmMaxwellObserver = and {
    (extraLlmIndexCalls == 0),
    (maxwellViolations == 0),
    (badHotTriggerAdmitCount == 0)
  }

  val invAll = all {
    invZeroLossOrgAndGql,
    invScaleFreeBoundedGpuWorkingSet,
    invDualChannelZeroMissAndSccZero,
    invCertifiedKvAndDiscourseCoherence,
    invZeroLlmMaxwellObserver,
  }
}

module ics_scale_free_org_gql_jump_spec {
  import ics_scale_free_org_gql_jump_base.*

  action step = baseStep

  run runPositiveScaleFreeOrgGqlJumpTest =
    init
      .then(actIngestLosslessOrgDiscourseBlock(4096, 5, 30, 64, 10, 20, 1200))
      .then(actIngestLosslessOrgDiscourseBlock(4096, 5, 30, 64, 10, 20, 1200))
      .then(actDualChannelJumpAndWriteback(false, true, 4, 0, 4))
      .then(actMountJumpedKvStrict(true, true, true, true, true, true, 4))
      .expect(and {
    invAll,
    (totalOrgNodes == 5),
    gqlEdges.contains((0, 4)),
    (activeMountedNodes == 4)
  })

  run runNegIcs14aLossyCompressionCaughtTest =
    init
      .then(actBuggyLossySummarize)
      .expect(not(invZeroLossOrgAndGql))

  run runNegIcs14bGqlOnlyMissesImplicitProseCaughtTest =
    init
      .then(actDualChannelJumpAndWriteback(false, true, 3, 0, 2))
      .expect((invAll and gqlEdges.contains((0, 2))))
      .then(actBuggyGqlOnlyMissProse)
      .expect(not(invDualChannelZeroMissAndSccZero))

  run runNegIcs15aUncertifiedGqlKvMountCaughtTest =
    init
      .then(actMountJumpedKvStrict(true, true, true, false, true, true, 7))
      .expect((invAll and (activeMountedNodes == 2)))
      .then(actBuggyUncertifiedGqlKvMount)
      .expect(not(invCertifiedKvAndDiscourseCoherence))

  run runNegIcs15bMidParagraphProseCutCaughtTest =
    init
      .then(actIngestLosslessOrgDiscourseBlock(1024, 10, 40, 25, 10, 20, 1000))
      .expect((invAll and (totalOrgNodes == 3)))
      .then(actBuggySeverCoRef)
      .expect(not(invCertifiedKvAndDiscourseCoherence))

  run runNegIcs16HeavyLlmGraphRagMaxwellCaughtTest =
    init
      .then(actIngestLosslessOrgDiscourseBlock(1024, 10, 40, 64, 900, 400, 1000))
      .expect((invAll and (totalOrgNodes == 3)))
      .then(actBuggyHeavyLlmGraphRagIndex)
      .expect(not(invZeroLlmMaxwellObserver))

  run runPositiveHotModelR1UniqueAstRepairTest =
    init
      .then(actHotModelR1TriggerPropose(true, 1, 0, 2, true, true, 20, 1000))
      .expect((invAll and gqlEdges.contains((0, 2))))

  run runNegIcs17aAmbiguousAstRepairCaughtTest =
    init
      .then(actHotModelR1TriggerPropose(true, 2, 0, 2, true, true, 20, 1000))
      .expect((invAll and not(gqlEdges.contains((0, 2)))))
      .then(actBuggyAdmitUnendorsedHotTrigger)
      .expect(not(invZeroLlmMaxwellObserver))

  run runNegIcs17bHallucinatedIdEndorserCaughtTest =
    init
      .then(actHotModelR1TriggerPropose(true, 0, 0, 99, true, true, 20, 1000))
      .then(actHotModelR1TriggerPropose(true, 0, 2, 0, true, true, 20, 1000))
      .then(actHotModelR1TriggerPropose(true, 0, 0, 2, false, true, 20, 1000))
      .expect(and {
    invAll,
    not(gqlEdges.contains((0, 2))),
    not(gqlEdges.contains((0, 99)))
  })
      .then(actBuggyAdmitUnendorsedHotTrigger)
      .expect(not(invZeroLlmMaxwellObserver))
}

module neg1_lossy_summarize {
  import ics_scale_free_org_gql_jump_base.*

  action step = any {
    baseStep,
    actBuggyLossySummarize,
  }
}

module neg2_gql_only_miss_prose {
  import ics_scale_free_org_gql_jump_base.*

  action step = any {
    baseStep,
    actBuggyGqlOnlyMissProse,
  }
}

module neg3_uncertified_kv_mount {
  import ics_scale_free_org_gql_jump_base.*

  action step = any {
    baseStep,
    actBuggyUncertifiedGqlKvMount,
  }
}

module neg4_sever_coref {
  import ics_scale_free_org_gql_jump_base.*

  action step = any {
    baseStep,
    actBuggySeverCoRef,
  }
}

module neg5_heavy_llm_graphrag {
  import ics_scale_free_org_gql_jump_base.*

  action step = any {
    baseStep,
    actBuggyHeavyLlmGraphRagIndex,
  }
}

module neg6_unendorsed_hot_trigger {
  import ics_scale_free_org_gql_jump_base.*

  action step = any {
    baseStep,
    actBuggyAdmitUnendorsedHotTrigger,
  }
}

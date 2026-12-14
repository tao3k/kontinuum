// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Round-3 Adversarial Red-Team & Scale-Free Spec for RFC-0006:
//   - Scale-Free Zero-Loss OrgContext Virtualization (including Streaming Prose,
//     unbounded total nodes/bytes/GQL edges vs bounded active GPU working set,
//     [NEG-CAUGHT ICS-14a])
//   - F9: Dual-Channel Graph Jump (ISO GQL + ASCENT symbolic ∪ Pyramidal semantic
//     wake-up) catching implicit prose references ([NEG-CAUGHT ICS-14b]) +
//     C4-rank-certified `RESONATED_WITH` edge writeback preserving SCC=0
//   - F10: Six-guard `KvNumericalWitness` (`GQL` text match ≠ `EMUU-KV` bit identity,
//     [NEG-CAUGHT ICS-15a]) + Streaming-Prose Discourse-Subtree boundary preservation
//     ([NEG-CAUGHT ICS-15b])
//   - F11: Zero-LLM Maxwell's Demon Observer Tax guard (`extraLlmIndexCalls == 0`,
//     [NEG-CAUGHT ICS-16]).

module ics_scale_free_org_gql_jump_spec {

  val ACTIVE_NODE_CAP: int = 8

  pure def strictKvWitnessOk(
      gqlMatched: bool, sameWeights: bool, sameCut: bool,
      sameOrigin: bool, bpeSeamOk: bool, discourseOk: bool): bool =
    gqlMatched and sameWeights and sameCut and sameOrigin and bpeSeamOk and discourseOk

  pure def coRefIntact(ant: int, pro: int, cutPos: int): bool =
    cutPos <= ant or pro < cutPos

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

  // Scale-Free Lossless OrgContext Ingestion (Code / Org / Excel / Streaming Prose)
  // Zero lossy compression, zero auxiliary LLM calls, discourse-boundary checked.
  action actIngestLosslessOrgDiscourseBlock(
      nodeBytes: int, ant: int, pro: int, cutPos: int,
      l0CstCost: int, l1PiggybackCost: int, savedWork: int): bool = all {
    nodeBytes > 0,
    ant < pro,
    val boundaryOk = coRefIntact(ant, pro, cutPos)
    val maxwellOk = (l0CstCost + l1PiggybackCost) < savedWork
    val newId = totalOrgNodes
    all {
      totalOrgNodes' = if (boundaryOk and maxwellOk) totalOrgNodes + 1 else totalOrgNodes,
      totalRawBytes' = if (boundaryOk and maxwellOk) totalRawBytes + nodeBytes else totalRawBytes,
      retainedRawBytes' = if (boundaryOk and maxwellOk) retainedRawBytes + nodeBytes else retainedRawBytes,
      totalGqlEdges' = if (boundaryOk and maxwellOk) totalGqlEdges + 1 else totalGqlEdges,
      retainedGqlEdges' = if (boundaryOk and maxwellOk) retainedGqlEdges + 1 else retainedGqlEdges,
      c4Ranks' = if (boundaryOk and maxwellOk) c4Ranks.put(newId, newId) else c4Ranks,
      gqlEdges' = if (boundaryOk and maxwellOk) gqlEdges.union(Set((newId - 1, newId))) else gqlEdges,
      activeMountedNodes' = activeMountedNodes,
      implicitTargetHit' = implicitTargetHit,
      extraLlmIndexCalls' = extraLlmIndexCalls,
      maxwellViolations' = maxwellViolations,
      lossyCompressionCount' = lossyCompressionCount,
      uncertifiedKvMountCount' = uncertifiedKvMountCount,
      severedCoRefCount' = severedCoRefCount,
      cycleWritebackCount' = cycleWritebackCount,
      badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
    }
  }

  // F9: Dual-Channel Graph Jump (ISO GQL + ASCENT ∪ Pyramidal Wake-Up) + Certified Edge Writeback
  action actDualChannelJumpAndWriteback(
      gqlHit: bool, pyrWakeHit: bool, mountCount: int,
      src: int, dst: int): bool = all {
    src.in(c4Ranks.keys()),
    dst.in(c4Ranks.keys()),
    mountCount >= 1,
    mountCount <= ACTIVE_NODE_CAP,
    val joinedHit = gqlHit or pyrWakeHit
    val canWriteEdge = pyrWakeHit and (c4Ranks.get(src) < c4Ranks.get(dst)) and not(gqlEdges.contains((src, dst)))
    all {
      implicitTargetHit' = joinedHit,
      activeMountedNodes' = if (joinedHit) mountCount else activeMountedNodes,
      gqlEdges' = if (canWriteEdge) gqlEdges.union(Set((src, dst))) else gqlEdges,
      totalGqlEdges' = if (canWriteEdge) totalGqlEdges + 1 else totalGqlEdges,
      retainedGqlEdges' = if (canWriteEdge) retainedGqlEdges + 1 else retainedGqlEdges,
      totalOrgNodes' = totalOrgNodes,
      totalRawBytes' = totalRawBytes,
      retainedRawBytes' = retainedRawBytes,
      c4Ranks' = c4Ranks,
      extraLlmIndexCalls' = extraLlmIndexCalls,
      maxwellViolations' = maxwellViolations,
      lossyCompressionCount' = lossyCompressionCount,
      uncertifiedKvMountCount' = uncertifiedKvMountCount,
      severedCoRefCount' = severedCoRefCount,
      cycleWritebackCount' = cycleWritebackCount,
      badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
    }
  }

  // F10: Six-Guard GQL-to-EMUU-KV Numerical Admission Gate
  action actMountJumpedKvStrict(
      gqlMatched: bool, sameWeights: bool, sameCut: bool,
      sameOrigin: bool, bpeSeamOk: bool, discourseOk: bool,
      newActiveNodes: int): bool = all {
    newActiveNodes >= 1,
    newActiveNodes <= ACTIVE_NODE_CAP,
    val adm = strictKvWitnessOk(gqlMatched, sameWeights, sameCut, sameOrigin, bpeSeamOk, discourseOk)
    all {
      activeMountedNodes' = if (adm) newActiveNodes else activeMountedNodes,
      uncertifiedKvMountCount' = uncertifiedKvMountCount,
      totalOrgNodes' = totalOrgNodes,
      totalRawBytes' = totalRawBytes,
      retainedRawBytes' = retainedRawBytes,
      totalGqlEdges' = totalGqlEdges,
      retainedGqlEdges' = retainedGqlEdges,
      c4Ranks' = c4Ranks,
      gqlEdges' = gqlEdges,
      implicitTargetHit' = implicitTargetHit,
      extraLlmIndexCalls' = extraLlmIndexCalls,
      maxwellViolations' = maxwellViolations,
      lossyCompressionCount' = lossyCompressionCount,
      severedCoRefCount' = severedCoRefCount,
      cycleWritebackCount' = cycleWritebackCount,
      badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
    }
  }

  // Adversarial Buggy Mutants ([NEG-CAUGHT ICS-14a, 14b, 15a, 15b, 16])
  action actBuggyLossySummarize: bool = all {
    retainedRawBytes' = retainedRawBytes / 2,
    retainedGqlEdges' = if (retainedGqlEdges > 0) retainedGqlEdges - 1 else 0,
    lossyCompressionCount' = lossyCompressionCount + 1,
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes,
    totalGqlEdges' = totalGqlEdges, activeMountedNodes' = activeMountedNodes,
    c4Ranks' = c4Ranks, gqlEdges' = gqlEdges, implicitTargetHit' = implicitTargetHit,
    extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations,
    uncertifiedKvMountCount' = uncertifiedKvMountCount,
    severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
    badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  action actBuggyGqlOnlyMissProse: bool = all {
    implicitTargetHit' = false,
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes,
    retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes,
    c4Ranks' = c4Ranks, gqlEdges' = gqlEdges, extraLlmIndexCalls' = extraLlmIndexCalls,
    maxwellViolations' = maxwellViolations, lossyCompressionCount' = lossyCompressionCount,
    uncertifiedKvMountCount' = uncertifiedKvMountCount,
    severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
    badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  action actBuggyUncertifiedGqlKvMount: bool = all {
    uncertifiedKvMountCount' = uncertifiedKvMountCount + 1,
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes,
    retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes,
    c4Ranks' = c4Ranks, gqlEdges' = gqlEdges, implicitTargetHit' = implicitTargetHit,
    extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations,
    lossyCompressionCount' = lossyCompressionCount,
    severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
    badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  action actBuggySeverCoRef: bool = all {
    severedCoRefCount' = severedCoRefCount + 1,
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes,
    retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes,
    c4Ranks' = c4Ranks, gqlEdges' = gqlEdges, implicitTargetHit' = implicitTargetHit,
    extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations,
    lossyCompressionCount' = lossyCompressionCount,
    uncertifiedKvMountCount' = uncertifiedKvMountCount,
    cycleWritebackCount' = cycleWritebackCount,
    badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  action actBuggyHeavyLlmGraphRagIndex: bool = all {
    extraLlmIndexCalls' = extraLlmIndexCalls + 1,
    maxwellViolations' = maxwellViolations + 1,
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes,
    retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes,
    c4Ranks' = c4Ranks, gqlEdges' = gqlEdges, implicitTargetHit' = implicitTargetHit,
    lossyCompressionCount' = lossyCompressionCount,
    uncertifiedKvMountCount' = uncertifiedKvMountCount,
    severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
    badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
  }

  // F12: Entropy-Gated Hot-Turn R1/AST Trigger Proposal + Proposer != Endorser Gate
  action actHotModelR1TriggerPropose(
      highSurprisal: bool, repairChoices: int,
      src: int, dst: int, ascentConsistent: bool, sideChannelIsolated: bool,
      semanticBackboneCost: int, savedWork: int): bool = all {
    val srcExists = src.in(c4Ranks.keys())
    val dstExists = dst.in(c4Ranks.keys())
    val endorsed =
      highSurprisal and
      repairChoices <= 1 and
      srcExists and dstExists and
      (if (srcExists and dstExists) c4Ranks.get(src) < c4Ranks.get(dst) else false) and
      ascentConsistent and sideChannelIsolated and
      (semanticBackboneCost < savedWork) and
      not(gqlEdges.contains((src, dst)))
    all {
      gqlEdges' = if (endorsed) gqlEdges.union(Set((src, dst))) else gqlEdges,
      totalGqlEdges' = if (endorsed) totalGqlEdges + 1 else totalGqlEdges,
      retainedGqlEdges' = if (endorsed) retainedGqlEdges + 1 else retainedGqlEdges,
      badHotTriggerAdmitCount' = badHotTriggerAdmitCount,
      totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes,
      retainedRawBytes' = retainedRawBytes, activeMountedNodes' = activeMountedNodes,
      c4Ranks' = c4Ranks, implicitTargetHit' = implicitTargetHit,
      extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations,
      lossyCompressionCount' = lossyCompressionCount,
      uncertifiedKvMountCount' = uncertifiedKvMountCount,
      severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
    }
  }

  action actBuggyAdmitUnendorsedHotTrigger: bool = all {
    badHotTriggerAdmitCount' = badHotTriggerAdmitCount + 1,
    totalOrgNodes' = totalOrgNodes, totalRawBytes' = totalRawBytes,
    retainedRawBytes' = retainedRawBytes, totalGqlEdges' = totalGqlEdges,
    retainedGqlEdges' = retainedGqlEdges, activeMountedNodes' = activeMountedNodes,
    c4Ranks' = c4Ranks, gqlEdges' = gqlEdges, implicitTargetHit' = implicitTargetHit,
    extraLlmIndexCalls' = extraLlmIndexCalls, maxwellViolations' = maxwellViolations,
    lossyCompressionCount' = lossyCompressionCount,
    uncertifiedKvMountCount' = uncertifiedKvMountCount,
    severedCoRefCount' = severedCoRefCount, cycleWritebackCount' = cycleWritebackCount,
  }

  action step = any {
    actIngestLosslessOrgDiscourseBlock(2048, 10, 40, 64, 15, 25, 1000),
    actIngestLosslessOrgDiscourseBlock(2048, 10, 40, 25, 15, 25, 1000), // severed cut rejected
    actIngestLosslessOrgDiscourseBlock(2048, 10, 40, 64, 800, 500, 1000), // Maxwell violated rejected
    actDualChannelJumpAndWriteback(true, false, 4, 0, 2),
    actDualChannelJumpAndWriteback(false, true, 6, 0, 2),
    actDualChannelJumpAndWriteback(false, true, 6, 2, 0), // cycle writeback rejected
    actMountJumpedKvStrict(true, true, true, true, true, true, 5),
    actMountJumpedKvStrict(true, true, true, false, true, true, 5), // uncertified origin rejected
    actHotModelR1TriggerPropose(true, 0, 0, 2, true, true, 20, 1000),  // R1-Hard exact endorsed
    actHotModelR1TriggerPropose(true, 1, 0, 2, true, true, 20, 1000),  // Unique AST repair endorsed
    actHotModelR1TriggerPropose(true, 2, 0, 2, true, true, 20, 1000),  // Ambiguous AST rejected
    actHotModelR1TriggerPropose(true, 0, 0, 99, true, true, 20, 1000), // Hallucinated ID rejected
    actHotModelR1TriggerPropose(true, 0, 2, 0, true, true, 20, 1000),  // Cycle rejected
  }

  // Global Scale-Free Safety Invariants
  val invZeroLossOrgAndGql: bool =
    lossyCompressionCount == 0 and
    retainedRawBytes == totalRawBytes and
    retainedGqlEdges == totalGqlEdges

  val invScaleFreeBoundedGpuWorkingSet: bool =
    activeMountedNodes <= ACTIVE_NODE_CAP

  val invDualChannelZeroMissAndSccZero: bool =
    implicitTargetHit and
    cycleWritebackCount == 0 and
    gqlEdges.forall(e => c4Ranks.get(e._1) < c4Ranks.get(e._2))

  val invCertifiedKvAndDiscourseCoherence: bool =
    uncertifiedKvMountCount == 0 and severedCoRefCount == 0

  val invZeroLlmMaxwellObserver: bool =
    extraLlmIndexCalls == 0 and maxwellViolations == 0 and badHotTriggerAdmitCount == 0

  val allRound3ScaleFreeInvariants: bool =
    invZeroLossOrgAndGql and
    invScaleFreeBoundedGpuWorkingSet and
    invDualChannelZeroMissAndSccZero and
    invCertifiedKvAndDiscourseCoherence and
    invZeroLlmMaxwellObserver

  // Positive + [NEG-CAUGHT ICS-14a..16] Unit Runs
  run runPositiveScaleFreeOrgGqlJumpTest =
    init
      .then(actIngestLosslessOrgDiscourseBlock(4096, 5, 30, 64, 10, 20, 1200))
      .then(actIngestLosslessOrgDiscourseBlock(4096, 5, 30, 64, 10, 20, 1200))
      .then(actDualChannelJumpAndWriteback(false, true, 4, 0, 4))
      .then(actMountJumpedKvStrict(true, true, true, true, true, true, 4))
      .expect(allRound3ScaleFreeInvariants and totalOrgNodes == 5 and
              gqlEdges.contains((0, 4)) and activeMountedNodes == 4)

  run runNegIcs14aLossyCompressionCaughtTest =
    init
      .then(actBuggyLossySummarize)
      .expect(not(invZeroLossOrgAndGql))

  run runNegIcs14bGqlOnlyMissesImplicitProseCaughtTest =
    init
      .then(actDualChannelJumpAndWriteback(false, true, 3, 0, 2))
      .expect(allRound3ScaleFreeInvariants and gqlEdges.contains((0, 2)))
      .then(actBuggyGqlOnlyMissProse)
      .expect(not(invDualChannelZeroMissAndSccZero))

  run runNegIcs15aUncertifiedGqlKvMountCaughtTest =
    init
      .then(actMountJumpedKvStrict(true, true, true, false, true, true, 7))
      .expect(allRound3ScaleFreeInvariants and activeMountedNodes == 2)
      .then(actBuggyUncertifiedGqlKvMount)
      .expect(not(invCertifiedKvAndDiscourseCoherence))

  run runNegIcs15bMidParagraphProseCutCaughtTest =
    init
      .then(actIngestLosslessOrgDiscourseBlock(1024, 10, 40, 25, 10, 20, 1000))
      .expect(allRound3ScaleFreeInvariants and totalOrgNodes == 3)
      .then(actBuggySeverCoRef)
      .expect(not(invCertifiedKvAndDiscourseCoherence))

  run runNegIcs16HeavyLlmGraphRagMaxwellCaughtTest =
    init
      .then(actIngestLosslessOrgDiscourseBlock(1024, 10, 40, 64, 900, 400, 1000))
      .expect(allRound3ScaleFreeInvariants and totalOrgNodes == 3)
      .then(actBuggyHeavyLlmGraphRagIndex)
      .expect(not(invZeroLlmMaxwellObserver))

  run runPositiveHotModelR1UniqueAstRepairTest =
    init
      .then(actHotModelR1TriggerPropose(true, 1, 0, 2, true, true, 20, 1000))
      .expect(allRound3ScaleFreeInvariants and gqlEdges.contains((0, 2)))

  run runNegIcs17aAmbiguousAstRepairCaughtTest =
    init
      .then(actHotModelR1TriggerPropose(true, 2, 0, 2, true, true, 20, 1000))
      .expect(allRound3ScaleFreeInvariants and not(gqlEdges.contains((0, 2))))
      .then(actBuggyAdmitUnendorsedHotTrigger)
      .expect(not(invZeroLlmMaxwellObserver))

  run runNegIcs17bHallucinatedIdEndorserCaughtTest =
    init
      .then(actHotModelR1TriggerPropose(true, 0, 0, 99, true, true, 20, 1000))
      .then(actHotModelR1TriggerPropose(true, 0, 2, 0, true, true, 20, 1000))
      .then(actHotModelR1TriggerPropose(true, 0, 0, 2, false, true, 20, 1000))
      .expect(allRound3ScaleFreeInvariants and not(gqlEdges.contains((0, 2))) and not(gqlEdges.contains((0, 99))))
      .then(actBuggyAdmitUnendorsedHotTrigger)
      .expect(not(invZeroLlmMaxwellObserver))
}

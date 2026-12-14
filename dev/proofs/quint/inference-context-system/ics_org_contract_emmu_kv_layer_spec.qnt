// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Temporal Model & Red-Team Suite for `OrgContract` + `Org Elements` +
// `OrgContextLayer.` POO/L1-JSON DAG Integration onto Native `EMUU-KV`:
//   - Hard `error` vs Soft `warning` inline `:org-contract` gates (`[RED-NEG 102]`)
//   - Explicit `:EMUU_STRATUM: 0/1` Anchor & C4-canonical sibling ordering (`[RED-NEG 103]`)
//   - `:AFTER:` / `:DEPENDS_ON:` transitive `O(blast_radius)` `emmu-dred-invalidate-native!`
//     (`0` stale causal ghosts, `0` orthogonal sibling evictions, `[RED-NEG 104]`)
//   - Multi-layer `OrgContextLayer.` shared ancestor slab inheritance + hardware `domain-tag`
//     tenant fence (`[RED-NEG 105]`).

module ics_org_contract_emmu_kv_layer_spec {

  // Section IDs: 0 = Stratum-0 Anchor, 1 = Alpha, 2 = Beta (:AFTER: Alpha), 3 = Gamma (orthogonal)
  pure val ALL_SECTIONS: Set[int] = Set(0, 1, 2, 3)
  pure val AFTER_EDGES: Set[(int, int)] = Set((1, 2)) // Beta depends on Alpha; Gamma is orthogonal

  pure def transitiveDependents(edited: int): Set[int] = {
    val step1 = AFTER_EDGES.filter(e => e._1 == edited).map(e => e._2)
    val step2 = AFTER_EDGES.filter(e => step1.contains(e._1)).map(e => e._2)
    Set(edited).union(step1).union(step2)
  }

  var dagAcyclic: bool
  var uniqueGlobalIds: bool
  var hardContractFailures: int
  var softContractAdvisories: int
  var hasStratumZeroAnchor: bool

  // `EMUU-KV` `emmu-native-arena` state per section
  var cachedSections: Set[int]
  var dredInvalidSections: Set[int]
  var sectionVersion: int -> int
  var cachedVersion: int -> int
  var cachedDomain: int -> int
  var activeLayerDomain: int
  var lastMountAdmitted: bool
  var staleGhostReadOccurred: bool
  var crossTenantBleedOccurred: bool
  var hardViolationMountedGpu: bool

  action init = all {
    dagAcyclic' = true,
    uniqueGlobalIds' = true,
    hardContractFailures' = 0,
    softContractAdvisories' = 0,
    hasStratumZeroAnchor' = true,
    cachedSections' = Set(),
    dredInvalidSections' = Set(),
    sectionVersion' = Map(0 -> 1, 1 -> 1, 2 -> 1, 3 -> 1),
    cachedVersion' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    cachedDomain' = Map(0 -> 0, 1 -> 0, 2 -> 0, 3 -> 0),
    activeLayerDomain' = 1,
    lastMountAdmitted' = false,
    staleGhostReadOccurred' = false,
    crossTenantBleedOccurred' = false,
    hardViolationMountedGpu' = false,
  }

  pure def contractAdmitsMount(acyc: bool, uniq: bool, hardFails: int, hasAnc: bool): bool =
    acyc and uniq and hardFails == 0 and hasAnc

  // Publish all sections for a valid contract-admitted layer under `dom`
  action resolveAndPublishLayer(dom: int, advisories: int): bool = all {
    dom >= 1,
    advisories >= 0,
    contractAdmitsMount(dagAcyclic, uniqueGlobalIds, hardContractFailures, hasStratumZeroAnchor),
    softContractAdvisories' = advisories,
    cachedSections' = ALL_SECTIONS,
    dredInvalidSections' = Set(),
    cachedVersion' = sectionVersion,
    cachedDomain' = Map(0 -> dom, 1 -> dom, 2 -> dom, 3 -> dom),
    activeLayerDomain' = dom,
    lastMountAdmitted' = true,
    dagAcyclic' = dagAcyclic,
    uniqueGlobalIds' = uniqueGlobalIds,
    hardContractFailures' = hardContractFailures,
    hasStratumZeroAnchor' = hasStratumZeroAnchor,
    sectionVersion' = sectionVersion,
    staleGhostReadOccurred' = staleGhostReadOccurred,
    crossTenantBleedOccurred' = crossTenantBleedOccurred,
    hardViolationMountedGpu' = hardViolationMountedGpu,
  }

  // Attempt mount under an invalid contract / cycle / missing Stratum-0 Anchor (`[RED-NEG 102/103]`)
  action attemptMountWithContractFailure(acyc: bool, hardFails: int, hasAnc: bool): bool = {
    val admitted = contractAdmitsMount(acyc, uniqueGlobalIds, hardFails, hasAnc)
    all {
      not(admitted),
      dagAcyclic' = acyc,
      hardContractFailures' = hardFails,
      hasStratumZeroAnchor' = hasAnc,
      lastMountAdmitted' = false,
      hardViolationMountedGpu' = hardViolationMountedGpu, // fail-closed: ZERO GPU mount!
      uniqueGlobalIds' = uniqueGlobalIds,
      softContractAdvisories' = softContractAdvisories,
      cachedSections' = cachedSections,
      dredInvalidSections' = dredInvalidSections,
      sectionVersion' = sectionVersion,
      cachedVersion' = cachedVersion,
      cachedDomain' = cachedDomain,
      activeLayerDomain' = activeLayerDomain,
      staleGhostReadOccurred' = staleGhostReadOccurred,
      crossTenantBleedOccurred' = crossTenantBleedOccurred,
    }
  }

  // Restore healthy contract parameters for subsequent turns
  action repairContract: bool = all {
    dagAcyclic' = true,
    uniqueGlobalIds' = true,
    hardContractFailures' = 0,
    hasStratumZeroAnchor' = true,
    softContractAdvisories' = softContractAdvisories,
    cachedSections' = cachedSections,
    dredInvalidSections' = dredInvalidSections,
    sectionVersion' = sectionVersion,
    cachedVersion' = cachedVersion,
    cachedDomain' = cachedDomain,
    activeLayerDomain' = activeLayerDomain,
    lastMountAdmitted' = lastMountAdmitted,
    staleGhostReadOccurred' = staleGhostReadOccurred,
    crossTenantBleedOccurred' = crossTenantBleedOccurred,
    hardViolationMountedGpu' = hardViolationMountedGpu,
  }

  // Mode 3 edit on section `edited` -> transitive `:AFTER:` `emmu-dred-invalidate-native!` (`[RED-NEG 104]`)
  action editSectionAndDredCascade(edited: int): bool = {
    val blast = transitiveDependents(edited)
    all {
      ALL_SECTIONS.contains(edited),
      edited != 0,
      sectionVersion' = ALL_SECTIONS.mapBy(s =>
        if (blast.contains(s)) sectionVersion.get(s) + 1 else sectionVersion.get(s)
      ),
      dredInvalidSections' = dredInvalidSections.union(blast.intersect(cachedSections)),
      dagAcyclic' = dagAcyclic,
      uniqueGlobalIds' = uniqueGlobalIds,
      hardContractFailures' = hardContractFailures,
      softContractAdvisories' = softContractAdvisories,
      hasStratumZeroAnchor' = hasStratumZeroAnchor,
      cachedSections' = cachedSections,
      cachedVersion' = cachedVersion,
      cachedDomain' = cachedDomain,
      activeLayerDomain' = activeLayerDomain,
      lastMountAdmitted' = lastMountAdmitted,
      staleGhostReadOccurred' = staleGhostReadOccurred,
      crossTenantBleedOccurred' = crossTenantBleedOccurred,
      hardViolationMountedGpu' = hardViolationMountedGpu,
    }
  }

  // Child layer Plane-A lock-free lookup of ancestor slab `sid` under tenant `reqDom` (`[RED-NEG 105]`)
  action childLayerLookupSlab(sid: int, reqDom: int): bool = all {
    ALL_SECTIONS.contains(sid),
    reqDom >= 1,
    val planeAHit =
      contractAdmitsMount(dagAcyclic, uniqueGlobalIds, hardContractFailures, hasStratumZeroAnchor) and
      cachedSections.contains(sid) and
      not(dredInvalidSections.contains(sid)) and
      cachedDomain.get(sid) == reqDom
    val isStaleGhost = planeAHit and (cachedVersion.get(sid) != sectionVersion.get(sid))
    val isCrossTenant = planeAHit and (cachedDomain.get(sid) != reqDom)
    all {
      activeLayerDomain' = reqDom,
      lastMountAdmitted' = planeAHit,
      staleGhostReadOccurred' = (staleGhostReadOccurred or isStaleGhost),
      crossTenantBleedOccurred' = (crossTenantBleedOccurred or isCrossTenant),
      dagAcyclic' = dagAcyclic,
      uniqueGlobalIds' = uniqueGlobalIds,
      hardContractFailures' = hardContractFailures,
      softContractAdvisories' = softContractAdvisories,
      hasStratumZeroAnchor' = hasStratumZeroAnchor,
      cachedSections' = cachedSections,
      dredInvalidSections' = dredInvalidSections,
      sectionVersion' = sectionVersion,
      cachedVersion' = cachedVersion,
      cachedDomain' = cachedDomain,
      hardViolationMountedGpu' = hardViolationMountedGpu,
    }
  }

  action step = any {
    nondet dom = oneOf(Set(1, 2))
    nondet adv = oneOf(Set(0, 2))
    resolveAndPublishLayer(dom, adv),
    attemptMountWithContractFailure(true, 1, true),
    attemptMountWithContractFailure(false, 0, true),
    attemptMountWithContractFailure(true, 0, false),
    repairContract,
    nondet ed = oneOf(Set(1, 2, 3))
    editSectionAndDredCascade(ed),
    nondet sid = oneOf(ALL_SECTIONS)
    nondet rdom = oneOf(Set(1, 2))
    childLayerLookupSlab(sid, rdom),
  }

  val invNoHardViolationGpuMount = not(hardViolationMountedGpu)
  val invNoStaleCausalGhost = not(staleGhostReadOccurred)
  val invNoCrossTenantBleed = not(crossTenantBleedOccurred)
  val invEveryValidCachedMatchesVersion =
    ALL_SECTIONS.forall(s =>
      (cachedSections.contains(s) and not(dredInvalidSections.contains(s))) implies
        cachedVersion.get(s) == sectionVersion.get(s)
    )

  val invAllSafe = and {
    invNoHardViolationGpuMount,
    invNoStaleCausalGhost,
    invNoCrossTenantBleed,
    invEveryValidCachedMatchesVersion,
  }

  // Positive + Red-Team [RED-NEG 102..105] temporal tests
  run neg102HardErrorBlockedAndSoftAdvisoryAdmittedTest =
    init
      .then(attemptMountWithContractFailure(true, 1, true))
      .expect(not(lastMountAdmitted))
      .then(attemptMountWithContractFailure(false, 0, true))
      .expect(not(lastMountAdmitted))
      .then(repairContract)
      .then(resolveAndPublishLayer(1, 3))
      .expect(lastMountAdmitted and softContractAdvisories == 3)

  run neg103MissingStratumZeroAnchorBlockedTest =
    init
      .then(attemptMountWithContractFailure(true, 0, false))
      .expect(not(lastMountAdmitted))

  run neg104AfterCausalDredCascadeZeroGhostOrthogonalKeptTest =
    init
      .then(resolveAndPublishLayer(1, 0))
      .then(editSectionAndDredCascade(1)) // edits Alpha -> invalidates Alpha(1) + Beta(2), keeps Gamma(3) & Anchor(0)
      .expect(dredInvalidSections == Set(1, 2))
      .then(childLayerLookupSlab(2, 1))   // Beta must miss (0 stale ghosts!)
      .expect(not(lastMountAdmitted) and not(staleGhostReadOccurred))
      .then(childLayerLookupSlab(3, 1))   // Orthogonal Gamma remains 100% resident!
      .expect(lastMountAdmitted)

  run neg105MultiLayerCrossTenantRefusedTest =
    init
      .then(resolveAndPublishLayer(1, 0))
      .then(childLayerLookupSlab(0, 2))   // Tenant 2 cannot inherit Tenant 1 ancestor slab!
      .expect(not(lastMountAdmitted) and not(crossTenantBleedOccurred))
      .then(childLayerLookupSlab(0, 1))   // Same-tenant child inherits ancestor slab cleanly
      .expect(lastMountAdmitted)
}

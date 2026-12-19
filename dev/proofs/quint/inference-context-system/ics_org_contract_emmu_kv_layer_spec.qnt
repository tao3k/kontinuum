// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsOrgContractEmmuKvLayerSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_org_contract_emmu_kv_base {
  pure val ALL_SECTIONS = Set(0, 1, 2, 3)
  pure val AFTER_EDGES = Set((1, 2))

  var dagAcyclic: bool
  var uniqueGlobalIds: bool
  var hardContractFailures: int
  var softContractAdvisories: int
  var hasStratumZeroAnchor: bool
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

  pure def transitiveDependents(edited: int): Set[int] =
    { val step1 = AFTER_EDGES.filter(e => (e._1 == edited)).map(e => e._2); { val step2 = AFTER_EDGES.filter(e => step1.contains(e._1)).map(e => e._2); Set(edited).union(step1).union(step2) } }

  pure def contractAdmitsMount(acyc: bool, uniq: bool, hardFails: int, hasAnc: bool): bool =
    and {
    acyc,
    uniq,
    (hardFails == 0),
    hasAnc
  }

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

  action resolveAndPublishLayer(dom: int, advisories: int): bool = all {
    (dom >= 1),
    (advisories >= 0),
    contractAdmitsMount(dagAcyclic, uniqueGlobalIds, hardContractFailures, hasStratumZeroAnchor),
    softContractAdvisories' = advisories,
    cachedSections' = ALL_SECTIONS,
    dredInvalidSections' = Set(),
    cachedVersion' = sectionVersion,
    cachedDomain' = Map(0 -> dom, 1 -> dom, 2 -> dom, 3 -> dom),
    activeLayerDomain' = dom,
    lastMountAdmitted' = true,
    dagAcyclic' = dagAcyclic, uniqueGlobalIds' = uniqueGlobalIds, hardContractFailures' = hardContractFailures, hasStratumZeroAnchor' = hasStratumZeroAnchor, sectionVersion' = sectionVersion, staleGhostReadOccurred' = staleGhostReadOccurred,
    crossTenantBleedOccurred' = crossTenantBleedOccurred, hardViolationMountedGpu' = hardViolationMountedGpu,
  }

  action attemptMountWithContractFailure(acyc: bool, hardFails: int, hasAnc: bool): bool = {
    val admitted = contractAdmitsMount(acyc, uniqueGlobalIds, hardFails, hasAnc)
    all {
      not(admitted),
      dagAcyclic' = acyc,
      hardContractFailures' = hardFails,
      hasStratumZeroAnchor' = hasAnc,
      lastMountAdmitted' = false,
      uniqueGlobalIds' = uniqueGlobalIds, softContractAdvisories' = softContractAdvisories, cachedSections' = cachedSections, dredInvalidSections' = dredInvalidSections, sectionVersion' = sectionVersion, cachedVersion' = cachedVersion,
      cachedDomain' = cachedDomain, activeLayerDomain' = activeLayerDomain, staleGhostReadOccurred' = staleGhostReadOccurred, crossTenantBleedOccurred' = crossTenantBleedOccurred, hardViolationMountedGpu' = hardViolationMountedGpu,
    }
  }

  action repairContract: bool = all {
    dagAcyclic' = true,
    uniqueGlobalIds' = true,
    hardContractFailures' = 0,
    hasStratumZeroAnchor' = true,
    softContractAdvisories' = softContractAdvisories, cachedSections' = cachedSections, dredInvalidSections' = dredInvalidSections, sectionVersion' = sectionVersion, cachedVersion' = cachedVersion, cachedDomain' = cachedDomain,
    activeLayerDomain' = activeLayerDomain, lastMountAdmitted' = lastMountAdmitted, staleGhostReadOccurred' = staleGhostReadOccurred, crossTenantBleedOccurred' = crossTenantBleedOccurred, hardViolationMountedGpu' = hardViolationMountedGpu,
  }

  action editSectionAndDredCascade(edited: int): bool = {
    val blast = transitiveDependents(edited)
    all {
      ALL_SECTIONS.contains(edited),
      (edited != 0),
      sectionVersion' = ALL_SECTIONS.mapBy(s => (if (blast.contains(s)) (sectionVersion.get(s) + 1) else sectionVersion.get(s))),
      dredInvalidSections' = dredInvalidSections.union(blast.intersect(cachedSections)),
      dagAcyclic' = dagAcyclic, uniqueGlobalIds' = uniqueGlobalIds, hardContractFailures' = hardContractFailures, softContractAdvisories' = softContractAdvisories, hasStratumZeroAnchor' = hasStratumZeroAnchor, cachedSections' = cachedSections,
      cachedVersion' = cachedVersion, cachedDomain' = cachedDomain, activeLayerDomain' = activeLayerDomain, lastMountAdmitted' = lastMountAdmitted, staleGhostReadOccurred' = staleGhostReadOccurred, crossTenantBleedOccurred' = crossTenantBleedOccurred,
      hardViolationMountedGpu' = hardViolationMountedGpu,
    }
  }

  action childLayerLookupSlab(sid: int, reqDom: int): bool = all {
    ALL_SECTIONS.contains(sid),
    (reqDom >= 1),
    val planeAHit = and {
    contractAdmitsMount(dagAcyclic, uniqueGlobalIds, hardContractFailures, hasStratumZeroAnchor),
    cachedSections.contains(sid),
    not(dredInvalidSections.contains(sid)),
    (cachedDomain.get(sid) == reqDom)
  }
    val isStaleGhost = (planeAHit and (cachedVersion.get(sid) != sectionVersion.get(sid)))
    val isCrossTenant = (planeAHit and (cachedDomain.get(sid) != reqDom))
    all {
      activeLayerDomain' = reqDom,
      lastMountAdmitted' = planeAHit,
      staleGhostReadOccurred' = (staleGhostReadOccurred or isStaleGhost),
      crossTenantBleedOccurred' = (crossTenantBleedOccurred or isCrossTenant),
      dagAcyclic' = dagAcyclic, uniqueGlobalIds' = uniqueGlobalIds, hardContractFailures' = hardContractFailures, softContractAdvisories' = softContractAdvisories, hasStratumZeroAnchor' = hasStratumZeroAnchor, cachedSections' = cachedSections,
      dredInvalidSections' = dredInvalidSections, sectionVersion' = sectionVersion, cachedVersion' = cachedVersion, cachedDomain' = cachedDomain, hardViolationMountedGpu' = hardViolationMountedGpu,
    },
  }

  action baseStep = any {
    {
      nondet dom = oneOf(Set(1, 2))
      nondet advisories = oneOf(Set(0, 2))
      resolveAndPublishLayer(dom, advisories)
    },
    repairContract,
    {
      nondet edited = oneOf(Set(1, 2, 3))
      editSectionAndDredCascade(edited)
    },
    {
      nondet sid = oneOf(ALL_SECTIONS)
      nondet reqDom = oneOf(Set(1, 2))
      childLayerLookupSlab(sid, reqDom)
    },
    attemptMountWithContractFailure(true, 1, true),
    attemptMountWithContractFailure(false, 0, true),
    attemptMountWithContractFailure(true, 0, false),
  }

  val invNoHardViolationGpuMount = not(hardViolationMountedGpu)
  val invNoStaleCausalGhost = not(staleGhostReadOccurred)
  val invNoCrossTenantBleed = not(crossTenantBleedOccurred)
  val invEveryValidCachedMatchesVersion = ALL_SECTIONS.forall(s => ((cachedSections.contains(s) and not(dredInvalidSections.contains(s))) implies (cachedVersion.get(s) == sectionVersion.get(s))))

  val invAll = all {
    invNoHardViolationGpuMount,
    invNoStaleCausalGhost,
    invNoCrossTenantBleed,
    invEveryValidCachedMatchesVersion,
  }
}

module ics_org_contract_emmu_kv_layer_spec {
  import ics_org_contract_emmu_kv_base.*
  export ics_org_contract_emmu_kv_base.*

  action step = baseStep

  run neg102HardErrorBlockedAndSoftAdvisoryAdmittedTest =
    init
      .then(attemptMountWithContractFailure(true, 1, true))
      .expect(not(lastMountAdmitted))
      .then(attemptMountWithContractFailure(false, 0, true))
      .expect(not(lastMountAdmitted))
      .then(repairContract)
      .then(resolveAndPublishLayer(1, 3))
      .expect((lastMountAdmitted and (softContractAdvisories == 3)))

  run neg103MissingStratumZeroAnchorBlockedTest =
    init
      .then(attemptMountWithContractFailure(true, 0, false))
      .expect(not(lastMountAdmitted))

  run neg104AfterCausalDredCascadeZeroGhostOrthogonalKeptTest =
    init
      .then(resolveAndPublishLayer(1, 0))
      .then(editSectionAndDredCascade(1))
      .expect((dredInvalidSections == Set(1, 2)))
      .then(childLayerLookupSlab(2, 1))
      .expect((not(lastMountAdmitted) and not(staleGhostReadOccurred)))
      .then(childLayerLookupSlab(3, 1))
      .expect(lastMountAdmitted)

  run neg105MultiLayerCrossTenantRefusedTest =
    init
      .then(resolveAndPublishLayer(1, 0))
      .then(childLayerLookupSlab(0, 2))
      .expect((not(lastMountAdmitted) and not(crossTenantBleedOccurred)))
      .then(childLayerLookupSlab(0, 1))
      .expect(lastMountAdmitted)
}

module neg1_skip_dred_cascade {
  import ics_org_contract_emmu_kv_base.*

  action editSectionAndDredCascade__mut(edited: int): bool = {
    val blast = transitiveDependents(edited)
    all {
      ALL_SECTIONS.contains(edited),
      (edited != 0),
      sectionVersion' = ALL_SECTIONS.mapBy(s => (if (blast.contains(s)) (sectionVersion.get(s) + 1) else sectionVersion.get(s))),
      dagAcyclic' = dagAcyclic, uniqueGlobalIds' = uniqueGlobalIds, hardContractFailures' = hardContractFailures, softContractAdvisories' = softContractAdvisories, hasStratumZeroAnchor' = hasStratumZeroAnchor, cachedSections' = cachedSections,
      dredInvalidSections' = dredInvalidSections, cachedVersion' = cachedVersion, cachedDomain' = cachedDomain, activeLayerDomain' = activeLayerDomain, lastMountAdmitted' = lastMountAdmitted, staleGhostReadOccurred' = staleGhostReadOccurred,
      crossTenantBleedOccurred' = crossTenantBleedOccurred, hardViolationMountedGpu' = hardViolationMountedGpu,
    }
  }

  action step = any {
    {
      nondet dom = oneOf(Set(1, 2))
      nondet advisories = oneOf(Set(0, 2))
      resolveAndPublishLayer(dom, advisories)
    },
    repairContract,
    {
      nondet edited = oneOf(Set(1, 2, 3))
      editSectionAndDredCascade__mut(edited)
    },
    {
      nondet sid = oneOf(ALL_SECTIONS)
      nondet reqDom = oneOf(Set(1, 2))
      childLayerLookupSlab(sid, reqDom)
    },
    attemptMountWithContractFailure(true, 1, true),
    attemptMountWithContractFailure(false, 0, true),
    attemptMountWithContractFailure(true, 0, false),
  }
}

module neg2_bypass_tenant_domain_fence {
  import ics_org_contract_emmu_kv_base.*

  action buggyCrossTenantInherit(sid: int, reqDom: int): bool = all {
    cachedSections.contains(sid),
    (cachedDomain.get(sid) != reqDom),
    lastMountAdmitted' = true,
    crossTenantBleedOccurred' = true,
    dagAcyclic' = dagAcyclic, uniqueGlobalIds' = uniqueGlobalIds, hardContractFailures' = hardContractFailures, softContractAdvisories' = softContractAdvisories, hasStratumZeroAnchor' = hasStratumZeroAnchor, cachedSections' = cachedSections,
    dredInvalidSections' = dredInvalidSections, sectionVersion' = sectionVersion, cachedVersion' = cachedVersion, cachedDomain' = cachedDomain, activeLayerDomain' = activeLayerDomain, staleGhostReadOccurred' = staleGhostReadOccurred,
    hardViolationMountedGpu' = hardViolationMountedGpu,
  }

  action step = any {
    baseStep,
    {
      nondet sid = oneOf(ALL_SECTIONS)
      nondet reqDom = oneOf(Set(1, 2))
      buggyCrossTenantInherit(sid, reqDom)
    },
  }
}

module neg3_hard_violation_mounts_gpu {
  import ics_org_contract_emmu_kv_base.*

  action buggyAdmitHardErrorOnGpu: bool = all {
    (hardContractFailures > 0),
    lastMountAdmitted' = true,
    hardViolationMountedGpu' = true,
    dagAcyclic' = dagAcyclic, uniqueGlobalIds' = uniqueGlobalIds, hardContractFailures' = hardContractFailures, softContractAdvisories' = softContractAdvisories, hasStratumZeroAnchor' = hasStratumZeroAnchor, cachedSections' = cachedSections,
    dredInvalidSections' = dredInvalidSections, sectionVersion' = sectionVersion, cachedVersion' = cachedVersion, cachedDomain' = cachedDomain, activeLayerDomain' = activeLayerDomain, staleGhostReadOccurred' = staleGhostReadOccurred,
    crossTenantBleedOccurred' = crossTenantBleedOccurred,
  }

  action step = any {
    baseStep,
    buggyAdmitHardErrorOnGpu,
  }
}

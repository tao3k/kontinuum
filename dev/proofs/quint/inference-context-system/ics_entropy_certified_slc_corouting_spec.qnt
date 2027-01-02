// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEntropyCertifiedSlcCoRoutingSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_entropy_certified_slc_corouting_base {
  pure val NUM_MASK_PLANES = 3
  pure val MIN_CALM_DWELL_WAVES = 2
  pure val MIN_THERMO_MID_BLKS = 16

  var callerFloorRank: int
  var govRank: int
  var effectiveRank: int
  var calmDwell: int
  var plane0Epoch: int
  var slcBank0Pop: int
  var slcBank1Pop: int
  var waveParity: int
  var gpuBufsAllocated: int
  var closed: bool
  var lastRawUnique: int
  var lastKeptUnique: int
  var lastOrgKept: int
  var lastSlcKept: int
  var floorViolations: int
  var plane0WriteViolations: int
  var thrashViolations: int
  var tenantBleedViolations: int

  action init = all {
    callerFloorRank' = 0,
    govRank' = 2,
    effectiveRank' = 2,
    calmDwell' = 0,
    plane0Epoch' = 1,
    slcBank0Pop' = 0,
    slcBank1Pop' = 0,
    waveParity' = 0,
    gpuBufsAllocated' = 2,
    closed' = false,
    lastRawUnique' = 0,
    lastKeptUnique' = 0,
    lastOrgKept' = 0,
    lastSlcKept' = 0,
    floorViolations' = 0,
    plane0WriteViolations' = 0,
    thrashViolations' = 0,
    tenantBleedViolations' = 0,
  }

  action actSetFloor(floorRank: int): bool = all {
    not(closed),
    callerFloorRank' = floorRank,
    effectiveRank' = (if ((floorRank >= govRank)) floorRank else govRank),
    govRank' = govRank, calmDwell' = calmDwell, plane0Epoch' = plane0Epoch, slcBank0Pop' = slcBank0Pop, slcBank1Pop' = slcBank1Pop, waveParity' = waveParity,
    gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept,
    floorViolations' = floorViolations, plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action actObserveSpike: bool = all {
    not(closed),
    govRank' = 2,
    effectiveRank' = (if ((callerFloorRank >= 2)) callerFloorRank else 2),
    calmDwell' = 0,
    callerFloorRank' = callerFloorRank, plane0Epoch' = plane0Epoch, slcBank0Pop' = slcBank0Pop, slcBank1Pop' = slcBank1Pop, waveParity' = waveParity, gpuBufsAllocated' = gpuBufsAllocated,
    closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept, floorViolations' = floorViolations,
    plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action actObserveProse: bool = all {
    not(closed),
    govRank' = (if ((govRank == 0)) 1 else govRank),
    effectiveRank' = (if ((callerFloorRank >= (if ((govRank == 0)) 1 else govRank))) callerFloorRank else (if ((govRank == 0)) 1 else govRank)),
    calmDwell' = 0,
    callerFloorRank' = callerFloorRank, plane0Epoch' = plane0Epoch, slcBank0Pop' = slcBank0Pop, slcBank1Pop' = slcBank1Pop, waveParity' = waveParity, gpuBufsAllocated' = gpuBufsAllocated,
    closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept, floorViolations' = floorViolations,
    plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action actObserveCalm: bool = all {
    not(closed),
    govRank' = (if (((govRank > 0) and (calmDwell >= 2))) (govRank - 1) else govRank),
    effectiveRank' = (if ((callerFloorRank >= (if (((govRank > 0) and (calmDwell >= 2))) (govRank - 1) else govRank))) callerFloorRank else (if (((govRank > 0) and (calmDwell >= 2))) (govRank - 1) else govRank)),
    calmDwell' = (if (((govRank > 0) and (calmDwell >= 2))) 0 else (calmDwell + 1)),
    callerFloorRank' = callerFloorRank, plane0Epoch' = plane0Epoch, slcBank0Pop' = slcBank0Pop, slcBank1Pop' = slcBank1Pop, waveParity' = waveParity, gpuBufsAllocated' = gpuBufsAllocated,
    closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept, floorViolations' = floorViolations,
    plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action actUploadOrgPlane0: bool = all {
    not(closed),
    plane0Epoch' = (plane0Epoch + 1),
    callerFloorRank' = callerFloorRank, govRank' = govRank, effectiveRank' = effectiveRank, calmDwell' = calmDwell, slcBank0Pop' = slcBank0Pop, slcBank1Pop' = slcBank1Pop,
    waveParity' = waveParity, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastOrgKept' = lastOrgKept,
    lastSlcKept' = lastSlcKept, floorViolations' = floorViolations, plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action actExecWaveCold: bool = all {
    not(closed),
    slcBank0Pop' = (if ((waveParity == 0)) 12 else slcBank0Pop),
    slcBank1Pop' = (if ((waveParity == 1)) 12 else slcBank1Pop),
    waveParity' = (1 - waveParity),
    lastRawUnique' = 40,
    lastKeptUnique' = (if ((effectiveRank >= 2)) 40 else (if ((effectiveRank == 1)) 14 else 11)),
    lastOrgKept' = 0,
    lastSlcKept' = 0,
    callerFloorRank' = callerFloorRank, govRank' = govRank, effectiveRank' = effectiveRank, calmDwell' = calmDwell, plane0Epoch' = plane0Epoch, gpuBufsAllocated' = gpuBufsAllocated,
    closed' = closed, floorViolations' = floorViolations, plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action actExecWaveWarm: bool = all {
    not(closed),
    slcBank0Pop' = (if ((waveParity == 0)) 14 else slcBank0Pop),
    slcBank1Pop' = (if ((waveParity == 1)) 14 else slcBank1Pop),
    waveParity' = (1 - waveParity),
    lastRawUnique' = 40,
    lastKeptUnique' = (if ((effectiveRank >= 2)) 40 else (if ((effectiveRank == 1)) 14 else 11)),
    lastOrgKept' = 5,
    lastSlcKept' = 6,
    callerFloorRank' = callerFloorRank, govRank' = govRank, effectiveRank' = effectiveRank, calmDwell' = calmDwell, plane0Epoch' = plane0Epoch, gpuBufsAllocated' = gpuBufsAllocated,
    closed' = closed, floorViolations' = floorViolations, plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action actResetTenantRing: bool = all {
    not(closed),
    slcBank0Pop' = 0,
    slcBank1Pop' = 0,
    waveParity' = 0,
    callerFloorRank' = callerFloorRank, govRank' = govRank, effectiveRank' = effectiveRank, calmDwell' = calmDwell, plane0Epoch' = plane0Epoch, gpuBufsAllocated' = gpuBufsAllocated,
    closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept, floorViolations' = floorViolations,
    plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action actCloseAll: bool = all {
    not(closed),
    closed' = true,
    slcBank0Pop' = 0,
    slcBank1Pop' = 0,
    gpuBufsAllocated' = 0,
    callerFloorRank' = callerFloorRank, govRank' = govRank, effectiveRank' = effectiveRank, calmDwell' = calmDwell, plane0Epoch' = plane0Epoch, waveParity' = waveParity,
    lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept, floorViolations' = floorViolations, plane0WriteViolations' = plane0WriteViolations,
    thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action baseStep = any {
    {
      nondet floorRank = oneOf(Set(0, 1, 2))
      actSetFloor(floorRank)
    },
    actObserveSpike,
    actObserveProse,
    actObserveCalm,
    actUploadOrgPlane0,
    actExecWaveCold,
    actExecWaveWarm,
    actResetTenantRing,
    actCloseAll,
  }

  val invZeroSafetyViolations = and {
    (floorViolations == 0),
    (plane0WriteViolations == 0),
    (thrashViolations == 0),
    (tenantBleedViolations == 0)
  }
  val invCallerFloorMonotonic = (effectiveRank >= callerFloorRank)
  val invAdditiveTelemetryConservation = and {
    (lastKeptUnique <= lastRawUnique),
    ((lastOrgKept + lastSlcKept) <= lastKeptUnique)
  }
  val invClosedFreesAllGpuBufs = (closed implies (gpuBufsAllocated == 0))

  val invAll = all {
    invZeroSafetyViolations,
    invCallerFloorMonotonic,
    invAdditiveTelemetryConservation,
    invClosedFreesAllGpuBufs,
  }
}

module ics_entropy_certified_slc_corouting_spec {
  import ics_entropy_certified_slc_corouting_base.*
  export ics_entropy_certified_slc_corouting_base.*

  action step = baseStep

  run entropyCertifiedSlcLifecycleTest =
    init
      .then(actObserveCalm)
      .expect(and {
    (govRank == 2),
    (calmDwell == 1),
    invAll
  })
      .then(actObserveCalm)
      .expect(and {
    (govRank == 2),
    (calmDwell == 2),
    invAll
  })
      .then(actObserveCalm)
      .expect(and {
    (govRank == 1),
    (calmDwell == 0),
    invAll
  })
      .then(actExecWaveCold)
      .expect(and {
    (lastKeptUnique == 14),
    (slcBank0Pop == 12),
    invAll
  })
      .then(actExecWaveWarm)
      .expect(and {
    (lastSlcKept == 6),
    (slcBank1Pop == 14),
    invAll
  })
      .then(actSetFloor(2))
      .expect(and {
    (effectiveRank == 2),
    invAll
  })
      .then(actObserveSpike)
      .expect(and {
    (govRank == 2),
    (calmDwell == 0),
    invAll
  })
      .then(actResetTenantRing)
      .expect(and {
    (slcBank0Pop == 0),
    (slcBank1Pop == 0),
    invAll
  })
      .then(actCloseAll)
      .expect(and {
    closed,
    (gpuBufsAllocated == 0),
    invAll
  })
}

module neg1_weaken_caller_zero_ulp_floor {
  import ics_entropy_certified_slc_corouting_base.*

  action buggyWeakenCallerFloor: bool = all {
    not(closed),
    callerFloorRank' = 2,
    effectiveRank' = 0,
    floorViolations' = (floorViolations + 1),
    govRank' = govRank, calmDwell' = calmDwell, plane0Epoch' = plane0Epoch, slcBank0Pop' = slcBank0Pop, slcBank1Pop' = slcBank1Pop, waveParity' = waveParity,
    gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept,
    plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action step = any {
    baseStep,
    buggyWeakenCallerFloor,
  }
}

module neg2_corrupt_plane0_org_hologram {
  import ics_entropy_certified_slc_corouting_base.*

  action buggyOverwritePlane0Org: bool = all {
    not(closed),
    plane0WriteViolations' = (plane0WriteViolations + 1),
    callerFloorRank' = callerFloorRank, govRank' = govRank, effectiveRank' = effectiveRank, calmDwell' = calmDwell, plane0Epoch' = plane0Epoch, slcBank0Pop' = slcBank0Pop,
    slcBank1Pop' = slcBank1Pop, waveParity' = waveParity, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique,
    lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept, floorViolations' = floorViolations, thrashViolations' = thrashViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action step = any {
    baseStep,
    buggyOverwritePlane0Org,
  }
}

module neg3_skip_dwell_hysteresis_thrash {
  import ics_entropy_certified_slc_corouting_base.*

  action buggyRelaxWithoutDwell: bool = all {
    not(closed),
    (calmDwell < 2),
    thrashViolations' = (thrashViolations + 1),
    callerFloorRank' = callerFloorRank, govRank' = govRank, effectiveRank' = effectiveRank, calmDwell' = calmDwell, plane0Epoch' = plane0Epoch, slcBank0Pop' = slcBank0Pop,
    slcBank1Pop' = slcBank1Pop, waveParity' = waveParity, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique,
    lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept, floorViolations' = floorViolations, plane0WriteViolations' = plane0WriteViolations, tenantBleedViolations' = tenantBleedViolations,
  }

  action step = any {
    baseStep,
    buggyRelaxWithoutDwell,
  }
}

module neg4_leak_slc_ring_across_tenant_reset {
  import ics_entropy_certified_slc_corouting_base.*

  action buggyTenantResetLeaksSlc: bool = all {
    not(closed),
    tenantBleedViolations' = (tenantBleedViolations + 1),
    callerFloorRank' = callerFloorRank, govRank' = govRank, effectiveRank' = effectiveRank, calmDwell' = calmDwell, plane0Epoch' = plane0Epoch, slcBank0Pop' = slcBank0Pop,
    slcBank1Pop' = slcBank1Pop, waveParity' = waveParity, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique,
    lastOrgKept' = lastOrgKept, lastSlcKept' = lastSlcKept, floorViolations' = floorViolations, plane0WriteViolations' = plane0WriteViolations, thrashViolations' = thrashViolations,
  }

  action step = any {
    baseStep,
    buggyTenantResetLeaksSlc,
  }
}

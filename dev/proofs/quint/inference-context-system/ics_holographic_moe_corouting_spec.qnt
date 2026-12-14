// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsHolographicMoeCoRoutingSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_holographic_moe_corouting_base {
  pure val MAX_MOE_LAYERS = 32
  pure val MAX_BATCH = 16
  pure val MASK_WORDS_PER_LAYER = 8

  var certTier: int
  var nMoeLayers: int
  var gpuBufsAllocated: int
  var closed: bool
  var holoMaskEpoch: int
  var lastLayerIdx: int
  var lastRawUnique: int
  var lastKeptUnique: int
  var lastHoloKept: int
  var lastMassRescues: int
  var spineDropViolations: int
  var prefillCorruptViolations: int
  var zeroUlpDropViolations: int
  var layerAliasViolations: int
  var massFloorViolations: int

  action init = all {
    certTier' = 0,
    nMoeLayers' = 30,
    gpuBufsAllocated' = 2,
    closed' = false,
    holoMaskEpoch' = 0,
    lastLayerIdx' = 0,
    lastRawUnique' = 0,
    lastKeptUnique' = 0,
    lastHoloKept' = 0,
    lastMassRescues' = 0,
    spineDropViolations' = 0,
    prefillCorruptViolations' = 0,
    zeroUlpDropViolations' = 0,
    layerAliasViolations' = 0,
    massFloorViolations' = 0,
  }

  action actSwitchCert(nextCert: int): bool = all {
    not(closed),
    certTier' = nextCert,
    nMoeLayers' = nMoeLayers, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, holoMaskEpoch' = holoMaskEpoch, lastLayerIdx' = lastLayerIdx, lastRawUnique' = lastRawUnique,
    lastKeptUnique' = lastKeptUnique, lastHoloKept' = lastHoloKept, lastMassRescues' = lastMassRescues, spineDropViolations' = spineDropViolations, prefillCorruptViolations' = prefillCorruptViolations, zeroUlpDropViolations' = zeroUlpDropViolations,
    layerAliasViolations' = layerAliasViolations, massFloorViolations' = massFloorViolations,
  }

  action actWakeOrgRegion: bool = all {
    not(closed),
    (nMoeLayers > 0),
    holoMaskEpoch' = (holoMaskEpoch + 1),
    certTier' = certTier, nMoeLayers' = nMoeLayers, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, lastLayerIdx' = lastLayerIdx, lastRawUnique' = lastRawUnique,
    lastKeptUnique' = lastKeptUnique, lastHoloKept' = lastHoloKept, lastMassRescues' = lastMassRescues, spineDropViolations' = spineDropViolations, prefillCorruptViolations' = prefillCorruptViolations, zeroUlpDropViolations' = zeroUlpDropViolations,
    layerAliasViolations' = layerAliasViolations, massFloorViolations' = massFloorViolations,
  }

  action actExecPrefillLinearWave: bool = all {
    not(closed),
    lastRawUnique' = 44,
    lastKeptUnique' = 44,
    lastHoloKept' = 12,
    lastMassRescues' = 0,
    certTier' = certTier, nMoeLayers' = nMoeLayers, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, holoMaskEpoch' = holoMaskEpoch, lastLayerIdx' = lastLayerIdx,
    spineDropViolations' = spineDropViolations, prefillCorruptViolations' = prefillCorruptViolations, zeroUlpDropViolations' = zeroUlpDropViolations, layerAliasViolations' = layerAliasViolations, massFloorViolations' = massFloorViolations,
  }

  action actExecMConeWave: bool = all {
    not(closed),
    (nMoeLayers > 0),
    lastLayerIdx' = (if ((lastLayerIdx < 29)) (lastLayerIdx + 1) else 0),
    lastRawUnique' = 40,
    lastKeptUnique' = (if ((certTier == 0)) 40 else (if ((certTier == 1)) 23 else 15)),
    lastHoloKept' = (if ((holoMaskEpoch > 0)) (if ((certTier == 0)) 12 else 10) else 0),
    lastMassRescues' = (if ((certTier == 0)) 0 else 1),
    certTier' = certTier, nMoeLayers' = nMoeLayers, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, holoMaskEpoch' = holoMaskEpoch, spineDropViolations' = spineDropViolations,
    prefillCorruptViolations' = prefillCorruptViolations, zeroUlpDropViolations' = zeroUlpDropViolations, layerAliasViolations' = layerAliasViolations, massFloorViolations' = massFloorViolations,
  }

  action actCloseCoRouter: bool = all {
    not(closed),
    closed' = true,
    gpuBufsAllocated' = 0,
    certTier' = certTier, nMoeLayers' = nMoeLayers, holoMaskEpoch' = holoMaskEpoch, lastLayerIdx' = lastLayerIdx, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique,
    lastHoloKept' = lastHoloKept, lastMassRescues' = lastMassRescues, spineDropViolations' = spineDropViolations, prefillCorruptViolations' = prefillCorruptViolations, zeroUlpDropViolations' = zeroUlpDropViolations, layerAliasViolations' = layerAliasViolations,
    massFloorViolations' = massFloorViolations,
  }

  action baseStep = any {
    {
      nondet nextCert = oneOf(Set(0, 1, 2))
      actSwitchCert(nextCert)
    },
    actWakeOrgRegion,
    actExecPrefillLinearWave,
    actExecMConeWave,
    actCloseCoRouter,
  }

  val invZeroSafetyViolations = and {
    (spineDropViolations == 0),
    (prefillCorruptViolations == 0),
    (zeroUlpDropViolations == 0),
    (layerAliasViolations == 0),
    (massFloorViolations == 0)
  }
  val invStrictBpatDominance = and {
    (lastKeptUnique <= lastRawUnique),
    (lastHoloKept <= lastKeptUnique)
  }
  val invClosedFreesAllGpuBufs = (closed implies (gpuBufsAllocated == 0))

  val invAll = all {
    invZeroSafetyViolations,
    invStrictBpatDominance,
    invClosedFreesAllGpuBufs,
  }
}

module ics_holographic_moe_corouting_spec {
  import ics_holographic_moe_corouting_base.*
  export ics_holographic_moe_corouting_base.*

  action step = baseStep

  run holoMoeCoRoutingLifecycleTest =
    init
      .then(actWakeOrgRegion)
      .then(actExecPrefillLinearWave)
      .expect(and {
    (lastRawUnique == 44),
    (lastKeptUnique == 44),
    (prefillCorruptViolations == 0),
    invAll
  })
      .then(actExecMConeWave)
      .expect(and {
    (certTier == 0),
    (lastKeptUnique == 40),
    invAll
  })
      .then(actSwitchCert(1))
      .then(actExecMConeWave)
      .expect(and {
    (lastKeptUnique == 23),
    (lastHoloKept == 10),
    invAll
  })
      .then(actSwitchCert(2))
      .then(actExecMConeWave)
      .expect(and {
    (lastKeptUnique == 15),
    (lastHoloKept == 10),
    invAll
  })
      .then(actCloseCoRouter)
      .expect(and {
    closed,
    (gpuBufsAllocated == 0),
    invAll
  })
}

module neg1_drop_spine_lock {
  import ics_holographic_moe_corouting_base.*

  action buggyDropSpineExpert: bool = all {
    not(closed),
    (certTier > 0),
    spineDropViolations' = (spineDropViolations + 1),
    certTier' = certTier, nMoeLayers' = nMoeLayers, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, holoMaskEpoch' = holoMaskEpoch, lastLayerIdx' = lastLayerIdx,
    lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastHoloKept' = lastHoloKept, lastMassRescues' = lastMassRescues, prefillCorruptViolations' = prefillCorruptViolations, zeroUlpDropViolations' = zeroUlpDropViolations,
    layerAliasViolations' = layerAliasViolations, massFloorViolations' = massFloorViolations,
  }

  action step = any {
    baseStep,
    buggyDropSpineExpert,
  }
}

module neg2_corrupt_linear_prefill {
  import ics_holographic_moe_corouting_base.*

  action buggyPruneLinearPrefill: bool = all {
    not(closed),
    prefillCorruptViolations' = (prefillCorruptViolations + 1),
    certTier' = certTier, nMoeLayers' = nMoeLayers, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, holoMaskEpoch' = holoMaskEpoch, lastLayerIdx' = lastLayerIdx,
    lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastHoloKept' = lastHoloKept, lastMassRescues' = lastMassRescues, spineDropViolations' = spineDropViolations, zeroUlpDropViolations' = zeroUlpDropViolations,
    layerAliasViolations' = layerAliasViolations, massFloorViolations' = massFloorViolations,
  }

  action step = any {
    baseStep,
    buggyPruneLinearPrefill,
  }
}

module neg3_lossy_under_zero_ulp {
  import ics_holographic_moe_corouting_base.*

  action buggyDropUnderZeroUlp: bool = all {
    not(closed),
    (certTier == 0),
    zeroUlpDropViolations' = (zeroUlpDropViolations + 1),
    certTier' = certTier, nMoeLayers' = nMoeLayers, gpuBufsAllocated' = gpuBufsAllocated, closed' = closed, holoMaskEpoch' = holoMaskEpoch, lastLayerIdx' = lastLayerIdx,
    lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique, lastHoloKept' = lastHoloKept, lastMassRescues' = lastMassRescues, spineDropViolations' = spineDropViolations, prefillCorruptViolations' = prefillCorruptViolations,
    layerAliasViolations' = layerAliasViolations, massFloorViolations' = massFloorViolations,
  }

  action step = any {
    baseStep,
    buggyDropUnderZeroUlp,
  }
}

module neg4_leak_mask_buf_on_close {
  import ics_holographic_moe_corouting_base.*

  action buggyCloseLeakingMaskBuf: bool = all {
    not(closed),
    closed' = true,
    gpuBufsAllocated' = 1,
    certTier' = certTier, nMoeLayers' = nMoeLayers, holoMaskEpoch' = holoMaskEpoch, lastLayerIdx' = lastLayerIdx, lastRawUnique' = lastRawUnique, lastKeptUnique' = lastKeptUnique,
    lastHoloKept' = lastHoloKept, lastMassRescues' = lastMassRescues, spineDropViolations' = spineDropViolations, prefillCorruptViolations' = prefillCorruptViolations, zeroUlpDropViolations' = zeroUlpDropViolations, layerAliasViolations' = layerAliasViolations,
    massFloorViolations' = massFloorViolations,
  }

  action step = any {
    baseStep,
    buggyCloseLeakingMaskBuf,
  }
}

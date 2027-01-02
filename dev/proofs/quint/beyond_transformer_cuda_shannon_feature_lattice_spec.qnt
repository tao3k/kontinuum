// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/BeyondTransformerCudaShannonFeatureLatticeSpec.lean`.
// POO-unified `(inference-engine +cuda-shannon)` Feature Lattice (`prefix-in`) +
// Compound Multi-Turn Prefix-Reuse x Hybrid Tree E2E Serving + 6 red-team mutants.

module beyond_transformer_cuda_shannon_feature_lattice_positive {
  var coldM1E2eMs: int
  var warmSingleChainE2eMs: int
  var warmTreeE2eMs: int
  var warmTreeDecodeEffGbs: int
  var physicalDramGbs: int
  var replayDispatches: int
  var dredEpoch: int
  var retractedLeakageCount: int
  var zeroUlpParity: bool
  var completedCompoundTurns: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var interfaceReexportCount: int
  var duplicateKvAttnWrappers: int
  var overVramM16EffMbs: int
  var physicalPcieMbs: int
  var recertClosedMask: int
  var featureRefinedTurns: int

  action init = all {
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = 1,
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = 0,
  }

  action stepCompoundMultiturnTreeServe(advanceDredEpoch: bool): bool = all {
    (completedCompoundTurns < 128),
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = (if (advanceDredEpoch) (dredEpoch + 1) else dredEpoch),
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = (completedCompoundTurns + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, interfaceReexportCount' = interfaceReexportCount, duplicateKvAttnWrappers' = duplicateKvAttnWrappers, overVramM16EffMbs' = overVramM16EffMbs, physicalPcieMbs' = physicalPcieMbs,
    recertClosedMask' = recertClosedMask, featureRefinedTurns' = featureRefinedTurns,
  }

  action stepCudaShannonFeatureDispatch(recertifyPolicy: bool): bool = all {
    (featureRefinedTurns < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = (featureRefinedTurns + 1),
    coldM1E2eMs' = coldM1E2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs, warmTreeE2eMs' = warmTreeE2eMs, warmTreeDecodeEffGbs' = warmTreeDecodeEffGbs, physicalDramGbs' = physicalDramGbs, replayDispatches' = replayDispatches,
    dredEpoch' = dredEpoch, retractedLeakageCount' = retractedLeakageCount, zeroUlpParity' = zeroUlpParity, completedCompoundTurns' = completedCompoundTurns,
  }

  action step = any {
    {
      nondet advanceDredEpoch = oneOf(Set(false, true))
      stepCompoundMultiturnTreeServe(advanceDredEpoch)
    },
    {
      nondet recertifyPolicy = oneOf(Set(false, true))
      stepCudaShannonFeatureDispatch(recertifyPolicy)
    },
  }

  val invCompoundMultiturnTreeServingSafety = and {
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    ((3 * warmTreeE2eMs) < coldM1E2eMs),
    (warmTreeDecodeEffGbs > physicalDramGbs),
    (replayDispatches == 0),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  }
  val invCudaShannonFeatureLatticeSafety = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (overVramM16EffMbs > (14 * physicalPcieMbs)),
    (recertClosedMask == 31)
  }

  val invAll = all {
    invCompoundMultiturnTreeServingSafety,
    invCudaShannonFeatureLatticeSafety,
  }

  run positiveCudaShannonFeatureAndCompoundMultiturnTest =
    init
      .then(stepCudaShannonFeatureDispatch(false))
      .then(stepCudaShannonFeatureDispatch(true))
      .then(stepCompoundMultiturnTreeServe(false))
      .then(stepCompoundMultiturnTreeServe(true))
      .expect(and {
    invAll,
    (featureRefinedTurns == 2),
    (completedCompoundTurns == 2),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (csrcCudaEdits == 0),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_feature_interface_reexports_import_star {
  var coldM1E2eMs: int
  var warmSingleChainE2eMs: int
  var warmTreeE2eMs: int
  var warmTreeDecodeEffGbs: int
  var physicalDramGbs: int
  var replayDispatches: int
  var dredEpoch: int
  var retractedLeakageCount: int
  var zeroUlpParity: bool
  var completedCompoundTurns: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var interfaceReexportCount: int
  var duplicateKvAttnWrappers: int
  var overVramM16EffMbs: int
  var physicalPcieMbs: int
  var recertClosedMask: int
  var featureRefinedTurns: int

  action init = all {
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = 1,
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = 0,
  }

  action stepCompoundMultiturnTreeServe(advanceDredEpoch: bool): bool = all {
    (completedCompoundTurns < 128),
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = (if (advanceDredEpoch) (dredEpoch + 1) else dredEpoch),
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = (completedCompoundTurns + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, interfaceReexportCount' = interfaceReexportCount, duplicateKvAttnWrappers' = duplicateKvAttnWrappers, overVramM16EffMbs' = overVramM16EffMbs, physicalPcieMbs' = physicalPcieMbs,
    recertClosedMask' = recertClosedMask, featureRefinedTurns' = featureRefinedTurns,
  }

  action stepCudaShannonFeatureDispatch(recertifyPolicy: bool): bool = all {
    (featureRefinedTurns < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 4,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = (featureRefinedTurns + 1),
    coldM1E2eMs' = coldM1E2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs, warmTreeE2eMs' = warmTreeE2eMs, warmTreeDecodeEffGbs' = warmTreeDecodeEffGbs, physicalDramGbs' = physicalDramGbs, replayDispatches' = replayDispatches,
    dredEpoch' = dredEpoch, retractedLeakageCount' = retractedLeakageCount, zeroUlpParity' = zeroUlpParity, completedCompoundTurns' = completedCompoundTurns,
  }

  action step = any {
    {
      nondet advanceDredEpoch = oneOf(Set(false, true))
      stepCompoundMultiturnTreeServe(advanceDredEpoch)
    },
    {
      nondet recertifyPolicy = oneOf(Set(false, true))
      stepCudaShannonFeatureDispatch(recertifyPolicy)
    },
  }

  val invCompoundMultiturnTreeServingSafety = and {
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    ((3 * warmTreeE2eMs) < coldM1E2eMs),
    (warmTreeDecodeEffGbs > physicalDramGbs),
    (replayDispatches == 0),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  }
  val invCudaShannonFeatureLatticeSafety = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (overVramM16EffMbs > (14 * physicalPcieMbs)),
    (recertClosedMask == 31)
  }

  val invAll = all {
    invCompoundMultiturnTreeServingSafety,
    invCudaShannonFeatureLatticeSafety,
  }

  run positiveCudaShannonFeatureAndCompoundMultiturnTest =
    init
      .then(stepCudaShannonFeatureDispatch(false))
      .then(stepCudaShannonFeatureDispatch(true))
      .then(stepCompoundMultiturnTreeServe(false))
      .then(stepCompoundMultiturnTreeServe(true))
      .expect(and {
    invAll,
    (featureRefinedTurns == 2),
    (completedCompoundTurns == 2),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (csrcCudaEdits == 0),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_feature_duplicates_kv_attention_wrapper {
  var coldM1E2eMs: int
  var warmSingleChainE2eMs: int
  var warmTreeE2eMs: int
  var warmTreeDecodeEffGbs: int
  var physicalDramGbs: int
  var replayDispatches: int
  var dredEpoch: int
  var retractedLeakageCount: int
  var zeroUlpParity: bool
  var completedCompoundTurns: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var interfaceReexportCount: int
  var duplicateKvAttnWrappers: int
  var overVramM16EffMbs: int
  var physicalPcieMbs: int
  var recertClosedMask: int
  var featureRefinedTurns: int

  action init = all {
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = 1,
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = 0,
  }

  action stepCompoundMultiturnTreeServe(advanceDredEpoch: bool): bool = all {
    (completedCompoundTurns < 128),
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = (if (advanceDredEpoch) (dredEpoch + 1) else dredEpoch),
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = (completedCompoundTurns + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, interfaceReexportCount' = interfaceReexportCount, duplicateKvAttnWrappers' = duplicateKvAttnWrappers, overVramM16EffMbs' = overVramM16EffMbs, physicalPcieMbs' = physicalPcieMbs,
    recertClosedMask' = recertClosedMask, featureRefinedTurns' = featureRefinedTurns,
  }

  action stepCudaShannonFeatureDispatch(recertifyPolicy: bool): bool = all {
    (featureRefinedTurns < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 2,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = (featureRefinedTurns + 1),
    coldM1E2eMs' = coldM1E2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs, warmTreeE2eMs' = warmTreeE2eMs, warmTreeDecodeEffGbs' = warmTreeDecodeEffGbs, physicalDramGbs' = physicalDramGbs, replayDispatches' = replayDispatches,
    dredEpoch' = dredEpoch, retractedLeakageCount' = retractedLeakageCount, zeroUlpParity' = zeroUlpParity, completedCompoundTurns' = completedCompoundTurns,
  }

  action step = any {
    {
      nondet advanceDredEpoch = oneOf(Set(false, true))
      stepCompoundMultiturnTreeServe(advanceDredEpoch)
    },
    {
      nondet recertifyPolicy = oneOf(Set(false, true))
      stepCudaShannonFeatureDispatch(recertifyPolicy)
    },
  }

  val invCompoundMultiturnTreeServingSafety = and {
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    ((3 * warmTreeE2eMs) < coldM1E2eMs),
    (warmTreeDecodeEffGbs > physicalDramGbs),
    (replayDispatches == 0),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  }
  val invCudaShannonFeatureLatticeSafety = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (overVramM16EffMbs > (14 * physicalPcieMbs)),
    (recertClosedMask == 31)
  }

  val invAll = all {
    invCompoundMultiturnTreeServingSafety,
    invCudaShannonFeatureLatticeSafety,
  }

  run positiveCudaShannonFeatureAndCompoundMultiturnTest =
    init
      .then(stepCudaShannonFeatureDispatch(false))
      .then(stepCudaShannonFeatureDispatch(true))
      .then(stepCompoundMultiturnTreeServe(false))
      .then(stepCompoundMultiturnTreeServe(true))
      .expect(and {
    invAll,
    (featureRefinedTurns == 2),
    (completedCompoundTurns == 2),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (csrcCudaEdits == 0),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_feature_introduces_csrc_cuda_shackle {
  var coldM1E2eMs: int
  var warmSingleChainE2eMs: int
  var warmTreeE2eMs: int
  var warmTreeDecodeEffGbs: int
  var physicalDramGbs: int
  var replayDispatches: int
  var dredEpoch: int
  var retractedLeakageCount: int
  var zeroUlpParity: bool
  var completedCompoundTurns: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var interfaceReexportCount: int
  var duplicateKvAttnWrappers: int
  var overVramM16EffMbs: int
  var physicalPcieMbs: int
  var recertClosedMask: int
  var featureRefinedTurns: int

  action init = all {
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = 1,
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = 0,
  }

  action stepCompoundMultiturnTreeServe(advanceDredEpoch: bool): bool = all {
    (completedCompoundTurns < 128),
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = (if (advanceDredEpoch) (dredEpoch + 1) else dredEpoch),
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = (completedCompoundTurns + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, interfaceReexportCount' = interfaceReexportCount, duplicateKvAttnWrappers' = duplicateKvAttnWrappers, overVramM16EffMbs' = overVramM16EffMbs, physicalPcieMbs' = physicalPcieMbs,
    recertClosedMask' = recertClosedMask, featureRefinedTurns' = featureRefinedTurns,
  }

  action stepCudaShannonFeatureDispatch(recertifyPolicy: bool): bool = all {
    (featureRefinedTurns < 128),
    csrcCudaEdits' = 1,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = (featureRefinedTurns + 1),
    coldM1E2eMs' = coldM1E2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs, warmTreeE2eMs' = warmTreeE2eMs, warmTreeDecodeEffGbs' = warmTreeDecodeEffGbs, physicalDramGbs' = physicalDramGbs, replayDispatches' = replayDispatches,
    dredEpoch' = dredEpoch, retractedLeakageCount' = retractedLeakageCount, zeroUlpParity' = zeroUlpParity, completedCompoundTurns' = completedCompoundTurns,
  }

  action step = any {
    {
      nondet advanceDredEpoch = oneOf(Set(false, true))
      stepCompoundMultiturnTreeServe(advanceDredEpoch)
    },
    {
      nondet recertifyPolicy = oneOf(Set(false, true))
      stepCudaShannonFeatureDispatch(recertifyPolicy)
    },
  }

  val invCompoundMultiturnTreeServingSafety = and {
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    ((3 * warmTreeE2eMs) < coldM1E2eMs),
    (warmTreeDecodeEffGbs > physicalDramGbs),
    (replayDispatches == 0),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  }
  val invCudaShannonFeatureLatticeSafety = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (overVramM16EffMbs > (14 * physicalPcieMbs)),
    (recertClosedMask == 31)
  }

  val invAll = all {
    invCompoundMultiturnTreeServingSafety,
    invCudaShannonFeatureLatticeSafety,
  }

  run positiveCudaShannonFeatureAndCompoundMultiturnTest =
    init
      .then(stepCudaShannonFeatureDispatch(false))
      .then(stepCudaShannonFeatureDispatch(true))
      .then(stepCompoundMultiturnTreeServe(false))
      .then(stepCompoundMultiturnTreeServe(true))
      .expect(and {
    invAll,
    (featureRefinedTurns == 2),
    (completedCompoundTurns == 2),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (csrcCudaEdits == 0),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_compound_tree_regresses_behind_single_chain {
  var coldM1E2eMs: int
  var warmSingleChainE2eMs: int
  var warmTreeE2eMs: int
  var warmTreeDecodeEffGbs: int
  var physicalDramGbs: int
  var replayDispatches: int
  var dredEpoch: int
  var retractedLeakageCount: int
  var zeroUlpParity: bool
  var completedCompoundTurns: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var interfaceReexportCount: int
  var duplicateKvAttnWrappers: int
  var overVramM16EffMbs: int
  var physicalPcieMbs: int
  var recertClosedMask: int
  var featureRefinedTurns: int

  action init = all {
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = 1,
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = 0,
  }

  action stepCompoundMultiturnTreeServe(advanceDredEpoch: bool): bool = all {
    (completedCompoundTurns < 128),
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 920,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = (if (advanceDredEpoch) (dredEpoch + 1) else dredEpoch),
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = (completedCompoundTurns + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, interfaceReexportCount' = interfaceReexportCount, duplicateKvAttnWrappers' = duplicateKvAttnWrappers, overVramM16EffMbs' = overVramM16EffMbs, physicalPcieMbs' = physicalPcieMbs,
    recertClosedMask' = recertClosedMask, featureRefinedTurns' = featureRefinedTurns,
  }

  action stepCudaShannonFeatureDispatch(recertifyPolicy: bool): bool = all {
    (featureRefinedTurns < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = (featureRefinedTurns + 1),
    coldM1E2eMs' = coldM1E2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs, warmTreeE2eMs' = warmTreeE2eMs, warmTreeDecodeEffGbs' = warmTreeDecodeEffGbs, physicalDramGbs' = physicalDramGbs, replayDispatches' = replayDispatches,
    dredEpoch' = dredEpoch, retractedLeakageCount' = retractedLeakageCount, zeroUlpParity' = zeroUlpParity, completedCompoundTurns' = completedCompoundTurns,
  }

  action step = any {
    {
      nondet advanceDredEpoch = oneOf(Set(false, true))
      stepCompoundMultiturnTreeServe(advanceDredEpoch)
    },
    {
      nondet recertifyPolicy = oneOf(Set(false, true))
      stepCudaShannonFeatureDispatch(recertifyPolicy)
    },
  }

  val invCompoundMultiturnTreeServingSafety = and {
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    ((3 * warmTreeE2eMs) < coldM1E2eMs),
    (warmTreeDecodeEffGbs > physicalDramGbs),
    (replayDispatches == 0),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  }
  val invCudaShannonFeatureLatticeSafety = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (overVramM16EffMbs > (14 * physicalPcieMbs)),
    (recertClosedMask == 31)
  }

  val invAll = all {
    invCompoundMultiturnTreeServingSafety,
    invCudaShannonFeatureLatticeSafety,
  }

  run positiveCudaShannonFeatureAndCompoundMultiturnTest =
    init
      .then(stepCudaShannonFeatureDispatch(false))
      .then(stepCudaShannonFeatureDispatch(true))
      .then(stepCompoundMultiturnTreeServe(false))
      .then(stepCompoundMultiturnTreeServe(true))
      .expect(and {
    invAll,
    (featureRefinedTurns == 2),
    (completedCompoundTurns == 2),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (csrcCudaEdits == 0),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_compound_dred_leaks_retracted_prefix {
  var coldM1E2eMs: int
  var warmSingleChainE2eMs: int
  var warmTreeE2eMs: int
  var warmTreeDecodeEffGbs: int
  var physicalDramGbs: int
  var replayDispatches: int
  var dredEpoch: int
  var retractedLeakageCount: int
  var zeroUlpParity: bool
  var completedCompoundTurns: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var interfaceReexportCount: int
  var duplicateKvAttnWrappers: int
  var overVramM16EffMbs: int
  var physicalPcieMbs: int
  var recertClosedMask: int
  var featureRefinedTurns: int

  action init = all {
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = 1,
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = 0,
  }

  action stepCompoundMultiturnTreeServe(advanceDredEpoch: bool): bool = all {
    (completedCompoundTurns < 128),
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = (if (advanceDredEpoch) (dredEpoch + 1) else dredEpoch),
    retractedLeakageCount' = 512,
    zeroUlpParity' = true,
    completedCompoundTurns' = (completedCompoundTurns + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, interfaceReexportCount' = interfaceReexportCount, duplicateKvAttnWrappers' = duplicateKvAttnWrappers, overVramM16EffMbs' = overVramM16EffMbs, physicalPcieMbs' = physicalPcieMbs,
    recertClosedMask' = recertClosedMask, featureRefinedTurns' = featureRefinedTurns,
  }

  action stepCudaShannonFeatureDispatch(recertifyPolicy: bool): bool = all {
    (featureRefinedTurns < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = (featureRefinedTurns + 1),
    coldM1E2eMs' = coldM1E2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs, warmTreeE2eMs' = warmTreeE2eMs, warmTreeDecodeEffGbs' = warmTreeDecodeEffGbs, physicalDramGbs' = physicalDramGbs, replayDispatches' = replayDispatches,
    dredEpoch' = dredEpoch, retractedLeakageCount' = retractedLeakageCount, zeroUlpParity' = zeroUlpParity, completedCompoundTurns' = completedCompoundTurns,
  }

  action step = any {
    {
      nondet advanceDredEpoch = oneOf(Set(false, true))
      stepCompoundMultiturnTreeServe(advanceDredEpoch)
    },
    {
      nondet recertifyPolicy = oneOf(Set(false, true))
      stepCudaShannonFeatureDispatch(recertifyPolicy)
    },
  }

  val invCompoundMultiturnTreeServingSafety = and {
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    ((3 * warmTreeE2eMs) < coldM1E2eMs),
    (warmTreeDecodeEffGbs > physicalDramGbs),
    (replayDispatches == 0),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  }
  val invCudaShannonFeatureLatticeSafety = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (overVramM16EffMbs > (14 * physicalPcieMbs)),
    (recertClosedMask == 31)
  }

  val invAll = all {
    invCompoundMultiturnTreeServingSafety,
    invCudaShannonFeatureLatticeSafety,
  }

  run positiveCudaShannonFeatureAndCompoundMultiturnTest =
    init
      .then(stepCudaShannonFeatureDispatch(false))
      .then(stepCudaShannonFeatureDispatch(true))
      .then(stepCompoundMultiturnTreeServe(false))
      .then(stepCompoundMultiturnTreeServe(true))
      .expect(and {
    invAll,
    (featureRefinedTurns == 2),
    (completedCompoundTurns == 2),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (csrcCudaEdits == 0),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  })
}

module neg_compound_tree_triggers_layer_replay {
  var coldM1E2eMs: int
  var warmSingleChainE2eMs: int
  var warmTreeE2eMs: int
  var warmTreeDecodeEffGbs: int
  var physicalDramGbs: int
  var replayDispatches: int
  var dredEpoch: int
  var retractedLeakageCount: int
  var zeroUlpParity: bool
  var completedCompoundTurns: int
  var csrcCudaEdits: int
  var explicitGpuFfiCount: int
  var interfaceReexportCount: int
  var duplicateKvAttnWrappers: int
  var overVramM16EffMbs: int
  var physicalPcieMbs: int
  var recertClosedMask: int
  var featureRefinedTurns: int

  action init = all {
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 0,
    dredEpoch' = 1,
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = 0,
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = 0,
  }

  action stepCompoundMultiturnTreeServe(advanceDredEpoch: bool): bool = all {
    (completedCompoundTurns < 128),
    coldM1E2eMs' = 3158,
    warmSingleChainE2eMs' = 739,
    warmTreeE2eMs' = 580,
    warmTreeDecodeEffGbs' = 352,
    physicalDramGbs' = 300,
    replayDispatches' = 40,
    dredEpoch' = (if (advanceDredEpoch) (dredEpoch + 1) else dredEpoch),
    retractedLeakageCount' = 0,
    zeroUlpParity' = true,
    completedCompoundTurns' = (completedCompoundTurns + 1),
    csrcCudaEdits' = csrcCudaEdits, explicitGpuFfiCount' = explicitGpuFfiCount, interfaceReexportCount' = interfaceReexportCount, duplicateKvAttnWrappers' = duplicateKvAttnWrappers, overVramM16EffMbs' = overVramM16EffMbs, physicalPcieMbs' = physicalPcieMbs,
    recertClosedMask' = recertClosedMask, featureRefinedTurns' = featureRefinedTurns,
  }

  action stepCudaShannonFeatureDispatch(recertifyPolicy: bool): bool = all {
    (featureRefinedTurns < 128),
    csrcCudaEdits' = 0,
    explicitGpuFfiCount' = 13,
    interfaceReexportCount' = 0,
    duplicateKvAttnWrappers' = 0,
    overVramM16EffMbs' = 73745,
    physicalPcieMbs' = 4564,
    recertClosedMask' = 31,
    featureRefinedTurns' = (featureRefinedTurns + 1),
    coldM1E2eMs' = coldM1E2eMs, warmSingleChainE2eMs' = warmSingleChainE2eMs, warmTreeE2eMs' = warmTreeE2eMs, warmTreeDecodeEffGbs' = warmTreeDecodeEffGbs, physicalDramGbs' = physicalDramGbs, replayDispatches' = replayDispatches,
    dredEpoch' = dredEpoch, retractedLeakageCount' = retractedLeakageCount, zeroUlpParity' = zeroUlpParity, completedCompoundTurns' = completedCompoundTurns,
  }

  action step = any {
    {
      nondet advanceDredEpoch = oneOf(Set(false, true))
      stepCompoundMultiturnTreeServe(advanceDredEpoch)
    },
    {
      nondet recertifyPolicy = oneOf(Set(false, true))
      stepCudaShannonFeatureDispatch(recertifyPolicy)
    },
  }

  val invCompoundMultiturnTreeServingSafety = and {
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (warmSingleChainE2eMs < coldM1E2eMs),
    ((3 * warmTreeE2eMs) < coldM1E2eMs),
    (warmTreeDecodeEffGbs > physicalDramGbs),
    (replayDispatches == 0),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  }
  val invCudaShannonFeatureLatticeSafety = and {
    (csrcCudaEdits == 0),
    (explicitGpuFfiCount <= 13),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (overVramM16EffMbs > (14 * physicalPcieMbs)),
    (recertClosedMask == 31)
  }

  val invAll = all {
    invCompoundMultiturnTreeServingSafety,
    invCudaShannonFeatureLatticeSafety,
  }

  run positiveCudaShannonFeatureAndCompoundMultiturnTest =
    init
      .then(stepCudaShannonFeatureDispatch(false))
      .then(stepCudaShannonFeatureDispatch(true))
      .then(stepCompoundMultiturnTreeServe(false))
      .then(stepCompoundMultiturnTreeServe(true))
      .expect(and {
    invAll,
    (featureRefinedTurns == 2),
    (completedCompoundTurns == 2),
    (interfaceReexportCount == 0),
    (duplicateKvAttnWrappers == 0),
    (csrcCudaEdits == 0),
    (warmTreeE2eMs < warmSingleChainE2eMs),
    (retractedLeakageCount == 0),
    (zeroUlpParity == true)
  })
}

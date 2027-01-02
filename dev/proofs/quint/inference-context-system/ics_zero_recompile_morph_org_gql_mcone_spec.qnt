// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsZeroRecompileMorphOrgGqlMconeSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_zero_recompile_morph_org_gql_mcone_base {
  pure val NEEDLE_START = 1088
  pure val NEEDLE_END = 1184

  var certTier: int
  var tapeRecompiles: int
  var anchorStartBlk: int
  var anchorEndBlk: int
  var c4MoeIntact: bool
  var c4SensorIntact: bool
  var wavesDispatched: int
  var morphRecompileErr: int
  var anchorMissErr: int
  var causalOrderErr: int
  var cycleAdmitErr: int
  var c4HookClobberErr: int

  action init = all {
    certTier' = 1,
    tapeRecompiles' = 0,
    anchorStartBlk' = 34,
    anchorEndBlk' = 36,
    c4MoeIntact' = true,
    c4SensorIntact' = true,
    wavesDispatched' = 0,
    morphRecompileErr' = 0,
    anchorMissErr' = 0,
    causalOrderErr' = 0,
    cycleAdmitErr' = 0,
    c4HookClobberErr' = 0,
  }

  action actMorphToZeroUlp: bool = all {
    (certTier >= 0),
    certTier' = 0,
    morphRecompileErr' = morphRecompileErr,
    tapeRecompiles' = tapeRecompiles, anchorStartBlk' = anchorStartBlk, anchorEndBlk' = anchorEndBlk, c4MoeIntact' = c4MoeIntact, c4SensorIntact' = c4SensorIntact, wavesDispatched' = wavesDispatched,
    anchorMissErr' = anchorMissErr, causalOrderErr' = causalOrderErr, cycleAdmitErr' = cycleAdmitErr, c4HookClobberErr' = c4HookClobberErr,
  }

  action actMorphToArgmax: bool = all {
    (certTier >= 0),
    certTier' = 1,
    morphRecompileErr' = morphRecompileErr,
    tapeRecompiles' = tapeRecompiles, anchorStartBlk' = anchorStartBlk, anchorEndBlk' = anchorEndBlk, c4MoeIntact' = c4MoeIntact, c4SensorIntact' = c4SensorIntact, wavesDispatched' = wavesDispatched,
    anchorMissErr' = anchorMissErr, causalOrderErr' = causalOrderErr, cycleAdmitErr' = cycleAdmitErr, c4HookClobberErr' = c4HookClobberErr,
  }

  action actMorphToBoundedKl: bool = all {
    (certTier >= 0),
    certTier' = 2,
    morphRecompileErr' = morphRecompileErr,
    tapeRecompiles' = tapeRecompiles, anchorStartBlk' = anchorStartBlk, anchorEndBlk' = anchorEndBlk, c4MoeIntact' = c4MoeIntact, c4SensorIntact' = c4SensorIntact, wavesDispatched' = wavesDispatched,
    anchorMissErr' = anchorMissErr, causalOrderErr' = causalOrderErr, cycleAdmitErr' = cycleAdmitErr, c4HookClobberErr' = c4HookClobberErr,
  }

  action actProjectOrgGqlNeedleSpan: bool = all {
    (NEEDLE_START < NEEDLE_END),
    anchorStartBlk' = (NEEDLE_START / 32),
    anchorEndBlk' = ((NEEDLE_END - 1) / 32),
    anchorMissErr' = anchorMissErr,
    certTier' = certTier, tapeRecompiles' = tapeRecompiles, c4MoeIntact' = c4MoeIntact, c4SensorIntact' = c4SensorIntact, wavesDispatched' = wavesDispatched, morphRecompileErr' = morphRecompileErr,
    causalOrderErr' = causalOrderErr, cycleAdmitErr' = cycleAdmitErr, c4HookClobberErr' = c4HookClobberErr,
  }

  action actSyncC4HolographicBridge: bool = all {
    c4MoeIntact,
    c4SensorIntact,
    c4MoeIntact' = c4MoeIntact,
    c4SensorIntact' = c4SensorIntact,
    c4HookClobberErr' = c4HookClobberErr,
    certTier' = certTier, tapeRecompiles' = tapeRecompiles, anchorStartBlk' = anchorStartBlk, anchorEndBlk' = anchorEndBlk, wavesDispatched' = wavesDispatched, morphRecompileErr' = morphRecompileErr,
    anchorMissErr' = anchorMissErr, causalOrderErr' = causalOrderErr, cycleAdmitErr' = cycleAdmitErr,
  }

  action actDispatchStratifiedAntichainWave: bool = all {
    (wavesDispatched < 8),
    wavesDispatched' = (wavesDispatched + 1),
    causalOrderErr' = causalOrderErr,
    certTier' = certTier, tapeRecompiles' = tapeRecompiles, anchorStartBlk' = anchorStartBlk, anchorEndBlk' = anchorEndBlk, c4MoeIntact' = c4MoeIntact, c4SensorIntact' = c4SensorIntact,
    morphRecompileErr' = morphRecompileErr, anchorMissErr' = anchorMissErr, cycleAdmitErr' = cycleAdmitErr, c4HookClobberErr' = c4HookClobberErr,
  }

  action actRejectCyclicOrgSubgraph: bool = all {
    (cycleAdmitErr == 0),
    cycleAdmitErr' = cycleAdmitErr,
    certTier' = certTier, tapeRecompiles' = tapeRecompiles, anchorStartBlk' = anchorStartBlk, anchorEndBlk' = anchorEndBlk, c4MoeIntact' = c4MoeIntact, c4SensorIntact' = c4SensorIntact,
    wavesDispatched' = wavesDispatched, morphRecompileErr' = morphRecompileErr, anchorMissErr' = anchorMissErr, causalOrderErr' = causalOrderErr, c4HookClobberErr' = c4HookClobberErr,
  }

  action baseStep = any {
    actMorphToZeroUlp,
    actMorphToArgmax,
    actMorphToBoundedKl,
    actProjectOrgGqlNeedleSpan,
    actSyncC4HolographicBridge,
    actDispatchStratifiedAntichainWave,
    actRejectCyclicOrgSubgraph,
  }

  val invZeroMorphRecompile = ((morphRecompileErr == 0) and (tapeRecompiles == 0))
  val invGqlAnchorExact = ((anchorMissErr == 0) and ((anchorStartBlk <= 34) and (anchorEndBlk >= 36)))
  val invAntichainCausalOrder = ((causalOrderErr == 0) and (cycleAdmitErr == 0))
  val invC4HooksIntact = ((c4HookClobberErr == 0) and (c4MoeIntact and c4SensorIntact))

  val invAll = all {
    invZeroMorphRecompile,
    invGqlAnchorExact,
    invAntichainCausalOrder,
    invC4HooksIntact,
  }
}

module ics_zero_recompile_morph_org_gql_mcone_spec {
  import ics_zero_recompile_morph_org_gql_mcone_base.*
  export ics_zero_recompile_morph_org_gql_mcone_base.*

  action step = baseStep

  run zeroRecompileMorphRun =
    init
      .then(actMorphToBoundedKl)
      .expect(and {
    (certTier == 2),
    (tapeRecompiles == 0),
    invAll
  })
      .then(actMorphToZeroUlp)
      .expect(and {
    (certTier == 0),
    (tapeRecompiles == 0),
    invAll
  })
      .then(actMorphToArgmax)
      .expect(and {
    (certTier == 1),
    (tapeRecompiles == 0),
    invAll
  })

  run orgGqlClosedLoopMconeRun =
    init
      .then(actProjectOrgGqlNeedleSpan)
      .expect(and {
    (anchorStartBlk == 34),
    (anchorEndBlk == 36),
    invAll
  })
      .then(actSyncC4HolographicBridge)
      .expect(and {
    c4MoeIntact,
    c4SensorIntact,
    invAll
  })
      .then(actDispatchStratifiedAntichainWave)
      .expect(and {
    (wavesDispatched == 1),
    invAll
  })
      .then(actRejectCyclicOrgSubgraph)
      .expect(and {
    (cycleAdmitErr == 0),
    invAll
  })
}

module neg1_morph_recompiles_tape {
  import ics_zero_recompile_morph_org_gql_mcone_base.*

  action buggyMorphInvalidatesCpuTape: bool = all {
    (certTier >= 0),
    certTier' = 2,
    tapeRecompiles' = (tapeRecompiles + 1),
    morphRecompileErr' = (morphRecompileErr + 1),
    anchorStartBlk' = anchorStartBlk, anchorEndBlk' = anchorEndBlk, c4MoeIntact' = c4MoeIntact, c4SensorIntact' = c4SensorIntact, wavesDispatched' = wavesDispatched, anchorMissErr' = anchorMissErr,
    causalOrderErr' = causalOrderErr, cycleAdmitErr' = cycleAdmitErr, c4HookClobberErr' = c4HookClobberErr,
  }

  action step = any {
    baseStep,
    buggyMorphInvalidatesCpuTape,
  }
}

module neg2_anchor_drops_tail_block {
  import ics_zero_recompile_morph_org_gql_mcone_base.*

  action buggyProjectAnchorDropsBoundaryBlock: bool = all {
    (NEEDLE_START < NEEDLE_END),
    anchorStartBlk' = 34,
    anchorEndBlk' = 35,
    anchorMissErr' = (anchorMissErr + 1),
    certTier' = certTier, tapeRecompiles' = tapeRecompiles, c4MoeIntact' = c4MoeIntact, c4SensorIntact' = c4SensorIntact, wavesDispatched' = wavesDispatched, morphRecompileErr' = morphRecompileErr,
    causalOrderErr' = causalOrderErr, cycleAdmitErr' = cycleAdmitErr, c4HookClobberErr' = c4HookClobberErr,
  }

  action step = any {
    baseStep,
    buggyProjectAnchorDropsBoundaryBlock,
  }
}

module neg3_mcone_ignores_after_dep {
  import ics_zero_recompile_morph_org_gql_mcone_base.*

  action buggyPackDependentSectionsInSameWave: bool = all {
    (wavesDispatched < 8),
    wavesDispatched' = (wavesDispatched + 1),
    causalOrderErr' = (causalOrderErr + 1),
    certTier' = certTier, tapeRecompiles' = tapeRecompiles, anchorStartBlk' = anchorStartBlk, anchorEndBlk' = anchorEndBlk, c4MoeIntact' = c4MoeIntact, c4SensorIntact' = c4SensorIntact,
    morphRecompileErr' = morphRecompileErr, anchorMissErr' = anchorMissErr, cycleAdmitErr' = cycleAdmitErr, c4HookClobberErr' = c4HookClobberErr,
  }

  action step = any {
    baseStep,
    buggyPackDependentSectionsInSameWave,
  }
}

module neg4_bridge_clobbers_c4_hooks {
  import ics_zero_recompile_morph_org_gql_mcone_base.*

  action buggyRawTapClobbersC4Siblings: bool = all {
    c4MoeIntact,
    c4MoeIntact' = false,
    c4SensorIntact' = false,
    c4HookClobberErr' = (c4HookClobberErr + 1),
    certTier' = certTier, tapeRecompiles' = tapeRecompiles, anchorStartBlk' = anchorStartBlk, anchorEndBlk' = anchorEndBlk, wavesDispatched' = wavesDispatched, morphRecompileErr' = morphRecompileErr,
    anchorMissErr' = anchorMissErr, causalOrderErr' = causalOrderErr, cycleAdmitErr' = cycleAdmitErr,
  }

  action step = any {
    baseStep,
    buggyRawTapClobbersC4Siblings,
  }
}

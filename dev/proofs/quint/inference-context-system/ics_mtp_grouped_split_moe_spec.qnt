// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsMtpGroupedSplitMoeSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_mtp_grouped_split_moe_base {
  var stageCap: int
  var stageMiB: int
  var maxStageMiB: int
  var groupedBufCount: int
  var downIndBufCount: int
  var maxAbiBufs: int
  var mtpQuantCode: int
  var kernelQuantCode: int
  var mainKvPos: int
  var mtpKvPos: int
  var liveHot: int
  var layerCap: int
  var activeWave: int
  var swapouts: int
  var stageCapErr: int
  var abiOverflowErr: int
  var quantMismatchErr: int
  var kvDriftErr: int
  var nullDerefErr: int
  var quiescentErr: int

  action init = all {
    stageCap' = 30,
    stageMiB' = 125,
    maxStageMiB' = 128,
    groupedBufCount' = 12,
    downIndBufCount' = 6,
    maxAbiBufs' = 12,
    mtpQuantCode' = 8,
    kernelQuantCode' = 8,
    mainKvPos' = 32,
    mtpKvPos' = 32,
    liveHot' = 48,
    layerCap' = 54,
    activeWave' = 0,
    swapouts' = 0,
    stageCapErr' = 0,
    abiOverflowErr' = 0,
    quantMismatchErr' = 0,
    kvDriftErr' = 0,
    nullDerefErr' = 0,
    quiescentErr' = 0,
  }

  action clampStageTo128MiB: bool = all {
    (125 <= maxStageMiB),
    stageCap' = 30,
    stageMiB' = 125,
    maxStageMiB' = maxStageMiB, groupedBufCount' = groupedBufCount, downIndBufCount' = downIndBufCount, maxAbiBufs' = maxAbiBufs, mtpQuantCode' = mtpQuantCode, kernelQuantCode' = kernelQuantCode,
    mainKvPos' = mainKvPos, mtpKvPos' = mtpKvPos, liveHot' = liveHot, layerCap' = layerCap, activeWave' = activeWave, swapouts' = swapouts,
    stageCapErr' = stageCapErr, abiOverflowErr' = abiOverflowErr, quantMismatchErr' = quantMismatchErr, kvDriftErr' = kvDriftErr, nullDerefErr' = nullDerefErr, quiescentErr' = quiescentErr,
  }

  action dispatchGroupedSplitWave: bool = all {
    (12 <= maxAbiBufs),
    groupedBufCount' = 12,
    stageCap' = stageCap, stageMiB' = stageMiB, maxStageMiB' = maxStageMiB, downIndBufCount' = downIndBufCount, maxAbiBufs' = maxAbiBufs, mtpQuantCode' = mtpQuantCode,
    kernelQuantCode' = kernelQuantCode, mainKvPos' = mainKvPos, mtpKvPos' = mtpKvPos, liveHot' = liveHot, layerCap' = layerCap, activeWave' = activeWave,
    swapouts' = swapouts, stageCapErr' = stageCapErr, abiOverflowErr' = abiOverflowErr, quantMismatchErr' = quantMismatchErr, kvDriftErr' = kvDriftErr, nullDerefErr' = nullDerefErr,
    quiescentErr' = quiescentErr,
  }

  action syncMtpPromptKv: bool = all {
    mainKvPos' = (mainKvPos + 16),
    mtpKvPos' = (mainKvPos + 16),
    kernelQuantCode' = mtpQuantCode,
    stageCap' = stageCap, stageMiB' = stageMiB, maxStageMiB' = maxStageMiB, groupedBufCount' = groupedBufCount, downIndBufCount' = downIndBufCount, maxAbiBufs' = maxAbiBufs,
    mtpQuantCode' = mtpQuantCode, liveHot' = liveHot, layerCap' = layerCap, activeWave' = activeWave, swapouts' = swapouts, stageCapErr' = stageCapErr,
    abiOverflowErr' = abiOverflowErr, quantMismatchErr' = quantMismatchErr, kvDriftErr' = kvDriftErr, nullDerefErr' = nullDerefErr, quiescentErr' = quiescentErr,
  }

  action dispatchDownIndirect: bool = all {
    (6 <= maxAbiBufs),
    downIndBufCount' = 6,
    stageCap' = stageCap, stageMiB' = stageMiB, maxStageMiB' = maxStageMiB, groupedBufCount' = groupedBufCount, maxAbiBufs' = maxAbiBufs, mtpQuantCode' = mtpQuantCode,
    kernelQuantCode' = kernelQuantCode, mainKvPos' = mainKvPos, mtpKvPos' = mtpKvPos, liveHot' = liveHot, layerCap' = layerCap, activeWave' = activeWave,
    swapouts' = swapouts, stageCapErr' = stageCapErr, abiOverflowErr' = abiOverflowErr, quantMismatchErr' = quantMismatchErr, kvDriftErr' = kvDriftErr, nullDerefErr' = nullDerefErr,
    quiescentErr' = quiescentErr,
  }

  action quiescentPromoteTurnEnd: bool = all {
    (activeWave == 0),
    (swapouts == 0),
    (liveHot < layerCap),
    liveHot' = (liveHot + 1),
    stageCap' = stageCap, stageMiB' = stageMiB, maxStageMiB' = maxStageMiB, groupedBufCount' = groupedBufCount, downIndBufCount' = downIndBufCount, maxAbiBufs' = maxAbiBufs,
    mtpQuantCode' = mtpQuantCode, kernelQuantCode' = kernelQuantCode, mainKvPos' = mainKvPos, mtpKvPos' = mtpKvPos, layerCap' = layerCap, activeWave' = activeWave,
    swapouts' = swapouts, stageCapErr' = stageCapErr, abiOverflowErr' = abiOverflowErr, quantMismatchErr' = quantMismatchErr, kvDriftErr' = kvDriftErr, nullDerefErr' = nullDerefErr,
    quiescentErr' = quiescentErr,
  }

  action baseStep = any {
    clampStageTo128MiB,
    dispatchGroupedSplitWave,
    syncMtpPromptKv,
    dispatchDownIndirect,
    quiescentPromoteTurnEnd,
  }

  val mtpGroupedSplitMoeSafetyInv = and {
    (16 <= stageCap),
    (stageCap <= 48),
    (stageMiB <= maxStageMiB),
    (groupedBufCount <= maxAbiBufs),
    (downIndBufCount <= maxAbiBufs),
    (mtpQuantCode == kernelQuantCode),
    (mtpKvPos == mainKvPos),
    (liveHot <= layerCap)
  }
  val zeroMtpGroupedSplitMoeFaultsInv = and {
    (stageCapErr == 0),
    (abiOverflowErr == 0),
    (quantMismatchErr == 0),
    (kvDriftErr == 0),
    (nullDerefErr == 0),
    (quiescentErr == 0)
  }

  val invAll = all {
    mtpGroupedSplitMoeSafetyInv,
    zeroMtpGroupedSplitMoeFaultsInv,
  }
}

module ics_mtp_grouped_split_moe_spec {
  import ics_mtp_grouped_split_moe_base.*
  export ics_mtp_grouped_split_moe_base.*

  action step = baseStep

  run mtpGroupedSplitMoeLifecycleRun =
    init
      .then(clampStageTo128MiB)
      .then(dispatchGroupedSplitWave)
      .then(syncMtpPromptKv)
      .then(dispatchDownIndirect)
      .then(quiescentPromoteTurnEnd)
      .expect(and {
    (16 <= stageCap),
    (stageCap <= 48),
    (stageMiB <= maxStageMiB),
    (groupedBufCount <= maxAbiBufs),
    (downIndBufCount <= maxAbiBufs),
    (mtpQuantCode == kernelQuantCode),
    (mtpKvPos == mainKvPos),
    (liveHot <= layerCap),
    (stageCapErr == 0),
    (abiOverflowErr == 0),
    (quantMismatchErr == 0),
    (kvDriftErr == 0),
    (nullDerefErr == 0),
    (quiescentErr == 0)
  })
}

module neg1_stage_exceeds_128_mib {
  import ics_mtp_grouped_split_moe_base.*

  action attackStageExceeds128: bool = all {
    stageCapErr' = 1,
    stageCap' = 48,
    stageMiB' = 199,
    maxStageMiB' = maxStageMiB, groupedBufCount' = groupedBufCount, downIndBufCount' = downIndBufCount, maxAbiBufs' = maxAbiBufs, mtpQuantCode' = mtpQuantCode, kernelQuantCode' = kernelQuantCode,
    mainKvPos' = mainKvPos, mtpKvPos' = mtpKvPos, liveHot' = liveHot, layerCap' = layerCap, activeWave' = activeWave, swapouts' = swapouts,
    abiOverflowErr' = abiOverflowErr, quantMismatchErr' = quantMismatchErr, kvDriftErr' = kvDriftErr, nullDerefErr' = nullDerefErr, quiescentErr' = quiescentErr,
  }

  action step = any {
    baseStep,
    attackStageExceeds128,
  }
}

module neg2_grouped_abi_overflow {
  import ics_mtp_grouped_split_moe_base.*

  action attackGroupedAbiOverflow: bool = all {
    abiOverflowErr' = 1,
    groupedBufCount' = 16,
    stageCap' = stageCap, stageMiB' = stageMiB, maxStageMiB' = maxStageMiB, downIndBufCount' = downIndBufCount, maxAbiBufs' = maxAbiBufs, mtpQuantCode' = mtpQuantCode,
    kernelQuantCode' = kernelQuantCode, mainKvPos' = mainKvPos, mtpKvPos' = mtpKvPos, liveHot' = liveHot, layerCap' = layerCap, activeWave' = activeWave,
    swapouts' = swapouts, stageCapErr' = stageCapErr, quantMismatchErr' = quantMismatchErr, kvDriftErr' = kvDriftErr, nullDerefErr' = nullDerefErr, quiescentErr' = quiescentErr,
  }

  action step = any {
    baseStep,
    attackGroupedAbiOverflow,
  }
}

module neg3_mtp_quant_mismatch {
  import ics_mtp_grouped_split_moe_base.*

  action attackMtpQuantMismatch: bool = all {
    quantMismatchErr' = 1,
    mtpQuantCode' = 8,
    kernelQuantCode' = 23,
    stageCap' = stageCap, stageMiB' = stageMiB, maxStageMiB' = maxStageMiB, groupedBufCount' = groupedBufCount, downIndBufCount' = downIndBufCount, maxAbiBufs' = maxAbiBufs,
    mainKvPos' = mainKvPos, mtpKvPos' = mtpKvPos, liveHot' = liveHot, layerCap' = layerCap, activeWave' = activeWave, swapouts' = swapouts,
    stageCapErr' = stageCapErr, abiOverflowErr' = abiOverflowErr, kvDriftErr' = kvDriftErr, nullDerefErr' = nullDerefErr, quiescentErr' = quiescentErr,
  }

  action step = any {
    baseStep,
    attackMtpQuantMismatch,
  }
}

module neg4_mtp_kv_pos_drift {
  import ics_mtp_grouped_split_moe_base.*

  action attackMtpKvPosDrift: bool = all {
    kvDriftErr' = 1,
    mainKvPos' = 64,
    mtpKvPos' = 0,
    stageCap' = stageCap, stageMiB' = stageMiB, maxStageMiB' = maxStageMiB, groupedBufCount' = groupedBufCount, downIndBufCount' = downIndBufCount, maxAbiBufs' = maxAbiBufs,
    mtpQuantCode' = mtpQuantCode, kernelQuantCode' = kernelQuantCode, liveHot' = liveHot, layerCap' = layerCap, activeWave' = activeWave, swapouts' = swapouts,
    stageCapErr' = stageCapErr, abiOverflowErr' = abiOverflowErr, quantMismatchErr' = quantMismatchErr, nullDerefErr' = nullDerefErr, quiescentErr' = quiescentErr,
  }

  action step = any {
    baseStep,
    attackMtpKvPosDrift,
  }
}

module neg5_down_ind_null_deref {
  import ics_mtp_grouped_split_moe_base.*

  action attackDownIndNullDeref: bool = all {
    nullDerefErr' = 1,
    downIndBufCount' = 13,
    stageCap' = stageCap, stageMiB' = stageMiB, maxStageMiB' = maxStageMiB, groupedBufCount' = groupedBufCount, maxAbiBufs' = maxAbiBufs, mtpQuantCode' = mtpQuantCode,
    kernelQuantCode' = kernelQuantCode, mainKvPos' = mainKvPos, mtpKvPos' = mtpKvPos, liveHot' = liveHot, layerCap' = layerCap, activeWave' = activeWave,
    swapouts' = swapouts, stageCapErr' = stageCapErr, abiOverflowErr' = abiOverflowErr, quantMismatchErr' = quantMismatchErr, kvDriftErr' = kvDriftErr, quiescentErr' = quiescentErr,
  }

  action step = any {
    baseStep,
    attackDownIndNullDeref,
  }
}

module neg6_active_wave_quiescent_promote {
  import ics_mtp_grouped_split_moe_base.*

  action attackActiveWaveQuiescentPromote: bool = all {
    quiescentErr' = 1,
    activeWave' = 1,
    liveHot' = (layerCap + 1),
    stageCap' = stageCap, stageMiB' = stageMiB, maxStageMiB' = maxStageMiB, groupedBufCount' = groupedBufCount, downIndBufCount' = downIndBufCount, maxAbiBufs' = maxAbiBufs,
    mtpQuantCode' = mtpQuantCode, kernelQuantCode' = kernelQuantCode, mainKvPos' = mainKvPos, mtpKvPos' = mtpKvPos, layerCap' = layerCap, swapouts' = swapouts,
    stageCapErr' = stageCapErr, abiOverflowErr' = abiOverflowErr, quantMismatchErr' = quantMismatchErr, kvDriftErr' = kvDriftErr, nullDerefErr' = nullDerefErr,
  }

  action step = any {
    baseStep,
    attackActiveWaveQuiescentPromote,
  }
}

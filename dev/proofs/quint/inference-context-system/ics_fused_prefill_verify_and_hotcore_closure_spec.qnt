// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsFusedPrefillVerifyAndHotCoreClosureSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_fused_prefill_verify_and_hotcore_closure_base {
  var fusedNodes: int
  var maxFusedNodes: int
  var gdnNarrowB: int
  var gdnMaxNarrowB: int
  var hotCoreCap: int
  var maxUmaCap: int
  var wiredMib: int
  var umaBudgetMib: int
  var kernelPressure: int
  var swapoutRate: int
  var liveEpoch: int
  var memoEpoch: int
  var oversizeFusedErr: int
  var promptLeakErr: int
  var spinePruneErr: int
  var postEosLeakErr: int
  var treeGdnRouteErr: int
  var pressureBurstErr: int
  var umaOverflowErr: int
  var staleMemoHitErr: int

  action init = all {
    fusedNodes' = 0,
    maxFusedNodes' = 64,
    gdnNarrowB' = 0,
    gdnMaxNarrowB' = 64,
    hotCoreCap' = 48,
    maxUmaCap' = 64,
    wiredMib' = 6653,
    umaBudgetMib' = 10456,
    kernelPressure' = 0,
    swapoutRate' = 0,
    liveEpoch' = 1,
    memoEpoch' = 1,
    oversizeFusedErr' = 0,
    promptLeakErr' = 0,
    spinePruneErr' = 0,
    postEosLeakErr' = 0,
    treeGdnRouteErr' = 0,
    pressureBurstErr' = 0,
    umaOverflowErr' = 0,
    staleMemoHitErr' = 0,
  }

  action fusedQueryVerifyWave: bool = all {
    (maxFusedNodes >= 48),
    (wiredMib <= umaBudgetMib),
    fusedNodes' = 48,
    maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap, wiredMib' = wiredMib,
    umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch, oversizeFusedErr' = oversizeFusedErr,
    promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action fusedColdSingleTokenWave: bool = all {
    (maxFusedNodes >= 24),
    (wiredMib <= umaBudgetMib),
    fusedNodes' = 24,
    maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap, wiredMib' = wiredMib,
    umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch, oversizeFusedErr' = oversizeFusedErr,
    promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action wideLinearGdnWave: bool = all {
    (gdnMaxNarrowB >= 48),
    gdnNarrowB' = 48,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap, wiredMib' = wiredMib,
    umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch, oversizeFusedErr' = oversizeFusedErr,
    promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action expandHotCoreNormal: bool = all {
    (kernelPressure == 0),
    (swapoutRate == 0),
    (maxUmaCap >= 64),
    (umaBudgetMib >= 8246),
    hotCoreCap' = 64,
    wiredMib' = 8246,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, maxUmaCap' = maxUmaCap, umaBudgetMib' = umaBudgetMib,
    kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch, oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr,
    spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr, staleMemoHitErr' = staleMemoHitErr,
  }

  action contractHotCoreWarn: bool = all {
    (maxUmaCap >= 48),
    (umaBudgetMib >= 6653),
    kernelPressure' = 1,
    hotCoreCap' = 48,
    wiredMib' = 6653,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, maxUmaCap' = maxUmaCap, umaBudgetMib' = umaBudgetMib,
    swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch, oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr,
    postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr, staleMemoHitErr' = staleMemoHitErr,
  }

  action failCloseHotCoreCritical: bool = all {
    (maxUmaCap >= 8),
    (umaBudgetMib >= 2785),
    kernelPressure' = 2,
    hotCoreCap' = 8,
    wiredMib' = 2785,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, maxUmaCap' = maxUmaCap, umaBudgetMib' = umaBudgetMib,
    swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch, oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr,
    postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr, staleMemoHitErr' = staleMemoHitErr,
  }

  action bumpEpochInvalidateMemo: bool = all {
    liveEpoch' = (liveEpoch + 1),
    memoEpoch' = 0,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr,
    spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr, staleMemoHitErr' = staleMemoHitErr,
  }

  action refreshMemoCurrentEpoch: bool = all {
    memoEpoch' = liveEpoch,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, oversizeFusedErr' = oversizeFusedErr,
    promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action baseStep = any {
    fusedQueryVerifyWave,
    fusedColdSingleTokenWave,
    wideLinearGdnWave,
    expandHotCoreNormal,
    contractHotCoreWarn,
    failCloseHotCoreCritical,
    bumpEpochInvalidateMemo,
    refreshMemoCurrentEpoch,
  }

  val fpFusedWaveGdnAndHotCoreUmaInv = and {
    (fusedNodes <= maxFusedNodes),
    (gdnNarrowB <= gdnMaxNarrowB),
    (hotCoreCap <= maxUmaCap),
    (wiredMib <= umaBudgetMib),
    (memoEpoch <= liveEpoch)
  }
  val zeroFpFaultsInv = and {
    (oversizeFusedErr == 0),
    (promptLeakErr == 0),
    (spinePruneErr == 0),
    (postEosLeakErr == 0),
    (treeGdnRouteErr == 0),
    (pressureBurstErr == 0),
    (umaOverflowErr == 0),
    (staleMemoHitErr == 0)
  }

  val invAll = all {
    fpFusedWaveGdnAndHotCoreUmaInv,
    zeroFpFaultsInv,
  }
}

module ics_fused_prefill_verify_and_hotcore_closure_spec {
  import ics_fused_prefill_verify_and_hotcore_closure_base.*
  export ics_fused_prefill_verify_and_hotcore_closure_base.*

  action step = baseStep

  run happyPathFusedPrefillVerifyAndHotCoreClosureRun =
    init
      .then(expandHotCoreNormal)
      .then(fusedColdSingleTokenWave)
      .then(wideLinearGdnWave)
      .then(fusedQueryVerifyWave)
      .then(bumpEpochInvalidateMemo)
      .then(refreshMemoCurrentEpoch)
      .then(contractHotCoreWarn)
      .then(failCloseHotCoreCritical)
      .expect(and {
    (fusedNodes <= maxFusedNodes),
    (gdnNarrowB <= gdnMaxNarrowB),
    (hotCoreCap <= maxUmaCap),
    (wiredMib <= umaBudgetMib),
    (memoEpoch <= liveEpoch),
    (oversizeFusedErr == 0),
    (promptLeakErr == 0),
    (spinePruneErr == 0),
    (postEosLeakErr == 0),
    (treeGdnRouteErr == 0),
    (pressureBurstErr == 0),
    (umaOverflowErr == 0),
    (staleMemoHitErr == 0)
  })
}

module neg1_oversize_fused_wave {
  import ics_fused_prefill_verify_and_hotcore_closure_base.*

  action attackOversizeFusedWave: bool = all {
    oversizeFusedErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch,
    promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action step = any {
    baseStep,
    attackOversizeFusedWave,
  }
}

module neg2_prompt_leak_into_reply {
  import ics_fused_prefill_verify_and_hotcore_closure_base.*

  action attackPromptLeakIntoReply: bool = all {
    promptLeakErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch,
    oversizeFusedErr' = oversizeFusedErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action step = any {
    baseStep,
    attackPromptLeakIntoReply,
  }
}

module neg3_fused_spine_pruning {
  import ics_fused_prefill_verify_and_hotcore_closure_base.*

  action attackFusedSpinePruning: bool = all {
    spinePruneErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch,
    oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action step = any {
    baseStep,
    attackFusedSpinePruning,
  }
}

module neg4_post_eos_bonus_leak {
  import ics_fused_prefill_verify_and_hotcore_closure_base.*

  action attackPostEosBonusLeak: bool = all {
    postEosLeakErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch,
    oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action step = any {
    baseStep,
    attackPostEosBonusLeak,
  }
}

module neg5_tree_or_oversize_gdn_narrow {
  import ics_fused_prefill_verify_and_hotcore_closure_base.*

  action attackTreeOrOversizeGdnNarrow: bool = all {
    treeGdnRouteErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch,
    oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, pressureBurstErr' = pressureBurstErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action step = any {
    baseStep,
    attackTreeOrOversizeGdnNarrow,
  }
}

module neg6_pressure_burst_expansion {
  import ics_fused_prefill_verify_and_hotcore_closure_base.*

  action attackPressureBurstExpansion: bool = all {
    pressureBurstErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch,
    oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, umaOverflowErr' = umaOverflowErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action step = any {
    baseStep,
    attackPressureBurstExpansion,
  }
}

module neg7_uma_cap_overflow {
  import ics_fused_prefill_verify_and_hotcore_closure_base.*

  action attackUmaCapOverflow: bool = all {
    umaOverflowErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch,
    oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr,
    staleMemoHitErr' = staleMemoHitErr,
  }

  action step = any {
    baseStep,
    attackUmaCapOverflow,
  }
}

module neg8_stale_epoch_memo_hit {
  import ics_fused_prefill_verify_and_hotcore_closure_base.*

  action attackStaleEpochMemoHit: bool = all {
    staleMemoHitErr' = 1,
    fusedNodes' = fusedNodes, maxFusedNodes' = maxFusedNodes, gdnNarrowB' = gdnNarrowB, gdnMaxNarrowB' = gdnMaxNarrowB, hotCoreCap' = hotCoreCap, maxUmaCap' = maxUmaCap,
    wiredMib' = wiredMib, umaBudgetMib' = umaBudgetMib, kernelPressure' = kernelPressure, swapoutRate' = swapoutRate, liveEpoch' = liveEpoch, memoEpoch' = memoEpoch,
    oversizeFusedErr' = oversizeFusedErr, promptLeakErr' = promptLeakErr, spinePruneErr' = spinePruneErr, postEosLeakErr' = postEosLeakErr, treeGdnRouteErr' = treeGdnRouteErr, pressureBurstErr' = pressureBurstErr,
    umaOverflowErr' = umaOverflowErr,
  }

  action step = any {
    baseStep,
    attackStaleEpochMemoHit,
  }
}

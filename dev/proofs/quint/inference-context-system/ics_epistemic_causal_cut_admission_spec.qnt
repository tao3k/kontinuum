// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// GENERATED FROM `dev/proofs/lean/QuintProjection/IcsEpistemicCausalCutAdmissionSpec.lean`
// via `LeanPoo.Quint` (native Lean 4 POO prototype projection + delta mutants).
// Do not hand-edit; run `just emit-leanpoo-quint`.

module ics_epistemic_causal_cut_admission_base {
  var logicalCorpusKToks: int
  var activeGpuCutToks: int
  var c4Linearized: int
  var shadowedStrippedCnt: int
  var admittedCausalNodes: int
  var evictedChatterKToks: int
  var summaryLossErr: int
  var chatterInGpuKvErr: int
  var c4OrderViolationErr: int
  var shadowedLeakErr: int
  var gpuBudgetOverflowErr: int

  action init = all {
    logicalCorpusKToks' = 0,
    activeGpuCutToks' = 0,
    c4Linearized' = 0,
    shadowedStrippedCnt' = 0,
    admittedCausalNodes' = 0,
    evictedChatterKToks' = 0,
    summaryLossErr' = 0,
    chatterInGpuKvErr' = 0,
    c4OrderViolationErr' = 0,
    shadowedLeakErr' = 0,
    gpuBudgetOverflowErr' = 0,
  }

  action actIngestOneMillionLogicalTokens: bool = all {
    (logicalCorpusKToks < 10000),
    logicalCorpusKToks' = (logicalCorpusKToks + 1000),
    activeGpuCutToks' = activeGpuCutToks, c4Linearized' = c4Linearized, shadowedStrippedCnt' = shadowedStrippedCnt, admittedCausalNodes' = admittedCausalNodes, evictedChatterKToks' = evictedChatterKToks, summaryLossErr' = summaryLossErr,
    chatterInGpuKvErr' = chatterInGpuKvErr, c4OrderViolationErr' = c4OrderViolationErr, shadowedLeakErr' = shadowedLeakErr, gpuBudgetOverflowErr' = gpuBudgetOverflowErr,
  }

  action actResolveEpistemicCausalCut: bool = all {
    (logicalCorpusKToks > 0),
    (shadowedStrippedCnt < 32),
    activeGpuCutToks' = 2048,
    c4Linearized' = 1,
    shadowedStrippedCnt' = (shadowedStrippedCnt + 3),
    logicalCorpusKToks' = logicalCorpusKToks, admittedCausalNodes' = admittedCausalNodes, evictedChatterKToks' = evictedChatterKToks, summaryLossErr' = summaryLossErr, chatterInGpuKvErr' = chatterInGpuKvErr, c4OrderViolationErr' = c4OrderViolationErr,
    shadowedLeakErr' = shadowedLeakErr, gpuBudgetOverflowErr' = gpuBudgetOverflowErr,
  }

  action actCommitTurnWithAntiChatterGate: bool = all {
    (admittedCausalNodes < 32),
    (evictedChatterKToks < 64),
    logicalCorpusKToks' = (logicalCorpusKToks + 4),
    admittedCausalNodes' = (admittedCausalNodes + 2),
    evictedChatterKToks' = (evictedChatterKToks + 4),
    activeGpuCutToks' = activeGpuCutToks, c4Linearized' = c4Linearized, shadowedStrippedCnt' = shadowedStrippedCnt, summaryLossErr' = summaryLossErr, chatterInGpuKvErr' = chatterInGpuKvErr, c4OrderViolationErr' = c4OrderViolationErr,
    shadowedLeakErr' = shadowedLeakErr, gpuBudgetOverflowErr' = gpuBudgetOverflowErr,
  }

  action actPackStoreCacheHitQuery: bool = all {
    (c4Linearized == 1),
    logicalCorpusKToks' = logicalCorpusKToks, activeGpuCutToks' = activeGpuCutToks, c4Linearized' = c4Linearized, shadowedStrippedCnt' = shadowedStrippedCnt, admittedCausalNodes' = admittedCausalNodes, evictedChatterKToks' = evictedChatterKToks,
    summaryLossErr' = summaryLossErr, chatterInGpuKvErr' = chatterInGpuKvErr, c4OrderViolationErr' = c4OrderViolationErr, shadowedLeakErr' = shadowedLeakErr, gpuBudgetOverflowErr' = gpuBudgetOverflowErr,
  }

  action baseStep = any {
    actIngestOneMillionLogicalTokens,
    actResolveEpistemicCausalCut,
    actCommitTurnWithAntiChatterGate,
    actPackStoreCacheHitQuery,
  }

  val invGpuCutStrictlyBoundedIndependentOfLogicalScale = (activeGpuCutToks <= 4096)
  val invZeroLossySummarization = (summaryLossErr == 0)
  val invZeroChatterInGpuKv = (chatterInGpuKvErr == 0)
  val invZeroC4OrderOrShadowLeak = ((c4OrderViolationErr == 0) and (shadowedLeakErr == 0))
  val invZeroGpuBudgetOverflow = (gpuBudgetOverflowErr == 0)

  val invAll = all {
    invGpuCutStrictlyBoundedIndependentOfLogicalScale,
    invZeroLossySummarization,
    invZeroChatterInGpuKv,
    invZeroC4OrderOrShadowLeak,
    invZeroGpuBudgetOverflow,
  }
}

module ics_epistemic_causal_cut_admission_spec {
  import ics_epistemic_causal_cut_admission_base.*
  export ics_epistemic_causal_cut_admission_base.*

  action step = baseStep

  run oneMillionLogicalToEpistemicCausalCutAndAntiChatterRun =
    init
      .then(actIngestOneMillionLogicalTokens)
      .expect(and {
    (logicalCorpusKToks == 1000),
    (activeGpuCutToks == 0),
    invAll
  })
      .then(actResolveEpistemicCausalCut)
      .expect(and {
    (c4Linearized == 1),
    (activeGpuCutToks == 2048),
    (shadowedStrippedCnt == 3),
    invAll
  })
      .then(actCommitTurnWithAntiChatterGate)
      .expect(and {
    (admittedCausalNodes == 2),
    (evictedChatterKToks == 4),
    (chatterInGpuKvErr == 0),
    invAll
  })
      .then(actIngestOneMillionLogicalTokens)
      .expect(and {
    (logicalCorpusKToks == 2004),
    (activeGpuCutToks == 2048),
    invAll
  })
      .then(actPackStoreCacheHitQuery)
      .expect(and {
    (activeGpuCutToks == 2048),
    invAll
  })
}

module neg1_eager_flat_1m_mount_overflow {
  import ics_epistemic_causal_cut_admission_base.*

  action buggyEagerFlatMountAllOneMillionTokens: bool = all {
    (gpuBudgetOverflowErr == 0),
    activeGpuCutToks' = 1000000,
    gpuBudgetOverflowErr' = (gpuBudgetOverflowErr + 1),
    logicalCorpusKToks' = logicalCorpusKToks, c4Linearized' = c4Linearized, shadowedStrippedCnt' = shadowedStrippedCnt, admittedCausalNodes' = admittedCausalNodes, evictedChatterKToks' = evictedChatterKToks, summaryLossErr' = summaryLossErr,
    chatterInGpuKvErr' = chatterInGpuKvErr, c4OrderViolationErr' = c4OrderViolationErr, shadowedLeakErr' = shadowedLeakErr,
  }

  action step = any {
    baseStep,
    buggyEagerFlatMountAllOneMillionTokens,
  }
}

module neg2_lossy_prose_summary_compression {
  import ics_epistemic_causal_cut_admission_base.*

  action buggyRoughSummaryReplacesVerbatimFacts: bool = all {
    (summaryLossErr == 0),
    summaryLossErr' = (summaryLossErr + 1),
    logicalCorpusKToks' = logicalCorpusKToks, activeGpuCutToks' = activeGpuCutToks, c4Linearized' = c4Linearized, shadowedStrippedCnt' = shadowedStrippedCnt, admittedCausalNodes' = admittedCausalNodes, evictedChatterKToks' = evictedChatterKToks,
    chatterInGpuKvErr' = chatterInGpuKvErr, c4OrderViolationErr' = c4OrderViolationErr, shadowedLeakErr' = shadowedLeakErr, gpuBudgetOverflowErr' = gpuBudgetOverflowErr,
  }

  action step = any {
    baseStep,
    buggyRoughSummaryReplacesVerbatimFacts,
  }
}

module neg3_unreversed_c4_premise_order_violation {
  import ics_epistemic_causal_cut_admission_base.*

  action buggyMountDependentBeforePremise: bool = all {
    (c4OrderViolationErr == 0),
    c4OrderViolationErr' = (c4OrderViolationErr + 1),
    logicalCorpusKToks' = logicalCorpusKToks, activeGpuCutToks' = activeGpuCutToks, c4Linearized' = c4Linearized, shadowedStrippedCnt' = shadowedStrippedCnt, admittedCausalNodes' = admittedCausalNodes, evictedChatterKToks' = evictedChatterKToks,
    summaryLossErr' = summaryLossErr, chatterInGpuKvErr' = chatterInGpuKvErr, shadowedLeakErr' = shadowedLeakErr, gpuBudgetOverflowErr' = gpuBudgetOverflowErr,
  }

  action step = any {
    baseStep,
    buggyMountDependentBeforePremise,
  }
}

module neg4_shadowed_superseded_draft_leak {
  import ics_epistemic_causal_cut_admission_base.*

  action buggyMountSupersededObsoleteDraftIntoGpuKv: bool = all {
    (shadowedLeakErr == 0),
    shadowedLeakErr' = (shadowedLeakErr + 1),
    logicalCorpusKToks' = logicalCorpusKToks, activeGpuCutToks' = activeGpuCutToks, c4Linearized' = c4Linearized, shadowedStrippedCnt' = shadowedStrippedCnt, admittedCausalNodes' = admittedCausalNodes, evictedChatterKToks' = evictedChatterKToks,
    summaryLossErr' = summaryLossErr, chatterInGpuKvErr' = chatterInGpuKvErr, c4OrderViolationErr' = c4OrderViolationErr, gpuBudgetOverflowErr' = gpuBudgetOverflowErr,
  }

  action step = any {
    baseStep,
    buggyMountSupersededObsoleteDraftIntoGpuKv,
  }
}

module neg5_raw_chatter_accumulated_in_gpu_kv {
  import ics_epistemic_causal_cut_admission_base.*

  action buggyDumpUnfilteredLlmChatterIntoGpuKv: bool = all {
    (chatterInGpuKvErr == 0),
    chatterInGpuKvErr' = (chatterInGpuKvErr + 1),
    logicalCorpusKToks' = logicalCorpusKToks, activeGpuCutToks' = activeGpuCutToks, c4Linearized' = c4Linearized, shadowedStrippedCnt' = shadowedStrippedCnt, admittedCausalNodes' = admittedCausalNodes, evictedChatterKToks' = evictedChatterKToks,
    summaryLossErr' = summaryLossErr, c4OrderViolationErr' = c4OrderViolationErr, shadowedLeakErr' = shadowedLeakErr, gpuBudgetOverflowErr' = gpuBudgetOverflowErr,
  }

  action step = any {
    baseStep,
    buggyDumpUnfilteredLlmChatterIntoGpuKv,
  }
}

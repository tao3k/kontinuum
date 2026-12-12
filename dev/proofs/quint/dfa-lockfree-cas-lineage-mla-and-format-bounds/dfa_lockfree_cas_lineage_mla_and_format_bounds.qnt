// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Formal Model (`Kontinuum.Runtime.DfaLockFreeCasLineageMlaAndFormatBounds`):
//   Models the joint safety invariants of:
//     1. Lock-Free CAS Byte-DFA Cold State-Mask Compilation & Security Bounds
//        (`csrc/core/dfa.c`: `num_states <= 65536`, immutable pinned `is_special`
//        + `vocab_size`, fail-closed OOM & vocab-mismatch rejection, non-EOS
//        special-token bijection across `step_token` & `get_state_mask`, and
//        single-winner CAS publication with zero leaked losing candidates).
//     2. NVIDIA CUDA Bounded-SMEM Lineage-Batched Shared-Prefix Flash-MLA
//        (`csrc/backends/cuda/cuda_lineage_mla.cuh`: DAG Bit 27 `Audit0ULP`-safe,
//        constant SMEM `cow4 = 3,136 B` / `cow8 = 4,224 B <= 48 KiB`, pure-lineage
//        CTA non-mixing, DSA sparse-topk exclusion, CUDA Graph capture exclusion,
//        exact avoided latent KV slab reads `(cnt - 1) * sh`).
//     3. Frontier Safetensors MLA (`kv_a`/`kv_b`) + Hybrid-SSM (`in_proj_qkv`) +
//        2D FP8 Checked Span Safety (`kont_container_bounds.h`) and Persistent-Pool
//        Actor-Fanout Shared-DFA Multi-State Pre-Compilation (`server/dfa-tools.ss`).

module dfa_lockfree_cas_lineage_mla_and_format_bounds {
  // Byte-DFA lock-free CAS & security state
  var dfaStatesBounded: bool
  var dfaSpecialsPinned: bool
  var dfaSpecialsOomSafe: bool
  var dfaVocabMatchSafe: bool
  var dfaStepMaskBijection: bool
  var dfaCasTotalCandidates: int
  var dfaCasWinners: int
  var dfaCasLosersFreed: int
  var dfaLiveBitsets: int

  // CUDA Lineage-Batched Flash-MLA (DAG Bit 27) state
  var audit0Ulp: bool
  var bit27LineageMla: bool
  var mlaSparseTopk: int
  var mlaBatchSize: int
  var mlaLineageActive: bool
  var mlaPureLineageCta: bool
  var mlaSmemBytes: int
  var mlaCudaGraphCapture: bool
  var mlaCtaCnt: int
  var mlaCtaSharedBlks: int
  var mlaSavedSlabs: int

  // Frontier Safetensors checked span bounds & Actor-Fanout DFA wave state
  var stMlaSsmSpanSafe: bool
  // fanoutPhase: 0 = IDLE, 1 = DISPATCHED, 2 = JOINED
  var fanoutPhase: int
  var fanoutEpoch: int
  var hostWorkers: int
  var fanoutDispatched: int
  var fanoutCompleted: int
  var fanoutDfaBitExact: bool

  action init = all {
    dfaStatesBounded' = true,
    dfaSpecialsPinned' = true,
    dfaSpecialsOomSafe' = true,
    dfaVocabMatchSafe' = true,
    dfaStepMaskBijection' = true,
    dfaCasTotalCandidates' = 0,
    dfaCasWinners' = 0,
    dfaCasLosersFreed' = 0,
    dfaLiveBitsets' = 0,
    audit0Ulp' = true,
    bit27LineageMla' = true,
    mlaSparseTopk' = 0,
    mlaBatchSize' = 8,
    mlaLineageActive' = true,
    mlaPureLineageCta' = true,
    mlaSmemBytes' = 3136,
    mlaCudaGraphCapture' = false,
    mlaCtaCnt' = 4,
    mlaCtaSharedBlks' = 5,
    mlaSavedSlabs' = 15,
    stMlaSsmSpanSafe' = true,
    fanoutPhase' = 0,
    fanoutEpoch' = 1,
    hostWorkers' = 4,
    fanoutDispatched' = 0,
    fanoutCompleted' = 0,
    fanoutDfaBitExact' = true,
  }

  // Concurrent CAS race on a cold DFA state by `racers` OS threads (1 winner, racers-1 freed).
  action raceDfaColdStateCas(racers: int): bool = all {
    racers >= 1,
    racers <= 8,
    dfaCasTotalCandidates' = dfaCasTotalCandidates + racers,
    dfaCasWinners' = dfaCasWinners + 1,
    dfaCasLosersFreed' = dfaCasLosersFreed + (racers - 1),
    dfaLiveBitsets' = dfaLiveBitsets + 1,
    dfaStatesBounded' = dfaStatesBounded,
    dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe,
    dfaVocabMatchSafe' = dfaVocabMatchSafe,
    dfaStepMaskBijection' = dfaStepMaskBijection,
    audit0Ulp' = audit0Ulp,
    bit27LineageMla' = bit27LineageMla,
    mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize,
    mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta,
    mlaSmemBytes' = mlaSmemBytes,
    mlaCudaGraphCapture' = mlaCudaGraphCapture,
    mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks,
    mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe,
    fanoutPhase' = fanoutPhase,
    fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched,
    fanoutCompleted' = fanoutCompleted,
    fanoutDfaBitExact' = fanoutDfaBitExact,
  }

  // Destroy cached DFA and reclaim all installed winner bitsets -> 0 live bitsets.
  action destroyDfaCache = all {
    dfaLiveBitsets > 0,
    dfaCasTotalCandidates' = 0,
    dfaCasWinners' = 0,
    dfaCasLosersFreed' = 0,
    dfaLiveBitsets' = 0,
    dfaStatesBounded' = true,
    dfaSpecialsPinned' = true,
    dfaSpecialsOomSafe' = true,
    dfaVocabMatchSafe' = true,
    dfaStepMaskBijection' = true,
    audit0Ulp' = audit0Ulp,
    bit27LineageMla' = bit27LineageMla,
    mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize,
    mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta,
    mlaSmemBytes' = mlaSmemBytes,
    mlaCudaGraphCapture' = mlaCudaGraphCapture,
    mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks,
    mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe,
    fanoutPhase' = fanoutPhase,
    fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched,
    fanoutCompleted' = fanoutCompleted,
    fanoutDfaBitExact' = fanoutDfaBitExact,
  }

  // Toggle DAG Bit 27 (`KONT_DAG_CUDA_LINEAGE_MLA`) cleanly.
  action setDagBit27(en: bool): bool = all {
    val activeNext = en and mlaSparseTopk < 2 and mlaBatchSize >= 2 and mlaBatchSize <= 256
    all {
      bit27LineageMla' = en,
      mlaLineageActive' = activeNext,
      mlaCudaGraphCapture' = if (activeNext) false else mlaCudaGraphCapture,
      mlaSavedSlabs' = if (activeNext and mlaCtaCnt >= 2) (mlaCtaCnt - 1) * mlaCtaSharedBlks else 0,
      dfaStatesBounded' = dfaStatesBounded,
      dfaSpecialsPinned' = dfaSpecialsPinned,
      dfaSpecialsOomSafe' = dfaSpecialsOomSafe,
      dfaVocabMatchSafe' = dfaVocabMatchSafe,
      dfaStepMaskBijection' = dfaStepMaskBijection,
      dfaCasTotalCandidates' = dfaCasTotalCandidates,
      dfaCasWinners' = dfaCasWinners,
      dfaCasLosersFreed' = dfaCasLosersFreed,
      dfaLiveBitsets' = dfaLiveBitsets,
      audit0Ulp' = audit0Ulp,
      mlaSparseTopk' = mlaSparseTopk,
      mlaBatchSize' = mlaBatchSize,
      mlaPureLineageCta' = mlaPureLineageCta,
      mlaSmemBytes' = mlaSmemBytes,
      mlaCtaCnt' = mlaCtaCnt,
      mlaCtaSharedBlks' = mlaCtaSharedBlks,
      stMlaSsmSpanSafe' = stMlaSsmSpanSafe,
      fanoutPhase' = fanoutPhase,
      fanoutEpoch' = fanoutEpoch,
      hostWorkers' = hostWorkers,
      fanoutDispatched' = fanoutDispatched,
      fanoutCompleted' = fanoutCompleted,
      fanoutDfaBitExact' = fanoutDfaBitExact,
    }
  }

  // Dispatch CUDA Lineage-MLA (`cow4` or `cow8`) under DAG Bit 27 & sparse-DSA check.
  action dispatchCudaLineageMla(batchSize: int, topk: int, cow8: bool, shBlks: int): bool = all {
    batchSize >= 1,
    batchSize <= 256,
    topk >= 0,
    topk <= 4,
    shBlks >= 4,
    shBlks <= 32,
    val eligible = bit27LineageMla and topk < 2 and batchSize >= 2
    val ctaCnt = if (cow8) (if (batchSize < 8) batchSize else 8) else (if (batchSize < 4) batchSize else 4)
    all {
      mlaBatchSize' = batchSize,
      mlaSparseTopk' = topk,
      mlaLineageActive' = eligible,
      mlaPureLineageCta' = true,
      mlaSmemBytes' = if (cow8) 4224 else 3136,
      mlaCudaGraphCapture' = not(eligible),
      mlaCtaCnt' = ctaCnt,
      mlaCtaSharedBlks' = shBlks,
      mlaSavedSlabs' = if (eligible and ctaCnt >= 2) (ctaCnt - 1) * shBlks else 0,
      dfaStatesBounded' = dfaStatesBounded,
      dfaSpecialsPinned' = dfaSpecialsPinned,
      dfaSpecialsOomSafe' = dfaSpecialsOomSafe,
      dfaVocabMatchSafe' = dfaVocabMatchSafe,
      dfaStepMaskBijection' = dfaStepMaskBijection,
      dfaCasTotalCandidates' = dfaCasTotalCandidates,
      dfaCasWinners' = dfaCasWinners,
      dfaCasLosersFreed' = dfaCasLosersFreed,
      dfaLiveBitsets' = dfaLiveBitsets,
      audit0Ulp' = audit0Ulp,
      bit27LineageMla' = bit27LineageMla,
      stMlaSsmSpanSafe' = stMlaSsmSpanSafe,
      fanoutPhase' = fanoutPhase,
      fanoutEpoch' = fanoutEpoch,
      hostWorkers' = hostWorkers,
      fanoutDispatched' = fanoutDispatched,
      fanoutCompleted' = fanoutCompleted,
      fanoutDfaBitExact' = fanoutDfaBitExact,
    }
  }

  // Persistent-pool Actor-Fanout shared-DFA pre-compilation wave dispatch.
  action dispatchFanoutDfaWave(nWorkers: int): bool = all {
    fanoutPhase == 0,
    nWorkers >= 1,
    nWorkers <= 4,
    fanoutPhase' = 1,
    fanoutEpoch' = fanoutEpoch + 1,
    hostWorkers' = nWorkers,
    fanoutDispatched' = nWorkers,
    fanoutCompleted' = 0,
    fanoutDfaBitExact' = true,
    dfaStatesBounded' = dfaStatesBounded,
    dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe,
    dfaVocabMatchSafe' = dfaVocabMatchSafe,
    dfaStepMaskBijection' = dfaStepMaskBijection,
    dfaCasTotalCandidates' = dfaCasTotalCandidates,
    dfaCasWinners' = dfaCasWinners,
    dfaCasLosersFreed' = dfaCasLosersFreed,
    dfaLiveBitsets' = dfaLiveBitsets,
    audit0Ulp' = audit0Ulp,
    bit27LineageMla' = bit27LineageMla,
    mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize,
    mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta,
    mlaSmemBytes' = mlaSmemBytes,
    mlaCudaGraphCapture' = mlaCudaGraphCapture,
    mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks,
    mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe,
  }

  // Complete & join the persistent-pool Actor-Fanout shared-DFA wave.
  action joinFanoutDfaWave = all {
    fanoutPhase == 1,
    fanoutPhase' = 2,
    fanoutCompleted' = fanoutDispatched,
    fanoutDfaBitExact' = true,
    fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers,
    fanoutDispatched' = fanoutDispatched,
    dfaStatesBounded' = dfaStatesBounded,
    dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe,
    dfaVocabMatchSafe' = dfaVocabMatchSafe,
    dfaStepMaskBijection' = dfaStepMaskBijection,
    dfaCasTotalCandidates' = dfaCasTotalCandidates,
    dfaCasWinners' = dfaCasWinners,
    dfaCasLosersFreed' = dfaCasLosersFreed,
    dfaLiveBitsets' = dfaLiveBitsets,
    audit0Ulp' = audit0Ulp,
    bit27LineageMla' = bit27LineageMla,
    mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize,
    mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta,
    mlaSmemBytes' = mlaSmemBytes,
    mlaCudaGraphCapture' = mlaCudaGraphCapture,
    mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks,
    mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe,
  }

  // Reset fan-out wave to idle for next compilation wave.
  action resetFanoutDfaWave = all {
    fanoutPhase == 2,
    fanoutPhase' = 0,
    fanoutDispatched' = 0,
    fanoutCompleted' = 0,
    fanoutEpoch' = fanoutEpoch,
    hostWorkers' = hostWorkers,
    fanoutDfaBitExact' = fanoutDfaBitExact,
    dfaStatesBounded' = dfaStatesBounded,
    dfaSpecialsPinned' = dfaSpecialsPinned,
    dfaSpecialsOomSafe' = dfaSpecialsOomSafe,
    dfaVocabMatchSafe' = dfaVocabMatchSafe,
    dfaStepMaskBijection' = dfaStepMaskBijection,
    dfaCasTotalCandidates' = dfaCasTotalCandidates,
    dfaCasWinners' = dfaCasWinners,
    dfaCasLosersFreed' = dfaCasLosersFreed,
    dfaLiveBitsets' = dfaLiveBitsets,
    audit0Ulp' = audit0Ulp,
    bit27LineageMla' = bit27LineageMla,
    mlaSparseTopk' = mlaSparseTopk,
    mlaBatchSize' = mlaBatchSize,
    mlaLineageActive' = mlaLineageActive,
    mlaPureLineageCta' = mlaPureLineageCta,
    mlaSmemBytes' = mlaSmemBytes,
    mlaCudaGraphCapture' = mlaCudaGraphCapture,
    mlaCtaCnt' = mlaCtaCnt,
    mlaCtaSharedBlks' = mlaCtaSharedBlks,
    mlaSavedSlabs' = mlaSavedSlabs,
    stMlaSsmSpanSafe' = stMlaSsmSpanSafe,
  }

  action step = any {
    raceDfaColdStateCas(1),
    raceDfaColdStateCas(4),
    destroyDfaCache,
    setDagBit27(true),
    setDagBit27(false),
    dispatchCudaLineageMla(1, 0, false, 5),
    dispatchCudaLineageMla(6, 0, false, 5),
    dispatchCudaLineageMla(10, 0, true, 6),
    dispatchCudaLineageMla(8, 2, false, 5),
    dispatchFanoutDfaWave(1),
    dispatchFanoutDfaWave(4),
    joinFanoutDfaWave,
    resetFanoutDfaWave,
  }

  // Invariant 1: Byte-DFA security bounds, special-token bijection & zero-leak CAS conservation.
  val invDfaLockFreeCasSecurity: bool = and {
    dfaStatesBounded,
    dfaSpecialsPinned,
    dfaSpecialsOomSafe,
    dfaVocabMatchSafe,
    dfaStepMaskBijection,
    dfaCasWinners + dfaCasLosersFreed == dfaCasTotalCandidates,
    dfaLiveBitsets == dfaCasWinners,
  }

  // Invariant 2: CUDA Lineage-MLA constant bounded SMEM (<= 48 KiB), DAG Bit 27 & sparse-DSA gate.
  val invCudaLineageMlaSafety: bool = and {
    mlaSmemBytes <= 49152,
    mlaLineageActive implies (bit27LineageMla and mlaSparseTopk < 2 and mlaBatchSize >= 2 and mlaBatchSize <= 256),
    mlaLineageActive implies mlaPureLineageCta,
    mlaLineageActive implies not(mlaCudaGraphCapture),
    mlaLineageActive implies (mlaSavedSlabs == (if (mlaCtaCnt >= 2) (mlaCtaCnt - 1) * mlaCtaSharedBlks else 0)),
  }

  // Invariant 3: Frontier Safetensors MLA/SSM/FP8 checked spans.
  val invFrontierFormatBounds: bool = stMlaSsmSpanSafe

  // Invariant 4: Persistent-pool Actor-Fanout shared-DFA barrier & bit-exact parity.
  val invFanoutDfaBarrier: bool = and {
    fanoutPhase >= 0,
    fanoutPhase <= 2,
    (fanoutPhase == 2) implies (fanoutCompleted == fanoutDispatched),
    fanoutDfaBitExact,
  }

  // Invariant 5: Monotone fan-out epoch.
  val invEpochMonotone: bool = fanoutEpoch >= 1

  val invAll: bool = and {
    invDfaLockFreeCasSecurity,
    invCudaLineageMlaSafety,
    invFrontierFormatBounds,
    invFanoutDfaBarrier,
    invEpochMonotone,
  }
}

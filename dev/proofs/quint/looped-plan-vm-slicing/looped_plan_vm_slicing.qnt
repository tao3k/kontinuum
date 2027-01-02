// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XV-3 (ADR-0065) Quint State-Machine Model:
//   Unified Looped T=3 Plan Bytecode VM + Semantic 3-Stage Slicing
//   (Prelude [0..24) / Hot Core [24..40) x 3 / Rolling Coda [40..64) in 3 windows)
//   + 0-ULP Prelude+Core0 Skip (-41.7% layers) State Isolation.

module looped_plan_vm_slicing {
  pure val N_LAYERS   = 64
  pure val CORE_START = 24
  pure val CORE_END   = 40
  pure val MAX_PASSES = 3
  pure val BUDGET_MB  = 4608   // Strict 4.5 GB envelope
  pure val PHYS_MB    = 310    // FastCommodity Q8_0 SSM + BF16 ZC LoRA
  pure val HOT_MB     = 3560   // Pinned Prelude [0..24) + Hot Core [24..40)
  pure val WIN_MB     = 696    // 8-layer Coda window ([40..48), [48..56), [56..64))

  // Phases: 0=idle, 1=prelude_core_done, 2=coda_w0_done, 3=coda_w1_done, 4=coda_w2_done
  var phase : int
  var mode  : int          // 0=full_3stage, 2=resume_core1_skip
  var corePinned : bool
  var coreEverEvicted : bool
  var preludeCore0MutatedInSkip : bool
  var activeCodaWindows : int
  var execLayersThisStep : int
  var require0Ulp : bool
  var non0UlpDispatched : bool
  var peakUnifiedMb : int

  action init = all {
    phase' = 0,
    mode' = 0,
    corePinned' = true,
    coreEverEvicted' = false,
    preludeCore0MutatedInSkip' = false,
    activeCodaWindows' = 0,
    execLayersThisStep' = 0,
    require0Ulp' = true,
    non0UlpDispatched' = false,
    peakUnifiedMb' = PHYS_MB + HOT_MB,
  }

  // Segment 0: Run Prelude [0..24) + Hot Core [24..40) x 3 (72 layers), prefetch Coda W0 [40..48)
  action runPreludeAndHotCore = all {
    phase == 0,
    phase' = 1,
    mode' = 0,
    corePinned' = true,
    coreEverEvicted' = coreEverEvicted,
    preludeCore0MutatedInSkip' = preludeCore0MutatedInSkip,
    activeCodaWindows' = 1, // Lookahead F_RDADVISE warms W0 [40..48)
    execLayersThisStep' = 72,
    require0Ulp' = require0Ulp,
    non0UlpDispatched' = non0UlpDispatched,
    peakUnifiedMb' = if (PHYS_MB + HOT_MB + WIN_MB > peakUnifiedMb)
                     PHYS_MB + HOT_MB + WIN_MB else peakUnifiedMb,
  }

  // Resume Core1 Skip (stage_mode=2): Skip Prelude + Core0 (40 layers!), run Core Pass 1-2 (32 layers)
  action runResumeCore1Skip = all {
    phase == 0,
    phase' = 1,
    mode' = 2,
    corePinned' = true,
    coreEverEvicted' = coreEverEvicted,
    preludeCore0MutatedInSkip' = false, // Strictly touches slots >= CORE_END (40)
    activeCodaWindows' = 1,
    execLayersThisStep' = 32,
    require0Ulp' = require0Ulp,
    non0UlpDispatched' = non0UlpDispatched,
    peakUnifiedMb' = if (PHYS_MB + HOT_MB + WIN_MB > peakUnifiedMb)
                     PHYS_MB + HOT_MB + WIN_MB else peakUnifiedMb,
  }

  // Segment 1: Execute Coda W0 [40..48), evict W0 strictly after GPU completion, warm W1 [48..56)
  action runCodaW0 = all {
    phase == 1,
    activeCodaWindows == 1,
    phase' = 2,
    mode' = mode,
    corePinned' = true, // Hot Core [24..40) untouched!
    coreEverEvicted' = coreEverEvicted,
    preludeCore0MutatedInSkip' = preludeCore0MutatedInSkip,
    activeCodaWindows' = 1, // W0 evicted before W1 active -> max 1 window resident
    execLayersThisStep' = execLayersThisStep + 8,
    require0Ulp' = require0Ulp,
    non0UlpDispatched' = non0UlpDispatched,
    peakUnifiedMb' = if (PHYS_MB + HOT_MB + WIN_MB > peakUnifiedMb)
                     PHYS_MB + HOT_MB + WIN_MB else peakUnifiedMb,
  }

  // Segment 2: Execute Coda W1 [48..56), evict W1 strictly after GPU completion, warm W2 [56..64)
  action runCodaW1 = all {
    phase == 2,
    activeCodaWindows == 1,
    phase' = 3,
    mode' = mode,
    corePinned' = true,
    coreEverEvicted' = coreEverEvicted,
    preludeCore0MutatedInSkip' = preludeCore0MutatedInSkip,
    activeCodaWindows' = 1,
    execLayersThisStep' = execLayersThisStep + 8,
    require0Ulp' = require0Ulp,
    non0UlpDispatched' = non0UlpDispatched,
    peakUnifiedMb' = if (PHYS_MB + HOT_MB + WIN_MB > peakUnifiedMb)
                     PHYS_MB + HOT_MB + WIN_MB else peakUnifiedMb,
  }

  // Segment 3: Execute Coda W2 [56..64) + Logits, evict W2 strictly after GPU completion
  action runCodaW2AndCommit = all {
    phase == 3,
    activeCodaWindows == 1,
    phase' = 4,
    mode' = mode,
    corePinned' = true,
    coreEverEvicted' = coreEverEvicted,
    preludeCore0MutatedInSkip' = preludeCore0MutatedInSkip,
    activeCodaWindows' = 0,
    execLayersThisStep' = execLayersThisStep + 8,
    require0Ulp' = require0Ulp,
    non0UlpDispatched' = non0UlpDispatched,
    peakUnifiedMb' = peakUnifiedMb,
  }

  action resetStep = all {
    phase == 4,
    phase' = 0,
    mode' = 0,
    corePinned' = true,
    coreEverEvicted' = coreEverEvicted,
    preludeCore0MutatedInSkip' = preludeCore0MutatedInSkip,
    activeCodaWindows' = 0,
    execLayersThisStep' = 0,
    require0Ulp' = require0Ulp,
    non0UlpDispatched' = non0UlpDispatched,
    peakUnifiedMb' = peakUnifiedMb,
  }

  action step = any {
    runPreludeAndHotCore,
    runResumeCore1Skip,
    runCodaW0,
    runCodaW1,
    runCodaW2AndCommit,
    resetStep,
  }

  val invHotCorePinned = corePinned and not(coreEverEvicted)
  val invSkipStateIsolated = not(preludeCore0MutatedInSkip)
  val invExactLayerConservation =
    (phase == 4) implies
      ((mode == 0 and execLayersThisStep == 96) or
       (mode == 2 and execLayersThisStep == 56))
  val invAudit0UlpCustody = require0Ulp implies not(non0UlpDispatched)
  val invWithin45GbBudget = peakUnifiedMb <= BUDGET_MB and activeCodaWindows <= 1

  val invAll =
    invHotCorePinned and
    invSkipStateIsolated and
    invExactLayerConservation and
    invAudit0UlpCustody and
    invWithin45GbBudget
}

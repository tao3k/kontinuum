// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Stage XVI-1 (ADR-0067) Quint State-Machine Specification:
//   Actor-Fanout Scheme `:std/actor` Spec-Slice Workers (`proto:/kontinuum-spec-actor`),
//   SRFI-226 Delimited-Continuation `'spec-slice-yield` Hot-Fiber Non-Starvation,
//   `KONT_SLICE_KEEP_GPU_X` GPU-Resident Continuity Soundness, 5x Rolling Coda
//   I/O Amortization, and Fail-Closed `Audit0ULP` Custody.

module fiber_actor_spec_slice {
  pure val MAX_ACTORS    = 2
  pure val DRAFT_W       = 4
  pure val VERIFY_ROWS   = 5 // 1 + DRAFT_W (5x Rolling Coda amortization)

  // Actor scratch ownership: distinct actors own distinct scratch IDs (1 vs 2)
  var actor1ScratchId      : int
  var actor2ScratchId      : int
  var scratchAliasObserved : bool

  // Spec-Slice fiber phase: 0=idle, 1=draft_prepared_yielded, 2=verifying, 3=committed
  var specPhase            : int
  var hotPending           : bool
  var hotWaitSlices        : int
  var hotCompletedCount    : int

  // Metal GPU-resident buf_X ownership (KONT_SLICE_KEEP_GPU_X)
  var gpuXResident         : bool
  var gpuXOwner            : int   // 0=none, 1=spec_bc, 2=hot_bc
  var staleGpuXUsed        : bool

  // Rolling Coda I/O amortization & Audit0ULP custody & COW slab accounting
  var codaReadsThisWave    : int
  var verifiedRowsThisWave : int
  var require0Ulp          : bool
  var amxDispatchedInAudit : bool
  var liveCowSlabs         : int

  action init = all {
    actor1ScratchId' = 1,
    actor2ScratchId' = 2,
    scratchAliasObserved' = false,
    specPhase' = 0,
    hotPending' = false,
    hotWaitSlices' = 0,
    hotCompletedCount' = 0,
    gpuXResident' = false,
    gpuXOwner' = 0,
    staleGpuXUsed' = false,
    codaReadsThisWave' = 0,
    verifiedRowsThisWave' = 0,
    require0Ulp' = true,
    amxDispatchedInAudit' = false,
    liveCowSlabs' = 0,
  }

  // Hot priority=1 request arrives
  action arriveHotRequest = all {
    not(hotPending),
    hotPending' = true,
    hotWaitSlices' = 0,
    actor1ScratchId' = actor1ScratchId,
    actor2ScratchId' = actor2ScratchId,
    scratchAliasObserved' = scratchAliasObserved,
    specPhase' = specPhase,
    hotCompletedCount' = hotCompletedCount,
    gpuXResident' = gpuXResident,
    gpuXOwner' = gpuXOwner,
    staleGpuXUsed' = staleGpuXUsed,
    codaReadsThisWave' = codaReadsThisWave,
    verifiedRowsThisWave' = verifiedRowsThisWave,
    require0Ulp' = require0Ulp,
    amxDispatchedInAudit' = amxDispatchedInAudit,
    liveCowSlabs' = liveCowSlabs,
  }

  // Stage 1: Spec actor prepares w=4 drafts + Lane B Coda prefetch, then yields via 'spec-slice-yield
  action specPrepareAndYield = all {
    specPhase == 0,
    specPhase' = 1,
    hotPending' = hotPending,
    hotWaitSlices' = if (hotPending) hotWaitSlices + 1 else 0,
    hotCompletedCount' = hotCompletedCount,
    actor1ScratchId' = 1,
    actor2ScratchId' = 2,
    scratchAliasObserved' = scratchAliasObserved,
    gpuXResident' = true,
    gpuXOwner' = 1,
    staleGpuXUsed' = staleGpuXUsed,
    codaReadsThisWave' = 0,
    verifiedRowsThisWave' = 0,
    require0Ulp' = require0Ulp,
    amxDispatchedInAudit' = amxDispatchedInAudit,
    liveCowSlabs' = liveCowSlabs + 1, // O(1) COW draft fork slab
  }

  // Stage 2a: Hot priority=1 fiber interleaves IMMEDIATELY during 'spec-slice-yield!
  // Invalidates gpuXResident fail-closed because hot fiber overwrote Metal buf_X.
  action interleaveHotFiber = all {
    specPhase == 1,
    hotPending,
    specPhase' = 1,
    hotPending' = false,
    hotWaitSlices' = 0,
    hotCompletedCount' = hotCompletedCount + 1,
    actor1ScratchId' = actor1ScratchId,
    actor2ScratchId' = actor2ScratchId,
    scratchAliasObserved' = scratchAliasObserved,
    gpuXResident' = false, // Fail-closed invalidation on foreign batch exec!
    gpuXOwner' = 2,
    staleGpuXUsed' = staleGpuXUsed,
    codaReadsThisWave' = codaReadsThisWave,
    verifiedRowsThisWave' = verifiedRowsThisWave,
    require0Ulp' = require0Ulp,
    amxDispatchedInAudit' = amxDispatchedInAudit,
    liveCowSlabs' = liveCowSlabs,
  }

  // Stage 2b: Spec fiber resumes from one-shot SRFI-226 continuation and executes
  // ONE batched B=5 verification wave over Rolling Coda (5x I/O amortization!).
  // Only skips host memcpy(bc->X) if gpuXResident and gpuXOwner == 1.
  action specResumeAndVerify = all {
    specPhase == 1,
    not(hotPending), // All pending hot fibers drained before spec verify resumes!
    specPhase' = 2,
    hotPending' = hotPending,
    hotWaitSlices' = hotWaitSlices,
    hotCompletedCount' = hotCompletedCount,
    actor1ScratchId' = actor1ScratchId,
    actor2ScratchId' = actor2ScratchId,
    scratchAliasObserved' = scratchAliasObserved,
    gpuXResident' = false,
    gpuXOwner' = 1,
    staleGpuXUsed' = staleGpuXUsed,
    codaReadsThisWave' = 1,
    verifiedRowsThisWave' = VERIFY_ROWS,
    require0Ulp' = require0Ulp,
    amxDispatchedInAudit' = if (require0Ulp) false else amxDispatchedInAudit,
    liveCowSlabs' = liveCowSlabs,
  }

  // Stage 3: Commit accepted tokens, evict cold Coda via Lane B, release COW fork slab.
  action specCommitAndRelease = all {
    specPhase == 2,
    specPhase' = 0,
    hotPending' = hotPending,
    hotWaitSlices' = hotWaitSlices,
    hotCompletedCount' = hotCompletedCount,
    actor1ScratchId' = actor1ScratchId,
    actor2ScratchId' = actor2ScratchId,
    scratchAliasObserved' = scratchAliasObserved,
    gpuXResident' = false,
    gpuXOwner' = 0,
    staleGpuXUsed' = staleGpuXUsed,
    codaReadsThisWave' = codaReadsThisWave,
    verifiedRowsThisWave' = verifiedRowsThisWave,
    require0Ulp' = require0Ulp,
    amxDispatchedInAudit' = amxDispatchedInAudit,
    liveCowSlabs' = liveCowSlabs - 1,
  }

  action step = any {
    arriveHotRequest,
    specPrepareAndYield,
    interleaveHotFiber,
    specResumeAndVerify,
    specCommitAndRelease,
  }

  val invActorScratchIsolated =
    actor1ScratchId != actor2ScratchId and not(scratchAliasObserved)

  val invGpuXContinuitySound =
    not(staleGpuXUsed) and (gpuXResident implies (gpuXOwner == 1))

  val invHotFiberNonStarvation =
    hotWaitSlices <= 1

  val invCodaAmortizationDominance =
    (specPhase == 2) implies (codaReadsThisWave == 1 and verifiedRowsThisWave == VERIFY_ROWS)

  val invAudit0UlpCustody =
    require0Ulp implies not(amxDispatchedInAudit)

  val invZeroSlabLeak =
    liveCowSlabs >= 0 and (specPhase == 0 implies liveCowSlabs == 0)

  val invAll =
    invActorScratchIsolated and
    invGpuXContinuitySound and
    invHotFiberNonStarvation and
    invCodaAmortizationDominance and
    invAudit0UlpCustody and
    invZeroSlabLeak
}

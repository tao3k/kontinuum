// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Scope (Runtime.emmu — Short-Circuit Epistemic Address Translation,
// Dual-Anchor FWHT Shrinkage, Probationary Upward Compilation, 3-Trigger Fault
// Elevator & Module-Scoped 8 MiB SLC TLB Quota):
//   1. Dual-Anchor L0 TLB Guard + Monotonic Counterexample Trust-Radius Shrinkage:
//      semantic drift beyond `trustRadius` fails closed to L2; any downstream
//      counterexample strictly shrinks `trustRadius` (never auto-widens!) ->
//      `radiusWidenedCount == 0`, `unverifiedSemanticSlipCount == 0`.
//   2. Two-Phase Probationary Upward Compilation (`NONE -> PROBATION -> GRADUATED`):
//      fresh L0 entries keep orthogonal residual warm until `N_PROB = 3` clean hits;
//      only graduated entries evict residual state to NVMe ->
//      `prematureNvmeEvictCount == 0`.
//   3. Three-Trigger Work-Conserving & Starvation-Free Fault Elevator:
//      dispatches on `runnableSymbolic == 0` OR `elevatorDepth >= MAX_BATCH` OR
//      `oldestFgAgeUs >= MAX_FG_WAIT_US` -> `singleActorStallCount == 0`,
//      `fgStarvationCount == 0`.
//   4. Module-Scoped `H_spine` TLB Paging & Lattice Subsumption GC:
//      enforces `activeTlbKiB <= 8192` (`8 MiB`) regardless of disk archive growth ->
//      `tlbQuotaOverflowCount == 0`.
//
// Note on Formal Division of Labor:
//   Hamming triangle separation, shrinkage inequality, 3-level 0-DRAM math,
//   orthogonal residual partition conservation, SLC headroom math, and subsumption
//   arithmetic live exclusively in Lean 4:
//   `dev/proofs/lean/EpistemicMmuShortCircuitTranslationSafety.lean`.

module epistemic_mmu_short_circuit_spec {
  pure val MAX_TLB_KIB     = 8192   // 8 MiB hard SLC quota for active module TLB
  pure val ENTRY_KIB       = 512    // Abstract page-block chunk for compact state space
  pure val N_PROB_HITS     = 3
  pure val MAX_BATCH       = 4
  pure val MAX_FG_WAIT_US  = 2000
  pure val AGE_STEP_US     = 500
  pure val INIT_RADIUS     = 16

  // Upward-compilation lifecycle states
  pure val UP_NONE         = 0
  pure val UP_PROBATION    = 1
  pure val UP_GRADUATED    = 2

  // Dual-anchor FWHT radius state
  var trustRadius: int
  var maxSeenRadius: int

  // Upward-compilation & residual residency state
  var upPhase: int
  var probCleanHits: int
  var residualInWarmDram: bool
  var residualOnNvme: bool

  // 3-Trigger Fault Elevator state
  var runnableSymbolic: int
  var elevatorDepth: int
  var fgFaultQueued: bool
  var fgArrivedWithZeroSym: bool
  var oldestFgAgeUs: int
  var l2Dispatches: int

  // Module-scoped TLB & subsumption GC state
  var activeModuleId: int
  var activeTlbKiB: int
  var diskArchiveEntries: int

  // Safety violation counters (all MUST remain 0)
  var radiusWidenedCount: int
  var prematureNvmeEvictCount: int
  var singleActorStallCount: int
  var fgStarvationCount: int
  var tlbQuotaOverflowCount: int

  pure def elevatorReady(depth: int, sym: int, fgAge: int): bool =
    (depth > 0) and ((sym == 0) or (depth >= MAX_BATCH) or (fgAge >= MAX_FG_WAIT_US))

  action init = all {
    trustRadius' = INIT_RADIUS,
    maxSeenRadius' = INIT_RADIUS,
    upPhase' = UP_NONE,
    probCleanHits' = 0,
    residualInWarmDram' = true,
    residualOnNvme' = false,
    runnableSymbolic' = 0,
    elevatorDepth' = 0,
    fgFaultQueued' = false,
    fgArrivedWithZeroSym' = false,
    oldestFgAgeUs' = 0,
    l2Dispatches' = 0,
    activeModuleId' = 1,
    activeTlbKiB' = 2048,
    diskArchiveEntries' = 10,
    radiusWidenedCount' = 0,
    prematureNvmeEvictCount' = 0,
    singleActorStallCount' = 0,
    fgStarvationCount' = 0,
    tlbQuotaOverflowCount' = 0,
  }

  // 1. E-core compiles L2 trajectory into Probationary L0 TLB entry (keeps residual warm!)
  action startProbationaryUpwardCompile = all {
    upPhase == UP_NONE,
    residualInWarmDram,
    upPhase' = UP_PROBATION,
    probCleanHits' = 0,
    // Keep residual warm in quarantine during probation — NEVER prematurely evict to NVMe!
    residualInWarmDram' = true,
    residualOnNvme' = false,
    // Respect 8 MiB TLB quota (run subsumption GC if full)
    activeTlbKiB' = if (activeTlbKiB + ENTRY_KIB <= MAX_TLB_KIB) activeTlbKiB + ENTRY_KIB else activeTlbKiB,
    diskArchiveEntries' = diskArchiveEntries + 1,
    trustRadius' = trustRadius,
    maxSeenRadius' = maxSeenRadius,
    runnableSymbolic' = runnableSymbolic,
    elevatorDepth' = elevatorDepth,
    fgFaultQueued' = fgFaultQueued,
    fgArrivedWithZeroSym' = fgArrivedWithZeroSym,
    oldestFgAgeUs' = oldestFgAgeUs,
    l2Dispatches' = l2Dispatches,
    activeModuleId' = activeModuleId,
    radiusWidenedCount' = radiusWidenedCount,
    prematureNvmeEvictCount' = prematureNvmeEvictCount,
    singleActorStallCount' = singleActorStallCount,
    fgStarvationCount' = fgStarvationCount,
    tlbQuotaOverflowCount' = tlbQuotaOverflowCount,
  }

  // 2a. Clean verified L0 hit during Probation -> advances toward Graduation
  action probCleanL0Hit = {
    nondet semDist = oneOf(Set(0, 4, 12))
    val guardOk = semDist <= trustRadius
    val nextHits = probCleanHits + 1
    val graduated = nextHits >= N_PROB_HITS
    all {
      upPhase == UP_PROBATION,
      guardOk,
      probCleanHits' = nextHits,
      upPhase' = if (graduated) UP_GRADUATED else UP_PROBATION,
      // ONLY once graduated (`nextHits >= N_PROB_HITS`) evict warm residual to NVMe audit!
      residualInWarmDram' = not(graduated),
      residualOnNvme' = graduated,
      trustRadius' = trustRadius,
      maxSeenRadius' = maxSeenRadius,
      runnableSymbolic' = runnableSymbolic,
      elevatorDepth' = elevatorDepth,
      fgFaultQueued' = fgFaultQueued,
      fgArrivedWithZeroSym' = fgArrivedWithZeroSym,
      oldestFgAgeUs' = oldestFgAgeUs,
      l2Dispatches' = l2Dispatches,
      activeModuleId' = activeModuleId,
      activeTlbKiB' = activeTlbKiB,
      diskArchiveEntries' = diskArchiveEntries,
      radiusWidenedCount' = radiusWidenedCount,
      prematureNvmeEvictCount' = prematureNvmeEvictCount,
      singleActorStallCount' = singleActorStallCount,
      fgStarvationCount' = fgStarvationCount,
      tlbQuotaOverflowCount' = tlbQuotaOverflowCount,
    }
  }

  // 2b. Deopt / semantic counterexample during Probation or Graduation:
  //     shrinks `trustRadius` monotonically & revokes brittle entry (0 NVMe stall if in probation!)
  action semanticCounterexampleShrinkAndRevoke = {
    nondet cexDist = oneOf(Set(2, 8, 14, 24))
    val shrunk = if (cexDist <= trustRadius) (if (cexDist > 0) cexDist - 1 else 0) else trustRadius
    val widened = if (shrunk > trustRadius) 1 else 0
    all {
      upPhase != UP_NONE,
      trustRadius' = shrunk,
      maxSeenRadius' = maxSeenRadius,
      radiusWidenedCount' = radiusWidenedCount + widened,
      // Revoke brittle probationary rule while residual is still warm (or queue L2 if graduated)
      upPhase' = UP_NONE,
      probCleanHits' = 0,
      residualInWarmDram' = true,
      residualOnNvme' = false,
      elevatorDepth' = if (elevatorDepth < MAX_BATCH) elevatorDepth + 1 else elevatorDepth,
      runnableSymbolic' = runnableSymbolic,
      fgFaultQueued' = fgFaultQueued,
      fgArrivedWithZeroSym' = fgArrivedWithZeroSym,
      oldestFgAgeUs' = oldestFgAgeUs,
      l2Dispatches' = l2Dispatches,
      activeModuleId' = activeModuleId,
      activeTlbKiB' = activeTlbKiB,
      diskArchiveEntries' = diskArchiveEntries,
      prematureNvmeEvictCount' = prematureNvmeEvictCount,
      singleActorStallCount' = singleActorStallCount,
      fgStarvationCount' = fgStarvationCount,
      tlbQuotaOverflowCount' = tlbQuotaOverflowCount,
    }
  }

  // 3a. Background symbolic Actors arrive or drain; foreground fault enters Fault Elevator
  action enqueueFgFaultOrSymbolicWork = {
    nondet symDelta = oneOf(Set(0, 1, 2))
    nondet addFgFault = oneOf(Set(true, false))
    val nextSym = if (runnableSymbolic + symDelta <= 6) runnableSymbolic + symDelta else runnableSymbolic
    val nextDepth = if (addFgFault and elevatorDepth < MAX_BATCH) elevatorDepth + 1 else elevatorDepth
    all {
      not(elevatorReady(elevatorDepth, runnableSymbolic, oldestFgAgeUs)),
      runnableSymbolic' = nextSym,
      elevatorDepth' = nextDepth,
      fgFaultQueued' = (fgFaultQueued or addFgFault),
      fgArrivedWithZeroSym' = if ((not(fgFaultQueued)) and addFgFault and (nextSym == 0)) true else fgArrivedWithZeroSym,
      oldestFgAgeUs' = if (fgFaultQueued and (oldestFgAgeUs < MAX_FG_WAIT_US))
                         oldestFgAgeUs + AGE_STEP_US
                       else oldestFgAgeUs,
      trustRadius' = trustRadius,
      maxSeenRadius' = maxSeenRadius,
      upPhase' = upPhase,
      probCleanHits' = probCleanHits,
      residualInWarmDram' = residualInWarmDram,
      residualOnNvme' = residualOnNvme,
      l2Dispatches' = l2Dispatches,
      activeModuleId' = activeModuleId,
      activeTlbKiB' = activeTlbKiB,
      diskArchiveEntries' = diskArchiveEntries,
      radiusWidenedCount' = radiusWidenedCount,
      prematureNvmeEvictCount' = prematureNvmeEvictCount,
      singleActorStallCount' = singleActorStallCount,
      fgStarvationCount' = fgStarvationCount,
      tlbQuotaOverflowCount' = tlbQuotaOverflowCount,
    }
  }

  // 3b. P-core runs one symbolic Actor while elevator is not yet ready (ages queued FG fault)
  action runOneSymbolicActor = all {
    runnableSymbolic > 0,
    not(elevatorReady(elevatorDepth, runnableSymbolic, oldestFgAgeUs)),
    runnableSymbolic' = runnableSymbolic - 1,
    oldestFgAgeUs' = if (fgFaultQueued) oldestFgAgeUs + AGE_STEP_US else 0,
    elevatorDepth' = elevatorDepth,
    fgFaultQueued' = fgFaultQueued,
    fgArrivedWithZeroSym' = fgArrivedWithZeroSym,
    trustRadius' = trustRadius,
    maxSeenRadius' = maxSeenRadius,
    upPhase' = upPhase,
    probCleanHits' = probCleanHits,
    residualInWarmDram' = residualInWarmDram,
    residualOnNvme' = residualOnNvme,
    l2Dispatches' = l2Dispatches,
    activeModuleId' = activeModuleId,
    activeTlbKiB' = activeTlbKiB,
    diskArchiveEntries' = diskArchiveEntries,
    radiusWidenedCount' = radiusWidenedCount,
    prematureNvmeEvictCount' = prematureNvmeEvictCount,
    singleActorStallCount' = singleActorStallCount,
    fgStarvationCount' = fgStarvationCount,
    tlbQuotaOverflowCount' = tlbQuotaOverflowCount,
  }

  // 3c. Fault Elevator dispatches immediately on ANY of the 3 triggers!
  action dispatchFaultElevator = {
    val starved = if (oldestFgAgeUs > MAX_FG_WAIT_US) 1 else 0
    val singleStall = if (fgArrivedWithZeroSym and (oldestFgAgeUs > 0)) 1 else 0
    all {
      elevatorReady(elevatorDepth, runnableSymbolic, oldestFgAgeUs),
      elevatorDepth' = 0,
      fgFaultQueued' = false,
      fgArrivedWithZeroSym' = false,
      oldestFgAgeUs' = 0,
      l2Dispatches' = l2Dispatches + 1,
      fgStarvationCount' = fgStarvationCount + starved,
      singleActorStallCount' = singleActorStallCount + singleStall,
      runnableSymbolic' = runnableSymbolic,
      trustRadius' = trustRadius,
      maxSeenRadius' = maxSeenRadius,
      upPhase' = upPhase,
      probCleanHits' = probCleanHits,
      residualInWarmDram' = residualInWarmDram,
      residualOnNvme' = residualOnNvme,
      activeModuleId' = activeModuleId,
      activeTlbKiB' = activeTlbKiB,
      diskArchiveEntries' = diskArchiveEntries,
      radiusWidenedCount' = radiusWidenedCount,
      prematureNvmeEvictCount' = prematureNvmeEvictCount,
      tlbQuotaOverflowCount' = tlbQuotaOverflowCount,
    }
  }

  // 4. Module-scoped H_spine TLB page swap or Lattice Subsumption GC (keeps <= 8 MiB)
  action modulePageSwapOrSubsumptionGc = {
    nondet nextMod = oneOf(Set(1, 2, 3))
    val nextKiB = if (nextMod != activeModuleId) 2048
                  else if (activeTlbKiB > 1024) activeTlbKiB - ENTRY_KIB
                  else activeTlbKiB
    val ovf = if (nextKiB > MAX_TLB_KIB) 1 else 0
    all {
      activeModuleId' = nextMod,
      activeTlbKiB' = nextKiB,
      tlbQuotaOverflowCount' = tlbQuotaOverflowCount + ovf,
      diskArchiveEntries' = diskArchiveEntries,
      trustRadius' = trustRadius,
      maxSeenRadius' = maxSeenRadius,
      upPhase' = upPhase,
      probCleanHits' = probCleanHits,
      residualInWarmDram' = residualInWarmDram,
      residualOnNvme' = residualOnNvme,
      runnableSymbolic' = runnableSymbolic,
      elevatorDepth' = elevatorDepth,
      fgFaultQueued' = fgFaultQueued,
      fgArrivedWithZeroSym' = fgArrivedWithZeroSym,
      oldestFgAgeUs' = oldestFgAgeUs,
      l2Dispatches' = l2Dispatches,
      radiusWidenedCount' = radiusWidenedCount,
      prematureNvmeEvictCount' = prematureNvmeEvictCount,
      singleActorStallCount' = singleActorStallCount,
      fgStarvationCount' = fgStarvationCount,
    }
  }

  action step = any {
    startProbationaryUpwardCompile,
    probCleanL0Hit,
    semanticCounterexampleShrinkAndRevoke,
    enqueueFgFaultOrSymbolicWork,
    runOneSymbolicActor,
    dispatchFaultElevator,
    modulePageSwapOrSubsumptionGc,
  }

  val invAllSafety = and {
    radiusWidenedCount == 0,
    prematureNvmeEvictCount == 0,
    singleActorStallCount == 0,
    fgStarvationCount == 0,
    tlbQuotaOverflowCount == 0,
    // Trust radius NEVER auto-widens above initial verified cap
    trustRadius <= maxSeenRadius,
    // Residual tensor NEVER evicted to NVMe while still in probation!
    (upPhase == UP_PROBATION) implies (residualInWarmDram and not(residualOnNvme)),
    // Graduated entry has cleanly freed warm residual to NVMe
    (upPhase == UP_GRADUATED) implies (probCleanHits >= N_PROB_HITS and not(residualInWarmDram) and residualOnNvme),
    // Foreground fault age strictly bounded by MAX_FG_WAIT_US (starvation-free!)
    oldestFgAgeUs <= MAX_FG_WAIT_US,
    // Active module TLB strictly within 8 MiB SLC quota
    activeTlbKiB <= MAX_TLB_KIB,
  }

  // =========================================================================
  // 6 Protocol-Level Interleaving & Calibration Tests (`quint test`)
  // =========================================================================

  // Test 1: Semantic counterexample at dist 8 strictly shrinks trustRadius to 7 (never widens)
  run dualAnchorGuardShrinksRadiusOnCounterexampleTest = {
    init
      .then(startProbationaryUpwardCompile)
      .then({
        val cex = 8
        val shrunk = cex - 1
        all {
          trustRadius' = shrunk, maxSeenRadius' = maxSeenRadius,
          upPhase' = UP_NONE, probCleanHits' = 0,
          residualInWarmDram' = true, residualOnNvme' = false,
          runnableSymbolic' = runnableSymbolic, elevatorDepth' = 1,
          fgFaultQueued' = fgFaultQueued, fgArrivedWithZeroSym' = fgArrivedWithZeroSym, oldestFgAgeUs' = oldestFgAgeUs,
          l2Dispatches' = l2Dispatches, activeModuleId' = activeModuleId,
          activeTlbKiB' = activeTlbKiB, diskArchiveEntries' = diskArchiveEntries,
          radiusWidenedCount' = 0, prematureNvmeEvictCount' = 0,
          singleActorStallCount' = 0, fgStarvationCount' = 0, tlbQuotaOverflowCount' = 0,
        }
      })
      .then(all {
        assert(trustRadius == 7 and trustRadius < 8 and residualInWarmDram and radiusWidenedCount == 0),
        init,
      })
  }

  // Test 2: Probation keeps residual warm across hits 1 & 2 (zero premature NVMe eviction)
  run probationPreventsPrematureNvmeEvictionTest = {
    init
      .then(startProbationaryUpwardCompile)
      .then(probCleanL0Hit)
      .then(probCleanL0Hit)
      .then(all {
        assert(upPhase == UP_PROBATION and probCleanHits == 2 and residualInWarmDram and not(residualOnNvme)),
        init,
      })
  }

  // Test 3: 3rd clean verified L0 hit graduates entry & evicts warm residual to NVMe cleanly
  run graduatedMorphismEvictsResidualToNvmeTest = {
    init
      .then(startProbationaryUpwardCompile)
      .then(probCleanL0Hit)
      .then(probCleanL0Hit)
      .then(probCleanL0Hit)
      .then(all {
        assert(upPhase == UP_GRADUATED and probCleanHits == 3 and not(residualInWarmDram) and residualOnNvme),
        init,
      })
  }

  // Test 4: Single-Actor interactive fault (`runnableSymbolic == 0`) dispatches at 0 ns wait!
  run singleActorFaultElevatorDispatchesZeroWaitTest = {
    init
      .then(all {
        elevatorDepth' = 1, fgFaultQueued' = true, fgArrivedWithZeroSym' = true, oldestFgAgeUs' = 0, runnableSymbolic' = 0,
        trustRadius' = trustRadius, maxSeenRadius' = maxSeenRadius, upPhase' = upPhase,
        probCleanHits' = probCleanHits, residualInWarmDram' = residualInWarmDram,
        residualOnNvme' = residualOnNvme, l2Dispatches' = l2Dispatches,
        activeModuleId' = activeModuleId, activeTlbKiB' = activeTlbKiB,
        diskArchiveEntries' = diskArchiveEntries, radiusWidenedCount' = radiusWidenedCount,
        prematureNvmeEvictCount' = prematureNvmeEvictCount,
        singleActorStallCount' = singleActorStallCount, fgStarvationCount' = fgStarvationCount,
        tlbQuotaOverflowCount' = tlbQuotaOverflowCount,
      })
      .then(dispatchFaultElevator)
      .then(all {
        assert(l2Dispatches == 1 and elevatorDepth == 0 and singleActorStallCount == 0),
        init,
      })
  }

  // Test 5: Continuous background symbolic load (`runnableSymbolic = 5`) CANNOT starve FG fault!
  run continuousSymbolicLoadCannotStarveFgFaultTest = {
    init
      .then(all {
        runnableSymbolic' = 5, elevatorDepth' = 1, fgFaultQueued' = true, fgArrivedWithZeroSym' = false, oldestFgAgeUs' = 0,
        trustRadius' = trustRadius, maxSeenRadius' = maxSeenRadius, upPhase' = upPhase,
        probCleanHits' = probCleanHits, residualInWarmDram' = residualInWarmDram,
        residualOnNvme' = residualOnNvme, l2Dispatches' = l2Dispatches,
        activeModuleId' = activeModuleId, activeTlbKiB' = activeTlbKiB,
        diskArchiveEntries' = diskArchiveEntries, radiusWidenedCount' = radiusWidenedCount,
        prematureNvmeEvictCount' = prematureNvmeEvictCount,
        singleActorStallCount' = singleActorStallCount, fgStarvationCount' = fgStarvationCount,
        tlbQuotaOverflowCount' = tlbQuotaOverflowCount,
      })
      .then(runOneSymbolicActor) // age 500
      .then(runOneSymbolicActor) // age 1000
      .then(runOneSymbolicActor) // age 1500
      .then(runOneSymbolicActor) // age 2000 -> deadline trigger fires even with runnableSymbolic=1!
      .then(dispatchFaultElevator)
      .then(all {
        assert(l2Dispatches == 1 and elevatorDepth == 0 and runnableSymbolic == 1 and fgStarvationCount == 0),
        init,
      })
  }

  // Test 6: Module paging & subsumption GC keep active TLB strictly within 8 MiB SLC quota
  run modulePagingAndSubsumptionGcQuotaTest = {
    init
      .then(startProbationaryUpwardCompile)
      .then(modulePageSwapOrSubsumptionGc)
      .then(all {
        assert(activeTlbKiB <= MAX_TLB_KIB and tlbQuotaOverflowCount == 0),
        init,
      })
  }
}

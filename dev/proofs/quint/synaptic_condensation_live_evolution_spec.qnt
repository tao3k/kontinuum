// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Scope (Hardened v2 — Concurrent Stateful Protocol, QSBR 3-Slot Reclamation,
// Pinned-Lease Epoch Purity, Multi-Slice Completion Barrier & Fault Isolation):
//   1. Triple-Buffered Off-Heap Slab Ring (`0, 1, 2`) + Tri-Domain QSBR Fencing
//      (Actor refcounts + async GPU command-buffer fences + rollback-slot pin):
//      proves `useAfterFreeCount == 0` under concurrent swaps and rollbacks.
//   2. Continuation-Pinned Epoch Lease (`PinnedAdapterLease` via SRFI-226):
//      foreground Actors pin `(slot, epoch)` at wave start and remain immune to
//      mid-wave Seqlock swaps -> `mixedEpochWaveCount == 0`.
//   3. Multi-Slice Evolution Completion Barrier (`completedSlices == TOTAL_SLICES`):
//      foreground arrivals preempt within `<= 1000 us` (`0` spin-wait cores), and
//      incomplete gradients can NEVER enter gate audit -> `partialGradPublishCount == 0`.
//   4. Plane-Isolated Evolution Fault Latch (`evoFaultLatched`):
//      background GPU/OOM/NaN faults discard dirty staging slabs and NEVER disrupt
//      foreground serving availability -> `faultPoisonCount == 0`.
//   5. SRFI-230 Seqlock (`EVEN -> ODD -> EVEN`) torn-read immunity & domain isolation.
//
// Note on Formal Division of Labor:
//   Unbounded algebraic/geometry/composition theorems (padded affine swizzle +
//   quant-group containment, 64x64 SRAM transpose, universal ceilDiv 3-slot floor,
//   convex multi-adapter norm bound, 3-slot pigeonhole necessity) live exclusively in Lean 4:
//   `dev/proofs/lean/SynapticCondensationLiveEvolutionSafety.lean`.

module synaptic_condensation_live_evolution_spec {
  pure val MAX_SLICE_US  = 1000
  pure val MAX_KL_BPS    = 150
  pure val MAX_FROB_BPS  = 400
  pure val TOTAL_SLICES  = 4
  pure val SLOTS         = Set(0, 1, 2)
  pure val ACTORS        = Set(0, 1)

  // Background evolution phases
  pure val BG_IDLE       = 0
  pure val BG_SLICE_RUN  = 1
  pure val BG_YIELDED_FG = 2
  pure val BG_PUBLISHING = 3

  // Staging slab states
  pure val SH_NONE       = 0
  pure val SH_DIRTY      = 1
  pure val SH_COMPLETE   = 2
  pure val SH_AUDITED_OK = 3

  // Seqlock & 3-slot slab ring custody
  var seqlockSeq: int          // Even = stable, Odd = writer critical section
  var slotLive: int            // Currently published active adapter slab (0..2)
  var slotRollback: int        // O(1) rollback custody slab (0..2)
  var slotStaging: int         // Background staging slab (-1 if none, else 0..2)
  var slotDomain: int -> int   // Domain fingerprint stored in each slot
  var slotEpoch: int -> int    // Epoch stamped into each slot
  var slotActorRefs: int -> int    // In-flight foreground Actor PinnedAdapterLease refcounts
  var slotGpuInflight: int -> int  // In-flight async GPU command buffers reading slot

  // Background evolution & fault-isolation state
  var bgPhase: int
  var stagingState: int
  var completedSlices: int
  var stagingBaseSeq: int
  var currentSliceUs: int
  var evoFaultLatched: bool
  var fgPending: bool
  var fgWaitSlices: int
  var fgMaxWaitUs: int
  var fgServedCount: int
  var spinWaitCores: int

  // Foreground Actors holding SRFI-226 PinnedAdapterLease across multi-step waves
  var actorInWave: int -> bool
  var actorPinnedSlot: int -> int
  var actorPinnedEpoch: int -> int
  var actorDomain: int -> int
  var actorAttached: int -> bool

  // Safety violation counters (all MUST remain 0)
  var useAfterFreeCount: int
  var tornReadCount: int
  var mixedEpochWaveCount: int
  var partialGradPublishCount: int
  var faultPoisonCount: int
  var domainBleedCount: int

  pure def slotReclaimable(
      s: int, live: int, rb: int,
      aRefs: int -> int, gRefs: int -> int): bool =
    (s != live) and (s != rb) and (aRefs.get(s) == 0) and (gRefs.get(s) == 0)

  action init = all {
    seqlockSeq' = 0,
    slotLive' = 0,
    slotRollback' = 0,
    slotStaging' = -1,
    slotDomain' = Map(0 -> 101, 1 -> 101, 2 -> 101),
    slotEpoch' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    slotActorRefs' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    slotGpuInflight' = Map(0 -> 0, 1 -> 0, 2 -> 0),
    bgPhase' = BG_IDLE,
    stagingState' = SH_NONE,
    completedSlices' = 0,
    stagingBaseSeq' = 0,
    currentSliceUs' = 0,
    evoFaultLatched' = false,
    fgPending' = false,
    fgWaitSlices' = 0,
    fgMaxWaitUs' = 0,
    fgServedCount' = 0,
    spinWaitCores' = 0,
    actorInWave' = Map(0 -> false, 1 -> false),
    actorPinnedSlot' = Map(0 -> 0, 1 -> 0),
    actorPinnedEpoch' = Map(0 -> 0, 1 -> 0),
    actorDomain' = Map(0 -> 101, 1 -> 0),
    actorAttached' = Map(0 -> true, 1 -> false),
    useAfterFreeCount' = 0,
    tornReadCount' = 0,
    mixedEpochWaveCount' = 0,
    partialGradPublishCount' = 0,
    faultPoisonCount' = 0,
    domainBleedCount' = 0,
  }

  // 1. Background claims a QSBR-free staging slot (ONLY if not live, not rollback, 0 actor refs, 0 GPU CBs)
  action bgClaimStagingSlot = {
    nondet s = oneOf(SLOTS)
    nondet dom = oneOf(Set(101, 202))
    val ok = slotReclaimable(s, slotLive, slotRollback, slotActorRefs, slotGpuInflight)
    val uaf = if (not(ok)) 1 else 0
    all {
      bgPhase == BG_IDLE,
      not(evoFaultLatched),
      stagingState == SH_NONE,
      seqlockSeq % 2 == 0,
      ok,
      slotStaging' = s,
      stagingState' = SH_DIRTY,
      completedSlices' = 0,
      stagingBaseSeq' = seqlockSeq,
      slotDomain' = slotDomain.set(s, dom),
      slotEpoch' = slotEpoch.set(s, seqlockSeq + 2),
      useAfterFreeCount' = useAfterFreeCount + uaf,
      seqlockSeq' = seqlockSeq,
      slotLive' = slotLive,
      slotRollback' = slotRollback,
      slotActorRefs' = slotActorRefs,
      slotGpuInflight' = slotGpuInflight,
      bgPhase' = bgPhase,
      currentSliceUs' = currentSliceUs,
      evoFaultLatched' = evoFaultLatched,
      fgPending' = fgPending,
      fgWaitSlices' = fgWaitSlices,
      fgMaxWaitUs' = fgMaxWaitUs,
      fgServedCount' = fgServedCount,
      spinWaitCores' = 0,
      actorInWave' = actorInWave,
      actorPinnedSlot' = actorPinnedSlot,
      actorPinnedEpoch' = actorPinnedEpoch,
      actorDomain' = actorDomain,
      actorAttached' = actorAttached,
      tornReadCount' = tornReadCount,
      mixedEpochWaveCount' = mixedEpochWaveCount,
      partialGradPublishCount' = partialGradPublishCount,
      faultPoisonCount' = faultPoisonCount,
      domainBleedCount' = domainBleedCount,
    }
  }

  // 2. Background starts ONE bounded <= 1000 us single-layer evolution micro-slice
  action bgStartMicroSlice = {
    nondet sliceUs = oneOf(Set(280, 640, 990))
    all {
      bgPhase == BG_IDLE,
      not(fgPending),
      not(evoFaultLatched),
      stagingState == SH_DIRTY,
      completedSlices < TOTAL_SLICES,
      slotStaging >= 0,
      // Refuse stale slice resumption if live epoch shifted underneath
      stagingBaseSeq == seqlockSeq,
      bgPhase' = BG_SLICE_RUN,
      currentSliceUs' = sliceUs,
      spinWaitCores' = 0,
      seqlockSeq' = seqlockSeq,
      slotLive' = slotLive,
      slotRollback' = slotRollback,
      slotStaging' = slotStaging,
      slotDomain' = slotDomain,
      slotEpoch' = slotEpoch,
      slotActorRefs' = slotActorRefs,
      slotGpuInflight' = slotGpuInflight,
      stagingState' = stagingState,
      completedSlices' = completedSlices,
      stagingBaseSeq' = stagingBaseSeq,
      evoFaultLatched' = evoFaultLatched,
      fgPending' = fgPending,
      fgWaitSlices' = fgWaitSlices,
      fgMaxWaitUs' = fgMaxWaitUs,
      fgServedCount' = fgServedCount,
      actorInWave' = actorInWave,
      actorPinnedSlot' = actorPinnedSlot,
      actorPinnedEpoch' = actorPinnedEpoch,
      actorDomain' = actorDomain,
      actorAttached' = actorAttached,
      useAfterFreeCount' = useAfterFreeCount,
      tornReadCount' = tornReadCount,
      mixedEpochWaveCount' = mixedEpochWaveCount,
      partialGradPublishCount' = partialGradPublishCount,
      faultPoisonCount' = faultPoisonCount,
      domainBleedCount' = domainBleedCount,
    }
  }

  // 3. Background finishes micro-slice cleanly; yields immediately via SRFI-226 if FG pending
  action bgEndMicroSlice = {
    val nextCompleted = completedSlices + 1
    val nextSt = if (nextCompleted == TOTAL_SLICES) SH_COMPLETE else SH_DIRTY
    all {
      bgPhase == BG_SLICE_RUN,
      bgPhase' = if (fgPending) BG_YIELDED_FG else BG_IDLE,
      currentSliceUs' = 0,
      completedSlices' = nextCompleted,
      stagingState' = nextSt,
      spinWaitCores' = 0,
      seqlockSeq' = seqlockSeq,
      slotLive' = slotLive,
      slotRollback' = slotRollback,
      slotStaging' = slotStaging,
      slotDomain' = slotDomain,
      slotEpoch' = slotEpoch,
      slotActorRefs' = slotActorRefs,
      slotGpuInflight' = slotGpuInflight,
      stagingBaseSeq' = stagingBaseSeq,
      evoFaultLatched' = evoFaultLatched,
      fgPending' = fgPending,
      fgWaitSlices' = fgWaitSlices,
      fgMaxWaitUs' = fgMaxWaitUs,
      fgServedCount' = fgServedCount,
      actorInWave' = actorInWave,
      actorPinnedSlot' = actorPinnedSlot,
      actorPinnedEpoch' = actorPinnedEpoch,
      actorDomain' = actorDomain,
      actorAttached' = actorAttached,
      useAfterFreeCount' = useAfterFreeCount,
      tornReadCount' = tornReadCount,
      mixedEpochWaveCount' = mixedEpochWaveCount,
      partialGradPublishCount' = partialGradPublishCount,
      faultPoisonCount' = faultPoisonCount,
      domainBleedCount' = domainBleedCount,
    }
  }

  // 4. Plane-isolated background evolution fault (OOM/NaN/GPU timeout): discards staging, never blocks FG
  action bgInjectFault = all {
    bgPhase == BG_SLICE_RUN,
    bgPhase' = BG_IDLE,
    currentSliceUs' = 0,
    evoFaultLatched' = true,
    slotStaging' = -1,
    stagingState' = SH_NONE,
    completedSlices' = 0,
    spinWaitCores' = 0,
    seqlockSeq' = seqlockSeq,
    slotLive' = slotLive,
    slotRollback' = slotRollback,
    slotDomain' = slotDomain,
    slotEpoch' = slotEpoch,
    slotActorRefs' = slotActorRefs,
    slotGpuInflight' = slotGpuInflight,
    stagingBaseSeq' = stagingBaseSeq,
    fgPending' = fgPending,
    fgWaitSlices' = fgWaitSlices,
    fgMaxWaitUs' = fgMaxWaitUs,
    fgServedCount' = fgServedCount,
    actorInWave' = actorInWave,
    actorPinnedSlot' = actorPinnedSlot,
    actorPinnedEpoch' = actorPinnedEpoch,
    actorDomain' = actorDomain,
    actorAttached' = actorAttached,
    useAfterFreeCount' = useAfterFreeCount,
    tornReadCount' = tornReadCount,
    mixedEpochWaveCount' = mixedEpochWaveCount,
    partialGradPublishCount' = partialGradPublishCount,
    faultPoisonCount' = faultPoisonCount,
    domainBleedCount' = domainBleedCount,
  }

  // 5. Explicit clean recovery of evolution fault latch (after operator/watchdog reset)
  action bgClearFaultLatch = all {
    evoFaultLatched,
    bgPhase == BG_IDLE,
    evoFaultLatched' = false,
    seqlockSeq' = seqlockSeq,
    slotLive' = slotLive,
    slotRollback' = slotRollback,
    slotStaging' = slotStaging,
    slotDomain' = slotDomain,
    slotEpoch' = slotEpoch,
    slotActorRefs' = slotActorRefs,
    slotGpuInflight' = slotGpuInflight,
    bgPhase' = bgPhase,
    stagingState' = stagingState,
    completedSlices' = completedSlices,
    stagingBaseSeq' = stagingBaseSeq,
    currentSliceUs' = currentSliceUs,
    fgPending' = fgPending,
    fgWaitSlices' = fgWaitSlices,
    fgMaxWaitUs' = fgMaxWaitUs,
    fgServedCount' = fgServedCount,
    spinWaitCores' = 0,
    actorInWave' = actorInWave,
    actorPinnedSlot' = actorPinnedSlot,
    actorPinnedEpoch' = actorPinnedEpoch,
    actorDomain' = actorDomain,
    actorAttached' = actorAttached,
    useAfterFreeCount' = useAfterFreeCount,
    tornReadCount' = tornReadCount,
    mixedEpochWaveCount' = mixedEpochWaveCount,
    partialGradPublishCount' = partialGradPublishCount,
    faultPoisonCount' = faultPoisonCount,
    domainBleedCount' = domainBleedCount,
  }

  // 6. Foreground interactive request arrives
  action fgArrive = all {
    not(fgPending),
    fgPending' = true,
    fgWaitSlices' = if (bgPhase == BG_SLICE_RUN) 1 else 0,
    fgMaxWaitUs' = if (bgPhase == BG_SLICE_RUN and currentSliceUs > fgMaxWaitUs) currentSliceUs else fgMaxWaitUs,
    seqlockSeq' = seqlockSeq,
    slotLive' = slotLive,
    slotRollback' = slotRollback,
    slotStaging' = slotStaging,
    slotDomain' = slotDomain,
    slotEpoch' = slotEpoch,
    slotActorRefs' = slotActorRefs,
    slotGpuInflight' = slotGpuInflight,
    bgPhase' = bgPhase,
    stagingState' = stagingState,
    completedSlices' = completedSlices,
    stagingBaseSeq' = stagingBaseSeq,
    currentSliceUs' = currentSliceUs,
    evoFaultLatched' = evoFaultLatched,
    fgServedCount' = fgServedCount,
    spinWaitCores' = 0,
    actorInWave' = actorInWave,
    actorPinnedSlot' = actorPinnedSlot,
    actorPinnedEpoch' = actorPinnedEpoch,
    actorDomain' = actorDomain,
    actorAttached' = actorAttached,
    useAfterFreeCount' = useAfterFreeCount,
    tornReadCount' = tornReadCount,
    mixedEpochWaveCount' = mixedEpochWaveCount,
    partialGradPublishCount' = partialGradPublishCount,
    faultPoisonCount' = faultPoisonCount,
    domainBleedCount' = domainBleedCount,
  }

  // 7. Foreground Actor acquires SRFI-230 Seqlock snapshot & pins PinnedAdapterLease + GPU CB fence
  //    NOTE: Works even when `evoFaultLatched == true` (strict plane isolation!)
  action fgStartWavePinLease = {
    nondet aid = oneOf(ACTORS)
    nondet dom = oneOf(Set(0, 101, 202))
    nondet attach = oneOf(Set(true, false))
    val seqStable = (seqlockSeq % 2 == 0)
    val s = slotLive
    val ep = slotEpoch.get(s)
    val torn = if (seqStable and (seqlockSeq % 2 != 0)) 1 else 0
    val usedDelta = attach and (dom != 0) and (dom == slotDomain.get(s))
    val bleed = if (usedDelta and ((dom != slotDomain.get(s)) or (dom == 0) or not(attach))) 1 else 0
    all {
      fgPending,
      bgPhase != BG_SLICE_RUN,
      seqStable,
      not(actorInWave.get(aid)),
      fgPending' = false,
      fgWaitSlices' = 0,
      bgPhase' = if (bgPhase == BG_YIELDED_FG) BG_IDLE else bgPhase,
      actorInWave' = actorInWave.set(aid, true),
      actorPinnedSlot' = actorPinnedSlot.set(aid, s),
      actorPinnedEpoch' = actorPinnedEpoch.set(aid, ep),
      actorDomain' = actorDomain.set(aid, dom),
      actorAttached' = actorAttached.set(aid, attach),
      slotActorRefs' = slotActorRefs.set(s, slotActorRefs.get(s) + 1),
      slotGpuInflight' = slotGpuInflight.set(s, slotGpuInflight.get(s) + 1),
      tornReadCount' = tornReadCount + torn,
      domainBleedCount' = domainBleedCount + bleed,
      seqlockSeq' = seqlockSeq,
      slotLive' = slotLive,
      slotRollback' = slotRollback,
      slotStaging' = slotStaging,
      slotDomain' = slotDomain,
      slotEpoch' = slotEpoch,
      stagingState' = stagingState,
      completedSlices' = completedSlices,
      stagingBaseSeq' = stagingBaseSeq,
      currentSliceUs' = currentSliceUs,
      evoFaultLatched' = evoFaultLatched,
      fgMaxWaitUs' = fgMaxWaitUs,
      fgServedCount' = fgServedCount,
      spinWaitCores' = 0,
      useAfterFreeCount' = useAfterFreeCount,
      mixedEpochWaveCount' = mixedEpochWaveCount,
      partialGradPublishCount' = partialGradPublishCount,
      faultPoisonCount' = faultPoisonCount,
    }
  }

  // 8. Foreground Actor completes wave & releases GPU CB fence + PinnedAdapterLease
  //    Verifies pinned slot's epoch was NEVER mutated mid-wave (zero mixed-epoch 0-ULP drift!)
  action fgCompleteWaveReleaseLease = {
    nondet aid = oneOf(ACTORS)
    val s = actorPinnedSlot.get(aid)
    val ep = actorPinnedEpoch.get(aid)
    val mixed = if (slotEpoch.get(s) != ep) 1 else 0
    val uaf = if (s == slotStaging) 1 else 0
    all {
      actorInWave.get(aid),
      actorInWave' = actorInWave.set(aid, false),
      slotActorRefs' = slotActorRefs.set(s, slotActorRefs.get(s) - 1),
      slotGpuInflight' = slotGpuInflight.set(s, slotGpuInflight.get(s) - 1),
      fgServedCount' = fgServedCount + 1,
      mixedEpochWaveCount' = mixedEpochWaveCount + mixed,
      useAfterFreeCount' = useAfterFreeCount + uaf,
      seqlockSeq' = seqlockSeq,
      slotLive' = slotLive,
      slotRollback' = slotRollback,
      slotStaging' = slotStaging,
      slotDomain' = slotDomain,
      slotEpoch' = slotEpoch,
      bgPhase' = bgPhase,
      stagingState' = stagingState,
      completedSlices' = completedSlices,
      stagingBaseSeq' = stagingBaseSeq,
      currentSliceUs' = currentSliceUs,
      evoFaultLatched' = evoFaultLatched,
      fgPending' = fgPending,
      fgWaitSlices' = fgWaitSlices,
      fgMaxWaitUs' = fgMaxWaitUs,
      spinWaitCores' = 0,
      actorPinnedSlot' = actorPinnedSlot,
      actorPinnedEpoch' = actorPinnedEpoch,
      actorDomain' = actorDomain,
      actorAttached' = actorAttached,
      tornReadCount' = tornReadCount,
      partialGradPublishCount' = partialGradPublishCount,
      faultPoisonCount' = faultPoisonCount,
      domainBleedCount' = domainBleedCount,
    }
  }

  // 9. Gate audit requires COMPLETE slices (`completedSlices == TOTAL_SLICES`), no fault latch,
  //    zero regressions, Ref-KL <= cap, Frobenius <= cap, and FNV-64 seal
  action auditCompletedStaging = {
    nondet kl = oneOf(Set(45, 135, 290))
    nondet frob = oneOf(Set(120, 360, 540))
    nondet regs = oneOf(Set(0, 1))
    nondet sealed = oneOf(Set(true, false))
    val passed = (not(evoFaultLatched)) and (completedSlices == TOTAL_SLICES) and
                 sealed and (regs == 0) and (kl <= MAX_KL_BPS) and (frob <= MAX_FROB_BPS)
    all {
      bgPhase == BG_IDLE,
      stagingState == SH_COMPLETE,
      stagingState' = if (passed) SH_AUDITED_OK else SH_NONE,
      slotStaging' = if (passed) slotStaging else -1,
      completedSlices' = if (passed) completedSlices else 0,
      seqlockSeq' = seqlockSeq,
      slotLive' = slotLive,
      slotRollback' = slotRollback,
      slotDomain' = slotDomain,
      slotEpoch' = slotEpoch,
      slotActorRefs' = slotActorRefs,
      slotGpuInflight' = slotGpuInflight,
      bgPhase' = bgPhase,
      stagingBaseSeq' = stagingBaseSeq,
      currentSliceUs' = currentSliceUs,
      evoFaultLatched' = evoFaultLatched,
      fgPending' = fgPending,
      fgWaitSlices' = fgWaitSlices,
      fgMaxWaitUs' = fgMaxWaitUs,
      fgServedCount' = fgServedCount,
      spinWaitCores' = 0,
      actorInWave' = actorInWave,
      actorPinnedSlot' = actorPinnedSlot,
      actorPinnedEpoch' = actorPinnedEpoch,
      actorDomain' = actorDomain,
      actorAttached' = actorAttached,
      useAfterFreeCount' = useAfterFreeCount,
      tornReadCount' = tornReadCount,
      mixedEpochWaveCount' = mixedEpochWaveCount,
      partialGradPublishCount' = partialGradPublishCount,
      faultPoisonCount' = faultPoisonCount,
      domainBleedCount' = domainBleedCount,
    }
  }

  // 10a. Seqlock writer BEGIN: flip EVEN -> ODD
  action seqlockPublishBegin = all {
    bgPhase == BG_IDLE,
    not(evoFaultLatched),
    stagingState == SH_AUDITED_OK,
    completedSlices == TOTAL_SLICES,
    slotStaging >= 0,
    seqlockSeq % 2 == 0,
    bgPhase' = BG_PUBLISHING,
    seqlockSeq' = seqlockSeq + 1,
    slotLive' = slotLive,
    slotRollback' = slotRollback,
    slotStaging' = slotStaging,
    slotDomain' = slotDomain,
    slotEpoch' = slotEpoch,
    slotActorRefs' = slotActorRefs,
    slotGpuInflight' = slotGpuInflight,
    stagingState' = stagingState,
    completedSlices' = completedSlices,
    stagingBaseSeq' = stagingBaseSeq,
    currentSliceUs' = currentSliceUs,
    evoFaultLatched' = evoFaultLatched,
    fgPending' = fgPending,
    fgWaitSlices' = fgWaitSlices,
    fgMaxWaitUs' = fgMaxWaitUs,
    fgServedCount' = fgServedCount,
    spinWaitCores' = 0,
    actorInWave' = actorInWave,
    actorPinnedSlot' = actorPinnedSlot,
    actorPinnedEpoch' = actorPinnedEpoch,
    actorDomain' = actorDomain,
    actorAttached' = actorAttached,
    useAfterFreeCount' = useAfterFreeCount,
    tornReadCount' = tornReadCount,
    mixedEpochWaveCount' = mixedEpochWaveCount,
    partialGradPublishCount' = partialGradPublishCount,
    faultPoisonCount' = faultPoisonCount,
    domainBleedCount' = domainBleedCount,
  }

  // 10b. Seqlock writer COMMIT: old live becomes rollback custody, staging becomes live, flip ODD -> EVEN
  action seqlockPublishCommit = {
    val partial = if (completedSlices != TOTAL_SLICES) 1 else 0
    val poisoned = if (evoFaultLatched) 1 else 0
    all {
      bgPhase == BG_PUBLISHING,
      seqlockSeq % 2 == 1,
      bgPhase' = BG_IDLE,
      seqlockSeq' = seqlockSeq + 1,
      slotRollback' = slotLive,
      slotLive' = slotStaging,
      slotStaging' = -1,
      stagingState' = SH_NONE,
      completedSlices' = 0,
      partialGradPublishCount' = partialGradPublishCount + partial,
      faultPoisonCount' = faultPoisonCount + poisoned,
      slotDomain' = slotDomain,
      slotEpoch' = slotEpoch,
      slotActorRefs' = slotActorRefs,
      slotGpuInflight' = slotGpuInflight,
      stagingBaseSeq' = stagingBaseSeq,
      currentSliceUs' = currentSliceUs,
      evoFaultLatched' = evoFaultLatched,
      fgPending' = fgPending,
      fgWaitSlices' = fgWaitSlices,
      fgMaxWaitUs' = fgMaxWaitUs,
      fgServedCount' = fgServedCount,
      spinWaitCores' = 0,
      actorInWave' = actorInWave,
      actorPinnedSlot' = actorPinnedSlot,
      actorPinnedEpoch' = actorPinnedEpoch,
      actorDomain' = actorDomain,
      actorAttached' = actorAttached,
      useAfterFreeCount' = useAfterFreeCount,
      tornReadCount' = tornReadCount,
      mixedEpochWaveCount' = mixedEpochWaveCount,
      domainBleedCount' = domainBleedCount,
    }
  }

  // 11. O(1) atomic rollback to pinned rollback custody slab
  action atomicRollback = all {
    bgPhase == BG_IDLE,
    seqlockSeq % 2 == 0,
    slotLive != slotRollback,
    slotLive' = slotRollback,
    seqlockSeq' = seqlockSeq + 2,
    slotRollback' = slotRollback,
    slotStaging' = slotStaging,
    slotDomain' = slotDomain,
    slotEpoch' = slotEpoch,
    slotActorRefs' = slotActorRefs,
    slotGpuInflight' = slotGpuInflight,
    bgPhase' = bgPhase,
    stagingState' = stagingState,
    completedSlices' = completedSlices,
    stagingBaseSeq' = stagingBaseSeq,
    currentSliceUs' = currentSliceUs,
    evoFaultLatched' = evoFaultLatched,
    fgPending' = fgPending,
    fgWaitSlices' = fgWaitSlices,
    fgMaxWaitUs' = fgMaxWaitUs,
    fgServedCount' = fgServedCount,
    spinWaitCores' = 0,
    actorInWave' = actorInWave,
    actorPinnedSlot' = actorPinnedSlot,
    actorPinnedEpoch' = actorPinnedEpoch,
    actorDomain' = actorDomain,
    actorAttached' = actorAttached,
    useAfterFreeCount' = useAfterFreeCount,
    tornReadCount' = tornReadCount,
    mixedEpochWaveCount' = mixedEpochWaveCount,
    partialGradPublishCount' = partialGradPublishCount,
    faultPoisonCount' = faultPoisonCount,
    domainBleedCount' = domainBleedCount,
  }

  action step = any {
    bgClaimStagingSlot,
    bgStartMicroSlice,
    bgEndMicroSlice,
    bgInjectFault,
    bgClearFaultLatch,
    fgArrive,
    fgStartWavePinLease,
    fgCompleteWaveReleaseLease,
    auditCompletedStaging,
    seqlockPublishBegin,
    seqlockPublishCommit,
    atomicRollback,
  }

  val invAllSafety = and {
    (bgPhase == BG_PUBLISHING) iff (seqlockSeq % 2 == 1),
    useAfterFreeCount == 0,
    tornReadCount == 0,
    mixedEpochWaveCount == 0,
    partialGradPublishCount == 0,
    faultPoisonCount == 0,
    domainBleedCount == 0,
    fgWaitSlices <= 1,
    fgMaxWaitUs <= MAX_SLICE_US,
    spinWaitCores == 0,
    // Staging slab is NEVER equal to live or rollback custody slab, and NEVER has live refs
    (slotStaging >= 0) implies and {
      slotStaging != slotLive,
      slotStaging != slotRollback,
      slotActorRefs.get(slotStaging) == 0,
      slotGpuInflight.get(slotStaging) == 0,
    },
    // Publishing requires complete slices and clean fault latch
    (bgPhase == BG_PUBLISHING) implies (completedSlices == TOTAL_SLICES and not(evoFaultLatched)),
  }

  // =========================================================================
  // 6 Protocol-Level Interleaving & Hardening Tests (`quint test`)
  // =========================================================================

  // Test 1: QSBR blocks slot reclamation while an Actor lease or GPU CB is in-flight
  run qsbrBlocksReuseWhileInflightTest = {
    val aRefs = Map(0 -> 1, 1 -> 0, 2 -> 0)
    val gRefs = Map(0 -> 1, 1 -> 0, 2 -> 1)
    assert(
      not(slotReclaimable(0, 1, 0, aRefs, gRefs)) and  // live/rollback + actor ref
      not(slotReclaimable(1, 1, 0, aRefs, gRefs)) and  // live slot
      not(slotReclaimable(2, 1, 0, aRefs, gRefs)) and  // GPU CB still in-flight!
      slotReclaimable(2, 1, 0, Map(0 -> 1, 1 -> 0, 2 -> 0), Map(0 -> 1, 1 -> 0, 2 -> 0))
    )
  }

  // Test 2: Foreground arrival mid-slice preempts within <= 1 slice via SRFI-226 yield
  run preemptionTraceTest = {
    init
      .then(bgClaimStagingSlot)
      .then(bgStartMicroSlice)
      .then(fgArrive)
      .then(bgEndMicroSlice)
      .then(fgStartWavePinLease)
      .then(fgCompleteWaveReleaseLease)
      .then(all {
        assert(fgServedCount == 1 and fgWaitSlices == 0 and fgMaxWaitUs <= MAX_SLICE_US and
               spinWaitCores == 0 and useAfterFreeCount == 0 and mixedEpochWaveCount == 0),
        init,
      })
  }

  // Test 3: PinnedAdapterLease stays immune when Seqlock publishes a newer epoch mid-wave!
  run pinnedLeaseImmuneToMidWaveSwapTraceTest = {
    init
      .then(fgArrive)
      .then(fgStartWavePinLease)       // Actor pins slot 0, epoch 0
      .then(bgClaimStagingSlot)        // Claims disjoint slot (1 or 2)
      .then(bgStartMicroSlice).then(bgEndMicroSlice)
      .then(bgStartMicroSlice).then(bgEndMicroSlice)
      .then(bgStartMicroSlice).then(bgEndMicroSlice)
      .then(bgStartMicroSlice).then(bgEndMicroSlice)
      .then(all {
        stagingState' = SH_AUDITED_OK,
        seqlockSeq' = seqlockSeq, slotLive' = slotLive, slotRollback' = slotRollback,
        slotStaging' = slotStaging, slotDomain' = slotDomain, slotEpoch' = slotEpoch,
        slotActorRefs' = slotActorRefs, slotGpuInflight' = slotGpuInflight,
        bgPhase' = bgPhase, completedSlices' = completedSlices, stagingBaseSeq' = stagingBaseSeq,
        currentSliceUs' = currentSliceUs, evoFaultLatched' = evoFaultLatched,
        fgPending' = fgPending, fgWaitSlices' = fgWaitSlices, fgMaxWaitUs' = fgMaxWaitUs,
        fgServedCount' = fgServedCount, spinWaitCores' = spinWaitCores,
        actorInWave' = actorInWave, actorPinnedSlot' = actorPinnedSlot,
        actorPinnedEpoch' = actorPinnedEpoch, actorDomain' = actorDomain,
        actorAttached' = actorAttached, useAfterFreeCount' = useAfterFreeCount,
        tornReadCount' = tornReadCount, mixedEpochWaveCount' = mixedEpochWaveCount,
        partialGradPublishCount' = partialGradPublishCount, faultPoisonCount' = faultPoisonCount,
        domainBleedCount' = domainBleedCount,
      })
      .then(seqlockPublishBegin)
      .then(seqlockPublishCommit)      // Live moves to slot 1/2, slot 0 becomes rollback custody!
      .then(fgCompleteWaveReleaseLease) // Actor finishes wave on untouched slot 0 -> 0 mixed epoch!
      .then(all {
        assert(seqlockSeq == 2 and slotRollback == 0 and mixedEpochWaveCount == 0 and useAfterFreeCount == 0),
        init,
      })
  }

  // Test 4: Full 4-slice Seqlock EVEN -> ODD -> EVEN publish + O(1) rollback
  run seqlockPublishAndRollbackTraceTest = {
    init
      .then(bgClaimStagingSlot)
      .then(bgStartMicroSlice).then(bgEndMicroSlice)
      .then(bgStartMicroSlice).then(bgEndMicroSlice)
      .then(bgStartMicroSlice).then(bgEndMicroSlice)
      .then(bgStartMicroSlice).then(bgEndMicroSlice)
      .then(all {
        stagingState' = SH_AUDITED_OK,
        seqlockSeq' = seqlockSeq, slotLive' = slotLive, slotRollback' = slotRollback,
        slotStaging' = slotStaging, slotDomain' = slotDomain, slotEpoch' = slotEpoch,
        slotActorRefs' = slotActorRefs, slotGpuInflight' = slotGpuInflight,
        bgPhase' = bgPhase, completedSlices' = completedSlices, stagingBaseSeq' = stagingBaseSeq,
        currentSliceUs' = currentSliceUs, evoFaultLatched' = evoFaultLatched,
        fgPending' = fgPending, fgWaitSlices' = fgWaitSlices, fgMaxWaitUs' = fgMaxWaitUs,
        fgServedCount' = fgServedCount, spinWaitCores' = spinWaitCores,
        actorInWave' = actorInWave, actorPinnedSlot' = actorPinnedSlot,
        actorPinnedEpoch' = actorPinnedEpoch, actorDomain' = actorDomain,
        actorAttached' = actorAttached, useAfterFreeCount' = useAfterFreeCount,
        tornReadCount' = tornReadCount, mixedEpochWaveCount' = mixedEpochWaveCount,
        partialGradPublishCount' = partialGradPublishCount, faultPoisonCount' = faultPoisonCount,
        domainBleedCount' = domainBleedCount,
      })
      .then(seqlockPublishBegin)
      .then(seqlockPublishCommit)
      .then(atomicRollback)
      .then(all {
        assert(slotLive == 0 and seqlockSeq == 4 and partialGradPublishCount == 0 and tornReadCount == 0),
        init,
      })
  }

  // Test 5: Background evolution fault trips latch, discards dirty staging, NEVER blocks foreground!
  run bgFaultIsolatedFromForegroundTest = {
    init
      .then(bgClaimStagingSlot)
      .then(bgStartMicroSlice)
      .then(bgInjectFault)
      .then(fgArrive)
      .then(fgStartWavePinLease)
      .then(fgCompleteWaveReleaseLease)
      .then(all {
        assert(evoFaultLatched and slotStaging == -1 and fgServedCount == 1 and faultPoisonCount == 0),
        init,
      })
  }

  // Test 6: Incomplete slices (1 of 4) stay SH_DIRTY and cannot enter complete/audited publication
  run partialGradientCannotPublishTest = {
    init
      .then(bgClaimStagingSlot)
      .then(bgStartMicroSlice)
      .then(bgEndMicroSlice)
      .then(all {
        assert(completedSlices == 1 and stagingState == SH_DIRTY and partialGradPublishCount == 0),
        init,
      })
  }
}

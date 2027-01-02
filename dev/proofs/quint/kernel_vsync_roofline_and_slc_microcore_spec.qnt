// kernel_vsync_roofline_and_slc_microcore_spec.qnt
//
// Concurrent state-machine model for `Std.algorithms` (`+smooth-roofline`,
// `+residency-vm`, `+suffix-automaton`, `+ngram-engram`) and
// `Kernel.tile-pipeline` / `Kernel.tile-schedule` (`+roofline-tile-engine`,
// `looped-depth-ast`).
//
// Verifies:
//   - `[800, 1500] us` VSync Pareto clamping & `inFlight <= 2` cap
//   - Mandatory `No-Allocate` SLC bypass on L3 DRAM weight dispatches
//   - `<= 24 MiB` Kontinuum SLC partition (`<= 8 TLB + <= 4 Lattice + <= 12 LoopedCore`)
//   - Protected host UI SLC floor (`>= 8 MiB` on 32 MiB SLC)
//   - Tier-1 zero-DRAM suffix/engram drafting emitting 0 B DRAM weights

module kernel_vsync_roofline_and_slc_microcore_spec {

  // ---- Constants ----
  pure val VSYNC_US: int = 8333
  pure val MIN_SLICE_US: int = 800
  pure val MAX_SLICE_US: int = 1500
  pure val MAX_INFLIGHT: int = 2
  pure val TOTAL_SLC_MIB: int = 32
  pure val MAX_KONT_SLC_MIB: int = 24
  pure val MAX_TLB_MIB: int = 8
  pure val MAX_LATTICE_MIB: int = 4
  pure val MAX_LOOPED_CORE_MIB: int = 12
  pure val MIN_HOST_UI_SLC_MIB: int = 8

  // ---- State variables ----
  var tlbMiB: int
  var latticeMiB: int
  var loopedCoreMiB: int
  var hostUiSlcMiB: int

  var activeSliceUs: int
  var inFlight: int
  var frameGpuUsedUs: int
  var noAllocateEnabled: bool

  var tier1DraftHits: int
  var tier1DramBytes: int
  var loopedCoreHits: int
  var loopedCoreDramBytes: int
  var l3DramFaults: int

  // ---- Pure helper ----
  pure def clampSlice(req: int): int =
    if (req < MIN_SLICE_US) MIN_SLICE_US
    else if (req > MAX_SLICE_US) MAX_SLICE_US
    else req

  // ---- Initial state ----
  action init = all {
    tlbMiB' = 4,
    latticeMiB' = 2,
    loopedCoreMiB' = 10,
    hostUiSlcMiB' = TOTAL_SLC_MIB - 16,
    activeSliceUs' = 1000,
    inFlight' = 0,
    frameGpuUsedUs' = 0,
    noAllocateEnabled' = true,
    tier1DraftHits' = 0,
    tier1DramBytes' = 0,
    loopedCoreHits' = 0,
    loopedCoreDramBytes' = 0,
    l3DramFaults' = 0,
  }

  action unchangedCounters = all {
    tier1DraftHits' = tier1DraftHits,
    tier1DramBytes' = tier1DramBytes,
    loopedCoreHits' = loopedCoreHits,
    loopedCoreDramBytes' = loopedCoreDramBytes,
    l3DramFaults' = l3DramFaults,
  }

  action unchangedSlc = all {
    tlbMiB' = tlbMiB,
    latticeMiB' = latticeMiB,
    loopedCoreMiB' = loopedCoreMiB,
    hostUiSlcMiB' = hostUiSlcMiB,
  }

  // ---- Actions ----

  // 1. `+smooth-roofline` / `+roofline-tile-engine` updates target slice (clamped to [800, 1500])
  action tuneSliceUs(requestedUs: int): bool = {
    val clamped = clampSlice(requestedUs)
    all {
      activeSliceUs' = clamped,
      inFlight' = inFlight,
      frameGpuUsedUs' = frameGpuUsedUs,
      noAllocateEnabled' = noAllocateEnabled,
      unchangedSlc,
      unchangedCounters,
    }
  }

  // 2. `+residency-vm` adjusts SLC sub-partitions strictly inside 8/4/12 MiB caps
  action resizeSlcPartition(newTlb: int, newLat: int, newCore: int): bool = all {
    newTlb >= 0, newTlb <= MAX_TLB_MIB,
    newLat >= 0, newLat <= MAX_LATTICE_MIB,
    newCore >= 0, newCore <= MAX_LOOPED_CORE_MIB,
    newTlb + newLat + newCore <= MAX_KONT_SLC_MIB,
    tlbMiB' = newTlb,
    latticeMiB' = newLat,
    loopedCoreMiB' = newCore,
    hostUiSlcMiB' = TOTAL_SLC_MIB - (newTlb + newLat + newCore),
    activeSliceUs' = activeSliceUs,
    inFlight' = inFlight,
    frameGpuUsedUs' = frameGpuUsedUs,
    noAllocateEnabled' = noAllocateEnabled,
    unchangedCounters,
  }

  // 3. Tier-1 zero-DRAM draft via `+suffix-automaton` / `+ngram-engram`
  action runTier1ZeroDramDraft = all {
    tier1DraftHits' = tier1DraftHits + 1,
    tier1DramBytes' = tier1DramBytes, // strictly 0 B DRAM
    loopedCoreHits' = loopedCoreHits,
    loopedCoreDramBytes' = loopedCoreDramBytes,
    l3DramFaults' = l3DramFaults,
    activeSliceUs' = activeSliceUs,
    inFlight' = inFlight,
    frameGpuUsedUs' = frameGpuUsedUs,
    noAllocateEnabled' = noAllocateEnabled,
    unchangedSlc,
  }

  // 4. On-chip `looped-depth-ast` SLC micro-core step (0 B DRAM weights)
  action runLoopedSlcMicroCore = all {
    loopedCoreMiB > 0,
    loopedCoreHits' = loopedCoreHits + 1,
    loopedCoreDramBytes' = loopedCoreDramBytes, // strictly 0 B DRAM
    tier1DraftHits' = tier1DraftHits,
    tier1DramBytes' = tier1DramBytes,
    l3DramFaults' = l3DramFaults,
    activeSliceUs' = activeSliceUs,
    inFlight' = inFlight,
    frameGpuUsedUs' = frameGpuUsedUs,
    noAllocateEnabled' = noAllocateEnabled,
    unchangedSlc,
  }

  // 5. L3 DRAM fault GPU micro-quantum dispatch (enforces No-Allocate + inFlight <= 2 + frame cap)
  action dispatchL3MicroQuantum = all {
    noAllocateEnabled,
    inFlight < MAX_INFLIGHT,
    frameGpuUsedUs + activeSliceUs <= 3000,
    inFlight' = inFlight + 1,
    frameGpuUsedUs' = frameGpuUsedUs + activeSliceUs,
    l3DramFaults' = l3DramFaults + 1,
    activeSliceUs' = activeSliceUs,
    noAllocateEnabled' = noAllocateEnabled,
    tier1DraftHits' = tier1DraftHits,
    tier1DramBytes' = tier1DramBytes,
    loopedCoreHits' = loopedCoreHits,
    loopedCoreDramBytes' = loopedCoreDramBytes,
    unchangedSlc, // No-Allocate bypass => 0 MiB evicted from hostUiSlcMiB
  }

  // 6. Complete one in-flight GPU micro-quantum
  action completeGpuMicroQuantum = all {
    inFlight > 0,
    inFlight' = inFlight - 1,
    frameGpuUsedUs' = frameGpuUsedUs,
    activeSliceUs' = activeSliceUs,
    noAllocateEnabled' = noAllocateEnabled,
    unchangedSlc,
    unchangedCounters,
  }

  // 7. 120Hz VSync frame tick resets per-frame GPU accumulator
  action vsyncBoundaryTick = all {
    inFlight == 0,
    frameGpuUsedUs' = 0,
    inFlight' = 0,
    activeSliceUs' = activeSliceUs,
    noAllocateEnabled' = noAllocateEnabled,
    unchangedSlc,
    unchangedCounters,
  }

  action step = any {
    tuneSliceUs(200),   // adversarial too-small slice -> clamped to 800
    tuneSliceUs(1200),
    tuneSliceUs(4000),  // adversarial wide slice -> clamped to 1500
    resizeSlcPartition(8, 4, 12),
    resizeSlcPartition(6, 3, 12),
    runTier1ZeroDramDraft,
    runLoopedSlcMicroCore,
    dispatchL3MicroQuantum,
    completeGpuMicroQuantum,
    vsyncBoundaryTick,
  }

  // ---- Safety Invariants ----
  val invSliceParetoBand: bool =
    activeSliceUs >= MIN_SLICE_US and activeSliceUs <= MAX_SLICE_US

  val invVsyncAndInFlightSafe: bool =
    inFlight >= 0 and inFlight <= MAX_INFLIGHT and
    frameGpuUsedUs >= 0 and frameGpuUsedUs <= 3000 and
    frameGpuUsedUs + 5333 <= VSYNC_US and
    noAllocateEnabled

  val invSlcResidencyProtected: bool =
    tlbMiB <= MAX_TLB_MIB and
    latticeMiB <= MAX_LATTICE_MIB and
    loopedCoreMiB <= MAX_LOOPED_CORE_MIB and
    tlbMiB + latticeMiB + loopedCoreMiB <= MAX_KONT_SLC_MIB and
    hostUiSlcMiB >= MIN_HOST_UI_SLC_MIB and
    tlbMiB + latticeMiB + loopedCoreMiB + hostUiSlcMiB == TOTAL_SLC_MIB

  val invZeroDramOnChipPaths: bool =
    tier1DramBytes == 0 and loopedCoreDramBytes == 0

  val invAllSafety: bool =
    invSliceParetoBand and
    invVsyncAndInFlightSafe and
    invSlcResidencyProtected and
    invZeroDramOnChipPaths

  // ---- Unit & Adversarial Tests (6/6) ----

  run testAdversarialWideSliceClampedTo1500 = {
    init
      .then(tuneSliceUs(4000))
      .then(dispatchL3MicroQuantum)
      .expect(activeSliceUs == 1500 and frameGpuUsedUs == 1500 and invAllSafety)
  }

  run testAdversarialTinySliceClampedTo800 = {
    init
      .then(tuneSliceUs(200))
      .then(dispatchL3MicroQuantum)
      .expect(activeSliceUs == 800 and frameGpuUsedUs == 800 and invAllSafety)
  }

  run testMaxSlcPartitionStillLeaves8MiBForHostUi = {
    init
      .then(resizeSlcPartition(8, 4, 12))
      .then(dispatchL3MicroQuantum)
      .expect(hostUiSlcMiB == 8 and invAllSafety)
  }

  run testTier1DraftingConsumesZeroDram = {
    init
      .then(runTier1ZeroDramDraft)
      .then(runTier1ZeroDramDraft)
      .expect(tier1DraftHits == 2 and tier1DramBytes == 0 and invAllSafety)
  }

  run testLoopedSlcMicroCoreConsumesZeroDram = {
    init
      .then(runLoopedSlcMicroCore)
      .expect(loopedCoreHits == 1 and loopedCoreDramBytes == 0 and invAllSafety)
  }

  run testTwoInFlightDispatchesCompleteAndResetOnVsync = {
    init
      .then(tuneSliceUs(1500))
      .then(dispatchL3MicroQuantum)
      .then(dispatchL3MicroQuantum)
      .then(completeGpuMicroQuantum)
      .then(completeGpuMicroQuantum)
      .then(vsyncBoundaryTick)
      .expect(inFlight == 0 and frameGpuUsedUs == 0 and l3DramFaults == 2 and invAllSafety)
  }
}

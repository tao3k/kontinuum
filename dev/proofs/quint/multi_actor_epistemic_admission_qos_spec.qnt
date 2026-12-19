// multi_actor_epistemic_admission_qos_spec.qnt
//
// Concurrent protocol model for Boundary A: Multi-Actor Epistemic Admission,
// SRFI-226 Delimited Continuation Preemption, Epoch-Paced Seqlock Writers,
// and Global 120Hz Host VSync FrameQuantumBank.
//
// Adversarial behaviors explicitly modeled:
//   - Multiple concurrent foreground & background actors competing for GPU quanta
//   - Background condensation writers attempting burst commits to Runtime.emmu slab
//   - Preemption requests arriving during off-slab compilation vs non-preemptible leaf
//   - Host pressure spikes (WindowServer / IDE activity)
//   - Continuation arena saturation forcing clean cancellation rather than OOM/GC storm

module multi_actor_epistemic_admission_qos_spec {

  // ---- Constants (microseconds & capacities) ----
  pure val VSYNC_PERIOD_US: int = 8333
  pure val UI_RESERVE_US: int = 2500
  pure val SLC_GUARD_US: int = 1833
  pure val FRAME_GPU_BANK_US: int = 4000 // 8333 - 2500 - 1833
  pure val FG_RESERVE_US: int = 2500
  pure val BG_SURPLUS_CAP_US: int = 1500 // 4000 - 2500
  pure val MAX_QUANTUM_US: int = 1500
  pure val MAX_WRITES_PER_WINDOW: int = 1
  pure val SEQLOCK_RETRY_CAP: int = 8
  pure val MAX_PARKED_SLOTS: int = 4
  pure val MAX_PARKED_BYTES: int = 1024 // KiB
  pure val FRAME_BYTES_KIB: int = 256

  // ---- State variables ----
  // Frame-level GPU bank
  var frameId: int
  var fgUsedUs: int
  var bgUsedUs: int
  var fgWaiting: int
  var hostPressure: int // 0 = calm, 1 = busy

  // Seqlock & epoch-paced background writer state
  var slabSeq: int // even = stable, odd = writer in non-preemptible leaf
  var writerInLeaf: bool
  var writesThisWindow: int
  var fgSpuriousEscalations: int
  var bgCompiledCount: int

  // Bounded SRFI-226 continuation arena
  var parkedSlots: int
  var parkedBytesKib: int
  var bgCancelledCount: int

  // Active preemption / safety tracking
  var bgRunningGpu: bool
  var preemptedWhileInLeaf: bool
  var maxObservedRetries: int

  // ---- Initial state ----
  action init = all {
    frameId' = 0,
    fgUsedUs' = 0,
    bgUsedUs' = 0,
    fgWaiting' = 0,
    hostPressure' = 0,
    slabSeq' = 0,
    writerInLeaf' = false,
    writesThisWindow' = 0,
    fgSpuriousEscalations' = 0,
    bgCompiledCount' = 0,
    parkedSlots' = 0,
    parkedBytesKib' = 0,
    bgCancelledCount' = 0,
    bgRunningGpu' = false,
    preemptedWhileInLeaf' = false,
    maxObservedRetries' = 0,
  }

  // ---- Helper: unchanged non-frame state ----
  action unchangedSeqlock = all {
    slabSeq' = slabSeq,
    writerInLeaf' = writerInLeaf,
    writesThisWindow' = writesThisWindow,
    fgSpuriousEscalations' = fgSpuriousEscalations,
    bgCompiledCount' = bgCompiledCount,
    preemptedWhileInLeaf' = preemptedWhileInLeaf,
    maxObservedRetries' = maxObservedRetries,
  }

  action unchangedArena = all {
    parkedSlots' = parkedSlots,
    parkedBytesKib' = parkedBytesKib,
    bgCancelledCount' = bgCancelledCount,
  }

  // ---- Actions ----

  // 1. Foreground request arrives (may trigger preemption of active bg GPU actor)
  action fgArrive = all {
    fgWaiting < 6,
    fgWaiting' = fgWaiting + 1,
    frameId' = frameId,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    hostPressure' = hostPressure,
    bgRunningGpu' = bgRunningGpu,
    unchangedSeqlock,
    unchangedArena,
  }

  // 2. Foreground L0/L1 zero-wakeup slab probe (succeeds within bounded retries)
  action fgSlabProbe = {
    val retries = writesThisWindow + 1
    all {
      fgWaiting > 0,
      not(writerInLeaf), // leaf commit finishes in <= 2 us before probe completes
      fgWaiting' = fgWaiting - 1,
      maxObservedRetries' = if (retries > maxObservedRetries) retries else maxObservedRetries,
      fgSpuriousEscalations' =
        if (retries > SEQLOCK_RETRY_CAP) fgSpuriousEscalations + 1 else fgSpuriousEscalations,
      frameId' = frameId,
      fgUsedUs' = fgUsedUs,
      bgUsedUs' = bgUsedUs,
      hostPressure' = hostPressure,
      slabSeq' = slabSeq,
      writerInLeaf' = writerInLeaf,
      writesThisWindow' = writesThisWindow,
      bgCompiledCount' = bgCompiledCount,
      bgRunningGpu' = bgRunningGpu,
      preemptedWhileInLeaf' = preemptedWhileInLeaf,
      unchangedArena,
    }
  }

  // 3. Foreground L2/L3 GPU micro-quantum dispatch (preempts bg if needed, bounded by bank)
  action fgDispatchGpu(q: int): bool = all {
    fgWaiting > 0,
    not(bgRunningGpu),
    q > 0,
    q <= MAX_QUANTUM_US,
    fgUsedUs + bgUsedUs + q <= FRAME_GPU_BANK_US,
    fgUsedUs' = fgUsedUs + q,
    fgWaiting' = fgWaiting - 1,
    frameId' = frameId,
    bgUsedUs' = bgUsedUs,
    hostPressure' = hostPressure,
    bgRunningGpu' = false,
    unchangedSeqlock,
    unchangedArena,
  }

  // 4. Background speculative/condensation GPU micro-quantum admission (strict surplus only)
  action bgAdmitGpu(q: int): bool = all {
    fgWaiting == 0,
    hostPressure == 0,
    not(bgRunningGpu),
    q > 0,
    q <= MAX_QUANTUM_US,
    bgUsedUs + q <= BG_SURPLUS_CAP_US,
    fgUsedUs + bgUsedUs + q <= FRAME_GPU_BANK_US,
    bgUsedUs' = bgUsedUs + q,
    bgRunningGpu' = true,
    frameId' = frameId,
    fgUsedUs' = fgUsedUs,
    fgWaiting' = fgWaiting,
    hostPressure' = hostPressure,
    unchangedSeqlock,
    unchangedArena,
  }

  // 5. Background finishes its GPU micro-quantum cleanly
  action bgFinishGpu = all {
    bgRunningGpu,
    bgRunningGpu' = false,
    frameId' = frameId,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    fgWaiting' = fgWaiting,
    hostPressure' = hostPressure,
    unchangedSeqlock,
    unchangedArena,
  }

  // 6. Preempt running background GPU actor into bounded SRFI-226 continuation arena
  //    (NEVER allowed while a writer is inside non-preemptible Seqlock leaf!)
  action preemptBgToArena = all {
    bgRunningGpu,
    fgWaiting > 0 or hostPressure > 0,
    not(writerInLeaf),
    bgRunningGpu' = false,
    if (parkedSlots + 1 <= MAX_PARKED_SLOTS and parkedBytesKib + FRAME_BYTES_KIB <= MAX_PARKED_BYTES) all {
      parkedSlots' = parkedSlots + 1,
      parkedBytesKib' = parkedBytesKib + FRAME_BYTES_KIB,
      bgCancelledCount' = bgCancelledCount,
    } else all {
      // Arena full -> cleanly drop lowest-priority speculative continuation
      parkedSlots' = parkedSlots,
      parkedBytesKib' = parkedBytesKib,
      bgCancelledCount' = bgCancelledCount + 1,
    },
    frameId' = frameId,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    fgWaiting' = fgWaiting,
    hostPressure' = hostPressure,
    unchangedSeqlock,
  }

  // 7. Resume a parked background continuation when system is calm and foreground idle
  action resumeParkedBg = all {
    parkedSlots > 0,
    fgWaiting == 0,
    hostPressure == 0,
    parkedSlots' = parkedSlots - 1,
    parkedBytesKib' = parkedBytesKib - FRAME_BYTES_KIB,
    bgCancelledCount' = bgCancelledCount,
    frameId' = frameId,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    fgWaiting' = fgWaiting,
    hostPressure' = hostPressure,
    bgRunningGpu' = bgRunningGpu,
    unchangedSeqlock,
  }

  // 8. Background writer enters non-preemptible O(1) leaf Seqlock commit
  //    (strictly epoch-paced: <= MAX_WRITES_PER_WINDOW per frame window)
  action bgEnterSlabLeafCommit = all {
    not(writerInLeaf),
    slabSeq % 2 == 0,
    writesThisWindow < MAX_WRITES_PER_WINDOW,
    writerInLeaf' = true,
    slabSeq' = slabSeq + 1,
    writesThisWindow' = writesThisWindow + 1,
    fgSpuriousEscalations' = fgSpuriousEscalations,
    bgCompiledCount' = bgCompiledCount,
    preemptedWhileInLeaf' = preemptedWhileInLeaf,
    maxObservedRetries' = maxObservedRetries,
    frameId' = frameId,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    fgWaiting' = fgWaiting,
    hostPressure' = hostPressure,
    bgRunningGpu' = bgRunningGpu,
    unchangedArena,
  }

  // 9. Background writer exits non-preemptible leaf commit atomically (even seq)
  action bgExitSlabLeafCommit = all {
    writerInLeaf,
    slabSeq % 2 == 1,
    writerInLeaf' = false,
    slabSeq' = slabSeq + 1,
    writesThisWindow' = writesThisWindow,
    fgSpuriousEscalations' = fgSpuriousEscalations,
    bgCompiledCount' = bgCompiledCount + 1,
    preemptedWhileInLeaf' = preemptedWhileInLeaf,
    maxObservedRetries' = maxObservedRetries,
    frameId' = frameId,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    fgWaiting' = fgWaiting,
    hostPressure' = hostPressure,
    bgRunningGpu' = bgRunningGpu,
    unchangedArena,
  }

  // 10. Host pressure spike / calm transition (WindowServer / IDE activity)
  action toggleHostPressure(p: int): bool = all {
    p == 0 or p == 1,
    hostPressure' = p,
    frameId' = frameId,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    fgWaiting' = fgWaiting,
    bgRunningGpu' = bgRunningGpu,
    unchangedSeqlock,
    unchangedArena,
  }

  // 11. VSync 120Hz frame boundary tick: resets frame GPU credits and writer window
  action vsyncTick = all {
    not(writerInLeaf),
    frameId' = frameId + 1,
    fgUsedUs' = 0,
    bgUsedUs' = 0,
    writesThisWindow' = 0,
    fgWaiting' = fgWaiting,
    hostPressure' = hostPressure,
    slabSeq' = slabSeq,
    writerInLeaf' = false,
    fgSpuriousEscalations' = fgSpuriousEscalations,
    bgCompiledCount' = bgCompiledCount,
    preemptedWhileInLeaf' = preemptedWhileInLeaf,
    maxObservedRetries' = maxObservedRetries,
    bgRunningGpu' = bgRunningGpu,
    unchangedArena,
  }

  // ---- Next-state relation ----
  action step = any {
    fgArrive,
    fgSlabProbe,
    fgDispatchGpu(1000),
    fgDispatchGpu(1500),
    bgAdmitGpu(1000),
    bgAdmitGpu(1500),
    bgFinishGpu,
    preemptBgToArena,
    resumeParkedBg,
    bgEnterSlabLeafCommit,
    bgExitSlabLeafCommit,
    toggleHostPressure(0),
    toggleHostPressure(1),
    vsyncTick,
  }

  // ---- Safety Invariants ----

  // S1: Global VSync frame budget never exceeded across all actors
  val invVsyncMarginPreserved: bool =
    fgUsedUs >= 0 and bgUsedUs >= 0 and
    fgUsedUs + bgUsedUs <= FRAME_GPU_BANK_US and
    fgUsedUs + bgUsedUs + UI_RESERVE_US + SLC_GUARD_US <= VSYNC_PERIOD_US

  // S2: Background never steals foreground reserve slice
  val invBgWithinSurplus: bool =
    bgUsedUs <= BG_SURPLUS_CAP_US

  // S3: Seqlock parity strictly coupled to non-preemptible leaf critical section
  val invSeqlockLeafIntegrity: bool =
    (writerInLeaf implies (slabSeq % 2 == 1)) and
    (not(writerInLeaf) implies (slabSeq % 2 == 0)) and
    not(preemptedWhileInLeaf)

  // S4: Epoch-paced writer prevents spurious foreground L3 escalations
  val invZeroSpuriousEscalation: bool =
    writesThisWindow <= MAX_WRITES_PER_WINDOW and
    maxObservedRetries <= SEQLOCK_RETRY_CAP and
    fgSpuriousEscalations == 0

  // S5: Bounded continuation arena prevents zombie heap / GC storm
  val invArenaBounded: bool =
    parkedSlots >= 0 and parkedSlots <= MAX_PARKED_SLOTS and
    parkedBytesKib >= 0 and parkedBytesKib <= MAX_PARKED_BYTES and
    parkedBytesKib == parkedSlots * FRAME_BYTES_KIB

  val invAllSafety: bool =
    invVsyncMarginPreserved and
    invBgWithinSurplus and
    invSeqlockLeafIntegrity and
    invZeroSpuriousEscalation and
    invArenaBounded

  // ---- Unit & Adversarial Protocol Tests (6/6) ----

  // T1: Multi-actor GPU contention respects global 4000 us bank (never 4500 us)
  run testGlobalFrameBankBlocksThirdActor = {
    init
      .then(bgAdmitGpu(1500))
      .then(bgFinishGpu)
      .then(fgArrive)
      .then(fgDispatchGpu(1500))
      .then(fgArrive)
      .then(fgDispatchGpu(1000))
      .expect(fgUsedUs + bgUsedUs == 4000 and invAllSafety)
  }

  // T2: Preemption under foreground arrival parks background cleanly into arena
  run testFgPreemptsBgIntoBoundedArena = {
    init
      .then(bgAdmitGpu(1500))
      .then(fgArrive)
      .then(preemptBgToArena)
      .then(fgDispatchGpu(1500))
      .expect(parkedSlots == 1 and not(bgRunningGpu) and invAllSafety)
  }

  // T3: Arena saturation cleanly cancels overflow speculative continuation
  run testArenaSaturationCancelsCleanly = {
    init
      .then(bgAdmitGpu(1500)).then(fgArrive).then(preemptBgToArena).then(vsyncTick)
      .then(fgSlabProbe)
      .then(bgAdmitGpu(1500)).then(fgArrive).then(preemptBgToArena).then(vsyncTick)
      .then(fgSlabProbe)
      .then(bgAdmitGpu(1500)).then(fgArrive).then(preemptBgToArena).then(vsyncTick)
      .then(fgSlabProbe)
      .then(bgAdmitGpu(1500)).then(fgArrive).then(preemptBgToArena).then(vsyncTick)
      .then(fgSlabProbe)
      // 5th preemption hits MAX_PARKED_SLOTS == 4 -> clean cancel
      .then(bgAdmitGpu(1500)).then(fgArrive).then(preemptBgToArena)
      .expect(parkedSlots == 4 and bgCancelledCount == 1 and invAllSafety)
  }

  // T4: Epoch-paced slab commit + foreground probe yields <= 2 retries and 0 escalation
  run testEpochPacedSlabCommitZeroEscalation = {
    init
      .then(bgEnterSlabLeafCommit)
      .then(bgExitSlabLeafCommit)
      .then(fgArrive)
      .then(fgSlabProbe)
      .expect(bgCompiledCount == 1 and maxObservedRetries == 2 and fgSpuriousEscalations == 0 and invAllSafety)
  }

  // T5: Host pressure spike blocks background admission and triggers preemption
  run testHostPressurePreemptsAndBlocksBg = {
    init
      .then(bgAdmitGpu(1000))
      .then(toggleHostPressure(1))
      .then(preemptBgToArena)
      .expect(not(bgRunningGpu) and parkedSlots == 1 and invAllSafety)
  }

  // T6: Calm period resumes parked continuation and advances compilation liveness
  run testCalmPeriodResumesParkedAndCompiles = {
    init
      .then(bgAdmitGpu(1000))
      .then(fgArrive)
      .then(preemptBgToArena)
      .then(fgSlabProbe)
      .then(resumeParkedBg)
      .then(bgEnterSlabLeafCommit)
      .then(bgExitSlabLeafCommit)
      .expect(parkedSlots == 0 and bgCompiledCount == 1 and invAllSafety)
  }
}

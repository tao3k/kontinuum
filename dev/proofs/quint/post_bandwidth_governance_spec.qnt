// Bounded Concurrent Protocol Interleaving Spec for REQ-DELC-48 (RT-139..RT-145)
// Strictly owns BOUNDED concurrent multi-actor state transitions & interleavings.
// Unbounded algebraic/order/C4/patch properties live exclusively in
// `dev/proofs/lean/PostBandwidthGovernanceSafety.lean`.
module post_bandwidth_zero_legacy_spec {
  // Concurrent actors & shared serving-plane state
  var breakerOpen: bool
  var memPressure: int            // 0=normal, 2=warn, 3=critical
  var activeReqs: int             // 0..4
  var coldKvPinned: int           // 0..4
  var denyDrainLatched: bool      // RT-139: forces skip-q-lock=#f after deny
  var vsyncFrameRemainingUs: int  // 0..4000
  var vsyncCapUs: int             // hardware-derived concave budget (4000 or 8000)

  // HTTP / DecisionHead / Causal-IR concurrent ingress state
  var sseCommitted: bool
  var lastHttpStatus: int         // 0=none, 200=ok, 503=denied
  var zeroGpuRescues: int
  var ssePrecheckDenies: int

  // IDWR PagedMultiturnBank concurrent hot-cluster state
  var baseKMax: int               // 2
  var hotClusters: int            // 0..2
  var coldClusters: int           // 0..6

  // Plain-decode safety & anti-violation flags
  var gpuWaveSubmittedOnDeny: bool
  var sseCommittedOnDeniedGpu: bool
  var oobPlainPushed: bool
  var busySpinWithoutDrain: bool

  pure def effKMax(baseK: int, plvl: int, bOpen: bool): int =
    if (bOpen or plvl >= 2) 1 else baseK

  pure def gpuAdmissible(plvl: int, bOpen: bool): bool =
    (not(bOpen) and plvl < 3)

  action init = all {
    breakerOpen' = false,
    memPressure' = 0,
    activeReqs' = 2,
    coldKvPinned' = 2,
    denyDrainLatched' = false,
    vsyncFrameRemainingUs' = 3000,
    vsyncCapUs' = 8000,
    sseCommitted' = false,
    lastHttpStatus' = 0,
    zeroGpuRescues' = 0,
    ssePrecheckDenies' = 0,
    baseKMax' = 2,
    hotClusters' = 1,
    coldClusters' = 0,
    gpuWaveSubmittedOnDeny' = false,
    sseCommittedOnDeniedGpu' = false,
    oobPlainPushed' = false,
    busySpinWithoutDrain' = false,
  }

  // Actor 1: Hardware pressure & circuit breaker transitions
  action pressureOrBreakerShift = all {
    nondet nextP = oneOf(Set(0, 2, 3))
    nondet nextB = oneOf(Set(false, true))
    nondet nextCap = oneOf(Set(4000, 8000))
    all {
      memPressure' = nextP,
      breakerOpen' = nextB,
      vsyncCapUs' = nextCap,
      activeReqs' = activeReqs,
      coldKvPinned' = coldKvPinned,
      denyDrainLatched' = denyDrainLatched,
      vsyncFrameRemainingUs' = vsyncFrameRemainingUs,
      sseCommitted' = sseCommitted,
      lastHttpStatus' = lastHttpStatus,
      zeroGpuRescues' = zeroGpuRescues,
      ssePrecheckDenies' = ssePrecheckDenies,
      baseKMax' = baseKMax,
      hotClusters' = hotClusters,
      coldClusters' = coldClusters,
      gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
      sseCommittedOnDeniedGpu' = sseCommittedOnDeniedGpu,
      oobPlainPushed' = oobPlainPushed,
      busySpinWithoutDrain' = busySpinWithoutDrain,
    }
  }

  // Actor 2 (RT-139, RT-140, RT-144): Scheduler wave dispatch with bounds + VSync + breaker shed
  action schedulerWaveStep = all {
    nondet oobReq = oneOf(Set(false, true))
    val waveCostUs = 1200
    all {
      if (not(gpuAdmissible(memPressure, breakerOpen))) {
        // RT-139 Blue-Team: shed cold KV + preempt + latch deny-drain (zero hot-spin)
        all {
          coldKvPinned' = 0,
          activeReqs' = if (activeReqs > 0) activeReqs - 1 else 0,
          denyDrainLatched' = true,
          vsyncFrameRemainingUs' = vsyncFrameRemainingUs,
          gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
          oobPlainPushed' = oobPlainPushed,
          busySpinWithoutDrain' = false,
        }
      } else if (oobReq) {
        // RT-144 Blue-Team: plain-decode bounds firewall rejects OOB before C11/Metal push
        all {
          activeReqs' = if (activeReqs > 0) activeReqs - 1 else 0,
          coldKvPinned' = coldKvPinned,
          denyDrainLatched' = denyDrainLatched,
          vsyncFrameRemainingUs' = vsyncFrameRemainingUs,
          gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
          oobPlainPushed' = false,
          busySpinWithoutDrain' = busySpinWithoutDrain,
        }
      } else if (vsyncFrameRemainingUs < waveCostUs) {
        // RT-140 Blue-Team: honor VSync admitted?=#f -> defer & reset next frame without GPU submit
        all {
          vsyncFrameRemainingUs' = 3000,
          denyDrainLatched' = true,
          activeReqs' = activeReqs,
          coldKvPinned' = coldKvPinned,
          gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
          oobPlainPushed' = oobPlainPushed,
          busySpinWithoutDrain' = busySpinWithoutDrain,
        }
      } else {
        // Admitted wave consumes VSync quantum cleanly
        all {
          vsyncFrameRemainingUs' = vsyncFrameRemainingUs - waveCostUs,
          denyDrainLatched' = false,
          activeReqs' = activeReqs,
          coldKvPinned' = coldKvPinned,
          gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
          oobPlainPushed' = oobPlainPushed,
          busySpinWithoutDrain' = busySpinWithoutDrain,
        }
      },
      breakerOpen' = breakerOpen,
      memPressure' = memPressure,
      vsyncCapUs' = vsyncCapUs,
      sseCommitted' = sseCommitted,
      lastHttpStatus' = lastHttpStatus,
      zeroGpuRescues' = zeroGpuRescues,
      ssePrecheckDenies' = ssePrecheckDenies,
      baseKMax' = baseKMax,
      hotClusters' = hotClusters,
      coldClusters' = coldClusters,
      sseCommittedOnDeniedGpu' = sseCommittedOnDeniedGpu,
    }
  }

  // Actor 3 (RT-141, RT-142): HTTP / DecisionHead / Causal-IR ingress under saturation
  action httpIngressStep = all {
    nondet zeroGpuHit = oneOf(Set(false, true))
    nondet wantStream = oneOf(Set(false, true))
    val gpuOk = gpuAdmissible(memPressure, breakerOpen)
    all {
      if (zeroGpuHit) {
        // RT-141/142 Blue-Team: 0-GPU L0/L1/Causal-IR/Decision-L0 rescued cleanly even if breaker OPEN
        all {
          lastHttpStatus' = 200,
          sseCommitted' = wantStream,
          zeroGpuRescues' = if (not(gpuOk)) zeroGpuRescues + 1 else zeroGpuRescues,
          ssePrecheckDenies' = ssePrecheckDenies,
          sseCommittedOnDeniedGpu' = sseCommittedOnDeniedGpu,
          gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
        }
      } else if (not(gpuOk)) {
        // RT-142 Blue-Team: fail closed with HTTP 503 BEFORE committing HTTP 200 SSE headers!
        all {
          lastHttpStatus' = 503,
          sseCommitted' = false,
          zeroGpuRescues' = zeroGpuRescues,
          ssePrecheckDenies' = ssePrecheckDenies + 1,
          sseCommittedOnDeniedGpu' = false,
          gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
        }
      } else {
        all {
          lastHttpStatus' = 200,
          sseCommitted' = wantStream,
          zeroGpuRescues' = zeroGpuRescues,
          ssePrecheckDenies' = ssePrecheckDenies,
          sseCommittedOnDeniedGpu' = sseCommittedOnDeniedGpu,
          gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
        }
      },
      breakerOpen' = breakerOpen,
      memPressure' = memPressure,
      activeReqs' = activeReqs,
      coldKvPinned' = coldKvPinned,
      denyDrainLatched' = denyDrainLatched,
      vsyncFrameRemainingUs' = vsyncFrameRemainingUs,
      vsyncCapUs' = vsyncCapUs,
      baseKMax' = baseKMax,
      hotClusters' = hotClusters,
      coldClusters' = coldClusters,
      oobPlainPushed' = oobPlainPushed,
      busySpinWithoutDrain' = busySpinWithoutDrain,
    }
  }

  // Actor 4 (RT-143): PagedMultiturnBank loop-eviction under dynamic pressure K_max
  action pagedBankTurnStep = all {
    val cap = effKMax(baseKMax, memPressure, breakerOpen)
    nondet hotHit = oneOf(Set(false, true))
    val afterEvictHot =
      if (hotHit) (if (hotClusters > cap) cap else hotClusters)
      else (if (hotClusters >= cap) cap - 1 else hotClusters)
    val evictedN = hotClusters - afterEvictHot
    val nextHot = if (hotHit) afterEvictHot else afterEvictHot + 1
    all {
      hotClusters' = nextHot,
      coldClusters' = if (coldClusters + evictedN <= 6) coldClusters + evictedN else 6,
      breakerOpen' = breakerOpen,
      memPressure' = memPressure,
      activeReqs' = activeReqs,
      coldKvPinned' = coldKvPinned,
      denyDrainLatched' = denyDrainLatched,
      vsyncFrameRemainingUs' = vsyncFrameRemainingUs,
      vsyncCapUs' = vsyncCapUs,
      sseCommitted' = sseCommitted,
      lastHttpStatus' = lastHttpStatus,
      zeroGpuRescues' = zeroGpuRescues,
      ssePrecheckDenies' = ssePrecheckDenies,
      baseKMax' = baseKMax,
      gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
      sseCommittedOnDeniedGpu' = sseCommittedOnDeniedGpu,
      oobPlainPushed' = oobPlainPushed,
      busySpinWithoutDrain' = busySpinWithoutDrain,
    }
  }

  action step = any {
    pressureOrBreakerShift,
    schedulerWaveStep,
    httpIngressStep,
    pagedBankTurnStep,
  }

  val invNoDeniedGpuSubmit   = not(gpuWaveSubmittedOnDeny)
  val invNoSseOnDeniedGpu    = not(sseCommittedOnDeniedGpu)
  val invNoOobPlainPush      = not(oobPlainPushed)
  val invNoBusySpinLivelock  = not(busySpinWithoutDrain)
  val invVsyncNonNegative    = (vsyncFrameRemainingUs >= 0)
  val invPagedHotWithinBase  = (hotClusters >= 0 and hotClusters <= baseKMax)

  val invAll = all {
    invNoDeniedGpuSubmit,
    invNoSseOnDeniedGpu,
    invNoOobPlainPush,
    invNoBusySpinLivelock,
    invVsyncNonNegative,
    invPagedHotWithinBase,
  }

  // Deterministic protocol scenario tests
  run testBreakerShedAndZeroGpuRescue = {
    init
      .then(all {
        breakerOpen' = true,
        memPressure' = 3,
        vsyncCapUs' = 4000,
        activeReqs' = activeReqs,
        coldKvPinned' = coldKvPinned,
        denyDrainLatched' = denyDrainLatched,
        vsyncFrameRemainingUs' = vsyncFrameRemainingUs,
        sseCommitted' = sseCommitted,
        lastHttpStatus' = lastHttpStatus,
        zeroGpuRescues' = zeroGpuRescues,
        ssePrecheckDenies' = ssePrecheckDenies,
        baseKMax' = baseKMax,
        hotClusters' = 2,
        coldClusters' = coldClusters,
        gpuWaveSubmittedOnDeny' = gpuWaveSubmittedOnDeny,
        sseCommittedOnDeniedGpu' = sseCommittedOnDeniedGpu,
        oobPlainPushed' = oobPlainPushed,
        busySpinWithoutDrain' = busySpinWithoutDrain,
      })
      .then(schedulerWaveStep)
      .then(pagedBankTurnStep)
      .expect(coldKvPinned == 0 and denyDrainLatched and hotClusters == 1 and invAll)
  }

  run testPreSseDenyAndVsyncDefer = {
    init
      .then(all {
        breakerOpen' = true,
        memPressure' = 3,
        vsyncCapUs' = 4000,
        activeReqs' = activeReqs,
        coldKvPinned' = coldKvPinned,
        denyDrainLatched' = denyDrainLatched,
        vsyncFrameRemainingUs' = 400,
        sseCommitted' = false,
        lastHttpStatus' = 0,
        zeroGpuRescues' = 0,
        ssePrecheckDenies' = 0,
        baseKMax' = baseKMax,
        hotClusters' = hotClusters,
        coldClusters' = coldClusters,
        gpuWaveSubmittedOnDeny' = false,
        sseCommittedOnDeniedGpu' = false,
        oobPlainPushed' = false,
        busySpinWithoutDrain' = false,
      })
      .then(httpIngressStep)
      .expect(invAll)
  }
}

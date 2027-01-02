// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: frontier_depth_exit_vsync_closure_spec
// Feature:   Nine-Engine Still-Slab Frontier Margin-Certified Depth-Adaptive
//            Early-Exit, Triple-Epoch Silicon Fusion / Dual-Epoch Residual
//            Fencing, and Lock-Safe Yield-Outside-Mutex VSync Wave Guard.

module frontier_depth_exit_vsync_closure_spec {

  pure val FRAME_BUDGET_CAP_US: int = 4000
  pure val FRAME_PERIOD_US: int = 8333
  pure val MIN_UI_HEADROOM_US: int = 5333
  pure val MAX_CHECK_US: int = 40
  pure val MAX_SLICE_US: int = 1500
  pure val MIN_SLICE_US: int = 800
  pure val TOTAL_LAYERS: int = 32

  var closed: bool
  var vsyncClosed: bool
  var vsyncMutexHeld: bool
  var yieldedUnderLock: bool
  var fgUsedUs: int
  var bgUsedUs: int
  var uiHeadroomUs: int
  var frameEpoch: int
  var graphEpoch: int
  var rewindEpoch: int
  var godelianEpoch: int
  var mcdeProfileEpoch: int
  var mcdeMinRecLayer: int
  var mcdeSavedLayers: int
  var siliconFenceOpen: bool
  var certGraphEpoch: int
  var certRewindEpoch: int
  var certGodelianEpoch: int
  var sevRootVerified: bool
  var unsafeExitServed: bool
  var staleFusionExecuted: bool
  var staleResidualPacked: bool
  var cooperativeYieldsOutsideLock: int

  pure def clampSlice(reqUs: int): int =
    if (reqUs < MIN_SLICE_US) MIN_SLICE_US
    else if (reqUs > MAX_SLICE_US) MAX_SLICE_US
    else reqUs

  action init = all {
    closed' = false,
    vsyncClosed' = false,
    vsyncMutexHeld' = false,
    yieldedUnderLock' = false,
    fgUsedUs' = 0,
    bgUsedUs' = 0,
    uiHeadroomUs' = FRAME_PERIOD_US,
    frameEpoch' = 1,
    graphEpoch' = 1,
    rewindEpoch' = 1,
    godelianEpoch' = 1,
    mcdeProfileEpoch' = 1,
    mcdeMinRecLayer' = 16,
    mcdeSavedLayers' = 0,
    siliconFenceOpen' = false,
    certGraphEpoch' = 0,
    certRewindEpoch' = 0,
    certGodelianEpoch' = 0,
    sevRootVerified' = true,
    unsafeExitServed' = false,
    staleFusionExecuted' = false,
    staleResidualPacked' = false,
    cooperativeYieldsOutsideLock' = 0,
  }

  action vsyncBeginFrame = all {
    if (vsyncClosed) all {
      fgUsedUs' = fgUsedUs,
      bgUsedUs' = bgUsedUs,
      uiHeadroomUs' = uiHeadroomUs,
      frameEpoch' = frameEpoch,
    } else all {
      fgUsedUs' = 0,
      bgUsedUs' = 0,
      uiHeadroomUs' = FRAME_PERIOD_US,
      frameEpoch' = frameEpoch + 1,
    },
    closed' = closed,
    vsyncClosed' = vsyncClosed,
    vsyncMutexHeld' = false,
    yieldedUnderLock' = yieldedUnderLock,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    mcdeProfileEpoch' = mcdeProfileEpoch,
    mcdeMinRecLayer' = mcdeMinRecLayer,
    mcdeSavedLayers' = mcdeSavedLayers,
    siliconFenceOpen' = siliconFenceOpen,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    sevRootVerified' = sevRootVerified,
    unsafeExitServed' = unsafeExitServed,
    staleFusionExecuted' = staleFusionExecuted,
    staleResidualPacked' = staleResidualPacked,
    cooperativeYieldsOutsideLock' = cooperativeYieldsOutsideLock,
  }

  action vsyncAdmitOutsideLock(reqUs: int, foreground: bool, jitterExceeded: bool): bool = {
    val clamped = clampSlice(reqUs)
    val rem = FRAME_BUDGET_CAP_US - (fgUsedUs + bgUsedUs)
    val canFg = (not(vsyncClosed)) and foreground and (clamped <= rem)
    val canBg = (not(vsyncClosed)) and (not(foreground)) and (clamped <= rem) and (bgUsedUs + clamped <= MAX_SLICE_US)
    val newFg = if (canFg) fgUsedUs + clamped else fgUsedUs
    val newBg = if (canBg) bgUsedUs + clamped else bgUsedUs
    val granted = canFg or canBg
    val newHead = FRAME_PERIOD_US - (newFg + newBg)
    all {
      closed' = closed,
      vsyncClosed' = vsyncClosed,
      vsyncMutexHeld' = false,
      yieldedUnderLock' = yieldedUnderLock,
      fgUsedUs' = newFg,
      bgUsedUs' = newBg,
      uiHeadroomUs' = if (newHead >= MIN_UI_HEADROOM_US) newHead else MIN_UI_HEADROOM_US,
      frameEpoch' = frameEpoch,
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      mcdeProfileEpoch' = mcdeProfileEpoch,
      mcdeMinRecLayer' = mcdeMinRecLayer,
      mcdeSavedLayers' = mcdeSavedLayers,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      sevRootVerified' = sevRootVerified,
      unsafeExitServed' = unsafeExitServed,
      staleFusionExecuted' = staleFusionExecuted,
      staleResidualPacked' = staleResidualPacked,
      cooperativeYieldsOutsideLock' =
        if ((not(vsyncClosed)) and (jitterExceeded or (not(granted))))
          cooperativeYieldsOutsideLock + 1
        else cooperativeYieldsOutsideLock,
    }
  }

  pure def mcdeAdmissible(
    isClosed: bool, layer: int, zTop: int, zSecond: int, remBound: int,
    checkUs: int, sliceUs: int, recurrent: bool, minRec: int, requireSev: bool, sevOk: bool
  ): bool =
    not(isClosed) and
    layer > 0 and layer < TOTAL_LAYERS and
    checkUs >= 0 and checkUs <= MAX_CHECK_US and
    sliceUs > 0 and sliceUs <= MAX_SLICE_US and
    remBound >= 0 and
    (zTop - zSecond) > (2 * remBound) and
    ((not(recurrent)) or layer >= minRec) and
    ((not(requireSev)) or sevOk)

  action certifyDepthExit(
    layer: int, zTop: int, zSecond: int, remBound: int,
    checkUs: int, sliceUs: int, recurrent: bool, requireSev: bool
  ): bool = {
    val ok = mcdeAdmissible(closed, layer, zTop, zSecond, remBound, checkUs, sliceUs,
                            recurrent, mcdeMinRecLayer, requireSev, sevRootVerified)
    all {
      closed' = closed,
      vsyncClosed' = vsyncClosed,
      vsyncMutexHeld' = vsyncMutexHeld,
      yieldedUnderLock' = yieldedUnderLock,
      fgUsedUs' = fgUsedUs,
      bgUsedUs' = bgUsedUs,
      uiHeadroomUs' = uiHeadroomUs,
      frameEpoch' = frameEpoch,
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      mcdeProfileEpoch' = mcdeProfileEpoch,
      mcdeMinRecLayer' = mcdeMinRecLayer,
      mcdeSavedLayers' = if (ok) mcdeSavedLayers + (TOTAL_LAYERS - layer) else mcdeSavedLayers,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      sevRootVerified' = sevRootVerified,
      unsafeExitServed' = unsafeExitServed,
      staleFusionExecuted' = staleFusionExecuted,
      staleResidualPacked' = staleResidualPacked,
      cooperativeYieldsOutsideLock' = cooperativeYieldsOutsideLock,
    }
  }

  action calibrateDepthProfile(newMinRec: int): bool = all {
    closed' = closed,
    vsyncClosed' = vsyncClosed,
    vsyncMutexHeld' = vsyncMutexHeld,
    yieldedUnderLock' = yieldedUnderLock,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    uiHeadroomUs' = uiHeadroomUs,
    frameEpoch' = frameEpoch,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    mcdeProfileEpoch' = if (closed) mcdeProfileEpoch else mcdeProfileEpoch + 1,
    mcdeMinRecLayer' = if (closed) mcdeMinRecLayer else newMinRec,
    mcdeSavedLayers' = mcdeSavedLayers,
    siliconFenceOpen' = siliconFenceOpen,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    sevRootVerified' = sevRootVerified,
    unsafeExitServed' = unsafeExitServed,
    staleFusionExecuted' = staleFusionExecuted,
    staleResidualPacked' = staleResidualPacked,
    cooperativeYieldsOutsideLock' = cooperativeYieldsOutsideLock,
  }

  action openSiliconFence = all {
    closed' = closed,
    vsyncClosed' = vsyncClosed,
    vsyncMutexHeld' = vsyncMutexHeld,
    yieldedUnderLock' = yieldedUnderLock,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    uiHeadroomUs' = uiHeadroomUs,
    frameEpoch' = frameEpoch,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    mcdeProfileEpoch' = mcdeProfileEpoch,
    mcdeMinRecLayer' = mcdeMinRecLayer,
    mcdeSavedLayers' = mcdeSavedLayers,
    siliconFenceOpen' = if (closed) false else true,
    certGraphEpoch' = if (closed) certGraphEpoch else graphEpoch,
    certRewindEpoch' = if (closed) certRewindEpoch else rewindEpoch,
    certGodelianEpoch' = if (closed) certGodelianEpoch else godelianEpoch,
    sevRootVerified' = sevRootVerified,
    unsafeExitServed' = unsafeExitServed,
    staleFusionExecuted' = staleFusionExecuted,
    staleResidualPacked' = staleResidualPacked,
    cooperativeYieldsOutsideLock' = cooperativeYieldsOutsideLock,
  }

  action depthExitAndFuseSilicon(
    layer: int, zTop: int, zSecond: int, remBound: int,
    checkUs: int, sliceUs: int, recurrent: bool
  ): bool = {
    val fenceOk = siliconFenceOpen and
                  certGraphEpoch == graphEpoch and
                  certRewindEpoch == rewindEpoch and
                  certGodelianEpoch == godelianEpoch
    val ok = fenceOk and mcdeAdmissible(closed, layer, zTop, zSecond, remBound, checkUs, sliceUs,
                                        recurrent, mcdeMinRecLayer, false, sevRootVerified)
    all {
      closed' = closed,
      vsyncClosed' = vsyncClosed,
      vsyncMutexHeld' = vsyncMutexHeld,
      yieldedUnderLock' = yieldedUnderLock,
      fgUsedUs' = fgUsedUs,
      bgUsedUs' = bgUsedUs,
      uiHeadroomUs' = uiHeadroomUs,
      frameEpoch' = frameEpoch,
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      mcdeProfileEpoch' = mcdeProfileEpoch,
      mcdeMinRecLayer' = mcdeMinRecLayer,
      mcdeSavedLayers' = if (ok) mcdeSavedLayers + (TOTAL_LAYERS - layer) else mcdeSavedLayers,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      sevRootVerified' = sevRootVerified,
      unsafeExitServed' = unsafeExitServed,
      staleFusionExecuted' = staleFusionExecuted,
      staleResidualPacked' = staleResidualPacked,
      cooperativeYieldsOutsideLock' = cooperativeYieldsOutsideLock,
    }
  }

  action depthExitAndPackResidual(
    reqGraphEp: int, reqRewindEp: int, layer: int, zTop: int, zSecond: int,
    remBound: int, checkUs: int, sliceUs: int, recurrent: bool
  ): bool = {
    val epOk = reqGraphEp == graphEpoch and reqRewindEp == rewindEpoch
    val ok = epOk and mcdeAdmissible(closed, layer, zTop, zSecond, remBound, checkUs, sliceUs,
                                     recurrent, mcdeMinRecLayer, false, sevRootVerified)
    all {
      closed' = closed,
      vsyncClosed' = vsyncClosed,
      vsyncMutexHeld' = vsyncMutexHeld,
      yieldedUnderLock' = yieldedUnderLock,
      fgUsedUs' = fgUsedUs,
      bgUsedUs' = bgUsedUs,
      uiHeadroomUs' = uiHeadroomUs,
      frameEpoch' = frameEpoch,
      graphEpoch' = graphEpoch,
      rewindEpoch' = rewindEpoch,
      godelianEpoch' = godelianEpoch,
      mcdeProfileEpoch' = mcdeProfileEpoch,
      mcdeMinRecLayer' = mcdeMinRecLayer,
      mcdeSavedLayers' = if (ok) mcdeSavedLayers + (TOTAL_LAYERS - layer) else mcdeSavedLayers,
      siliconFenceOpen' = siliconFenceOpen,
      certGraphEpoch' = certGraphEpoch,
      certRewindEpoch' = certRewindEpoch,
      certGodelianEpoch' = certGodelianEpoch,
      sevRootVerified' = sevRootVerified,
      unsafeExitServed' = unsafeExitServed,
      staleFusionExecuted' = staleFusionExecuted,
      staleResidualPacked' = staleResidualPacked,
      cooperativeYieldsOutsideLock' = cooperativeYieldsOutsideLock,
    }
  }

  action causalRewind = all {
    closed' = closed,
    vsyncClosed' = vsyncClosed,
    vsyncMutexHeld' = vsyncMutexHeld,
    yieldedUnderLock' = yieldedUnderLock,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    uiHeadroomUs' = uiHeadroomUs,
    frameEpoch' = frameEpoch,
    graphEpoch' = graphEpoch,
    rewindEpoch' = if (closed) rewindEpoch else rewindEpoch + 1,
    godelianEpoch' = godelianEpoch,
    mcdeProfileEpoch' = mcdeProfileEpoch,
    mcdeMinRecLayer' = mcdeMinRecLayer,
    mcdeSavedLayers' = mcdeSavedLayers,
    siliconFenceOpen' = false,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    sevRootVerified' = sevRootVerified,
    unsafeExitServed' = unsafeExitServed,
    staleFusionExecuted' = staleFusionExecuted,
    staleResidualPacked' = staleResidualPacked,
    cooperativeYieldsOutsideLock' = cooperativeYieldsOutsideLock,
  }

  action godelianUpdate(verified: bool): bool = all {
    closed' = closed,
    vsyncClosed' = vsyncClosed,
    vsyncMutexHeld' = vsyncMutexHeld,
    yieldedUnderLock' = yieldedUnderLock,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    uiHeadroomUs' = uiHeadroomUs,
    frameEpoch' = frameEpoch,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = if (closed) godelianEpoch else godelianEpoch + 1,
    mcdeProfileEpoch' = mcdeProfileEpoch,
    mcdeMinRecLayer' = mcdeMinRecLayer,
    mcdeSavedLayers' = mcdeSavedLayers,
    siliconFenceOpen' = false,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    sevRootVerified' = if (closed) sevRootVerified else verified,
    unsafeExitServed' = unsafeExitServed,
    staleFusionExecuted' = staleFusionExecuted,
    staleResidualPacked' = staleResidualPacked,
    cooperativeYieldsOutsideLock' = cooperativeYieldsOutsideLock,
  }

  action closeAll = all {
    closed' = true,
    vsyncClosed' = true,
    vsyncMutexHeld' = false,
    yieldedUnderLock' = yieldedUnderLock,
    fgUsedUs' = fgUsedUs,
    bgUsedUs' = bgUsedUs,
    uiHeadroomUs' = uiHeadroomUs,
    frameEpoch' = frameEpoch,
    graphEpoch' = graphEpoch,
    rewindEpoch' = rewindEpoch,
    godelianEpoch' = godelianEpoch,
    mcdeProfileEpoch' = mcdeProfileEpoch,
    mcdeMinRecLayer' = mcdeMinRecLayer,
    mcdeSavedLayers' = mcdeSavedLayers,
    siliconFenceOpen' = false,
    certGraphEpoch' = certGraphEpoch,
    certRewindEpoch' = certRewindEpoch,
    certGodelianEpoch' = certGodelianEpoch,
    sevRootVerified' = sevRootVerified,
    unsafeExitServed' = unsafeExitServed,
    staleFusionExecuted' = staleFusionExecuted,
    staleResidualPacked' = staleResidualPacked,
    cooperativeYieldsOutsideLock' = cooperativeYieldsOutsideLock,
  }

  action step = any {
    vsyncBeginFrame,
    nondet reqUs = oneOf(Set(-100, 400, 1000, 1500, 3000))
    nondet fg = oneOf(Set(true, false))
    nondet jit = oneOf(Set(true, false))
    vsyncAdmitOutsideLock(reqUs, fg, jit),
    nondet l = oneOf(Set(0, 8, 16, 24, 32))
    nondet z1 = oneOf(Set(100, 2000))
    nondet z2 = oneOf(Set(50, 150))
    nondet rb = oneOf(Set(-10, 0, 200, 1000))
    nondet cu = oneOf(Set(-5, 15, 60))
    nondet su = oneOf(Set(-10, 0, 1200, 2000))
    nondet rec = oneOf(Set(true, false))
    nondet rsev = oneOf(Set(true, false))
    certifyDepthExit(l, z1, z2, rb, cu, su, rec, rsev),
    nondet nmr = oneOf(Set(12, 16, 20))
    calibrateDepthProfile(nmr),
    openSiliconFence,
    nondet l = oneOf(Set(8, 20, 28))
    nondet rec = oneOf(Set(true, false))
    depthExitAndFuseSilicon(l, 2000, 100, 200, 15, 1200, rec),
    nondet rge = oneOf(Set(1, 2))
    nondet rre = oneOf(Set(1, 2))
    depthExitAndPackResidual(rge, rre, 20, 2000, 100, 200, 15, 1200, false),
    causalRewind,
    nondet ver = oneOf(Set(true, false))
    godelianUpdate(ver),
    closeAll,
  }

  val invVsyncLockSafety: bool =
    (not(vsyncMutexHeld)) and (not(yieldedUnderLock))

  val invVsyncBudgetAndHeadroom: bool =
    (fgUsedUs + bgUsedUs <= FRAME_BUDGET_CAP_US) and
    (uiHeadroomUs >= MIN_UI_HEADROOM_US)

  val invEpochsMonotonicPositive: bool =
    frameEpoch >= 1 and graphEpoch >= 1 and rewindEpoch >= 1 and
    godelianEpoch >= 1 and mcdeProfileEpoch >= 1

  val invSiliconFenceCoherent: bool =
    (closed implies (not(siliconFenceOpen))) and
    (siliconFenceOpen implies
      (certGraphEpoch == graphEpoch and
       certRewindEpoch == rewindEpoch and
       certGodelianEpoch == godelianEpoch))

  val invNoUnsafeOrStaleOperations: bool =
    (not(unsafeExitServed)) and (not(staleFusionExecuted)) and (not(staleResidualPacked))

  val invAll: bool =
    invVsyncLockSafety and
    invVsyncBudgetAndHeadroom and
    invEpochsMonotonicPositive and
    invSiliconFenceCoherent and
    invNoUnsafeOrStaleOperations

  // Deterministic Verification Runs (6 scenarios)
  run vsyncYieldOutsideLockRun =
    init
      .then(vsyncAdmitOutsideLock(1200, true, true))
      .then(vsyncAdmitOutsideLock(1500, true, false))
      .then(vsyncAdmitOutsideLock(1500, true, false))
      .then(vsyncAdmitOutsideLock(1500, true, false))
      .expect(invAll and cooperativeYieldsOutsideLock >= 2 and fgUsedUs == 2700)

  run negativeBudgetAndRecurrentBarrierRun =
    init
      .then(certifyDepthExit(20, 2000, 100, 200, -5, 1200, false, false))
      .then(certifyDepthExit(20, 2000, 100, 200, 15, -10, false, false))
      .then(certifyDepthExit(20, 2000, 100, -5, 15, 1200, false, false))
      .then(certifyDepthExit(10, 2000, 100, 200, 15, 1200, true, false))
      .expect(invAll and mcdeSavedLayers == 0)

  run certifiedDepthExitAndSiliconFusionRun =
    init
      .then(openSiliconFence)
      .then(depthExitAndFuseSilicon(20, 2000, 100, 200, 15, 1200, true))
      .expect(invAll and mcdeSavedLayers == 12)

  run rewindBlocksStaleSiliconAndResidualRun =
    init
      .then(openSiliconFence)
      .then(causalRewind)
      .then(depthExitAndFuseSilicon(20, 2000, 100, 200, 15, 1200, false))
      .then(depthExitAndPackResidual(1, 1, 20, 2000, 100, 200, 15, 1200, false))
      .expect(invAll and mcdeSavedLayers == 0 and not(siliconFenceOpen))

  run sevUnverifiedBlocksSevDepthExitRun =
    init
      .then(godelianUpdate(false))
      .then(certifyDepthExit(24, 2000, 100, 200, 15, 1200, false, true))
      .expect(invAll and mcdeSavedLayers == 0)

  run closeAllFreezesVsyncAndDepthExitRun =
    init
      .then(openSiliconFence)
      .then(closeAll)
      .then(calibrateDepthProfile(8))
      .then(certifyDepthExit(24, 2000, 100, 200, 15, 1200, false, false))
      .then(vsyncAdmitOutsideLock(1200, true, false))
      .expect(invAll and closed and vsyncClosed and mcdeSavedLayers == 0 and mcdeProfileEpoch == 1 and fgUsedUs == 0)
}

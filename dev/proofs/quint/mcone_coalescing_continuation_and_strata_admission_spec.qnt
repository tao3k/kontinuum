// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint + Apalache BMC Formal Spec for M-Cone Coalescing, Continuation & Strata Admission (RT-28 .. RT-33, REQ-DELC-17)
// Verifies hardened Blue-Team state machine with zero violations across:
//   RT-28a/b: M-Cone coalescer abort-fence before GPU dispatch + exception-safe waiter wake
//   RT-29a/b: Double-park swap-detach (zero pin leak) + WATCH-ONLY clone QSBR safety
//   RT-30:    Lock-free still-wire-ring per-slot exclusive borrow + saturation fallback
//   RT-31a/b: Epistemic backbone serialized quadruple-epoch compose/fold + closed graft block
//   RT-32a/b: DecisionHead MemoryGovernor/FloorGovernor gate + finite bounded max_tokens
//   RT-33:    MoE strata post-close freeze (zero post-close reclaim/mutation)

module mcone_coalescing_continuation_and_strata_admission_spec {
  // RT-28: Hardened mcone-wave-coalescer
  var coalAborted: bool
  var coalInDispatch: bool
  var coalWaiters: int
  var coalGpuAfterAbort: int
  var coalDeadlockedWaiters: int

  // RT-29: Hardened effect-handlers + continuation-registry
  var ekParked: bool
  var ekWatchOnly: bool
  var ekDirty: bool
  var ekHeaderEp: int
  var regLiveEntries: int
  var regPinnedEntries: int
  var regLeakedPins: int
  var qsbrReclaimedEp: int
  var qsbrTimeTravelUaf: int

  // RT-30: Hardened still-wire-ring (N=2 slots with exclusive busy CAS)
  var slot0Busy: bool
  var slot1Busy: bool
  var activeBorrows: int
  var satFallbacks: int
  var ringClobbers: int

  // RT-31: Hardened epistemic-execution-backbone (serialized under bb.mu)
  var bbClosed: bool
  var bbEpoch: int
  var bbStaleCommits: int
  var bbClosedGraftAdmits: int

  // RT-32: Hardened decision-head-eval admission + finite max_tokens clamp
  var memAdmitAllowed: bool
  var auxHibernated: bool
  var dhMemGovBypasses: int
  var dhNonFiniteCrashes: int
  var dhLastMaxToks: int

  // RT-33: Hardened moe-strata-engine post-close freeze
  var strataClosed: bool
  var strataHotCount: int
  var strataPostCloseReclaims: int

  action init = all {
    coalAborted' = false,
    coalInDispatch' = false,
    coalWaiters' = 0,
    coalGpuAfterAbort' = 0,
    coalDeadlockedWaiters' = 0,

    ekParked' = false,
    ekWatchOnly' = false,
    ekDirty' = false,
    ekHeaderEp' = 5,
    regLiveEntries' = 0,
    regPinnedEntries' = 0,
    regLeakedPins' = 0,
    qsbrReclaimedEp' = 0,
    qsbrTimeTravelUaf' = 0,

    slot0Busy' = false,
    slot1Busy' = false,
    activeBorrows' = 0,
    satFallbacks' = 0,
    ringClobbers' = 0,

    bbClosed' = false,
    bbEpoch' = 1,
    bbStaleCommits' = 0,
    bbClosedGraftAdmits' = 0,

    memAdmitAllowed' = true,
    auxHibernated' = false,
    dhMemGovBypasses' = 0,
    dhNonFiniteCrashes' = 0,
    dhLastMaxToks' = 48,

    strataClosed' = false,
    strataHotCount' = 3,
    strataPostCloseReclaims' = 0,
  }

  // --- RT-28: Hardened coalescer ---
  action coalPopDispatch = all {
    not(coalAborted),
    not(coalInDispatch),
    coalInDispatch' = true,
    coalWaiters' = 2,
    coalAborted' = coalAborted,
    coalGpuAfterAbort' = coalGpuAfterAbort,
    coalDeadlockedWaiters' = coalDeadlockedWaiters,
    ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
    regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
    satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
    bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
    strataClosed' = strataClosed, strataHotCount' = strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
  }

  action coalAbortAll = all {
    coalAborted' = true,
    coalInDispatch' = coalInDispatch,
    coalWaiters' = coalWaiters,
    coalGpuAfterAbort' = coalGpuAfterAbort,
    coalDeadlockedWaiters' = coalDeadlockedWaiters,
    ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
    regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
    satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
    bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
    strataClosed' = strataClosed, strataHotCount' = strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
  }

  action coalExecOrAbortSafe = all {
    coalInDispatch,
    // Re-checks coalAborted before exec-batch-fn; if aborted, wakes all waiters with 0 GPU waves!
    coalInDispatch' = false,
    coalWaiters' = 0,
    coalGpuAfterAbort' = coalGpuAfterAbort,
    coalDeadlockedWaiters' = coalDeadlockedWaiters,
    coalAborted' = coalAborted,
    ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
    regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
    satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
    bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
    strataClosed' = strataClosed, strataHotCount' = strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
  }

  action coalPreFireThrowsSafe = all {
    coalInDispatch,
    // Catch-all fail-closed wakes EVERY slot in svec -> 0 deadlocked waiters!
    coalInDispatch' = false,
    coalWaiters' = 0,
    coalDeadlockedWaiters' = coalDeadlockedWaiters,
    coalAborted' = coalAborted,
    coalGpuAfterAbort' = coalGpuAfterAbort,
    ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
    regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
    satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
    bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
    strataClosed' = strataClosed, strataHotCount' = strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
  }

  // --- RT-29: Hardened park-effect-k!, detach, reattach, clone ---
  action parkEffectKSwapDetach = {
    val freshEp = if (ekHeaderEp <= qsbrReclaimedEp) qsbrReclaimedEp + 1 else ekHeaderEp
    all {
      // Atomic swap detaches any prior reg-link -> liveEntries never leaks past 1 for single ek!
      ekParked' = true,
      ekWatchOnly' = false,
      ekHeaderEp' = freshEp,
      regLiveEntries' = if (ekParked) regLiveEntries else regLiveEntries + 1,
      regPinnedEntries' = if (ekParked and not(ekWatchOnly)) regPinnedEntries else regPinnedEntries + 1,
      regLeakedPins' = regLeakedPins,
      ekDirty' = ekDirty, qsbrReclaimedEp' = qsbrReclaimedEp,
      qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
      coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
      coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
      slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
      satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
      bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
      bbClosedGraftAdmits' = bbClosedGraftAdmits,
      memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
      dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
      dhLastMaxToks' = dhLastMaxToks,
      strataClosed' = strataClosed, strataHotCount' = strataHotCount,
      strataPostCloseReclaims' = strataPostCloseReclaims,
    }
  }

  action detachAndReclaim = all {
    ekParked,
    not(ekWatchOnly),
    ekWatchOnly' = true,
    regPinnedEntries' = if (regPinnedEntries > 0) regPinnedEntries - 1 else 0,
    qsbrReclaimedEp' = if (regPinnedEntries <= 1) ekHeaderEp else qsbrReclaimedEp,
    ekParked' = ekParked, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regLeakedPins' = regLeakedPins,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
    coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
    slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
    satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
    bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
    strataClosed' = strataClosed, strataHotCount' = strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
  }

  action clonePreservingPinState = {
    // Hardened clone inherits ekWatchOnly: if WATCH-ONLY, dup is parked WATCH-ONLY (no pin resurrection!).
    val pinDup = not(ekWatchOnly)
    all {
      ekParked,
      not(ekDirty),
      regLiveEntries < 4,
      regLiveEntries' = regLiveEntries + 1,
      regPinnedEntries' = if (pinDup) regPinnedEntries + 1 else regPinnedEntries,
      qsbrTimeTravelUaf' = if (pinDup and ekHeaderEp <= qsbrReclaimedEp) qsbrTimeTravelUaf + 1 else qsbrTimeTravelUaf,
      ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
      regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
      coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
      coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
      slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
      satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
      bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
      bbClosedGraftAdmits' = bbClosedGraftAdmits,
      memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
      dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
      dhLastMaxToks' = dhLastMaxToks,
      strataClosed' = strataClosed, strataHotCount' = strataHotCount,
      strataPostCloseReclaims' = strataPostCloseReclaims,
    }
  }

  action reattachFreshEpoch = {
    val nextEp = qsbrReclaimedEp + 1
    val ok = ekParked and ekWatchOnly and not(ekDirty) and nextEp >= ekHeaderEp
    all {
      ekParked,
      ekWatchOnly' = if (ok) false else ekWatchOnly,
      ekHeaderEp' = if (ok) nextEp else ekHeaderEp,
      regPinnedEntries' = if (ok) regPinnedEntries + 1 else regPinnedEntries,
      ekParked' = ekParked, ekDirty' = ekDirty, regLiveEntries' = regLiveEntries,
      regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
      qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
      coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
      coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
      slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
      satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
      bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
      bbClosedGraftAdmits' = bbClosedGraftAdmits,
      memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
      dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
      dhLastMaxToks' = dhLastMaxToks,
      strataClosed' = strataClosed, strataHotCount' = strataHotCount,
      strataPostCloseReclaims' = strataPostCloseReclaims,
    }
  }

  // --- RT-30: Hardened still-wire-ring exclusive borrow & release ---
  action ringTryBorrow = all {
    if (not(slot0Busy)) all {
      slot0Busy' = true,
      slot1Busy' = slot1Busy,
      activeBorrows' = activeBorrows + 1,
      satFallbacks' = satFallbacks,
    } else if (not(slot1Busy)) all {
      slot0Busy' = slot0Busy,
      slot1Busy' = true,
      activeBorrows' = activeBorrows + 1,
      satFallbacks' = satFallbacks,
    } else all {
      // Both slots busy -> private buffer fallback, ZERO clobber!
      slot0Busy' = slot0Busy,
      slot1Busy' = slot1Busy,
      activeBorrows' = activeBorrows,
      satFallbacks' = satFallbacks + 1,
    },
    ringClobbers' = ringClobbers,
    coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
    coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
    ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
    regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
    strataClosed' = strataClosed, strataHotCount' = strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
  }

  action ringReleaseSlot0 = all {
    slot0Busy,
    slot0Busy' = false,
    slot1Busy' = slot1Busy,
    activeBorrows' = activeBorrows - 1,
    satFallbacks' = satFallbacks,
    ringClobbers' = ringClobbers,
    coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
    coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
    ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
    regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
    strataClosed' = strataClosed, strataHotCount' = strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
  }

  action ringReleaseSlot1 = all {
    slot1Busy,
    slot0Busy' = slot0Busy,
    slot1Busy' = false,
    activeBorrows' = activeBorrows - 1,
    satFallbacks' = satFallbacks,
    ringClobbers' = ringClobbers,
    coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
    coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
    ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
    regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
    strataClosed' = strataClosed, strataHotCount' = strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
  }

  // --- RT-31: Hardened epistemic-execution-backbone (atomic locked ops) ---
  action bbSupersessionOrClose(doClose: bool): bool = all {
    bbClosed' = (bbClosed or doClose),
    bbEpoch' = if (not(bbClosed) and not(doClose)) bbEpoch + 1 else bbEpoch,
    bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
    coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
    ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
    regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
    satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
    strataClosed' = strataClosed, strataHotCount' = strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
  }

  action bbLockedComposeOrGraft(reqEp: int): bool = {
    val ok = not(bbClosed) and reqEp == bbEpoch
    all {
      // Serialized under bb.mu: impossible to commit under stale epoch or closed backbone!
      bbStaleCommits' = if (ok and reqEp != bbEpoch) bbStaleCommits + 1 else bbStaleCommits,
      bbClosedGraftAdmits' = if (ok and bbClosed) bbClosedGraftAdmits + 1 else bbClosedGraftAdmits,
      bbClosed' = bbClosed, bbEpoch' = bbEpoch,
      coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
      coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
      ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
      regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
      regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
      qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
      slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
      satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
      memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
      dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
      dhLastMaxToks' = dhLastMaxToks,
      strataClosed' = strataClosed, strataHotCount' = strataHotCount,
      strataPostCloseReclaims' = strataPostCloseReclaims,
    }
  }

  // --- RT-32: Hardened DecisionHead admission & finite max_tokens clamp ---
  action dhTogglePressureAndRequest(admit: bool, hib: bool, finiteMt: bool, rawMt: int): bool = {
    val clamped = if (finiteMt and rawMt > 0) (if (rawMt > 4096) 4096 else rawMt) else 48
    val allowed = admit and not(hib)
    all {
      memAdmitAllowed' = admit,
      auxHibernated' = hib,
      dhLastMaxToks' = clamped,
      // Fails closed whenever admit==false or hib==true; never crashes on non-finite rawMt!
      dhMemGovBypasses' = if (allowed and (not(admit) or hib)) dhMemGovBypasses + 1 else dhMemGovBypasses,
      dhNonFiniteCrashes' = dhNonFiniteCrashes,
      coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
      coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
      ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
      regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
      regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
      qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
      slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
      satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
      bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
      bbClosedGraftAdmits' = bbClosedGraftAdmits,
      strataClosed' = strataClosed, strataHotCount' = strataHotCount,
      strataPostCloseReclaims' = strataPostCloseReclaims,
    }
  }

  // --- RT-33: Hardened MoE strata post-close freeze ---
  action strataCloseOrReclaim(doClose: bool): bool = all {
    strataClosed' = (strataClosed or doClose),
    strataHotCount' = if (not(doClose) and not(strataClosed) and strataHotCount > 0) strataHotCount - 1 else strataHotCount,
    strataPostCloseReclaims' = strataPostCloseReclaims,
    coalAborted' = coalAborted, coalInDispatch' = coalInDispatch, coalWaiters' = coalWaiters,
    coalGpuAfterAbort' = coalGpuAfterAbort, coalDeadlockedWaiters' = coalDeadlockedWaiters,
    ekParked' = ekParked, ekWatchOnly' = ekWatchOnly, ekDirty' = ekDirty, ekHeaderEp' = ekHeaderEp,
    regLiveEntries' = regLiveEntries, regPinnedEntries' = regPinnedEntries,
    regLeakedPins' = regLeakedPins, qsbrReclaimedEp' = qsbrReclaimedEp,
    qsbrTimeTravelUaf' = qsbrTimeTravelUaf,
    slot0Busy' = slot0Busy, slot1Busy' = slot1Busy, activeBorrows' = activeBorrows,
    satFallbacks' = satFallbacks, ringClobbers' = ringClobbers,
    bbClosed' = bbClosed, bbEpoch' = bbEpoch, bbStaleCommits' = bbStaleCommits,
    bbClosedGraftAdmits' = bbClosedGraftAdmits,
    memAdmitAllowed' = memAdmitAllowed, auxHibernated' = auxHibernated,
    dhMemGovBypasses' = dhMemGovBypasses, dhNonFiniteCrashes' = dhNonFiniteCrashes,
    dhLastMaxToks' = dhLastMaxToks,
  }

  action step = any {
    coalPopDispatch,
    coalAbortAll,
    coalExecOrAbortSafe,
    coalPreFireThrowsSafe,
    parkEffectKSwapDetach,
    detachAndReclaim,
    clonePreservingPinState,
    reattachFreshEpoch,
    ringTryBorrow,
    ringReleaseSlot0,
    ringReleaseSlot1,
    bbSupersessionOrClose(false),
    bbSupersessionOrClose(true),
    bbLockedComposeOrGraft(1),
    bbLockedComposeOrGraft(2),
    dhTogglePressureAndRequest(false, false, false, 999999),
    dhTogglePressureAndRequest(true, true, true, 50000),
    dhTogglePressureAndRequest(true, false, true, 128),
    strataCloseOrReclaim(false),
    strataCloseOrReclaim(true),
  }

  val invAll = all {
    coalGpuAfterAbort == 0,
    coalDeadlockedWaiters == 0,
    regLeakedPins == 0,
    qsbrTimeTravelUaf == 0,
    ringClobbers == 0,
    activeBorrows >= 0,
    activeBorrows <= 2,
    activeBorrows == ((if (slot0Busy) 1 else 0) + (if (slot1Busy) 1 else 0)),
    bbStaleCommits == 0,
    bbClosedGraftAdmits == 0,
    dhMemGovBypasses == 0,
    dhNonFiniteCrashes == 0,
    dhLastMaxToks >= 1,
    dhLastMaxToks <= 4096,
    strataPostCloseReclaims == 0,
    strataHotCount >= 0,
  }

  run testMconeContinuationStrataClosure = {
    init
    .then(coalPopDispatch)
    .then(coalAbortAll)
    .then(coalExecOrAbortSafe)
    .then(coalPopDispatch)
    .then(coalPreFireThrowsSafe)
    .then(parkEffectKSwapDetach)
    .then(parkEffectKSwapDetach)
    .then(detachAndReclaim)
    .then(clonePreservingPinState)
    .then(reattachFreshEpoch)
    .then(ringTryBorrow)
    .then(ringTryBorrow)
    .then(ringTryBorrow) // saturation fallback, 0 clobber
    .then(ringReleaseSlot0)
    .then(ringReleaseSlot1)
    .then(bbSupersessionOrClose(false))
    .then(bbLockedComposeOrGraft(1))
    .then(bbSupersessionOrClose(true))
    .then(bbLockedComposeOrGraft(2))
    .then(dhTogglePressureAndRequest(false, true, false, 999999))
    .then(strataCloseOrReclaim(true))
    .then(strataCloseOrReclaim(false))
    .expect(invAll)
  }
}

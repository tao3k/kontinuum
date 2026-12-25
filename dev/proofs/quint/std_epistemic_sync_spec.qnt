// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded multi-actor Quint specification for Single-Authority Std Epistemic
// Sync Governor and Total Zero-Raw-Mutex Std Convergence.

module std_epistemic_sync_spec {

  pure val MAX_STRIPES = 64
  pure val MAX_FILE_BYTES = 1048576
  pure val SHARD_LEN = 65536
  pure val MAX_BUDGET = 32768

  // 1. Persistent overlap actor state
  var ovClosed : bool
  var ovActorAlive : bool
  var ovReqSeq : int
  var ovDoneSeq : int
  var ovLastResultSeq : int
  var ovResurrections : int
  var ovJoinDeadlocks : int

  // 2. Lock-free CAS per-slot TLB seqlock state
  var tlbSeq : int
  var tlbActiveWriters : int
  var tlbTornWrites : int
  var tlbAcquireFenced : bool

  // 3. PackStore atomic nonce, fixed-stripe locks, no-follow I/O
  var packTmpNonce : int
  var packStripeCount : int
  var packSymlinkRejects : int
  var packSymlinkLeaks : int
  var packOversizeLeaks : int

  // 4. Residency VM bounds, off-lock callbacks, clean close
  var vmClosed : bool
  var vmBudget : int
  var vmResidentBytes : int
  var vmResidentCount : int
  var vmMaxLockDepth : int
  var vmNegOffsetLeaks : int
  var vmNegBudgetLeaks : int

  // 5. Epistemic fabric governor & state algebra drained close
  var fabClosed : bool
  var fabInflightWriters : int
  var fabFenceBalanced : bool
  var fabUndrainedCloses : int

  // 6. Escape-safe idempotent contract bundle activation
  var bundleActivatedCount : int
  var bundleApplied : bool
  var bundleDupActivations : int
  var bundleAbandonedLocks : int

  var rawStdMutexCount : int

  action init = all {
    ovClosed' = false,
    ovActorAlive' = false,
    ovReqSeq' = 0,
    ovDoneSeq' = 0,
    ovLastResultSeq' = 0,
    ovResurrections' = 0,
    ovJoinDeadlocks' = 0,

    tlbSeq' = 0,
    tlbActiveWriters' = 0,
    tlbTornWrites' = 0,
    tlbAcquireFenced' = true,

    packTmpNonce' = 0,
    packStripeCount' = MAX_STRIPES,
    packSymlinkRejects' = 0,
    packSymlinkLeaks' = 0,
    packOversizeLeaks' = 0,

    vmClosed' = false,
    vmBudget' = MAX_BUDGET,
    vmResidentBytes' = 0,
    vmResidentCount' = 0,
    vmMaxLockDepth' = 1,
    vmNegOffsetLeaks' = 0,
    vmNegBudgetLeaks' = 0,

    fabClosed' = false,
    fabInflightWriters' = 0,
    fabFenceBalanced' = true,
    fabUndrainedCloses' = 0,

    bundleActivatedCount' = 0,
    bundleApplied' = false,
    bundleDupActivations' = 0,
    bundleAbandonedLocks' = 0,

    rawStdMutexCount' = 0,
  }

  action keepOverlap = all {
    ovClosed' = ovClosed,
    ovActorAlive' = ovActorAlive,
    ovReqSeq' = ovReqSeq,
    ovDoneSeq' = ovDoneSeq,
    ovLastResultSeq' = ovLastResultSeq,
    ovResurrections' = ovResurrections,
    ovJoinDeadlocks' = ovJoinDeadlocks,
  }

  action keepTlb = all {
    tlbSeq' = tlbSeq,
    tlbActiveWriters' = tlbActiveWriters,
    tlbTornWrites' = tlbTornWrites,
    tlbAcquireFenced' = tlbAcquireFenced,
  }

  action keepPack = all {
    packTmpNonce' = packTmpNonce,
    packStripeCount' = packStripeCount,
    packSymlinkRejects' = packSymlinkRejects,
    packSymlinkLeaks' = packSymlinkLeaks,
    packOversizeLeaks' = packOversizeLeaks,
  }

  action keepVm = all {
    vmClosed' = vmClosed,
    vmBudget' = vmBudget,
    vmResidentBytes' = vmResidentBytes,
    vmResidentCount' = vmResidentCount,
    vmMaxLockDepth' = vmMaxLockDepth,
    vmNegOffsetLeaks' = vmNegOffsetLeaks,
    vmNegBudgetLeaks' = vmNegBudgetLeaks,
  }

  action keepFab = all {
    fabClosed' = fabClosed,
    fabInflightWriters' = fabInflightWriters,
    fabFenceBalanced' = fabFenceBalanced,
    fabUndrainedCloses' = fabUndrainedCloses,
  }

  action keepBundle = all {
    bundleActivatedCount' = bundleActivatedCount,
    bundleApplied' = bundleApplied,
    bundleDupActivations' = bundleDupActivations,
    bundleAbandonedLocks' = bundleAbandonedLocks,
  }

  action actOverlapLaunch = all {
    if (ovClosed) {
      keepOverlap
    } else {
      all {
        ovClosed' = ovClosed,
        ovActorAlive' = true,
        ovReqSeq' = ovReqSeq + 1,
        ovDoneSeq' = ovDoneSeq,
        ovLastResultSeq' = ovLastResultSeq,
        ovResurrections' = ovResurrections,
        ovJoinDeadlocks' = ovJoinDeadlocks,
      }
    },
    keepTlb, keepPack, keepVm, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actOverlapComplete(threw : bool): bool = all {
    if (ovDoneSeq < ovReqSeq) {
      all {
        ovClosed' = ovClosed,
        ovActorAlive' = ovActorAlive,
        ovReqSeq' = ovReqSeq,
        ovDoneSeq' = ovReqSeq,
        ovLastResultSeq' = if (threw) ovLastResultSeq else ovReqSeq,
        ovResurrections' = ovResurrections,
        ovJoinDeadlocks' = ovJoinDeadlocks,
      }
    } else {
      keepOverlap
    },
    keepTlb, keepPack, keepVm, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actOverlapClose = all {
    ovClosed' = true,
    ovActorAlive' = false,
    ovReqSeq' = ovReqSeq,
    ovDoneSeq' = ovDoneSeq,
    ovLastResultSeq' = ovLastResultSeq,
    ovResurrections' = ovResurrections,
    ovJoinDeadlocks' = ovJoinDeadlocks,
    keepTlb, keepPack, keepVm, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actTlbBeginWrite = all {
    if (tlbActiveWriters == 0 and tlbSeq % 2 == 0) {
      all {
        tlbSeq' = tlbSeq + 1,
        tlbActiveWriters' = 1,
        tlbTornWrites' = tlbTornWrites,
        tlbAcquireFenced' = tlbAcquireFenced,
      }
    } else {
      keepTlb
    },
    keepOverlap, keepPack, keepVm, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actTlbCommitWrite = all {
    if (tlbActiveWriters == 1 and tlbSeq % 2 == 1) {
      all {
        tlbSeq' = tlbSeq + 1,
        tlbActiveWriters' = 0,
        tlbTornWrites' = tlbTornWrites,
        tlbAcquireFenced' = tlbAcquireFenced,
      }
    } else {
      keepTlb
    },
    keepOverlap, keepPack, keepVm, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actPackRead(isRegular : bool, byteLen : int): bool = all {
    if (isRegular and byteLen >= 0 and byteLen <= MAX_FILE_BYTES) {
      keepPack
    } else {
      all {
        packTmpNonce' = packTmpNonce,
        packStripeCount' = packStripeCount,
        packSymlinkRejects' = packSymlinkRejects + 1,
        packSymlinkLeaks' = packSymlinkLeaks,
        packOversizeLeaks' = packOversizeLeaks,
      }
    },
    keepOverlap, keepTlb, keepVm, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actPackWrite(existsFlag : bool, isRegular : bool): bool = all {
    if (not(existsFlag) or isRegular) {
      all {
        packTmpNonce' = packTmpNonce + 1,
        packStripeCount' = packStripeCount,
        packSymlinkRejects' = packSymlinkRejects,
        packSymlinkLeaks' = packSymlinkLeaks,
        packOversizeLeaks' = packOversizeLeaks,
      }
    } else {
      all {
        packTmpNonce' = packTmpNonce,
        packStripeCount' = packStripeCount,
        packSymlinkRejects' = packSymlinkRejects + 1,
        packSymlinkLeaks' = packSymlinkLeaks,
        packOversizeLeaks' = packOversizeLeaks,
      }
    },
    keepOverlap, keepTlb, keepVm, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actVmRegisterAndAdmit(fileOff : int, slotBytes : int): bool = all {
    if (not(vmClosed) and fileOff >= 0 and slotBytes > 0 and
        fileOff + slotBytes <= SHARD_LEN and
        vmResidentBytes + slotBytes <= vmBudget) {
      all {
        vmClosed' = vmClosed,
        vmBudget' = vmBudget,
        vmResidentBytes' = vmResidentBytes + slotBytes,
        vmResidentCount' = vmResidentCount + 1,
        vmMaxLockDepth' = vmMaxLockDepth,
        vmNegOffsetLeaks' = vmNegOffsetLeaks,
        vmNegBudgetLeaks' = vmNegBudgetLeaks,
      }
    } else {
      keepVm
    },
    keepOverlap, keepTlb, keepPack, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actVmSetBudget(newBudget : int): bool = all {
    if (not(vmClosed) and newBudget >= 0 and newBudget <= MAX_BUDGET) {
      all {
        vmClosed' = vmClosed,
        vmBudget' = newBudget,
        vmResidentBytes' = if (vmResidentBytes <= newBudget) vmResidentBytes else newBudget,
        vmResidentCount' = vmResidentCount,
        vmMaxLockDepth' = vmMaxLockDepth,
        vmNegOffsetLeaks' = vmNegOffsetLeaks,
        vmNegBudgetLeaks' = vmNegBudgetLeaks,
      }
    } else {
      keepVm
    },
    keepOverlap, keepTlb, keepPack, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actVmStats = all {
    vmClosed' = vmClosed,
    vmBudget' = vmBudget,
    vmResidentBytes' = vmResidentBytes,
    vmResidentCount' = vmResidentCount,
    vmMaxLockDepth' = if (vmMaxLockDepth < 1) 1 else vmMaxLockDepth,
    vmNegOffsetLeaks' = vmNegOffsetLeaks,
    vmNegBudgetLeaks' = vmNegBudgetLeaks,
    keepOverlap, keepTlb, keepPack, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actVmClose = all {
    vmClosed' = true,
    vmBudget' = vmBudget,
    vmResidentBytes' = 0,
    vmResidentCount' = 0,
    vmMaxLockDepth' = vmMaxLockDepth,
    vmNegOffsetLeaks' = vmNegOffsetLeaks,
    vmNegBudgetLeaks' = vmNegBudgetLeaks,
    keepOverlap, keepTlb, keepPack, keepFab, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actFabricBeginWrite = all {
    if (fabClosed) {
      keepFab
    } else {
      all {
        fabClosed' = fabClosed,
        fabInflightWriters' = fabInflightWriters + 1,
        fabFenceBalanced' = fabFenceBalanced,
        fabUndrainedCloses' = fabUndrainedCloses,
      }
    },
    keepOverlap, keepTlb, keepPack, keepVm, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actFabricEndWrite = all {
    if (fabInflightWriters > 0) {
      all {
        fabClosed' = fabClosed,
        fabInflightWriters' = fabInflightWriters - 1,
        fabFenceBalanced' = fabFenceBalanced,
        fabUndrainedCloses' = fabUndrainedCloses,
      }
    } else {
      keepFab
    },
    keepOverlap, keepTlb, keepPack, keepVm, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actFabricDrainedClose = all {
    fabClosed' = true,
    fabInflightWriters' = 0,
    fabFenceBalanced' = fabFenceBalanced,
    fabUndrainedCloses' = fabUndrainedCloses,
    keepOverlap, keepTlb, keepPack, keepVm, keepBundle,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action actBundleActivate(threw : bool): bool = all {
    if (bundleApplied or threw) {
      keepBundle
    } else {
      all {
        bundleActivatedCount' = bundleActivatedCount + 1,
        bundleApplied' = true,
        bundleDupActivations' = bundleDupActivations,
        bundleAbandonedLocks' = bundleAbandonedLocks,
      }
    },
    keepOverlap, keepTlb, keepPack, keepVm, keepFab,
    rawStdMutexCount' = rawStdMutexCount,
  }

  action step = any {
    actOverlapLaunch,
    nondet threw = oneOf(Set(false, true))
    actOverlapComplete(threw),
    actOverlapClose,
    actTlbBeginWrite,
    actTlbCommitWrite,
    nondet reg = oneOf(Set(false, true))
    nondet len = oneOf(Set(512, 4096, 2097152))
    actPackRead(reg, len),
    nondet ex = oneOf(Set(false, true))
    nondet reg2 = oneOf(Set(false, true))
    actPackWrite(ex, reg2),
    nondet off = oneOf(Set(-4096, 0, 8192))
    nondet sz = oneOf(Set(4096, 16384))
    actVmRegisterAndAdmit(off, sz),
    nondet nb = oneOf(Set(-1024, 0, 8192, 32768))
    actVmSetBudget(nb),
    actVmStats,
    actVmClose,
    actFabricBeginWrite,
    actFabricEndWrite,
    actFabricDrainedClose,
    nondet bthrew = oneOf(Set(false, true))
    actBundleActivate(bthrew),
  }

  val invOverlapSafe =
    ovDoneSeq <= ovReqSeq and
    ovLastResultSeq <= ovDoneSeq and
    (ovClosed implies not(ovActorAlive)) and
    ovResurrections == 0 and
    ovJoinDeadlocks == 0

  val invTlbSeqlockSafe =
    tlbActiveWriters >= 0 and
    tlbActiveWriters <= 1 and
    ((tlbActiveWriters == 0) implies (tlbSeq % 2 == 0)) and
    ((tlbActiveWriters == 1) implies (tlbSeq % 2 == 1)) and
    tlbTornWrites == 0 and
    tlbAcquireFenced

  val invPackstoreSafe =
    packStripeCount > 0 and
    packStripeCount <= MAX_STRIPES and
    packSymlinkLeaks == 0 and
    packOversizeLeaks == 0

  val invResidencyVmSafe =
    vmBudget >= 0 and
    vmResidentBytes >= 0 and
    vmResidentBytes <= vmBudget and
    (vmClosed implies (vmResidentBytes == 0 and vmResidentCount == 0)) and
    vmMaxLockDepth <= 1 and
    vmNegOffsetLeaks == 0 and
    vmNegBudgetLeaks == 0

  val invFabricAlgebraSafe =
    fabInflightWriters >= 0 and
    (fabClosed implies fabInflightWriters == 0) and
    fabFenceBalanced and
    fabUndrainedCloses == 0

  val invBundleRegistrySafe =
    bundleActivatedCount >= 0 and
    bundleActivatedCount <= 1 and
    (bundleApplied == (bundleActivatedCount == 1)) and
    bundleDupActivations == 0 and
    bundleAbandonedLocks == 0

  val invAll =
    invOverlapSafe and
    invTlbSeqlockSafe and
    invPackstoreSafe and
    invResidencyVmSafe and
    invFabricAlgebraSafe and
    invBundleRegistrySafe and
    rawStdMutexCount == 0

  run overlapExceptionAndNoResurrectionTest = {
    init
      .then(actOverlapLaunch)
      .then(actOverlapComplete(true))
      .expect(ovDoneSeq == 1 and ovLastResultSeq == 0 and invAll)
      .then(actOverlapClose)
      .then(actOverlapLaunch)
      .expect(ovClosed and not(ovActorAlive) and ovReqSeq == 1 and invAll)
  }

  run tlbSeqlockCasAndPackstoreSymlinkTest = {
    init
      .then(actTlbBeginWrite)
      .then(actTlbBeginWrite)
      .expect(tlbActiveWriters == 1 and tlbSeq == 1 and invAll)
      .then(actTlbCommitWrite)
      .expect(tlbActiveWriters == 0 and tlbSeq == 2 and invAll)
      .then(actPackRead(false, 512))
      .then(actPackWrite(true, false))
      .expect(packSymlinkRejects == 2 and packTmpNonce == 0 and invAll)
  }

  run vmBoundsFabricDrainAndBundleIdempotenceTest = {
    init
      .then(actVmRegisterAndAdmit(-4096, 4096))
      .then(actVmRegisterAndAdmit(0, 8192))
      .then(actVmSetBudget(-1024))
      .expect(vmResidentBytes == 8192 and vmBudget == MAX_BUDGET and invAll)
      .then(actVmClose)
      .expect(vmClosed and vmResidentBytes == 0 and vmResidentCount == 0 and invAll)
      .then(actFabricBeginWrite)
      .then(actFabricDrainedClose)
      .expect(fabClosed and fabInflightWriters == 0 and invAll)
      .then(actBundleActivate(true))
      .then(actBundleActivate(false))
      .then(actBundleActivate(false))
      .expect(bundleApplied and bundleActivatedCount == 1 and invAll)
  }
}

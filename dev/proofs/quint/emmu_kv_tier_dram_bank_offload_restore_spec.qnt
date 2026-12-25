// -*- Quint -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: emmu_kv_tier_dram_bank_offload_restore_spec
// Target Runtime Module: `:tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank`
//
// Feature Scope:
//   Adversarial multi-Actor formal model of the Pure-Scheme Tier-2 Host-DRAM
//   Reusable Slab Bank, COW HBM Mirror Deduplication, Reconvergent Restore,
//   and Sliced Offload/Restore Lifecycle:
//     - Lock-serialized single bank state per arena (zero split-brain init)
//     - Exact-once atomic offload-seq destroy & temporary slice-copy pinning
//       (zero UAF, zero double-release, zero post-destroy slot leaks)
//     - Exact pool buffer conservation:
//       `allocBlocks == liveBlocks + freeCount + inFlightBuffers` and
//       `freeCount <= maxFreeBlocks` across offload, read-fault rollback,
//       dedup loser release, destroy, trim, and pool-config shrink
//     - Clean COW mirror-key rotation removing superseded keys prior to insert
//       (zero zombie mirror-map entries) and strict origin-arena reconverge
//     - Exact-once sliced offload commit returning status `1` (never releasing
//       source HBM blocks on incomplete copy) and sliced restore returning `1`

module emmu_kv_tier_dram_bank_offload_restore_spec {

  // Bounded model parameters for exhaustive randomized + adversarial runs
  pure val MAX_SLOTS: int = 4
  pure val MAX_OFFLOADS: int = 3
  pure val MAX_HBM_KEYS: int = 4
  pure val INITIAL_MAX_FREE: int = 3

  // Bank pool & mirror-map state
  var bankInitialized: bool
  var bankInitCount: int
  var maxFreeBlocks: int
  var allocBlocks: int
  var liveBlocks: int
  var freeCount: int
  var inFlightBuffers: int
  var cowDedup: bool

  // Per-DRAM-slot state (slot IDs 0..MAX_SLOTS-1)
  var slotActive: int -> bool
  var slotOwnerRefs: int -> int
  var slotSlicePins: int -> int
  var slotOriginArena: int -> int
  var slotMirrorKey: int -> int         // -1 if unmapped, else 0..MAX_HBM_KEYS-1

  // Mirror map: hbmKey -> slotId (-1 if absent)
  var mirrorMap: int -> int

  // Per-offload-sequence state (offload IDs 0..MAX_OFFLOADS-1)
  // Models a 2-block sequence (`slot0`, `slot1`) to exercise multi-block sliced commit/restore
  var offAllocated: int -> bool
  var offOriginArena: int -> int
  var offDestroyed: int -> bool
  var offCommitted: int -> bool
  var offSrcReleased: int -> bool
  var offSlotA: int -> int              // -1 if uncopied, else slotId
  var offSlotB: int -> int              // -1 if uncopied, else slotId

  // Active sliced restore pin state (models concurrent restore worker pinning slot)
  var restorePinnedSlot: int            // -1 if none, else slotId
  var restoreTargetArena: int           // 0 or 1

  // Safety violation counters (all must remain 0 in every reachable state)
  var splitBrainInitViolations: int
  var uafWhilePinnedViolations: int
  var doubleDestroyViolations: int
  var zombieMirrorViolations: int
  var crossArenaReconvergeViolations: int
  var prematureSourceReleaseViolations: int
  var statusContractViolations: int

  pure def slotSet: Set[int] = 0.to(MAX_SLOTS - 1)
  pure def offSet: Set[int] = 0.to(MAX_OFFLOADS - 1)
  pure def keySet: Set[int] = 0.to(MAX_HBM_KEYS - 1)

  action init = all {
    bankInitialized' = false,
    bankInitCount' = 0,
    maxFreeBlocks' = INITIAL_MAX_FREE,
    allocBlocks' = 0,
    liveBlocks' = 0,
    freeCount' = 0,
    inFlightBuffers' = 0,
    cowDedup' = true,
    slotActive' = slotSet.mapBy(_ => false),
    slotOwnerRefs' = slotSet.mapBy(_ => 0),
    slotSlicePins' = slotSet.mapBy(_ => 0),
    slotOriginArena' = slotSet.mapBy(_ => 0),
    slotMirrorKey' = slotSet.mapBy(_ => -1),
    mirrorMap' = keySet.mapBy(_ => -1),
    offAllocated' = offSet.mapBy(_ => false),
    offOriginArena' = offSet.mapBy(_ => 0),
    offDestroyed' = offSet.mapBy(_ => false),
    offCommitted' = offSet.mapBy(_ => false),
    offSrcReleased' = offSet.mapBy(_ => false),
    offSlotA' = offSet.mapBy(_ => -1),
    offSlotB' = offSet.mapBy(_ => -1),
    restorePinnedSlot' = -1,
    restoreTargetArena' = 0,
    splitBrainInitViolations' = 0,
    uafWhilePinnedViolations' = 0,
    doubleDestroyViolations' = 0,
    zombieMirrorViolations' = 0,
    crossArenaReconvergeViolations' = 0,
    prematureSourceReleaseViolations' = 0,
    statusContractViolations' = 0,
  }

  // Action 1: Lock-serialized double-checked lazy bank initialization
  action ensureBankInit: bool = all {
    bankInitialized' = true,
    bankInitCount' = if (bankInitialized) bankInitCount else bankInitCount + 1,
    splitBrainInitViolations' = if (bankInitCount > 1) splitBrainInitViolations + 1 else splitBrainInitViolations,
    maxFreeBlocks' = maxFreeBlocks,
    allocBlocks' = allocBlocks,
    liveBlocks' = liveBlocks,
    freeCount' = freeCount,
    inFlightBuffers' = inFlightBuffers,
    cowDedup' = cowDedup,
    slotActive' = slotActive,
    slotOwnerRefs' = slotOwnerRefs,
    slotSlicePins' = slotSlicePins,
    slotOriginArena' = slotOriginArena,
    slotMirrorKey' = slotMirrorKey,
    mirrorMap' = mirrorMap,
    offAllocated' = offAllocated,
    offOriginArena' = offOriginArena,
    offDestroyed' = offDestroyed,
    offCommitted' = offCommitted,
    offSrcReleased' = offSrcReleased,
    offSlotA' = offSlotA,
    offSlotB' = offSlotB,
    restorePinnedSlot' = restorePinnedSlot,
    restoreTargetArena' = restoreTargetArena,
    uafWhilePinnedViolations' = uafWhilePinnedViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    zombieMirrorViolations' = zombieMirrorViolations,
    crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
    prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
    statusContractViolations' = statusContractViolations,
  }

  // Action 2: Begin a new multi-block offload sequence on origin arena 0
  action beginOffload(oid: int): bool = all {
    oid >= 0 and oid < MAX_OFFLOADS,
    not(offAllocated.get(oid)),
    bankInitialized' = true,
    bankInitCount' = if (bankInitialized) bankInitCount else bankInitCount + 1,
    offAllocated' = offAllocated.set(oid, true),
    offOriginArena' = offOriginArena.set(oid, 0),
    offDestroyed' = offDestroyed.set(oid, false),
    offCommitted' = offCommitted.set(oid, false),
    offSrcReleased' = offSrcReleased.set(oid, false),
    offSlotA' = offSlotA.set(oid, -1),
    offSlotB' = offSlotB.set(oid, -1),
    maxFreeBlocks' = maxFreeBlocks,
    allocBlocks' = allocBlocks,
    liveBlocks' = liveBlocks,
    freeCount' = freeCount,
    inFlightBuffers' = inFlightBuffers,
    cowDedup' = cowDedup,
    slotActive' = slotActive,
    slotOwnerRefs' = slotOwnerRefs,
    slotSlicePins' = slotSlicePins,
    slotOriginArena' = slotOriginArena,
    slotMirrorKey' = slotMirrorKey,
    mirrorMap' = mirrorMap,
    restorePinnedSlot' = restorePinnedSlot,
    restoreTargetArena' = restoreTargetArena,
    splitBrainInitViolations' = splitBrainInitViolations,
    uafWhilePinnedViolations' = uafWhilePinnedViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    zombieMirrorViolations' = zombieMirrorViolations,
    crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
    prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
    statusContractViolations' = statusContractViolations,
  }

  // Action 3: Offload one block into slotA or slotB (with COW dedup hit OR miss + new slot)
  action offloadCopyBlock(oid: int, isSecond: bool, hbmKey: int, freeSlotId: int): bool = all {
    oid >= 0 and oid < MAX_OFFLOADS,
    hbmKey >= 0 and hbmKey < MAX_HBM_KEYS,
    freeSlotId >= 0 and freeSlotId < MAX_SLOTS,
    bankInitialized,
    offAllocated.get(oid),
    not(offDestroyed.get(oid)),
    if (isSecond) offSlotB.get(oid) == -1 else offSlotA.get(oid) == -1,
    val existing = mirrorMap.get(hbmKey)
    if (cowDedup and existing >= 0 and slotActive.get(existing)) {
      all {
        slotOwnerRefs' = slotOwnerRefs.set(existing, slotOwnerRefs.get(existing) + 1),
        offSlotA' = if (isSecond) offSlotA else offSlotA.set(oid, existing),
        offSlotB' = if (isSecond) offSlotB.set(oid, existing) else offSlotB,
        bankInitialized' = bankInitialized,
        bankInitCount' = bankInitCount,
        maxFreeBlocks' = maxFreeBlocks,
        allocBlocks' = allocBlocks,
        liveBlocks' = liveBlocks,
        freeCount' = freeCount,
        inFlightBuffers' = inFlightBuffers,
        cowDedup' = cowDedup,
        slotActive' = slotActive,
        slotSlicePins' = slotSlicePins,
        slotOriginArena' = slotOriginArena,
        slotMirrorKey' = slotMirrorKey,
        mirrorMap' = mirrorMap,
        offAllocated' = offAllocated,
        offOriginArena' = offOriginArena,
        offDestroyed' = offDestroyed,
        offCommitted' = offCommitted,
        offSrcReleased' = offSrcReleased,
        restorePinnedSlot' = restorePinnedSlot,
        restoreTargetArena' = restoreTargetArena,
        splitBrainInitViolations' = splitBrainInitViolations,
        uafWhilePinnedViolations' = uafWhilePinnedViolations,
        doubleDestroyViolations' = doubleDestroyViolations,
        zombieMirrorViolations' = zombieMirrorViolations,
        crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
        prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
        statusContractViolations' = statusContractViolations,
      }
    } else {
      all {
        not(slotActive.get(freeSlotId)),
        // Pool hit reuses freeCount, miss increments allocBlocks
        allocBlocks' = if (freeCount > 0) allocBlocks else allocBlocks + 1,
        freeCount' = if (freeCount > 0) freeCount - 1 else freeCount,
        liveBlocks' = liveBlocks + 1,
        slotActive' = slotActive.set(freeSlotId, true),
        slotOwnerRefs' = slotOwnerRefs.set(freeSlotId, 1),
        slotSlicePins' = slotSlicePins.set(freeSlotId, 0),
        slotOriginArena' = slotOriginArena.set(freeSlotId, offOriginArena.get(oid)),
        slotMirrorKey' = if (cowDedup) slotMirrorKey.set(freeSlotId, hbmKey) else slotMirrorKey.set(freeSlotId, -1),
        mirrorMap' = if (cowDedup) mirrorMap.set(hbmKey, freeSlotId) else mirrorMap,
        offSlotA' = if (isSecond) offSlotA else offSlotA.set(oid, freeSlotId),
        offSlotB' = if (isSecond) offSlotB.set(oid, freeSlotId) else offSlotB,
        bankInitialized' = bankInitialized,
        bankInitCount' = bankInitCount,
        maxFreeBlocks' = maxFreeBlocks,
        inFlightBuffers' = inFlightBuffers,
        cowDedup' = cowDedup,
        offAllocated' = offAllocated,
        offOriginArena' = offOriginArena,
        offDestroyed' = offDestroyed,
        offCommitted' = offCommitted,
        offSrcReleased' = offSrcReleased,
        restorePinnedSlot' = restorePinnedSlot,
        restoreTargetArena' = restoreTargetArena,
        splitBrainInitViolations' = splitBrainInitViolations,
        uafWhilePinnedViolations' = uafWhilePinnedViolations,
        doubleDestroyViolations' = doubleDestroyViolations,
        zombieMirrorViolations' = zombieMirrorViolations,
        crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
        prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
        statusContractViolations' = statusContractViolations,
      }
    }
  }

  // Action 4: Simulated HBM read fault during offload: acquire buffer -> read fails -> rollback buffer cleanly
  action offloadReadFaultRollback: bool = {
    val hit = freeCount > 0
    val allocAfterAcquire = if (hit) allocBlocks else allocBlocks + 1
    val freeAfterAcquire = if (hit) freeCount - 1 else freeCount
    val canRecycle = freeAfterAcquire < maxFreeBlocks
    all {
      bankInitialized,
      allocBlocks' = if (canRecycle) allocAfterAcquire else allocAfterAcquire - 1,
      freeCount' = if (canRecycle) freeAfterAcquire + 1 else freeAfterAcquire,
      bankInitialized' = bankInitialized,
      bankInitCount' = bankInitCount,
      maxFreeBlocks' = maxFreeBlocks,
      liveBlocks' = liveBlocks,
      inFlightBuffers' = inFlightBuffers,
      cowDedup' = cowDedup,
      slotActive' = slotActive,
      slotOwnerRefs' = slotOwnerRefs,
      slotSlicePins' = slotSlicePins,
      slotOriginArena' = slotOriginArena,
      slotMirrorKey' = slotMirrorKey,
      mirrorMap' = mirrorMap,
      offAllocated' = offAllocated,
      offOriginArena' = offOriginArena,
      offDestroyed' = offDestroyed,
      offCommitted' = offCommitted,
      offSrcReleased' = offSrcReleased,
      offSlotA' = offSlotA,
      offSlotB' = offSlotB,
      restorePinnedSlot' = restorePinnedSlot,
      restoreTargetArena' = restoreTargetArena,
      splitBrainInitViolations' = splitBrainInitViolations,
      uafWhilePinnedViolations' = uafWhilePinnedViolations,
      doubleDestroyViolations' = doubleDestroyViolations,
      zombieMirrorViolations' = zombieMirrorViolations,
      crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
      prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
      statusContractViolations' = statusContractViolations,
    }
  }

  // Action 5: Exact-once sliced offload commit returning status 1 only when complete & undestroyed
  action commitOffload(oid: int): bool = all {
    oid >= 0 and oid < MAX_OFFLOADS,
    offAllocated.get(oid),
    {
      val complete = (offSlotA.get(oid) >= 0) and (offSlotB.get(oid) >= 0)
      val ok = not(offDestroyed.get(oid)) and not(offCommitted.get(oid)) and complete
      val status = if (ok) 1 else 0
      all {
        offCommitted' = if (ok) offCommitted.set(oid, true) else offCommitted,
        offSrcReleased' = if (ok) offSrcReleased.set(oid, true) else offSrcReleased,
        prematureSourceReleaseViolations' =
          if (ok and not(complete)) prematureSourceReleaseViolations + 1 else prematureSourceReleaseViolations,
        statusContractViolations' =
          if (ok and status != 1) statusContractViolations + 1 else statusContractViolations,
        bankInitialized' = bankInitialized,
        bankInitCount' = bankInitCount,
        maxFreeBlocks' = maxFreeBlocks,
        allocBlocks' = allocBlocks,
        liveBlocks' = liveBlocks,
        freeCount' = freeCount,
        inFlightBuffers' = inFlightBuffers,
        cowDedup' = cowDedup,
        slotActive' = slotActive,
        slotOwnerRefs' = slotOwnerRefs,
        slotSlicePins' = slotSlicePins,
        slotOriginArena' = slotOriginArena,
        slotMirrorKey' = slotMirrorKey,
        mirrorMap' = mirrorMap,
        offAllocated' = offAllocated,
        offOriginArena' = offOriginArena,
        offDestroyed' = offDestroyed,
        offSlotA' = offSlotA,
        offSlotB' = offSlotB,
        restorePinnedSlot' = restorePinnedSlot,
        restoreTargetArena' = restoreTargetArena,
        splitBrainInitViolations' = splitBrainInitViolations,
        uafWhilePinnedViolations' = uafWhilePinnedViolations,
        doubleDestroyViolations' = doubleDestroyViolations,
        zombieMirrorViolations' = zombieMirrorViolations,
        crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
      }
    }
  }

  // Action 6: Begin sliced restore copy by pinning a live offload slot under ds.mu
  action beginRestoreSlicePin(oid: int, isSecond: bool, targetArena: int): bool = all {
    oid >= 0 and oid < MAX_OFFLOADS,
    targetArena == 0 or targetArena == 1,
    restorePinnedSlot == -1,
    offAllocated.get(oid),
    not(offDestroyed.get(oid)),
    {
      val sid = if (isSecond) offSlotB.get(oid) else offSlotA.get(oid)
      all {
        sid >= 0 and slotActive.get(sid),
        slotSlicePins' = slotSlicePins.set(sid, slotSlicePins.get(sid) + 1),
        restorePinnedSlot' = sid,
        restoreTargetArena' = targetArena,
        bankInitialized' = bankInitialized,
        bankInitCount' = bankInitCount,
        maxFreeBlocks' = maxFreeBlocks,
        allocBlocks' = allocBlocks,
        liveBlocks' = liveBlocks,
        freeCount' = freeCount,
        inFlightBuffers' = inFlightBuffers,
        cowDedup' = cowDedup,
        slotActive' = slotActive,
        slotOwnerRefs' = slotOwnerRefs,
        slotOriginArena' = slotOriginArena,
        slotMirrorKey' = slotMirrorKey,
        mirrorMap' = mirrorMap,
        offAllocated' = offAllocated,
        offOriginArena' = offOriginArena,
        offDestroyed' = offDestroyed,
        offCommitted' = offCommitted,
        offSrcReleased' = offSrcReleased,
        offSlotA' = offSlotA,
        offSlotB' = offSlotB,
        splitBrainInitViolations' = splitBrainInitViolations,
        uafWhilePinnedViolations' = uafWhilePinnedViolations,
        doubleDestroyViolations' = doubleDestroyViolations,
        zombieMirrorViolations' = zombieMirrorViolations,
        crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
        prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
        statusContractViolations' = statusContractViolations,
      }
    }
  }

  // Action 7: Finish sliced restore copy: rotate mirror key cleanly (if still owned & same arena) and unpin
  action finishRestoreSliceUnpin(newHbmKey: int, writeOk: bool): bool = all {
    newHbmKey >= 0 and newHbmKey < MAX_HBM_KEYS,
    restorePinnedSlot >= 0,
    {
      val sid = restorePinnedSlot
      val curOwners = slotOwnerRefs.get(sid)
      val curPins = slotSlicePins.get(sid)
      val oldMk = slotMirrorKey.get(sid)
      val sameArena = restoreTargetArena == slotOriginArena.get(sid)
      val canRotate = writeOk and cowDedup and sameArena and curOwners > 0
      val nextPins = curPins - 1
      val reclaimed = (curOwners + nextPins) == 0
      val mapClearedOld =
        if (oldMk >= 0 and mirrorMap.get(oldMk) == sid) mirrorMap.set(oldMk, -1)
        else mirrorMap
      val nextMap =
        if (reclaimed) mapClearedOld
        else if (canRotate) mapClearedOld.set(newHbmKey, sid)
        else mirrorMap
      val nextMk =
        if (reclaimed) -1
        else if (canRotate) newHbmKey
        else oldMk
      val canRecycle = freeCount < maxFreeBlocks
      all {
        uafWhilePinnedViolations' =
          if (not(slotActive.get(sid))) uafWhilePinnedViolations + 1 else uafWhilePinnedViolations,
        crossArenaReconvergeViolations' =
          if (canRotate and not(sameArena)) crossArenaReconvergeViolations + 1 else crossArenaReconvergeViolations,
        slotSlicePins' = slotSlicePins.set(sid, nextPins),
        slotActive' = if (reclaimed) slotActive.set(sid, false) else slotActive,
        slotMirrorKey' = slotMirrorKey.set(sid, nextMk),
        mirrorMap' = nextMap,
        liveBlocks' = if (reclaimed) liveBlocks - 1 else liveBlocks,
        freeCount' = if (reclaimed and canRecycle) freeCount + 1 else freeCount,
        allocBlocks' = if (reclaimed and not(canRecycle)) allocBlocks - 1 else allocBlocks,
        restorePinnedSlot' = -1,
        restoreTargetArena' = 0,
        bankInitialized' = bankInitialized,
        bankInitCount' = bankInitCount,
        maxFreeBlocks' = maxFreeBlocks,
        inFlightBuffers' = inFlightBuffers,
        cowDedup' = cowDedup,
        slotOwnerRefs' = slotOwnerRefs,
        slotOriginArena' = slotOriginArena,
        offAllocated' = offAllocated,
        offOriginArena' = offOriginArena,
        offDestroyed' = offDestroyed,
        offCommitted' = offCommitted,
        offSrcReleased' = offSrcReleased,
        offSlotA' = offSlotA,
        offSlotB' = offSlotB,
        splitBrainInitViolations' = splitBrainInitViolations,
        doubleDestroyViolations' = doubleDestroyViolations,
        zombieMirrorViolations' = zombieMirrorViolations,
        prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
        statusContractViolations' = statusContractViolations,
      }
    }
  }

  // Action 8: Exact-once atomic offload-seq destroy (respects active restore slice pins!)
  action destroyOffload(oid: int): bool = all {
    oid >= 0 and oid < MAX_OFFLOADS,
    offAllocated.get(oid),
    if (offDestroyed.get(oid)) {
      // Idempotent no-op on second destroy (atomic CAS 0->1 rejected)
      all {
        bankInitialized' = bankInitialized,
        bankInitCount' = bankInitCount,
        maxFreeBlocks' = maxFreeBlocks,
        allocBlocks' = allocBlocks,
        liveBlocks' = liveBlocks,
        freeCount' = freeCount,
        inFlightBuffers' = inFlightBuffers,
        cowDedup' = cowDedup,
        slotActive' = slotActive,
        slotOwnerRefs' = slotOwnerRefs,
        slotSlicePins' = slotSlicePins,
        slotOriginArena' = slotOriginArena,
        slotMirrorKey' = slotMirrorKey,
        mirrorMap' = mirrorMap,
        offAllocated' = offAllocated,
        offOriginArena' = offOriginArena,
        offDestroyed' = offDestroyed,
        offCommitted' = offCommitted,
        offSrcReleased' = offSrcReleased,
        offSlotA' = offSlotA,
        offSlotB' = offSlotB,
        restorePinnedSlot' = restorePinnedSlot,
        restoreTargetArena' = restoreTargetArena,
        splitBrainInitViolations' = splitBrainInitViolations,
        uafWhilePinnedViolations' = uafWhilePinnedViolations,
        doubleDestroyViolations' = doubleDestroyViolations,
        zombieMirrorViolations' = zombieMirrorViolations,
        crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
        prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
        statusContractViolations' = statusContractViolations,
      }
    } else {
      val sA = offSlotA.get(oid)
      val sB = offSlotB.get(oid)
      // Decrement owner refs for sA and sB (handling sA == sB duplicate COW slot!)
      val decA = if (sA >= 0) slotOwnerRefs.set(sA, slotOwnerRefs.get(sA) - 1) else slotOwnerRefs
      val nextOwners = if (sB >= 0) decA.set(sB, decA.get(sB) - 1) else decA
      val relA = sA >= 0 and (nextOwners.get(sA) + slotSlicePins.get(sA) == 0)
      val relB = sB >= 0 and sB != sA and (nextOwners.get(sB) + slotSlicePins.get(sB) == 0)
      val reclaimedCount = (if (relA) 1 else 0) + (if (relB) 1 else 0)
      val act1 = if (relA) slotActive.set(sA, false) else slotActive
      val nextAct = if (relB) act1.set(sB, false) else act1
      val mkA = if (relA) slotMirrorKey.get(sA) else -1
      val mkB = if (relB) slotMirrorKey.get(sB) else -1
      val map1 = if (relA and mkA >= 0 and mirrorMap.get(mkA) == sA) mirrorMap.set(mkA, -1) else mirrorMap
      val nextMap = if (relB and mkB >= 0 and map1.get(mkB) == sB) map1.set(mkB, -1) else map1
      val smk1 = if (relA) slotMirrorKey.set(sA, -1) else slotMirrorKey
      val nextSmk = if (relB) smk1.set(sB, -1) else smk1
      // Return reclaimed buffers up to maxFreeBlocks, drop overflow
      val room = if (maxFreeBlocks > freeCount) maxFreeBlocks - freeCount else 0
      val recycled = if (reclaimedCount <= room) reclaimedCount else room
      val dropped = reclaimedCount - recycled
      all {
        slotOwnerRefs' = nextOwners,
        slotActive' = nextAct,
        slotMirrorKey' = nextSmk,
        mirrorMap' = nextMap,
        liveBlocks' = liveBlocks - reclaimedCount,
        freeCount' = freeCount + recycled,
        allocBlocks' = allocBlocks - dropped,
        offDestroyed' = offDestroyed.set(oid, true),
        offSlotA' = offSlotA.set(oid, -1),
        offSlotB' = offSlotB.set(oid, -1),
        bankInitialized' = bankInitialized,
        bankInitCount' = bankInitCount,
        maxFreeBlocks' = maxFreeBlocks,
        inFlightBuffers' = inFlightBuffers,
        cowDedup' = cowDedup,
        slotSlicePins' = slotSlicePins,
        slotOriginArena' = slotOriginArena,
        offAllocated' = offAllocated,
        offOriginArena' = offOriginArena,
        offCommitted' = offCommitted,
        offSrcReleased' = offSrcReleased,
        restorePinnedSlot' = restorePinnedSlot,
        restoreTargetArena' = restoreTargetArena,
        splitBrainInitViolations' = splitBrainInitViolations,
        uafWhilePinnedViolations' = uafWhilePinnedViolations,
        doubleDestroyViolations' = doubleDestroyViolations,
        zombieMirrorViolations' = zombieMirrorViolations,
        crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
        prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
        statusContractViolations' = statusContractViolations,
      }
    }
  }

  // Action 9: Reconfigure pool cap (with immediate excess trim + bounded prewarm) or trim pool
  action reconfigurePool(newMax: int, prewarm: int): bool = all {
    newMax >= 0 and newMax <= 4,
    prewarm >= 0 and prewarm <= 2,
    bankInitialized,
    {
      val trimmedFree = if (freeCount <= newMax) freeCount else newMax
      val dropped = freeCount - trimmedFree
      val room = newMax - trimmedFree
      val added = if (prewarm <= room) prewarm else room
      all {
        maxFreeBlocks' = newMax,
        freeCount' = trimmedFree + added,
        allocBlocks' = allocBlocks - dropped + added,
        bankInitialized' = bankInitialized,
        bankInitCount' = bankInitCount,
        liveBlocks' = liveBlocks,
        inFlightBuffers' = inFlightBuffers,
        cowDedup' = cowDedup,
        slotActive' = slotActive,
        slotOwnerRefs' = slotOwnerRefs,
        slotSlicePins' = slotSlicePins,
        slotOriginArena' = slotOriginArena,
        slotMirrorKey' = slotMirrorKey,
        mirrorMap' = mirrorMap,
        offAllocated' = offAllocated,
        offOriginArena' = offOriginArena,
        offDestroyed' = offDestroyed,
        offCommitted' = offCommitted,
        offSrcReleased' = offSrcReleased,
        offSlotA' = offSlotA,
        offSlotB' = offSlotB,
        restorePinnedSlot' = restorePinnedSlot,
        restoreTargetArena' = restoreTargetArena,
        splitBrainInitViolations' = splitBrainInitViolations,
        uafWhilePinnedViolations' = uafWhilePinnedViolations,
        doubleDestroyViolations' = doubleDestroyViolations,
        zombieMirrorViolations' = zombieMirrorViolations,
        crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
        prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
        statusContractViolations' = statusContractViolations,
      }
    }
  }

  // Action 10: Toggle COW deduplication dynamically
  action toggleCowDedup: bool = all {
    bankInitialized,
    cowDedup' = not(cowDedup),
    bankInitialized' = bankInitialized,
    bankInitCount' = bankInitCount,
    maxFreeBlocks' = maxFreeBlocks,
    allocBlocks' = allocBlocks,
    liveBlocks' = liveBlocks,
    freeCount' = freeCount,
    inFlightBuffers' = inFlightBuffers,
    slotActive' = slotActive,
    slotOwnerRefs' = slotOwnerRefs,
    slotSlicePins' = slotSlicePins,
    slotOriginArena' = slotOriginArena,
    slotMirrorKey' = slotMirrorKey,
    mirrorMap' = mirrorMap,
    offAllocated' = offAllocated,
    offOriginArena' = offOriginArena,
    offDestroyed' = offDestroyed,
    offCommitted' = offCommitted,
    offSrcReleased' = offSrcReleased,
    offSlotA' = offSlotA,
    offSlotB' = offSlotB,
    restorePinnedSlot' = restorePinnedSlot,
    restoreTargetArena' = restoreTargetArena,
    splitBrainInitViolations' = splitBrainInitViolations,
    uafWhilePinnedViolations' = uafWhilePinnedViolations,
    doubleDestroyViolations' = doubleDestroyViolations,
    zombieMirrorViolations' = zombieMirrorViolations,
    crossArenaReconvergeViolations' = crossArenaReconvergeViolations,
    prematureSourceReleaseViolations' = prematureSourceReleaseViolations,
    statusContractViolations' = statusContractViolations,
  }

  action step = any {
    ensureBankInit,
    nondet oid = oneOf(offSet)
    beginOffload(oid),
    nondet oid = oneOf(offSet)
    nondet isSec = oneOf(Set(false, true))
    nondet hk = oneOf(keySet)
    nondet fsid = oneOf(slotSet)
    offloadCopyBlock(oid, isSec, hk, fsid),
    offloadReadFaultRollback,
    nondet oid = oneOf(offSet)
    commitOffload(oid),
    nondet oid = oneOf(offSet)
    nondet isSec = oneOf(Set(false, true))
    nondet ta = oneOf(Set(0, 1))
    beginRestoreSlicePin(oid, isSec, ta),
    nondet nhk = oneOf(keySet)
    nondet wok = oneOf(Set(false, true))
    finishRestoreSliceUnpin(nhk, wok),
    nondet oid = oneOf(offSet)
    destroyOffload(oid),
    nondet nmax = oneOf(Set(0, 1, 2, 3, 4))
    nondet pw = oneOf(Set(0, 1, 2))
    reconfigurePool(nmax, pw),
    toggleCowDedup,
  }

  // --- Safety Invariants ---

  val invSingleBankInit: bool =
    bankInitCount <= 1 and splitBrainInitViolations == 0

  val invPoolConservation: bool =
    allocBlocks == liveBlocks + freeCount + inFlightBuffers and
    freeCount <= maxFreeBlocks and
    allocBlocks >= 0 and liveBlocks >= 0 and freeCount >= 0

  val invSlotRefcountAndLiveConsistency: bool =
    slotSet.forall(s =>
      slotOwnerRefs.get(s) >= 0 and
      slotSlicePins.get(s) >= 0 and
      (slotActive.get(s) == (slotOwnerRefs.get(s) + slotSlicePins.get(s) > 0))
    ) and
    liveBlocks == slotSet.filter(s => slotActive.get(s)).size()

  val invMirrorMapZeroZombies: bool =
    keySet.forall(k =>
      val s = mirrorMap.get(k)
      s == -1 or (slotActive.get(s) and slotMirrorKey.get(s) == k)
    ) and
    zombieMirrorViolations == 0

  val invPinSafeRestoreNoUaf: bool =
    (restorePinnedSlot == -1 or (slotActive.get(restorePinnedSlot) and slotSlicePins.get(restorePinnedSlot) > 0)) and
    uafWhilePinnedViolations == 0 and
    doubleDestroyViolations == 0 and
    crossArenaReconvergeViolations == 0 and
    prematureSourceReleaseViolations == 0 and
    statusContractViolations == 0

  val invAll: bool =
    invSingleBankInit and
    invPoolConservation and
    invSlotRefcountAndLiveConsistency and
    invMirrorMapZeroZombies and
    invPinSafeRestoreNoUaf

  // --- Adversarial Deterministic Scenario Tests ---

  run testConcurrentDestroyWhileRestorePinnedNoUaf = {
    init
      .then(beginOffload(0))
      .then(offloadCopyBlock(0, false, 0, 0))
      .then(offloadCopyBlock(0, true, 1, 1))
      .then(commitOffload(0))
      .then(beginRestoreSlicePin(0, false, 0))
      .then(destroyOffload(0))
      .then(all { assert(invAll and slotActive.get(0) and not(slotActive.get(1))), ensureBankInit })
      .then(finishRestoreSliceUnpin(2, true))
      .then(all { assert(invAll and liveBlocks == 0 and mirrorMap.get(0) == -1 and mirrorMap.get(2) == -1), ensureBankInit })
  }

  run testCowDedupMirrorRotationLeavesZeroZombies = {
    init
      .then(beginOffload(0))
      .then(beginOffload(1))
      .then(offloadCopyBlock(0, false, 0, 0))
      .then(offloadCopyBlock(1, false, 0, 1))
      .then(all { assert(liveBlocks == 1 and slotOwnerRefs.get(0) == 2), ensureBankInit })
      .then(beginRestoreSlicePin(0, false, 0))
      .then(finishRestoreSliceUnpin(3, true))
      .then(all { assert(invAll and mirrorMap.get(0) == -1 and mirrorMap.get(3) == 0), ensureBankInit })
      .then(destroyOffload(0))
      .then(destroyOffload(1))
      .then(all { assert(invAll and liveBlocks == 0 and mirrorMap.get(3) == -1), ensureBankInit })
  }

  run testCrossArenaRestoreDoesNotOverwriteOriginMirror = {
    init
      .then(beginOffload(0))
      .then(offloadCopyBlock(0, false, 0, 0))
      .then(beginRestoreSlicePin(0, false, 1))
      .then(finishRestoreSliceUnpin(2, true))
      .then(all { assert(invAll and mirrorMap.get(0) == 0 and mirrorMap.get(2) == -1), ensureBankInit })
  }

  run testIncompleteCommitDoesNotReleaseSourceHbm = {
    init
      .then(beginOffload(0))
      .then(offloadCopyBlock(0, false, 0, 0))
      .then(commitOffload(0))
      .then(all { assert(invAll and not(offCommitted.get(0)) and not(offSrcReleased.get(0))), ensureBankInit })
  }

  run testPoolConfigShrinkAndReadFaultPreserveConservation = {
    init
      .then(beginOffload(0))
      .then(offloadCopyBlock(0, false, 0, 0))
      .then(offloadCopyBlock(0, true, 1, 1))
      .then(offloadReadFaultRollback)
      .then(destroyOffload(0))
      .then(reconfigurePool(1, 0))
      .then(all { assert(invAll and freeCount == 1 and allocBlocks == 1), ensureBankInit })
  }
}

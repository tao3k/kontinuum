// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Namespace: Runtime.SyncPublication
// Feature:   RuntimeSyncPublicationConvergence
//
// Bounded multi-actor concurrent interleaving model for Kontinuum's runtime
// atomic publication and owned-mutex guard protocol:
//   - Two single-flight capability initializers (`initA`, `initB`) racing under
//     `with-owned-mutex-wait` with both normal publication and exception /
//     continuation-escape failure injection.
//   - Wait-free `'acquire` capability reader (`reader`) running concurrently
//     with single-flight `'release` publication.
//   - Two concurrent checkpoint writers (`writerA`, `writerB`) interleaving
//     wait-free `atomic-fxbox+/fetch!` temp-file sequence allocation, temp-file
//     writes, guarded dual-slot `.ckpt` / `.prev` rotation, and mid-critical-
//     section exception / non-local continuation escapes.
//
// Strictly bounded concurrency protocol — unbounded algebraic, C3 precedence,
// RecordDescription frame, Patch/Invalidation, and global injectivity proofs
// live separately in `dev/proofs/lean/RuntimeSyncPublicationSafety.lean`.

module runtime_sync_publication_spec {

  // Actor phases for single-flight capability initialization
  pure val INIT_IDLE       : str = "idle"
  pure val INIT_HOLD_LOCK  : str = "hold_lock"
  pure val INIT_PROBING    : str = "probing"
  pure val INIT_DONE       : str = "done"

  // Actor phases for concurrent checkpoint writers
  pure val WR_IDLE         : str = "idle"
  pure val WR_TEMP_ALLOC   : str = "temp_alloc"
  pure val WR_STORE_LOCKED : str = "store_locked"

  // Capability publication state
  pure val CAPS_EMPTY   : int = 0
  pure val CAPS_VALID_A : int = 101
  pure val CAPS_VALID_B : int = 202

  // Lock ownership sentinels
  pure val OWNER_NONE : str = "none"

  // State variables
  // 1. Substrate capability atomic-box + owned-mutex guard
  var capsBox           : int         // 0 = #f, >0 = published valid caps digest
  var capsLockOwner     : str         // "none" | "initA" | "initB"
  var initAPhase        : str
  var initBPhase        : str
  var initATargetCaps   : int
  var initBTargetCaps   : int
  var readerObserved    : int         // Last value observed by wait-free acquire reader
  var readerSawValid    : bool        // Latch once reader observes a published caps value
  var capsInitFailures  : int         // Count of exception/escape exits during probe

  // 2. Wait-free atomic temp-seq + guarded dual-slot checkpoint store
  var atomicTempSeq     : int         // Monotonic wait-free counter (fx+ 1 (fetch-add 1))
  var storeLockOwner    : str         // "none" | "writerA" | "writerB"
  var writerAPhase      : str
  var writerBPhase      : str
  var writerATempId     : int         // 0 when no in-flight temp file
  var writerBTempId     : int
  var primarySlotValid  : bool        // Is primary `.ckpt` currently verified?
  var primaryEpoch      : int
  var prevSlotValid     : bool        // Is `.prev` backup verified?
  var prevEpoch         : int
  var escapeCount       : int         // Count of mid-guard exception/continuation escapes
  var completedRotates  : int

  action init = all {
    capsBox'          = CAPS_EMPTY,
    capsLockOwner'    = OWNER_NONE,
    initAPhase'       = INIT_IDLE,
    initBPhase'       = INIT_IDLE,
    initATargetCaps'  = CAPS_VALID_A,
    initBTargetCaps'  = CAPS_VALID_B,
    readerObserved'   = CAPS_EMPTY,
    readerSawValid'   = false,
    capsInitFailures' = 0,
    atomicTempSeq'    = 0,
    storeLockOwner'   = OWNER_NONE,
    writerAPhase'     = WR_IDLE,
    writerBPhase'     = WR_IDLE,
    writerATempId'    = 0,
    writerBTempId'    = 0,
    primarySlotValid' = true,
    primaryEpoch'     = 1,
    prevSlotValid'    = true,
    prevEpoch'        = 0,
    escapeCount'      = 0,
    completedRotates' = 0,
  }

  // ---- Subsystem 1: Single-Flight Substrate Caps + Wait-Free Reader ----

  action capsInitAcquire(actorId: str): bool = all {
    capsLockOwner == OWNER_NONE,
    if (actorId == "initA") {
      all {
        initAPhase == INIT_IDLE,
        initAPhase' = INIT_HOLD_LOCK,
        initBPhase' = initBPhase,
      }
    } else {
      all {
        initBPhase == INIT_IDLE,
        initBPhase' = INIT_HOLD_LOCK,
        initAPhase' = initAPhase,
      }
    },
    capsLockOwner' = actorId,
    capsBox' = capsBox,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    capsInitFailures' = capsInitFailures,
    atomicTempSeq' = atomicTempSeq,
    storeLockOwner' = storeLockOwner,
    writerAPhase' = writerAPhase,
    writerBPhase' = writerBPhase,
    writerATempId' = writerATempId,
    writerBTempId' = writerBTempId,
    primarySlotValid' = primarySlotValid,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    escapeCount' = escapeCount,
    completedRotates' = completedRotates,
  }

  // Fast re-check inside owned-mutex guard: if already published, release cleanly.
  action capsInitRecheckHit(actorId: str): bool = all {
    capsLockOwner == actorId,
    capsBox != CAPS_EMPTY,
    if (actorId == "initA") {
      all {
        initAPhase == INIT_HOLD_LOCK,
        initAPhase' = INIT_DONE,
        initBPhase' = initBPhase,
      }
    } else {
      all {
        initBPhase == INIT_HOLD_LOCK,
        initBPhase' = INIT_DONE,
        initAPhase' = initAPhase,
      }
    },
    capsLockOwner' = OWNER_NONE,
    capsBox' = capsBox,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    capsInitFailures' = capsInitFailures,
    atomicTempSeq' = atomicTempSeq,
    storeLockOwner' = storeLockOwner,
    writerAPhase' = writerAPhase,
    writerBPhase' = writerBPhase,
    writerATempId' = writerATempId,
    writerBTempId' = writerBTempId,
    primarySlotValid' = primarySlotValid,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    escapeCount' = escapeCount,
    completedRotates' = completedRotates,
  }

  // Begin probing when atomic-box is still empty.
  action capsInitBeginProbe(actorId: str): bool = all {
    capsLockOwner == actorId,
    capsBox == CAPS_EMPTY,
    if (actorId == "initA") {
      all {
        initAPhase == INIT_HOLD_LOCK,
        initAPhase' = INIT_PROBING,
        initBPhase' = initBPhase,
      }
    } else {
      all {
        initBPhase == INIT_HOLD_LOCK,
        initBPhase' = INIT_PROBING,
        initAPhase' = initAPhase,
      }
    },
    capsLockOwner' = capsLockOwner,
    capsBox' = capsBox,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    capsInitFailures' = capsInitFailures,
    atomicTempSeq' = atomicTempSeq,
    storeLockOwner' = storeLockOwner,
    writerAPhase' = writerAPhase,
    writerBPhase' = writerBPhase,
    writerATempId' = writerATempId,
    writerBTempId' = writerBTempId,
    primarySlotValid' = primarySlotValid,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    escapeCount' = escapeCount,
    completedRotates' = completedRotates,
  }

  // Probe throws exception or escapes via continuation: with-owned-mutex-wait
  // GUARANTEES releasing capsLockOwner back to OWNER_NONE with capsBox untouched!
  action capsInitProbeEscape(actorId: str): bool = all {
    capsLockOwner == actorId,
    if (actorId == "initA") {
      all {
        initAPhase == INIT_PROBING,
        initAPhase' = INIT_IDLE,
        initBPhase' = initBPhase,
      }
    } else {
      all {
        initBPhase == INIT_PROBING,
        initBPhase' = INIT_IDLE,
        initAPhase' = initAPhase,
      }
    },
    capsLockOwner' = OWNER_NONE,
    capsBox' = capsBox,
    capsInitFailures' = capsInitFailures + 1,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    atomicTempSeq' = atomicTempSeq,
    storeLockOwner' = storeLockOwner,
    writerAPhase' = writerAPhase,
    writerBPhase' = writerBPhase,
    writerATempId' = writerATempId,
    writerBTempId' = writerBTempId,
    primarySlotValid' = primarySlotValid,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    escapeCount' = escapeCount + 1,
    completedRotates' = completedRotates,
  }

  // Probe succeeds: atomic-box-set! with 'release fence, then owned-mutex unlock.
  action capsInitPublish(actorId: str): bool = all {
    capsLockOwner == actorId,
    capsBox == CAPS_EMPTY,
    if (actorId == "initA") {
      all {
        initAPhase == INIT_PROBING,
        initAPhase' = INIT_DONE,
        initBPhase' = initBPhase,
        capsBox' = initATargetCaps,
      }
    } else {
      all {
        initBPhase == INIT_PROBING,
        initBPhase' = INIT_DONE,
        initAPhase' = initAPhase,
        capsBox' = initBTargetCaps,
      }
    },
    capsLockOwner' = OWNER_NONE,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    capsInitFailures' = capsInitFailures,
    atomicTempSeq' = atomicTempSeq,
    storeLockOwner' = storeLockOwner,
    writerAPhase' = writerAPhase,
    writerBPhase' = writerBPhase,
    writerATempId' = writerATempId,
    writerBTempId' = writerBTempId,
    primarySlotValid' = primarySlotValid,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    escapeCount' = escapeCount,
    completedRotates' = completedRotates,
  }

  // Wait-free 'acquire reader executes at any point without acquiring any lock.
  action waitFreeCapsRead: bool = all {
    readerObserved' = capsBox,
    readerSawValid' = (readerSawValid or (capsBox != CAPS_EMPTY)),
    capsBox' = capsBox,
    capsLockOwner' = capsLockOwner,
    initAPhase' = initAPhase,
    initBPhase' = initBPhase,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    capsInitFailures' = capsInitFailures,
    atomicTempSeq' = atomicTempSeq,
    storeLockOwner' = storeLockOwner,
    writerAPhase' = writerAPhase,
    writerBPhase' = writerBPhase,
    writerATempId' = writerATempId,
    writerBTempId' = writerBTempId,
    primarySlotValid' = primarySlotValid,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    escapeCount' = escapeCount,
    completedRotates' = completedRotates,
  }

  // ---- Subsystem 2: Wait-Free Atomic Temp-Seq + Guarded Dual-Slot Rotation ----

  // Wait-free atomic fetch-add allocates a unique temp-file sequence outside any lock.
  action writerAllocTempSeq(actorId: str): bool = all {
    atomicTempSeq < 200,
    if (actorId == "writerA") {
      all {
        writerAPhase == WR_IDLE,
        writerAPhase' = WR_TEMP_ALLOC,
        writerATempId' = atomicTempSeq + 1,
        writerBPhase' = writerBPhase,
        writerBTempId' = writerBTempId,
      }
    } else {
      all {
        writerBPhase == WR_IDLE,
        writerBPhase' = WR_TEMP_ALLOC,
        writerBTempId' = atomicTempSeq + 1,
        writerAPhase' = writerAPhase,
        writerATempId' = writerATempId,
      }
    },
    atomicTempSeq' = atomicTempSeq + 1,
    capsBox' = capsBox,
    capsLockOwner' = capsLockOwner,
    initAPhase' = initAPhase,
    initBPhase' = initBPhase,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    capsInitFailures' = capsInitFailures,
    storeLockOwner' = storeLockOwner,
    primarySlotValid' = primarySlotValid,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    escapeCount' = escapeCount,
    completedRotates' = completedRotates,
  }

  // Acquire owned-mutex guard on DurableCheckpointStore.
  action writerAcquireStoreGuard(actorId: str): bool = all {
    storeLockOwner == OWNER_NONE,
    if (actorId == "writerA") {
      all {
        writerAPhase == WR_TEMP_ALLOC,
        writerAPhase' = WR_STORE_LOCKED,
        writerBPhase' = writerBPhase,
      }
    } else {
      all {
        writerBPhase == WR_TEMP_ALLOC,
        writerBPhase' = WR_STORE_LOCKED,
        writerAPhase' = writerAPhase,
      }
    },
    storeLockOwner' = actorId,
    capsBox' = capsBox,
    capsLockOwner' = capsLockOwner,
    initAPhase' = initAPhase,
    initBPhase' = initBPhase,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    capsInitFailures' = capsInitFailures,
    atomicTempSeq' = atomicTempSeq,
    writerATempId' = writerATempId,
    writerBTempId' = writerBTempId,
    primarySlotValid' = primarySlotValid,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    escapeCount' = escapeCount,
    completedRotates' = completedRotates,
  }

  // Commit dual-slot rotation: only promotes primary -> .prev if primary is verified!
  action writerCommitRotate(actorId: str): bool = all {
    storeLockOwner == actorId,
    if (actorId == "writerA") {
      all {
        writerAPhase == WR_STORE_LOCKED,
        writerAPhase' = WR_IDLE,
        writerATempId' = 0,
        writerBPhase' = writerBPhase,
        writerBTempId' = writerBTempId,
      }
    } else {
      all {
        writerBPhase == WR_STORE_LOCKED,
        writerBPhase' = WR_IDLE,
        writerBTempId' = 0,
        writerAPhase' = writerAPhase,
        writerATempId' = writerATempId,
      }
    },
    storeLockOwner' = OWNER_NONE,
    prevSlotValid' = if (primarySlotValid) true else prevSlotValid,
    prevEpoch'     = if (primarySlotValid) primaryEpoch else prevEpoch,
    primarySlotValid' = true,
    primaryEpoch'     = primaryEpoch + 1,
    completedRotates' = completedRotates + 1,
    capsBox' = capsBox,
    capsLockOwner' = capsLockOwner,
    initAPhase' = initAPhase,
    initBPhase' = initBPhase,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    capsInitFailures' = capsInitFailures,
    atomicTempSeq' = atomicTempSeq,
    escapeCount' = escapeCount,
  }

  // Exception or non-local continuation escape inside guarded store mutation:
  // native with-owned-mutex-wait unwinds lock ownership cleanly and drops temp file.
  action writerGuardEscape(actorId: str): bool = all {
    storeLockOwner == actorId,
    if (actorId == "writerA") {
      all {
        writerAPhase == WR_STORE_LOCKED,
        writerAPhase' = WR_IDLE,
        writerATempId' = 0,
        writerBPhase' = writerBPhase,
        writerBTempId' = writerBTempId,
      }
    } else {
      all {
        writerBPhase == WR_STORE_LOCKED,
        writerBPhase' = WR_IDLE,
        writerBTempId' = 0,
        writerAPhase' = writerAPhase,
        writerATempId' = writerATempId,
      }
    },
    storeLockOwner' = OWNER_NONE,
    escapeCount' = escapeCount + 1,
    capsBox' = capsBox,
    capsLockOwner' = capsLockOwner,
    initAPhase' = initAPhase,
    initBPhase' = initBPhase,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    capsInitFailures' = capsInitFailures,
    atomicTempSeq' = atomicTempSeq,
    primarySlotValid' = primarySlotValid,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    completedRotates' = completedRotates,
  }

  // External storage fault corrupts primary `.ckpt` on disk (models tamper/crash);
  // `.prev` remains verified and subsequent rotation refuses to poison `.prev`.
  action diskCorruptPrimary: bool = all {
    storeLockOwner == OWNER_NONE,
    primarySlotValid == true,
    primarySlotValid' = false,
    capsBox' = capsBox,
    capsLockOwner' = capsLockOwner,
    initAPhase' = initAPhase,
    initBPhase' = initBPhase,
    initATargetCaps' = initATargetCaps,
    initBTargetCaps' = initBTargetCaps,
    readerObserved' = readerObserved,
    readerSawValid' = readerSawValid,
    capsInitFailures' = capsInitFailures,
    atomicTempSeq' = atomicTempSeq,
    storeLockOwner' = storeLockOwner,
    writerAPhase' = writerAPhase,
    writerBPhase' = writerBPhase,
    writerATempId' = writerATempId,
    writerBTempId' = writerBTempId,
    primaryEpoch' = primaryEpoch,
    prevSlotValid' = prevSlotValid,
    prevEpoch' = prevEpoch,
    escapeCount' = escapeCount,
    completedRotates' = completedRotates,
  }

  action step = any {
    capsInitAcquire("initA"),
    capsInitAcquire("initB"),
    capsInitRecheckHit("initA"),
    capsInitRecheckHit("initB"),
    capsInitBeginProbe("initA"),
    capsInitBeginProbe("initB"),
    capsInitProbeEscape("initA"),
    capsInitProbeEscape("initB"),
    capsInitPublish("initA"),
    capsInitPublish("initB"),
    waitFreeCapsRead,
    writerAllocTempSeq("writerA"),
    writerAllocTempSeq("writerB"),
    writerAcquireStoreGuard("writerA"),
    writerAcquireStoreGuard("writerB"),
    writerCommitRotate("writerA"),
    writerCommitRotate("writerB"),
    writerGuardEscape("writerA"),
    writerGuardEscape("writerB"),
    diskCorruptPrimary,
  }

  // ---- Bounded Multi-Actor Concurrency Safety Invariants ----

  // 1. Strict mutual exclusion on single-flight capability lock
  val invCapsMutualExclusion: bool =
    not((initAPhase == INIT_HOLD_LOCK or initAPhase == INIT_PROBING) and
        (initBPhase == INIT_HOLD_LOCK or initBPhase == INIT_PROBING))

  // 2. Zero abandoned capability lock after normal return, exception, or escape
  val invNoAbandonedCapsLock: bool =
    ((capsLockOwner == "initA") implies (initAPhase == INIT_HOLD_LOCK or initAPhase == INIT_PROBING)) and
    ((capsLockOwner == "initB") implies (initBPhase == INIT_HOLD_LOCK or initBPhase == INIT_PROBING)) and
    ((capsLockOwner == OWNER_NONE) implies
      (initAPhase != INIT_HOLD_LOCK and initAPhase != INIT_PROBING and
       initBPhase != INIT_HOLD_LOCK and initBPhase != INIT_PROBING))

  // 3. Wait-free acquire reader never observes an unvalidated value and once it
  //    sees a published capability, every subsequent acquire read stays valid.
  val invWaitFreeAcquireLinearizable: bool =
    (capsBox == CAPS_EMPTY or capsBox == CAPS_VALID_A or capsBox == CAPS_VALID_B) and
    (readerObserved == CAPS_EMPTY or readerObserved == capsBox) and
    (readerSawValid implies (capsBox != CAPS_EMPTY and readerObserved == capsBox))

  // 4. Strict mutual exclusion and zero abandoned lock on guarded checkpoint store
  val invStoreGuardMutualExclusionAndNoLeak: bool =
    not(writerAPhase == WR_STORE_LOCKED and writerBPhase == WR_STORE_LOCKED) and
    ((storeLockOwner == "writerA") implies (writerAPhase == WR_STORE_LOCKED)) and
    ((storeLockOwner == "writerB") implies (writerBPhase == WR_STORE_LOCKED)) and
    ((storeLockOwner == OWNER_NONE) implies
      (writerAPhase != WR_STORE_LOCKED and writerBPhase != WR_STORE_LOCKED))

  // 5. Concurrent checkpoint writers always hold strictly disjoint temp-file IDs
  val invDisjointInFlightTempFiles: bool =
    (writerATempId != 0 and writerBTempId != 0) implies (writerATempId != writerBTempId)

  // 6. Dual-slot `.prev` backup is NEVER poisoned by an unverified primary
  val invPrevSlotNeverPoisoned: bool =
    prevSlotValid == true and prevEpoch < primaryEpoch

  val safetyInvariant: bool = all {
    invCapsMutualExclusion,
    invNoAbandonedCapsLock,
    invWaitFreeAcquireLinearizable,
    invStoreGuardMutualExclusionAndNoLeak,
    invDisjointInFlightTempFiles,
    invPrevSlotNeverPoisoned,
  }

  // ---- Deterministic Adversarial Interleaving Tests ----

  // Test 1: initA throws during probe -> lock unwinds cleanly -> initB succeeds
  //         -> wait-free acquire reader observes valid caps!
  run probeEscapeNeverDeadlocksTest = {
    init
      .then(capsInitAcquire("initA"))
      .then(capsInitBeginProbe("initA"))
      .then(capsInitProbeEscape("initA"))
      .expect(capsLockOwner == OWNER_NONE and capsBox == CAPS_EMPTY and capsInitFailures == 1)
      .then(capsInitAcquire("initB"))
      .then(capsInitBeginProbe("initB"))
      .then(capsInitPublish("initB"))
      .then(waitFreeCapsRead)
      .expect(capsBox == CAPS_VALID_B and readerObserved == CAPS_VALID_B and safetyInvariant)
  }

  // Test 2: Single-flight re-check hit: initA publishes, initB acquires lock,
  //         sees capsBox already published, and exits without overwriting.
  run singleFlightRecheckPreservesWinnerTest = {
    init
      .then(capsInitAcquire("initA"))
      .then(capsInitBeginProbe("initA"))
      .then(capsInitPublish("initA"))
      .then(capsInitAcquire("initB"))
      .then(capsInitRecheckHit("initB"))
      .then(waitFreeCapsRead)
      .expect(capsBox == CAPS_VALID_A and capsLockOwner == OWNER_NONE and safetyInvariant)
  }

  // Test 3: Concurrent writers allocate disjoint wait-free temp IDs; writerA
  //         escapes mid-guard via call/cc; writerB acquires guard cleanly and commits.
  run guardEscapeAllowsPeerProgressTest = {
    init
      .then(writerAllocTempSeq("writerA"))
      .then(writerAllocTempSeq("writerB"))
      .expect(writerATempId == 1 and writerBTempId == 2 and invDisjointInFlightTempFiles)
      .then(writerAcquireStoreGuard("writerA"))
      .then(writerGuardEscape("writerA"))
      .expect(storeLockOwner == OWNER_NONE and escapeCount == 1)
      .then(writerAcquireStoreGuard("writerB"))
      .then(writerCommitRotate("writerB"))
      .expect(storeLockOwner == OWNER_NONE and completedRotates == 1 and primaryEpoch == 2 and safetyInvariant)
  }

  // Test 4: Disk corrupts primary `.ckpt`, concurrent writer rotates: `.prev`
  //         is NOT overwritten with corrupt primary, and new primary heals cleanly.
  run poisonImmuneDualSlotRotationTest = {
    init
      .then(writerAllocTempSeq("writerA"))
      .then(writerAcquireStoreGuard("writerA"))
      .then(writerCommitRotate("writerA"))
      .then(diskCorruptPrimary)
      .expect(primarySlotValid == false and prevSlotValid == true and prevEpoch == 1)
      .then(writerAllocTempSeq("writerB"))
      .then(writerAcquireStoreGuard("writerB"))
      .then(writerCommitRotate("writerB"))
      .expect(primarySlotValid == true and prevSlotValid == true and prevEpoch == 1 and primaryEpoch == 3 and safetyInvariant)
  }
}

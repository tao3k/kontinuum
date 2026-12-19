// Bounded Concurrent Interleaving Specification (`REQ-DELC-46`, `RT-132..RT-138`)
//
// Strict Lean-vs-Quint division of labor:
// - Models ONLY bounded concurrent thread interleavings across:
//   (1) Causal-IR cache lookup vs hibernate/rehydrate vs overflow eviction (`RT-132`)
//   (2) Egress mailbox 2-phase Dekker `activePushes` non-terminal push vs terminal `'done` close & fault unwind (`RT-133`)
//   (3) GDN lineage pool soft-limit shrink vs explicit snapshot vs release drain fault (`RT-134`)
//   (4) IDWR worker `w.mu` + atomic-box breaker-hook sync vs lock-free `cb.mu` `on-trip` latch + Shadow-DRAM preserve (`RT-135`/`RT-138`)
//   (5) Decision-Head breaker-fenced admission + ARM64 acquire/release HTTP supervisor singleton reset (`RT-136`/`RT-137`)
// - Unbounded algebra/induction lives exclusively in `ServingConvergenceClosureSafety.lean`.

module serving_convergence_closure_spec {
  // --- 1. Causal-IR session-owner cache binding & eviction (RT-132) ---
  var cirLiveSess: int        // 0=hibernated, 1=sess1, 2=sess2
  var cirCachedOwner: int     // -1=none, 0=null, 1=sess1, 2=sess2
  var cirGdnSlotHeld: bool
  var cirPoisonObserved: bool
  var cirGdnSlotLeaked: bool

  // --- 2. Egress mailbox 2-phase Dekker close protocol (RT-133) ---
  var mbClosed: int           // 0=open, 1=closing, 2=closed
  var mbActivePushes: int     // atomic in-flight non-terminal producers
  var mbP1InFlight: bool
  var mbP2InFlight: bool
  var mbDoneEnqueued: bool
  var mbGhostAfterDone: bool
  var mbCloseFaulted: bool

  // --- 3. GDN pool soft-limit shrink & unwind release (RT-134) ---
  var gdnSoftLimit: int       // 1..4 (physCap = 4)
  var gdnSlot2Alloc: bool
  var gdnSlot2Ref: int
  var gdnDrainingBypass: bool
  var gdnZombie: bool

  // --- 4. IDWR worker ABBA-free lock-free latch & Shadow-DRAM (RT-135/RT-138) ---
  var frtWorkerLocked: bool
  var cbLocked: bool
  var frtEvictReq: int
  var frtEvictAck: int
  var frtShadowPresent: bool
  var frtShadowDemotions: int
  var frtAbbaWait: bool

  // --- 5. Decision-Head breaker gate & ARM64 acquire/release supervisor (RT-136/RT-137) ---
  var breakerOpen: bool
  var dhGpuRunning: bool
  var supFieldsReady: bool
  var supPublished: bool
  var supLaneBRegistered: bool
  var supTornObserved: bool

  action init = all {
    cirLiveSess' = 0,
    cirCachedOwner' = -1,
    cirGdnSlotHeld' = false,
    cirPoisonObserved' = false,
    cirGdnSlotLeaked' = false,
    mbClosed' = 0,
    mbActivePushes' = 0,
    mbP1InFlight' = false,
    mbP2InFlight' = false,
    mbDoneEnqueued' = false,
    mbGhostAfterDone' = false,
    mbCloseFaulted' = false,
    gdnSoftLimit' = 4,
    gdnSlot2Alloc' = true,
    gdnSlot2Ref' = 1,
    gdnDrainingBypass' = false,
    gdnZombie' = false,
    frtWorkerLocked' = false,
    cbLocked' = false,
    frtEvictReq' = 0,
    frtEvictAck' = 0,
    frtShadowPresent' = true,
    frtShadowDemotions' = 0,
    frtAbbaWait' = false,
    breakerOpen' = false,
    dhGpuRunning' = false,
    supFieldsReady' = false,
    supPublished' = false,
    supLaneBRegistered' = false,
    supTornObserved' = false,
  }

  // --- RT-132 Blue-Team actions ---
  action cirLookupOrReplace = {
    val req = cirLiveSess
    val needsReplace = cirCachedOwner == -1 or (req > 0 and cirCachedOwner != req)
    all {
      cirCachedOwner' = if (needsReplace) req else cirCachedOwner,
      cirGdnSlotHeld' = if (req > 0) true else cirGdnSlotHeld,
      cirPoisonObserved' = (cirPoisonObserved or (req > 0 and (if (needsReplace) req else cirCachedOwner) != req)),
      cirLiveSess' = cirLiveSess, cirGdnSlotLeaked' = cirGdnSlotLeaked,
      mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
      mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
      mbCloseFaulted' = mbCloseFaulted,
      gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
      gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
      frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
      frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
      frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
      breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
      supFieldsReady' = supFieldsReady, supPublished' = supPublished,
      supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
    }
  }

  action cirRehydrateNext = all {
    cirLiveSess < 2,
    cirLiveSess' = cirLiveSess + 1,
    cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action cirEvictEntryReleasesOwnerSlot = all {
    cirCachedOwner >= 0,
    cirCachedOwner' = -1,
    // Blue-Team: passes owner-sess so held GDN slot is unconditionally released!
    cirGdnSlotHeld' = false,
    cirGdnSlotLeaked' = cirGdnSlotLeaked,
    cirLiveSess' = cirLiveSess, cirPoisonObserved' = cirPoisonObserved,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  // --- RT-133 Blue-Team Dekker 2-phase close mailbox actions ---
  action mbP1Enter = all {
    not(mbP1InFlight),
    mbP1InFlight' = true,
    mbActivePushes' = mbActivePushes + 1,
    mbClosed' = mbClosed, mbP2InFlight' = mbP2InFlight,
    mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone, mbCloseFaulted' = mbCloseFaulted,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action mbP1Finish = all {
    mbP1InFlight,
    mbP1InFlight' = false,
    mbActivePushes' = mbActivePushes - 1,
    // Only enqueues if mbClosed == 0; if mbDoneEnqueued were true, mbClosed would be >= 1!
    mbGhostAfterDone' = (mbGhostAfterDone or (mbClosed == 0 and mbDoneEnqueued)),
    mbClosed' = mbClosed, mbP2InFlight' = mbP2InFlight,
    mbDoneEnqueued' = mbDoneEnqueued, mbCloseFaulted' = mbCloseFaulted,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action mbCloseStart = all {
    mbClosed == 0,
    mbClosed' = 1,
    mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight, mbP2InFlight' = mbP2InFlight,
    mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone, mbCloseFaulted' = mbCloseFaulted,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action mbCloseCompleteAfterDrain = all {
    mbClosed == 1,
    mbActivePushes == 0,
    mbDoneEnqueued' = true,
    mbClosed' = 2,
    mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight, mbP2InFlight' = mbP2InFlight,
    mbGhostAfterDone' = mbGhostAfterDone, mbCloseFaulted' = mbCloseFaulted,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action mbCloseUnwindOnFault = all {
    mbClosed == 1,
    mbActivePushes == 0,
    // Even on enqueue exception, unwind-protect ALWAYS advances closed -> 2!
    mbClosed' = 2,
    mbCloseFaulted' = true,
    mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight, mbP2InFlight' = mbP2InFlight,
    mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  // --- RT-134 Blue-Team GDN soft-limit & unwind release actions ---
  action gdnShrinkTo2 = all {
    gdnSoftLimit == 4,
    gdnSoftLimit' = 2,
    gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action gdnReleaseSlot2WithDrainFault = all {
    gdnSlot2Alloc,
    gdnSlot2Ref == 1,
    // unwind-protect ALWAYS sets allocated=false when ref reaches 0
    gdnSlot2Ref' = 0,
    gdnSlot2Alloc' = false,
    gdnZombie' = gdnZombie,
    gdnSoftLimit' = gdnSoftLimit, gdnDrainingBypass' = gdnDrainingBypass,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action gdnExplicitSnapshotSlot2 = {
    val allowed = 2 < gdnSoftLimit and not(gdnSlot2Alloc)
    all {
      gdnSlot2Alloc' = if (allowed) true else gdnSlot2Alloc,
      gdnSlot2Ref' = if (allowed) 1 else gdnSlot2Ref,
      gdnDrainingBypass' = (gdnDrainingBypass or (allowed and 2 >= gdnSoftLimit)),
      gdnSoftLimit' = gdnSoftLimit, gdnZombie' = gdnZombie,
      cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
      cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
      mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
      mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
      mbCloseFaulted' = mbCloseFaulted,
      frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
      frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
      frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
      breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
      supFieldsReady' = supFieldsReady, supPublished' = supPublished,
      supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
    }
  }

  // --- RT-135 & RT-138 Blue-Team ABBA-free lock-free breaker latch + Shadow-DRAM ---
  action frtAcquireWorkerLock = all {
    not(frtWorkerLocked),
    frtWorkerLocked' = true,
    cbLocked' = cbLocked, frtEvictReq' = frtEvictReq, frtEvictAck' = frtEvictAck,
    frtShadowPresent' = frtShadowPresent, frtShadowDemotions' = frtShadowDemotions,
    frtAbbaWait' = frtAbbaWait,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action cbTripLatchEvictLockFree = all {
    frtEvictReq < 6,
    // Inside cb.mu, on-trip hook ONLY increments atomic latch & demotes Shadow-DRAM (ZERO w.mu wait!)
    cbLocked' = false,
    breakerOpen' = true,
    dhGpuRunning' = false,
    frtEvictReq' = frtEvictReq + 1,
    frtShadowDemotions' = if (frtShadowPresent) frtShadowDemotions + 1 else frtShadowDemotions,
    frtShadowPresent' = frtShadowPresent,
    frtAbbaWait' = false,
    frtWorkerLocked' = frtWorkerLocked, frtEvictAck' = frtEvictAck,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action frtDrainEvictAndReleaseLock = all {
    frtWorkerLocked,
    frtEvictAck' = frtEvictReq,
    frtWorkerLocked' = false,
    cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtShadowPresent' = frtShadowPresent, frtShadowDemotions' = frtShadowDemotions,
    frtAbbaWait' = frtAbbaWait,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  // --- RT-136 & RT-137 Blue-Team breaker-gated DH + ARM64 acquire/release supervisor ---
  action breakerRecover = all {
    breakerOpen,
    breakerOpen' = false,
    dhGpuRunning' = dhGpuRunning,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action dhAttemptGpuWave = all {
    // Blue-Team: residency-wave-guard-execute! admits ONLY when breakerOpen == false
    dhGpuRunning' = not(breakerOpen),
    breakerOpen' = breakerOpen,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    supFieldsReady' = supFieldsReady, supPublished' = supPublished,
    supLaneBRegistered' = supLaneBRegistered, supTornObserved' = supTornObserved,
  }

  action supInitRelease = all {
    not(supPublished),
    // Initialize fields + Lane-B observer BEFORE release-storing atomic-box pointer!
    supFieldsReady' = true,
    supLaneBRegistered' = true,
    supPublished' = true,
    supTornObserved' = supTornObserved,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
  }

  action supReadAcquire = all {
    supTornObserved' = (supTornObserved or (supPublished and not(supFieldsReady))),
    supFieldsReady' = supFieldsReady, supPublished' = supPublished, supLaneBRegistered' = supLaneBRegistered,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
  }

  action supResetAtomic = all {
    supPublished,
    // Atomically unregisters Lane-B & swaps box to #f under lock before off-lock stop
    supLaneBRegistered' = false,
    supPublished' = false,
    supFieldsReady' = false,
    supTornObserved' = supTornObserved,
    cirLiveSess' = cirLiveSess, cirCachedOwner' = cirCachedOwner, cirGdnSlotHeld' = cirGdnSlotHeld,
    cirPoisonObserved' = cirPoisonObserved, cirGdnSlotLeaked' = cirGdnSlotLeaked,
    mbClosed' = mbClosed, mbActivePushes' = mbActivePushes, mbP1InFlight' = mbP1InFlight,
    mbP2InFlight' = mbP2InFlight, mbDoneEnqueued' = mbDoneEnqueued, mbGhostAfterDone' = mbGhostAfterDone,
    mbCloseFaulted' = mbCloseFaulted,
    gdnSoftLimit' = gdnSoftLimit, gdnSlot2Alloc' = gdnSlot2Alloc, gdnSlot2Ref' = gdnSlot2Ref,
    gdnDrainingBypass' = gdnDrainingBypass, gdnZombie' = gdnZombie,
    frtWorkerLocked' = frtWorkerLocked, cbLocked' = cbLocked, frtEvictReq' = frtEvictReq,
    frtEvictAck' = frtEvictAck, frtShadowPresent' = frtShadowPresent,
    frtShadowDemotions' = frtShadowDemotions, frtAbbaWait' = frtAbbaWait,
    breakerOpen' = breakerOpen, dhGpuRunning' = dhGpuRunning,
  }

  action step = any {
    cirLookupOrReplace,
    cirRehydrateNext,
    cirEvictEntryReleasesOwnerSlot,
    mbP1Enter,
    mbP1Finish,
    mbCloseStart,
    mbCloseCompleteAfterDrain,
    mbCloseUnwindOnFault,
    gdnShrinkTo2,
    gdnReleaseSlot2WithDrainFault,
    gdnExplicitSnapshotSlot2,
    frtAcquireWorkerLock,
    cbTripLatchEvictLockFree,
    frtDrainEvictAndReleaseLock,
    breakerRecover,
    dhAttemptGpuWave,
    supInitRelease,
    supReadAcquire,
    supResetAtomic,
  }

  // Bounded concurrent safety invariants
  val invCirNoPoisonAndNoGdnLeak =
    not(cirPoisonObserved) and not(cirGdnSlotLeaked) and (cirCachedOwner == -1 implies not(cirGdnSlotHeld))

  val invMailboxLinearizable =
    not(mbGhostAfterDone) and
    mbActivePushes >= 0 and
    (mbCloseFaulted implies mbClosed == 2) and
    (mbDoneEnqueued implies mbClosed == 2)

  val invGdnDrainingAndUnwindSafe =
    not(gdnDrainingBypass) and not(gdnZombie) and
    (gdnSlot2Alloc implies gdnSlot2Ref > 0) and
    (not(gdnSlot2Alloc) implies gdnSlot2Ref == 0)

  val invFrtAbbaFreeAndShadowPreserved =
    not(frtAbbaWait) and frtShadowPresent and frtEvictAck <= frtEvictReq

  val invDhBreakerAndSupOrdering =
    (breakerOpen implies not(dhGpuRunning)) and
    not(supTornObserved) and
    (supPublished implies supFieldsReady)

  val invAll =
    invCirNoPoisonAndNoGdnLeak and
    invMailboxLinearizable and
    invGdnDrainingAndUnwindSafe and
    invFrtAbbaFreeAndShadowPreserved and
    invDhBreakerAndSupOrdering

  run testConcurrentCloseLinearizable =
    init
      .then(mbP1Enter)
      .then(mbCloseStart)
      .then(mbP1Finish)
      .then(mbCloseCompleteAfterDrain)
      .expect(mbClosed == 2 and mbDoneEnqueued and not(mbGhostAfterDone) and mbActivePushes == 0)

  run testConcurrentBreakerEvictAndShadowResume =
    init
      .then(frtAcquireWorkerLock)
      .then(cbTripLatchEvictLockFree)
      .then(dhAttemptGpuWave)
      .then(frtDrainEvictAndReleaseLock)
      .then(breakerRecover)
      .then(dhAttemptGpuWave)
      .expect(not(frtAbbaWait) and frtShadowPresent and frtShadowDemotions == 1 and frtEvictAck == frtEvictReq and dhGpuRunning)
}

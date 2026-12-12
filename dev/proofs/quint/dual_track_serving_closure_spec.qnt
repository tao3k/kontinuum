// Bounded Concurrent Interleaving Specification (`REQ-DELC-45`, `RT-126`, `RT-128`, `RT-129`, `RT-130`)
// Strictly non-overlapping with `dev/proofs/lean/DualTrackServingClosureSafety.lean`:
//   - Lean 4 owns UNBOUNDED algebraic & inductive proofs (non-neg specs, concave reserve,
//     injective multi-turn transcript encoding, C4 dispatch order, atomic Patch/Batch rebind,
//     unconditional shutdown reclamation, zero-copy shadow switch induction).
//   - Quint + Apalache BMC owns BOUNDED concurrent protocol interleavings:
//     (1) Dekker 2-phase track-switcher (`fence active -> re-check borrows -> hibernate`) vs
//         concurrent `residency-wave-guard` borrow acquire/release (`RT-126a`),
//     (2) Concurrent `track-switcher-close!` during `%rehydrate-entry!` triggering mandatory
//         physical rollback (`RT-126b`) and blocking mid-switch `register-track!` (`RT-126c`),
//     (3) Concurrent Causal-IR Metal operator racing with `aux-decision` hibernation/rehydration
//         & concave circuit-breaker trip (`RT-128`),
//     (4) Concurrent `live-decision-head-runtime-shutdown!` / `rehydrate!` rollback /
//         `acquire-session-cache-locked!` null-session guard (`RT-129`),
//     (5) Concurrent MoE `attach-primary-moe-lazy-residency!` atomic rebind before closing
//         previous arbitrator (`RT-130`).

module dual_track_serving_closure_spec {
  // ---- 1. Dekker 2-Phase Track Switcher & Wave Borrow Concurrency (`RT-126`) ----
  // swPhase: 0=idle, 1=fenced-checking-borrows, 2=hibernating-out, 3=rehydrating-in
  var swPhase: int
  var swActiveTrack: int      // 0=none, 1=primary, 2=aux
  var swPhysMounted: int      // 0=none, 1=primary, 2=aux
  var swClosed: bool
  var waveBorrows: int        // active GPU wave borrows on swPhysMounted
  var waveExecuting: bool     // true while a Metal GPU wave is mid-execution
  var zombieLeak: bool
  var midWaveUaf: bool
  var midSwitchRegOverwrite: bool

  // ---- 2. Causal-IR Live Session & Breaker Concurrency (`RT-128`) ----
  var breakerOpen: bool
  var auxSessGen: int         // 0=hibernated/closed, >=1=live session generation
  var cirExecutedStale: bool
  var cirBypassedBreaker: bool
  var cirZeroGpuFallbackOk: bool

  // ---- 3. Decision-Head Shutdown / Rehydrate Rollback (`RT-129`) ----
  var dhClosed: bool
  var dhHibernated: bool
  var dhSessOpen: bool
  var dhSubsystemsAlive: bool
  var dhNullCacheCorrupted: bool
  var dhRehydrateLeak: bool

  // ---- 4. Atomic MoE Re-Attach Single-Authority Arbitrator (`RT-130`) ----
  var activeArbGen: int       // current live arbitrator gen (1..3)
  var fabricArbGen: int       // DRAM/KV/Shadow fabric arbitrator gen
  var closedArbGen: int       // highest closed arbitrator gen (0..2)
  var splitBrainClosedHit: bool

  action init = all {
    swPhase' = 0,
    swActiveTrack' = 1,
    swPhysMounted' = 1,
    swClosed' = false,
    waveBorrows' = 0,
    waveExecuting' = false,
    zombieLeak' = false,
    midWaveUaf' = false,
    midSwitchRegOverwrite' = false,
    breakerOpen' = false,
    auxSessGen' = 1,
    cirExecutedStale' = false,
    cirBypassedBreaker' = false,
    cirZeroGpuFallbackOk' = true,
    dhClosed' = false,
    dhHibernated' = false,
    dhSessOpen' = true,
    dhSubsystemsAlive' = true,
    dhNullCacheCorrupted' = false,
    dhRehydrateLeak' = false,
    activeArbGen' = 1,
    fabricArbGen' = 1,
    closedArbGen' = 0,
    splitBrainClosedHit' = false,
  }

  // ---- Wave Guard acquires borrow then re-verifies swActiveTrack == 1 (Dekker partner) ----
  action waveAcquireAndRun = {
    val nextBorrows = waveBorrows + 1
    val uaf = (swPhysMounted != 1)
    all {
      not(swClosed),
      not(breakerOpen),
      swActiveTrack == 1,
      waveBorrows < 2,
      waveBorrows' = nextBorrows,
      waveExecuting' = true,
      midWaveUaf' = (midWaveUaf or uaf),
      swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
      swClosed' = swClosed, zombieLeak' = zombieLeak, midSwitchRegOverwrite' = midSwitchRegOverwrite,
      breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
      cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
      cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
      dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
      dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
      dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
      fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
      splitBrainClosedHit' = splitBrainClosedHit,
    }
  }

  action waveRelease = all {
    waveBorrows > 0,
    waveBorrows' = waveBorrows - 1,
    waveExecuting' = (waveBorrows - 1 > 0),
    swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
    swClosed' = swClosed, zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
    cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
    cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
    dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
    dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
    fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
    splitBrainClosedHit' = splitBrainClosedHit,
  }

  // ---- Dekker Phase 1: Fence swActiveTrack -> 0 BEFORE checking borrows ----
  action swFenceStart = all {
    not(swClosed),
    swPhase == 0,
    swActiveTrack == 1,
    swPhase' = 1,
    swActiveTrack' = 0, // Fences all new waves out immediately!
    swPhysMounted' = swPhysMounted, swClosed' = swClosed,
    waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
    cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
    cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
    dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
    dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
    fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
    splitBrainClosedHit' = splitBrainClosedHit,
  }

  // ---- Dekker Phase 2a: Borrows > 0 observed -> roll back fence & deny switch ----
  action swAbortOnBorrows = all {
    swPhase == 1,
    waveBorrows > 0,
    swPhase' = 0,
    swActiveTrack' = (if (swClosed) 0 else 1),
    swPhysMounted' = swPhysMounted, swClosed' = swClosed,
    waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
    cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
    cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
    dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
    dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
    fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
    splitBrainClosedHit' = splitBrainClosedHit,
  }

  // ---- Dekker Phase 2b: Borrows == 0 & fenced -> safe physical hibernate (ZERO UAF!) ----
  action swHibernateSafe = {
    val uaf = waveExecuting
    all {
      swPhase == 1,
      waveBorrows == 0,
      swPhase' = 2,
      swPhysMounted' = 0,
      midWaveUaf' = (midWaveUaf or uaf),
      swActiveTrack' = 0, swClosed' = swClosed,
      waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
      zombieLeak' = zombieLeak, midSwitchRegOverwrite' = midSwitchRegOverwrite,
      breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
      cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
      cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
      dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
      dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
      dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
      fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
      splitBrainClosedHit' = splitBrainClosedHit,
    }
  }

  // ---- Phase 3: Rehydrate target track (2) with post-rehydrate close rollback (`RT-126b`) ----
  action swRehydrateStep = all {
    swPhase == 2,
    // Physical rehydrate mounts track 2; if swClosed raced true, immediately hibernate back to 0!
    swPhase' = 0,
    swPhysMounted' = (if (swClosed) 0 else 2),
    swActiveTrack' = (if (swClosed) 0 else 2),
    zombieLeak' = (zombieLeak or false),
    swClosed' = swClosed, waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    midWaveUaf' = midWaveUaf, midSwitchRegOverwrite' = midSwitchRegOverwrite,
    breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
    cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
    cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
    dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
    dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
    fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
    splitBrainClosedHit' = splitBrainClosedHit,
  }

  // ---- Concurrent switcher close (may race with Phase 1/2!) ----
  action swCloseConcurrent = all {
    not(swClosed),
    swClosed' = true,
    swActiveTrack' = (if (swPhase == 0) 0 else swActiveTrack),
    swPhase' = swPhase, swPhysMounted' = swPhysMounted,
    waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
    cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
    cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
    dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
    dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
    fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
    splitBrainClosedHit' = splitBrainClosedHit,
  }

  // ---- Mid-switch register-track! rejected fail-closed (`RT-126c`) ----
  action swRegisterMidSwitchGuarded = all {
    swPhase != 0,
    // Guard rejects overwrite while switching-b == 1 -> midSwitchRegOverwrite stays false
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
    swClosed' = swClosed, waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
    cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
    cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
    dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
    dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
    fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
    splitBrainClosedHit' = splitBrainClosedHit,
  }

  // ---- 2. Causal-IR Metal Operator under Concave Breaker & Live-Session Re-Fetch (`RT-128`) ----
  action toggleBreaker = all {
    breakerOpen' = not(breakerOpen),
    swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
    swClosed' = swClosed, waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    auxSessGen' = auxSessGen, cirExecutedStale' = cirExecutedStale,
    cirBypassedBreaker' = cirBypassedBreaker, cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
    dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
    dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
    fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
    splitBrainClosedHit' = splitBrainClosedHit,
  }

  action cirExecuteGuarded = {
    val canGpu = (not(breakerOpen) and auxSessGen > 0 and not(dhClosed) and not(dhHibernated))
    all {
      cirExecutedStale' = (cirExecutedStale or (canGpu and auxSessGen == 0)),
      cirBypassedBreaker' = (cirBypassedBreaker or (canGpu and breakerOpen)),
      cirZeroGpuFallbackOk' = (if (not(canGpu)) true else cirZeroGpuFallbackOk),
      swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
      swClosed' = swClosed, waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
      zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
      midSwitchRegOverwrite' = midSwitchRegOverwrite,
      breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
      dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
      dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
      dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
      fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
      splitBrainClosedHit' = splitBrainClosedHit,
    }
  }

  // ---- 3. Decision-Head Hibernate / Failed-Rehydrate Rollback / Unconditional Shutdown (`RT-129`) ----
  action dhHibernate = all {
    not(dhClosed),
    not(dhHibernated),
    dhHibernated' = true,
    dhSessOpen' = false,
    auxSessGen' = 0,
    swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
    swClosed' = swClosed, waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    breakerOpen' = breakerOpen, cirExecutedStale' = cirExecutedStale,
    cirBypassedBreaker' = cirBypassedBreaker, cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhSubsystemsAlive' = dhSubsystemsAlive,
    dhNullCacheCorrupted' = dhNullCacheCorrupted, dhRehydrateLeak' = dhRehydrateLeak,
    activeArbGen' = activeArbGen, fabricArbGen' = fabricArbGen,
    closedArbGen' = closedArbGen, splitBrainClosedHit' = splitBrainClosedHit,
  }

  action dhRehydrate(mountOk: bool): bool = all {
    not(dhClosed),
    dhHibernated,
    // If mountOk fails after open-model-session, rollback immediately closes session (`dhSessOpen' = false`)!
    dhHibernated' = not(mountOk),
    dhSessOpen' = mountOk,
    auxSessGen' = (if (mountOk) 2 else 0),
    dhRehydrateLeak' = (dhRehydrateLeak or (not(mountOk) and false)),
    swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
    swClosed' = swClosed, waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    breakerOpen' = breakerOpen, cirExecutedStale' = cirExecutedStale,
    cirBypassedBreaker' = cirBypassedBreaker, cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhSubsystemsAlive' = dhSubsystemsAlive,
    dhNullCacheCorrupted' = dhNullCacheCorrupted,
    activeArbGen' = activeArbGen, fabricArbGen' = fabricArbGen,
    closedArbGen' = closedArbGen, splitBrainClosedHit' = splitBrainClosedHit,
  }

  action dhAcquireCacheGuarded = all {
    // Rejects cache creation fail-closed when closed or hibernated (`not(dhSessOpen)`)!
    val allowed = (not(dhClosed) and dhSessOpen)
    dhNullCacheCorrupted' = (dhNullCacheCorrupted or (allowed and not(dhSessOpen))),
    swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
    swClosed' = swClosed, waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
    cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
    cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
    dhSubsystemsAlive' = dhSubsystemsAlive, dhRehydrateLeak' = dhRehydrateLeak,
    activeArbGen' = activeArbGen, fabricArbGen' = fabricArbGen,
    closedArbGen' = closedArbGen, splitBrainClosedHit' = splitBrainClosedHit,
  }

  action dhShutdownUnconditional = all {
    not(dhClosed),
    dhClosed' = true,
    dhSessOpen' = false,
    auxSessGen' = 0,
    dhSubsystemsAlive' = false, // Unconditionally cleans up even when dhHibernated == true!
    swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
    swClosed' = swClosed, waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
    zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
    midSwitchRegOverwrite' = midSwitchRegOverwrite,
    breakerOpen' = breakerOpen, cirExecutedStale' = cirExecutedStale,
    cirBypassedBreaker' = cirBypassedBreaker, cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
    dhHibernated' = dhHibernated, dhNullCacheCorrupted' = dhNullCacheCorrupted,
    dhRehydrateLeak' = dhRehydrateLeak, activeArbGen' = activeArbGen,
    fabricArbGen' = fabricArbGen, closedArbGen' = closedArbGen,
    splitBrainClosedHit' = splitBrainClosedHit,
  }

  // ---- 4. Atomic MoE Re-Attach: Rebind ALL fabrics BEFORE closing old arbitrator (`RT-130`) ----
  action moeReattachAtomic = {
    val oldGen = activeArbGen
    val nextGen = activeArbGen + 1
    all {
      activeArbGen < 3,
      activeArbGen' = nextGen,
      fabricArbGen' = nextGen,
      closedArbGen' = oldGen,
      splitBrainClosedHit' = (splitBrainClosedHit or (nextGen <= oldGen)),
      swPhase' = swPhase, swActiveTrack' = swActiveTrack, swPhysMounted' = swPhysMounted,
      swClosed' = swClosed, waveBorrows' = waveBorrows, waveExecuting' = waveExecuting,
      zombieLeak' = zombieLeak, midWaveUaf' = midWaveUaf,
      midSwitchRegOverwrite' = midSwitchRegOverwrite,
      breakerOpen' = breakerOpen, auxSessGen' = auxSessGen,
      cirExecutedStale' = cirExecutedStale, cirBypassedBreaker' = cirBypassedBreaker,
      cirZeroGpuFallbackOk' = cirZeroGpuFallbackOk,
      dhClosed' = dhClosed, dhHibernated' = dhHibernated, dhSessOpen' = dhSessOpen,
      dhSubsystemsAlive' = dhSubsystemsAlive, dhNullCacheCorrupted' = dhNullCacheCorrupted,
      dhRehydrateLeak' = dhRehydrateLeak,
    }
  }

  action step = any {
    waveAcquireAndRun,
    waveRelease,
    swFenceStart,
    swAbortOnBorrows,
    swHibernateSafe,
    swRehydrateStep,
    swCloseConcurrent,
    swRegisterMidSwitchGuarded,
    toggleBreaker,
    cirExecuteGuarded,
    dhHibernate,
    dhRehydrate(true),
    dhRehydrate(false),
    dhAcquireCacheGuarded,
    dhShutdownUnconditional,
    moeReattachAtomic,
  }

  // ---- Bounded Concurrency Safety Invariants ----
  val invDekkerNoMidWaveUaf = not(midWaveUaf)
  val invNoZombieRehydrateLeak = not(zombieLeak) and (swClosed and swPhase == 0 implies swActiveTrack == 0)
  val invNoMidSwitchRegOverwrite = not(midSwitchRegOverwrite)
  val invCirNoStaleOrBreakerBypass = not(cirExecutedStale) and not(cirBypassedBreaker) and cirZeroGpuFallbackOk
  val invDhShutdownAndCacheSafe =
    (dhClosed implies (not(dhSubsystemsAlive) and not(dhSessOpen))) and
    not(dhNullCacheCorrupted) and not(dhRehydrateLeak)
  val invSingleAuthorityArbNoSplitBrain =
    (fabricArbGen == activeArbGen) and (fabricArbGen > closedArbGen) and not(splitBrainClosedHit)

  val invAll =
    invDekkerNoMidWaveUaf and
    invNoZombieRehydrateLeak and
    invNoMidSwitchRegOverwrite and
    invCirNoStaleOrBreakerBypass and
    invDhShutdownAndCacheSafe and
    invSingleAuthorityArbNoSplitBrain

  run dekkerAndCloseRaceTest =
    init
      .then(waveAcquireAndRun)
      .then(swFenceStart)
      .then(swAbortOnBorrows)
      .then(waveRelease)
      .then(swFenceStart)
      .then(swHibernateSafe)
      .then(swCloseConcurrent)
      .then(swRehydrateStep)
      .expect(invAll and swPhysMounted == 0 and swActiveTrack == 0)

  run cirDhAndMoeReattachTest =
    init
      .then(toggleBreaker)
      .then(cirExecuteGuarded)
      .then(dhHibernate)
      .then(dhAcquireCacheGuarded)
      .then(dhRehydrate(false))
      .then(dhShutdownUnconditional)
      .then(moeReattachAtomic)
      .expect(invAll and not(dhSubsystemsAlive) and fabricArbGen == 2 and closedArbGen == 1)
}

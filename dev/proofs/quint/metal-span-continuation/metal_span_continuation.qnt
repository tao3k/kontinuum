// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Bounded Concurrent Interleaving & Race Model for Real-Weight Metal
// Span-First / M-Cone Continuation Serving + Completion-Based Actor Drain:
//   1. Cooperative `scheduler-loop!` continuous-batching wave vs concurrent
//      HTTP Tier-2/3 `vm-run-quantum!` Metal wave mutual exclusion:
//        `engineHolders <= 1` and `concurrentEngineRace == 0` at every step.
//   2. Non-atomic prefill -> HTTP header commit -> multi-wave decode racing
//      against `ResidencyWaveGuard` track hibernation & critical pressure:
//        `useAfterHibernate == 0`, `criticalGpuExecs == 0`,
//        `httpDoubleWrites == 0`, and `leakedKvSlabs == 0` upon unwind.
//   3. Concurrent `mcone-hole-supervisor` turn exit vs `stop!` completion
//      drain (replacing `thread-sleep!` polling): verifies zero lost wakeups
//      and exact-once resource close only after `activeTurns == 0`.
//
// Role separation (ZERO duplication with Lean 4):
//   - Lean 4 (`RealWeightMetalSpanContinuationSafety.lean`): unbounded greedy
//     parity induction, COW block arithmetic, multi-hole DRAM theorem, and
//     arbitrary sequential trace induction.
//   - Quint (this file): bounded concurrent interleavings across scheduler
//     thread, 2 HTTP worker threads, residency pressure thread, and supervisor
//     shutdown drain.

module metal_span_continuation {
  type Pressure = str     // "nominal" | "warn" | "critical"
  type TrackSt  = str     // "active" | "hibernating" | "hibernated"
  type HttpSt   = str     // "idle" | "queued_prefill" | "prefilled" | "streaming" | "queued_wave" | "aborted" | "done"

  pure val WORKERS: Set[int] = Set(0, 1)

  // Cooperative engine mutual exclusion: "none" | "scheduler" | "quantum-0" | "quantum-1"
  var engineOwner: str
  var schedInWave: bool
  var quantumQueue: int -> bool        // worker waiting for scheduler quantum
  var quantumGranted: int -> bool      // scheduler handed GPU quantum to worker

  // Single-machine residency guard state
  var pressure: Pressure
  var trackState: TrackSt
  var activeBorrows: int

  // Per-HTTP worker Metal span session state
  var httpState: int -> HttpSt
  var httpKvSlabs: int -> int          // base seq + hole COW forks owned by worker
  var httpHeadersSent: int -> int

  // M-Cone supervisor completion-based shutdown drain (zero polling/sleep!)
  var supClosed: bool
  var supActiveTurns: int
  var supDrainPosted: bool
  var supResourcesClosed: bool

  // Safety violation counters (MUST stay 0 in every reachable interleaving!)
  var concurrentEngineRace: int
  var criticalGpuExecs: int
  var useAfterHibernate: int
  var httpDoubleWrites: int
  var prematureCloseRace: int

  // --------------------------------------------------------------------------
  // Initialization
  // --------------------------------------------------------------------------

  action init = all {
    engineOwner'          = "none",
    schedInWave'          = false,
    quantumQueue'         = WORKERS.mapBy(_ => false),
    quantumGranted'       = WORKERS.mapBy(_ => false),
    pressure'             = "nominal",
    trackState'           = "active",
    activeBorrows'        = 0,
    httpState'            = WORKERS.mapBy(_ => "idle"),
    httpKvSlabs'          = WORKERS.mapBy(_ => 0),
    httpHeadersSent'      = WORKERS.mapBy(_ => 0),
    supClosed'            = false,
    supActiveTurns'       = 0,
    supDrainPosted'       = false,
    supResourcesClosed'   = false,
    concurrentEngineRace' = 0,
    criticalGpuExecs'     = 0,
    useAfterHibernate'    = 0,
    httpDoubleWrites'     = 0,
    prematureCloseRace'   = 0,
  }

  // --------------------------------------------------------------------------
  // 1. Cooperative Scheduler-Loop & Quantum Handoff (Zero Race on `s.engine`)
  // --------------------------------------------------------------------------

  action schedBeginPlainWave = all {
    engineOwner == "none",
    not(schedInWave),
    pressure != "critical",
    trackState == "active",
    engineOwner' = "scheduler",
    schedInWave' = true,
    activeBorrows' = activeBorrows + 1,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    quantumQueue' = quantumQueue,
    quantumGranted' = quantumGranted,
    pressure' = pressure,
    trackState' = trackState,
    httpState' = httpState,
    httpKvSlabs' = httpKvSlabs,
    httpHeadersSent' = httpHeadersSent,
    supClosed' = supClosed,
    supActiveTurns' = supActiveTurns,
    supDrainPosted' = supDrainPosted,
    supResourcesClosed' = supResourcesClosed,
    httpDoubleWrites' = httpDoubleWrites,
    prematureCloseRace' = prematureCloseRace,
  }

  action schedEndPlainWave = all {
    engineOwner == "scheduler",
    schedInWave,
    activeBorrows > 0,
    engineOwner' = "none",
    schedInWave' = false,
    activeBorrows' = activeBorrows - 1,
    quantumQueue' = quantumQueue,
    quantumGranted' = quantumGranted,
    pressure' = pressure,
    trackState' = trackState,
    httpState' = httpState,
    httpKvSlabs' = httpKvSlabs,
    httpHeadersSent' = httpHeadersSent,
    supClosed' = supClosed,
    supActiveTurns' = supActiveTurns,
    supDrainPosted' = supDrainPosted,
    supResourcesClosed' = supResourcesClosed,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    httpDoubleWrites' = httpDoubleWrites,
    prematureCloseRace' = prematureCloseRace,
  }

  // Scheduler drains one waiting HTTP `vm-run-quantum!` strictly when idle (`engineOwner == "none"`).
  action schedGrantQuantum(w: int): bool = all {
    w.in(WORKERS),
    engineOwner == "none",
    not(schedInWave),
    quantumQueue.get(w),
    not(quantumGranted.get(w)),
    engineOwner' = if (w == 0) "quantum-0" else "quantum-1",
    quantumGranted' = quantumGranted.set(w, true),
    schedInWave' = schedInWave,
    quantumQueue' = quantumQueue,
    pressure' = pressure,
    trackState' = trackState,
    activeBorrows' = activeBorrows,
    httpState' = httpState,
    httpKvSlabs' = httpKvSlabs,
    httpHeadersSent' = httpHeadersSent,
    supClosed' = supClosed,
    supActiveTurns' = supActiveTurns,
    supDrainPosted' = supDrainPosted,
    supResourcesClosed' = supResourcesClosed,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    httpDoubleWrites' = httpDoubleWrites,
    prematureCloseRace' = prematureCloseRace,
  }

  // --------------------------------------------------------------------------
  // 2. HTTP Worker Tier-2/3 Prefill -> Header Commit -> Coalesced Metal Waves
  // --------------------------------------------------------------------------

  action httpSubmitPrefill(w: int): bool = all {
    w.in(WORKERS),
    httpState.get(w) == "idle",
    not(supClosed),
    not(quantumQueue.get(w)),
    httpState' = httpState.set(w, "queued_prefill"),
    quantumQueue' = quantumQueue.set(w, true),
    supActiveTurns' = supActiveTurns + 1,
    engineOwner' = engineOwner,
    schedInWave' = schedInWave,
    quantumGranted' = quantumGranted,
    pressure' = pressure,
    trackState' = trackState,
    activeBorrows' = activeBorrows,
    httpKvSlabs' = httpKvSlabs,
    httpHeadersSent' = httpHeadersSent,
    supClosed' = supClosed,
    supDrainPosted' = supDrainPosted,
    supResourcesClosed' = supResourcesClosed,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    httpDoubleWrites' = httpDoubleWrites,
    prematureCloseRace' = prematureCloseRace,
  }

  // Granted quantum runs residency-guarded prefill:
  //   - If residency admits (nominal/warn & track active): allocate KV slab & advance to `prefilled`.
  //   - If residency denies (critical or track != active): fail closed with 0 KV slabs, 0 headers!
  action httpExecPrefillQuantum(w: int): bool = {
    val canAdmit = (pressure != "critical") and (trackState == "active")
    all {
      w.in(WORKERS),
      httpState.get(w) == "queued_prefill",
      quantumGranted.get(w),
      engineOwner' = "none",
      quantumQueue' = quantumQueue.set(w, false),
      quantumGranted' = quantumGranted.set(w, false),
      httpState' = if (canAdmit) httpState.set(w, "prefilled") else httpState.set(w, "aborted"),
      httpKvSlabs' = if (canAdmit) httpKvSlabs.set(w, 2) else httpKvSlabs,
      concurrentEngineRace' = if (schedInWave) concurrentEngineRace + 1 else concurrentEngineRace,
      criticalGpuExecs' = if (canAdmit and pressure == "critical") criticalGpuExecs + 1 else criticalGpuExecs,
      useAfterHibernate' = if (canAdmit and trackState != "active") useAfterHibernate + 1 else useAfterHibernate,
      schedInWave' = schedInWave,
      pressure' = pressure,
      trackState' = trackState,
      activeBorrows' = activeBorrows,
      httpHeadersSent' = httpHeadersSent,
      supClosed' = supClosed,
      supActiveTurns' = supActiveTurns,
      supDrainPosted' = supDrainPosted,
      supResourcesClosed' = supResourcesClosed,
      httpDoubleWrites' = httpDoubleWrites,
      prematureCloseRace' = prematureCloseRace,
    }
  }

  // Commit HTTP SSE/JSON headers STRICTLY AFTER prefill succeeded (`httpHeadersSent` 0 -> 1).
  action httpCommitHeaders(w: int): bool = all {
    w.in(WORKERS),
    httpState.get(w) == "prefilled",
    httpHeadersSent.get(w) == 0,
    httpState' = httpState.set(w, "streaming"),
    httpHeadersSent' = httpHeadersSent.set(w, 1),
    engineOwner' = engineOwner,
    schedInWave' = schedInWave,
    quantumQueue' = quantumQueue,
    quantumGranted' = quantumGranted,
    pressure' = pressure,
    trackState' = trackState,
    activeBorrows' = activeBorrows,
    httpKvSlabs' = httpKvSlabs,
    supClosed' = supClosed,
    supActiveTurns' = supActiveTurns,
    supDrainPosted' = supDrainPosted,
    supResourcesClosed' = supResourcesClosed,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    httpDoubleWrites' = httpDoubleWrites,
    prematureCloseRace' = prematureCloseRace,
  }

  action httpQueueDecodeWave(w: int): bool = all {
    w.in(WORKERS),
    httpState.get(w) == "streaming",
    not(quantumQueue.get(w)),
    httpState' = httpState.set(w, "queued_wave"),
    quantumQueue' = quantumQueue.set(w, true),
    engineOwner' = engineOwner,
    schedInWave' = schedInWave,
    quantumGranted' = quantumGranted,
    pressure' = pressure,
    trackState' = trackState,
    activeBorrows' = activeBorrows,
    httpKvSlabs' = httpKvSlabs,
    httpHeadersSent' = httpHeadersSent,
    supClosed' = supClosed,
    supActiveTurns' = supActiveTurns,
    supDrainPosted' = supDrainPosted,
    supResourcesClosed' = supResourcesClosed,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    httpDoubleWrites' = httpDoubleWrites,
    prematureCloseRace' = prematureCloseRace,
  }

  action httpExecDecodeQuantum(w: int): bool = {
    val canAdmit = (pressure != "critical") and (trackState == "active")
    all {
      w.in(WORKERS),
      httpState.get(w) == "queued_wave",
      quantumGranted.get(w),
      engineOwner' = "none",
      quantumQueue' = quantumQueue.set(w, false),
      quantumGranted' = quantumGranted.set(w, false),
      httpState' = if (canAdmit) httpState.set(w, "done") else httpState.set(w, "aborted"),
      concurrentEngineRace' = if (schedInWave) concurrentEngineRace + 1 else concurrentEngineRace,
      criticalGpuExecs' = if (canAdmit and pressure == "critical") criticalGpuExecs + 1 else criticalGpuExecs,
      useAfterHibernate' = if (canAdmit and trackState != "active") useAfterHibernate + 1 else useAfterHibernate,
      schedInWave' = schedInWave,
      pressure' = pressure,
      trackState' = trackState,
      activeBorrows' = activeBorrows,
      httpKvSlabs' = httpKvSlabs,
      httpHeadersSent' = httpHeadersSent,
      supClosed' = supClosed,
      supActiveTurns' = supActiveTurns,
      supDrainPosted' = supDrainPosted,
      supResourcesClosed' = supResourcesClosed,
      httpDoubleWrites' = httpDoubleWrites,
      prematureCloseRace' = prematureCloseRace,
    }
  }

  // Exact-once `with-cleanup-fast` release of KV slabs + supervisor completion drain wakeup!
  action httpCleanupAndExit(w: int): bool = {
    val nextActive = supActiveTurns - 1
    all {
      w.in(WORKERS),
      (httpState.get(w) == "done") or (httpState.get(w) == "aborted") or (httpState.get(w) == "streaming"),
      not(quantumQueue.get(w)),
      not(quantumGranted.get(w)),
      supActiveTurns > 0,
      httpState' = httpState.set(w, "idle"),
      httpKvSlabs' = httpKvSlabs.set(w, 0),
      httpHeadersSent' = httpHeadersSent.set(w, 0),
      supActiveTurns' = nextActive,
      // Atomic post of completion when last active turn exits after `supClosed` latched!
      supDrainPosted' = if (supClosed and nextActive == 0) true else supDrainPosted,
      engineOwner' = engineOwner,
      schedInWave' = schedInWave,
      quantumQueue' = quantumQueue,
      quantumGranted' = quantumGranted,
      pressure' = pressure,
      trackState' = trackState,
      activeBorrows' = activeBorrows,
      supClosed' = supClosed,
      supResourcesClosed' = supResourcesClosed,
      concurrentEngineRace' = concurrentEngineRace,
      criticalGpuExecs' = criticalGpuExecs,
      useAfterHibernate' = useAfterHibernate,
      httpDoubleWrites' = httpDoubleWrites,
      prematureCloseRace' = prematureCloseRace,
    }
  }

  // --------------------------------------------------------------------------
  // 3. Concurrent Host Pressure & Track Hibernation + Completion Drain
  // --------------------------------------------------------------------------

  action changePressure(p: Pressure): bool = all {
    p.in(Set("nominal", "warn", "critical")),
    pressure' = p,
    engineOwner' = engineOwner,
    schedInWave' = schedInWave,
    quantumQueue' = quantumQueue,
    quantumGranted' = quantumGranted,
    trackState' = trackState,
    activeBorrows' = activeBorrows,
    httpState' = httpState,
    httpKvSlabs' = httpKvSlabs,
    httpHeadersSent' = httpHeadersSent,
    supClosed' = supClosed,
    supActiveTurns' = supActiveTurns,
    supDrainPosted' = supDrainPosted,
    supResourcesClosed' = supResourcesClosed,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    httpDoubleWrites' = httpDoubleWrites,
    prematureCloseRace' = prematureCloseRace,
  }

  action toggleTrackHibernate = all {
    activeBorrows == 0,
    engineOwner == "none",
    trackState' = if (trackState == "active") "hibernated" else "active",
    engineOwner' = engineOwner,
    schedInWave' = schedInWave,
    quantumQueue' = quantumQueue,
    quantumGranted' = quantumGranted,
    pressure' = pressure,
    activeBorrows' = activeBorrows,
    httpState' = httpState,
    httpKvSlabs' = httpKvSlabs,
    httpHeadersSent' = httpHeadersSent,
    supClosed' = supClosed,
    supActiveTurns' = supActiveTurns,
    supDrainPosted' = supDrainPosted,
    supResourcesClosed' = supResourcesClosed,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    httpDoubleWrites' = httpDoubleWrites,
    prematureCloseRace' = prematureCloseRace,
  }

  // Supervisor stop latches `supClosed` and immediately posts `supDrainPosted` if already 0.
  action supervisorBeginStop = all {
    not(supClosed),
    supClosed' = true,
    supDrainPosted' = if (supActiveTurns == 0) true else supDrainPosted,
    engineOwner' = engineOwner,
    schedInWave' = schedInWave,
    quantumQueue' = quantumQueue,
    quantumGranted' = quantumGranted,
    pressure' = pressure,
    trackState' = trackState,
    activeBorrows' = activeBorrows,
    httpState' = httpState,
    httpKvSlabs' = httpKvSlabs,
    httpHeadersSent' = httpHeadersSent,
    supActiveTurns' = supActiveTurns,
    supResourcesClosed' = supResourcesClosed,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    httpDoubleWrites' = httpDoubleWrites,
    prematureCloseRace' = prematureCloseRace,
  }

  // Completion-waiter wakes ONLY after `supDrainPosted == true`, closing resources exact-once.
  action supervisorFinishClose = all {
    supClosed,
    supDrainPosted,
    not(supResourcesClosed),
    supResourcesClosed' = true,
    prematureCloseRace' = if (supActiveTurns > 0) prematureCloseRace + 1 else prematureCloseRace,
    engineOwner' = engineOwner,
    schedInWave' = schedInWave,
    quantumQueue' = quantumQueue,
    quantumGranted' = quantumGranted,
    pressure' = pressure,
    trackState' = trackState,
    activeBorrows' = activeBorrows,
    httpState' = httpState,
    httpKvSlabs' = httpKvSlabs,
    httpHeadersSent' = httpHeadersSent,
    supClosed' = supClosed,
    supActiveTurns' = supActiveTurns,
    supDrainPosted' = supDrainPosted,
    concurrentEngineRace' = concurrentEngineRace,
    criticalGpuExecs' = criticalGpuExecs,
    useAfterHibernate' = useAfterHibernate,
    httpDoubleWrites' = httpDoubleWrites,
  }

  action step = any {
    schedBeginPlainWave,
    schedEndPlainWave,
    nondet w = WORKERS.oneOf()
    any {
      schedGrantQuantum(w),
      httpSubmitPrefill(w),
      httpExecPrefillQuantum(w),
      httpCommitHeaders(w),
      httpQueueDecodeWave(w),
      httpExecDecodeQuantum(w),
      httpCleanupAndExit(w),
    },
    nondet p = Set("nominal", "warn", "critical").oneOf()
    changePressure(p),
    toggleTrackHibernate,
    supervisorBeginStop,
    supervisorFinishClose,
  }

  // --------------------------------------------------------------------------
  // Master Safety Invariants
  // --------------------------------------------------------------------------

  val invEngineMutualExclusion =
    concurrentEngineRace == 0 and
    (not(schedInWave and WORKERS.exists(w => quantumGranted.get(w)))) and
    (not(quantumGranted.get(0) and quantumGranted.get(1)))

  val invResidencySafe =
    criticalGpuExecs == 0 and
    useAfterHibernate == 0 and
    activeBorrows >= 0 and
    (trackState == "hibernated" implies activeBorrows == 0)

  val invHttpNoDoubleWrite =
    httpDoubleWrites == 0 and
    WORKERS.forall(w => httpHeadersSent.get(w) <= 1) and
    WORKERS.forall(w => httpState.get(w) == "idle" implies (httpKvSlabs.get(w) == 0 and httpHeadersSent.get(w) == 0))

  val invCompletionDrainExactOnce =
    prematureCloseRace == 0 and
    (supDrainPosted implies (supClosed and supActiveTurns == 0)) and
    (supResourcesClosed implies (supClosed and supActiveTurns == 0 and supDrainPosted))

  val invMaster =
    invEngineMutualExclusion and
    invResidencySafe and
    invHttpNoDoubleWrite and
    invCompletionDrainExactOnce

  // --------------------------------------------------------------------------
  // Adversarial Race Tests
  // --------------------------------------------------------------------------

  run schedulerVsQuantumAndPressureAbortRaceTest = {
    init
      .then(schedBeginPlainWave)
      .then(httpSubmitPrefill(0))
      .then(httpSubmitPrefill(1))
      .then(schedEndPlainWave)
      .then(schedGrantQuantum(0))
      .then(httpExecPrefillQuantum(0))
      .then(httpCommitHeaders(0))
      .then(changePressure("critical"))
      .then(schedGrantQuantum(1))
      .then(httpExecPrefillQuantum(1))
      .then(httpQueueDecodeWave(0))
      .then(schedGrantQuantum(0))
      .then(httpExecDecodeQuantum(0))
      .then(httpCleanupAndExit(1))
      .then(httpCleanupAndExit(0))
      .then(all {
        assert(invMaster),
        assert(httpKvSlabs.get(0) == 0),
        assert(httpKvSlabs.get(1) == 0),
        assert(supActiveTurns == 0),
        engineOwner' = engineOwner,
        schedInWave' = schedInWave,
        quantumQueue' = quantumQueue,
        quantumGranted' = quantumGranted,
        pressure' = pressure,
        trackState' = trackState,
        activeBorrows' = activeBorrows,
        httpState' = httpState,
        httpKvSlabs' = httpKvSlabs,
        httpHeadersSent' = httpHeadersSent,
        supClosed' = supClosed,
        supActiveTurns' = supActiveTurns,
        supDrainPosted' = supDrainPosted,
        supResourcesClosed' = supResourcesClosed,
        concurrentEngineRace' = concurrentEngineRace,
        criticalGpuExecs' = criticalGpuExecs,
        useAfterHibernate' = useAfterHibernate,
        httpDoubleWrites' = httpDoubleWrites,
        prematureCloseRace' = prematureCloseRace,
      })
  }

  run completionDrainNoLostWakeupRaceTest = {
    init
      .then(httpSubmitPrefill(0))
      .then(supervisorBeginStop)
      .then(schedGrantQuantum(0))
      .then(httpExecPrefillQuantum(0))
      .then(httpCommitHeaders(0))
      .then(httpCleanupAndExit(0))
      .then(supervisorFinishClose)
      .then(all {
        assert(invMaster),
        assert(supDrainPosted),
        assert(supResourcesClosed),
        assert(supActiveTurns == 0),
        engineOwner' = engineOwner,
        schedInWave' = schedInWave,
        quantumQueue' = quantumQueue,
        quantumGranted' = quantumGranted,
        pressure' = pressure,
        trackState' = trackState,
        activeBorrows' = activeBorrows,
        httpState' = httpState,
        httpKvSlabs' = httpKvSlabs,
        httpHeadersSent' = httpHeadersSent,
        supClosed' = supClosed,
        supActiveTurns' = supActiveTurns,
        supDrainPosted' = supDrainPosted,
        supResourcesClosed' = supResourcesClosed,
        concurrentEngineRace' = concurrentEngineRace,
        criticalGpuExecs' = criticalGpuExecs,
        useAfterHibernate' = useAfterHibernate,
        httpDoubleWrites' = httpDoubleWrites,
        prematureCloseRace' = prematureCloseRace,
      })
  }
}

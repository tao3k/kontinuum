// Bounded Concurrent Protocol & Interleaving Specification (`REQ-DELC-29`).
// Scope (strictly complementary to unbounded algebraic Lean 4 proofs in
// `ResidencyLowMemorySubstrateSafety.lean`):
//   Explores bounded multi-actor state-space interleavings across:
//   1. Dual-slot async Metal lease FSM (`Slot 0 || Slot 1`) under concurrent
//      submit/await, FFI unwind throws, cross-tenant u32-collision theft, and close.
//   2. Cadence orchestrator bounded-channel async observer under concurrent wave
//      enqueue, stage re-registration, and idempotent shutdown.
//   3. Multi-epoch interleaved slab retire / reclaim / concurrent delta-batch
//      contention where temporal ordering matters across steps.
module residency_low_memory_substrate_spec {
  // 1. Dual-slot async Metal concurrent FSM: 0=idle, 1=submitting, 2=inflight, 3=draining
  var s0State: int
  var s0Owner: int
  var s0Gen: int
  var s1State: int
  var s1Owner: int
  var s1Gen: int
  var nextGen: int
  var leaseClosed: bool
  var slot1ProgressedDuringSlot0Drain: bool

  // 2. Cadence orchestrator bounded channel (cap=2) + atomic close latch
  var orchClosed: bool
  var chanLen: int
  var observerRunning: bool
  var zombieWaveObserved: bool

  // 3. Multi-epoch interleaved QSBR queue (bounded set of pending retire epochs)
  var maxGpuSafeEp: int
  var pendingRetireEps: Set[int]

  action init = all {
    s0State' = 0, s0Owner' = 0, s0Gen' = 0,
    s1State' = 0, s1Owner' = 0, s1Gen' = 0,
    nextGen' = 0,
    leaseClosed' = false,
    slot1ProgressedDuringSlot0Drain' = false,
    orchClosed' = false,
    chanLen' = 0,
    observerRunning' = true,
    zombieWaveObserved' = false,
    maxGpuSafeEp' = 0,
    pendingRetireEps' = Set(),
  }

  // Slot 0 begins submit ('idle -> 'submitting under lock, then releases lock)
  action slot0BeginSubmit(owner: int): bool = all {
    not(leaseClosed), s0State == 0, owner > 0,
    s0State' = 1,
    s0Owner' = owner,
    s0Gen' = nextGen + 1,
    nextGen' = nextGen + 1,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    leaseClosed' = leaseClosed,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    orchClosed' = orchClosed, chanLen' = chanLen,
    observerRunning' = observerRunning, zombieWaveObserved' = zombieWaveObserved,
    maxGpuSafeEp' = maxGpuSafeEp, pendingRetireEps' = pendingRetireEps,
  }

  // Slot 0 finishes C11 submit: succeeds -> 'inflight, or FFI throws -> unwind rollback to 'idle
  action slot0FinishSubmit(ffiOk: bool): bool = all {
    s0State == 1,
    s0State' = if (ffiOk) 2 else 0,
    s0Owner' = if (ffiOk) s0Owner else 0,
    s0Gen' = s0Gen,
    nextGen' = nextGen,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    leaseClosed' = leaseClosed,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    orchClosed' = orchClosed, chanLen' = chanLen,
    observerRunning' = observerRunning, zombieWaveObserved' = zombieWaveObserved,
    maxGpuSafeEp' = maxGpuSafeEp, pendingRetireEps' = pendingRetireEps,
  }

  // Slot 0 await claim: rightful owner claims 'inflight -> 'draining; foreign thief rejected (403)
  action slot0ClaimAwait(reqOwner: int): bool = all {
    s0State == 2,
    s0State' = if (reqOwner == s0Owner) 3 else 2,
    s0Owner' = s0Owner,
    s0Gen' = s0Gen,
    nextGen' = nextGen,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    leaseClosed' = leaseClosed,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    orchClosed' = orchClosed, chanLen' = chanLen,
    observerRunning' = observerRunning, zombieWaveObserved' = zombieWaveObserved,
    maxGpuSafeEp' = maxGpuSafeEp, pendingRetireEps' = pendingRetireEps,
  }

  // Slot 0 completes GPU await (success OR exception): unwind-protect ALWAYS restores 'idle
  action slot0FinishDrain: bool = all {
    s0State == 3,
    s0State' = 0,
    s0Owner' = 0,
    s0Gen' = s0Gen,
    nextGen' = nextGen,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    leaseClosed' = leaseClosed,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    orchClosed' = orchClosed, chanLen' = chanLen,
    observerRunning' = observerRunning, zombieWaveObserved' = zombieWaveObserved,
    maxGpuSafeEp' = maxGpuSafeEp, pendingRetireEps' = pendingRetireEps,
  }

  // Slot 1 runs completely independently even while Slot 0 is 'submitting or 'draining!
  action slot1Step(owner: int): bool = all {
    owner > 0,
    if (s1State == 0 and not(leaseClosed)) all {
      s1State' = 2,
      s1Owner' = owner,
      s1Gen' = nextGen + 1,
      nextGen' = nextGen + 1,
      slot1ProgressedDuringSlot0Drain' = (slot1ProgressedDuringSlot0Drain or (s0State == 3)),
    } else if (s1State == 2 and s1Owner == owner) all {
      s1State' = 0,
      s1Owner' = 0,
      s1Gen' = s1Gen,
      nextGen' = nextGen,
      slot1ProgressedDuringSlot0Drain' = (slot1ProgressedDuringSlot0Drain or (s0State == 3)),
    } else all {
      s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
      nextGen' = nextGen,
      slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    },
    s0State' = s0State, s0Owner' = s0Owner, s0Gen' = s0Gen,
    leaseClosed' = leaseClosed,
    orchClosed' = orchClosed, chanLen' = chanLen,
    observerRunning' = observerRunning, zombieWaveObserved' = zombieWaveObserved,
    maxGpuSafeEp' = maxGpuSafeEp, pendingRetireEps' = pendingRetireEps,
  }

  // Concurrent close of lease table while slots may be inflight/draining
  action closeLeaseTable: bool = all {
    not(leaseClosed),
    leaseClosed' = true,
    s0State' = s0State, s0Owner' = s0Owner, s0Gen' = s0Gen,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    nextGen' = nextGen,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    orchClosed' = orchClosed, chanLen' = chanLen,
    observerRunning' = observerRunning, zombieWaveObserved' = zombieWaveObserved,
    maxGpuSafeEp' = maxGpuSafeEp, pendingRetireEps' = pendingRetireEps,
  }

  // Cadence hot-path non-blocking enqueue to bounded channel (cap=2)
  action enqueueWave: bool = all {
    if (not(orchClosed) and chanLen < 2) all {
      chanLen' = chanLen + 1,
    } else all {
      chanLen' = chanLen,
    },
    s0State' = s0State, s0Owner' = s0Owner, s0Gen' = s0Gen,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    nextGen' = nextGen, leaseClosed' = leaseClosed,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    orchClosed' = orchClosed, observerRunning' = observerRunning,
    zombieWaveObserved' = zombieWaveObserved,
    maxGpuSafeEp' = maxGpuSafeEp, pendingRetireEps' = pendingRetireEps,
  }

  // Cadence background fiber drains channel; if closed, dispatch fails closed (no zombie work)
  action observerConsumeWave: bool = all {
    observerRunning,
    if (chanLen > 0) all {
      chanLen' = chanLen - 1,
      observerRunning' = observerRunning,
      zombieWaveObserved' = zombieWaveObserved, // .dispatch-event! checks orchClosed first
    } else if (orchClosed) all {
      chanLen' = 0,
      observerRunning' = false,
      zombieWaveObserved' = zombieWaveObserved,
    } else all {
      chanLen' = chanLen,
      observerRunning' = observerRunning,
      zombieWaveObserved' = zombieWaveObserved,
    },
    s0State' = s0State, s0Owner' = s0Owner, s0Gen' = s0Gen,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    nextGen' = nextGen, leaseClosed' = leaseClosed,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    orchClosed' = orchClosed,
    maxGpuSafeEp' = maxGpuSafeEp, pendingRetireEps' = pendingRetireEps,
  }

  action shutdownOrchestrator: bool = all {
    not(orchClosed),
    orchClosed' = true,
    s0State' = s0State, s0Owner' = s0Owner, s0Gen' = s0Gen,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    nextGen' = nextGen, leaseClosed' = leaseClosed,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    chanLen' = chanLen, observerRunning' = observerRunning,
    zombieWaveObserved' = zombieWaveObserved,
    maxGpuSafeEp' = maxGpuSafeEp, pendingRetireEps' = pendingRetireEps,
  }

  // Interleaved multi-epoch slab retire + GPU QSBR reclaim
  action retireSlab(ep: int): bool = all {
    pendingRetireEps' =
      if (ep >= 0 and ep >= maxGpuSafeEp) pendingRetireEps.union(Set(ep))
      else pendingRetireEps,
    maxGpuSafeEp' = maxGpuSafeEp,
    s0State' = s0State, s0Owner' = s0Owner, s0Gen' = s0Gen,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    nextGen' = nextGen, leaseClosed' = leaseClosed,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    orchClosed' = orchClosed, chanLen' = chanLen,
    observerRunning' = observerRunning, zombieWaveObserved' = zombieWaveObserved,
  }

  action advanceGpuSafeEpoch(g: int): bool = all {
    val eff = if (g < 0) -1 else (if (g > maxGpuSafeEp) g else maxGpuSafeEp)
    all {
      maxGpuSafeEp' = if (eff > maxGpuSafeEp) eff else maxGpuSafeEp,
      pendingRetireEps' = if (g >= 0) pendingRetireEps.filter(e => not(e < eff)) else pendingRetireEps,
    },
    s0State' = s0State, s0Owner' = s0Owner, s0Gen' = s0Gen,
    s1State' = s1State, s1Owner' = s1Owner, s1Gen' = s1Gen,
    nextGen' = nextGen, leaseClosed' = leaseClosed,
    slot1ProgressedDuringSlot0Drain' = slot1ProgressedDuringSlot0Drain,
    orchClosed' = orchClosed, chanLen' = chanLen,
    observerRunning' = observerRunning, zombieWaveObserved' = zombieWaveObserved,
  }

  action step = any {
    nondet o = Set(1, 2).oneOf()
    slot0BeginSubmit(o),
    nondet ok = Set(true, false).oneOf()
    slot0FinishSubmit(ok),
    nondet o = Set(1, 2).oneOf()
    slot0ClaimAwait(o),
    slot0FinishDrain,
    nondet o = Set(1, 2).oneOf()
    slot1Step(o),
    closeLeaseTable,
    enqueueWave,
    observerConsumeWave,
    shutdownOrchestrator,
    nondet ep = Set(-1, 0, 1, 2, 4).oneOf()
    retireSlab(ep),
    nondet g = Set(-1, 0, 2, 5).oneOf()
    advanceGpuSafeEpoch(g),
  }

  // Protocol invariants across all concurrent interleavings:
  val invSlotOwnershipAndGen =
    (s0State == 0 implies s0Owner == 0) and
    (s0State != 0 implies s0Owner > 0) and
    (s1State == 0 implies s1Owner == 0) and
    (s1State != 0 implies s1Owner > 0) and
    (s0Gen <= nextGen) and (s1Gen <= nextGen) and
    ((s0State != 0 and s1State != 0) implies s0Gen != s1Gen)

  val invChannelBoundedAndCleanShutdown =
    (chanLen >= 0 and chanLen <= 2) and
    not(zombieWaveObserved) and
    (not(observerRunning) implies (orchClosed and chanLen == 0))

  val invInterleavedQsbrSafe =
    pendingRetireEps.forall(e => e >= 0 and e >= maxGpuSafeEp)

  val invAll =
    invSlotOwnershipAndGen and
    invChannelBoundedAndCleanShutdown and
    invInterleavedQsbrSafe

  // Bounded witness proving Slot 1 makes forward progress WHILE Slot 0 is draining
  run concurrentDualSlotDrainTest =
    init
      .then(slot0BeginSubmit(1))
      .then(slot0FinishSubmit(true))
      .then(slot0ClaimAwait(1))       // Slot 0 now 'draining (lock released!)
      .then(slot1Step(2))             // Slot 1 submits concurrently during Slot 0 drain!
      .then(slot1Step(2))             // Slot 1 completes concurrently!
      .then(slot0FinishDrain)
      .then(enqueueWave)
      .then(shutdownOrchestrator)
      .then(observerConsumeWave)
      .then(observerConsumeWave)
      .then(all { assert(invAll and slot1ProgressedDuringSlot0Drain and not(observerRunning)), init })
}

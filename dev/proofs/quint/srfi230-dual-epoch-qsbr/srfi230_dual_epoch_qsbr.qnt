// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Formal Challenge C6: Multi-Step SRFI-230 Dual-Epoch QSBR Reclamation Protocol
// (CPU Gambit-SMP Safepoint x GPU Fence x Monotonic 48-bit Generation Counters)
// (`srfi230_dual_epoch_qsbr.qnt`).
//
// Slot states: 0 = FREE, 1 = LIVE, 2 = RETIRED (awaiting dual quiescent epoch).

module srfi230_dual_epoch_qsbr {
  pure val SLOTS: Set[int] = Set(0, 1)

  var slotState: int -> int        // 0=FREE, 1=LIVE, 2=RETIRED
  var slotGen: int -> int          // monotonic generation counter per slot (no 16-bit wrap!)
  var slotRetireEp: int -> int     // globalEpoch when retired (-1 if not retired)
  var globalEpoch: int
  var cpuSafeEpoch: int            // last Gambit-SMP safepoint acknowledged by Lane-B
  var gpuFenceEpoch: int           // last MTLSharedEvent/CUDA fence acknowledged by Lane-A
  var cpuReadSlot: int             // -1 if idle, else slot id pinned by Lane-B
  var cpuReadGen: int
  var cpuPinEpoch: int             // epoch at which Lane-B entered read section
  var gpuReadSlot: int             // -1 if idle, else slot id pinned by Lane-A
  var gpuReadGen: int
  var gpuPinEpoch: int             // epoch at which GPU wave started
  var nextGen: int
  var useAfterFree: bool
  var abaCollision: bool
  var recycledCount: int

  action init = all {
    slotState' = Map(0 -> 0, 1 -> 0),
    slotGen' = Map(0 -> 0, 1 -> 0),
    slotRetireEp' = Map(0 -> -1, 1 -> -1),
    globalEpoch' = 1,
    cpuSafeEpoch' = 0,
    gpuFenceEpoch' = 0,
    cpuReadSlot' = -1,
    cpuReadGen' = 0,
    cpuPinEpoch' = 0,
    gpuReadSlot' = -1,
    gpuReadGen' = 0,
    gpuPinEpoch' = 0,
    nextGen' = 1,
    useAfterFree' = false,
    abaCollision' = false,
    recycledCount' = 0,
  }

  // Allocate a FREE slot with a fresh strictly monotonic generation ID.
  action allocSlot(s: int): bool = all {
    SLOTS.contains(s),
    slotState.get(s) == 0,
    slotState' = slotState.set(s, 1),
    slotGen' = slotGen.set(s, nextGen),
    slotRetireEp' = slotRetireEp.set(s, -1),
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen + 1,
    useAfterFree' = useAfterFree,
    abaCollision' = (abaCollision or nextGen <= slotGen.get(s)),
    recycledCount' = recycledCount,
  }

  // Retire a LIVE slot at current `globalEpoch` and advance `globalEpoch`.
  action retireSlot(s: int): bool = all {
    SLOTS.contains(s),
    slotState.get(s) == 1,
    slotState' = slotState.set(s, 2),
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp.set(s, globalEpoch),
    globalEpoch' = globalEpoch + 1,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = useAfterFree,
    abaCollision' = abaCollision,
    recycledCount' = recycledCount,
  }

  // CPU Lane-B enters lock-free read section on a LIVE slot at `globalEpoch`.
  action cpuEnterRead(s: int): bool = all {
    cpuReadSlot == -1,
    SLOTS.contains(s),
    slotState.get(s) == 1,
    slotState' = slotState,
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp,
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = s,
    cpuReadGen' = slotGen.get(s),
    cpuPinEpoch' = globalEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = useAfterFree,
    abaCollision' = abaCollision,
    recycledCount' = recycledCount,
  }

  // CPU Lane-B exits read section and passes Gambit-SMP safepoint.
  action cpuExitRead: bool = all {
    cpuReadSlot != -1,
    slotState' = slotState,
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp,
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = globalEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = -1,
    cpuReadGen' = 0,
    cpuPinEpoch' = 0,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = (useAfterFree or slotState.get(cpuReadSlot) == 0 or slotGen.get(cpuReadSlot) != cpuReadGen),
    abaCollision' = abaCollision,
    recycledCount' = recycledCount,
  }

  // Idle CPU thread advances safepoint up to `globalEpoch`.
  action cpuIdleSafepoint: bool = all {
    cpuReadSlot == -1,
    cpuSafeEpoch < globalEpoch,
    slotState' = slotState,
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp,
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = globalEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = useAfterFree,
    abaCollision' = abaCollision,
    recycledCount' = recycledCount,
  }

  // GPU Lane-A submits wave referencing LIVE slot `s` at `globalEpoch`.
  action gpuBeginWave(s: int): bool = all {
    gpuReadSlot == -1,
    SLOTS.contains(s),
    slotState.get(s) == 1,
    slotState' = slotState,
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp,
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = s,
    gpuReadGen' = slotGen.get(s),
    gpuPinEpoch' = globalEpoch,
    nextGen' = nextGen,
    useAfterFree' = useAfterFree,
    abaCollision' = abaCollision,
    recycledCount' = recycledCount,
  }

  // GPU Lane-A wave fence signals completion and advances `gpuFenceEpoch`.
  action gpuEndWave: bool = all {
    gpuReadSlot != -1,
    slotState' = slotState,
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp,
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = globalEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = -1,
    gpuReadGen' = 0,
    gpuPinEpoch' = 0,
    nextGen' = nextGen,
    useAfterFree' = (useAfterFree or slotState.get(gpuReadSlot) == 0 or slotGen.get(gpuReadSlot) != gpuReadGen),
    abaCollision' = abaCollision,
    recycledCount' = recycledCount,
  }

  // Idle GPU advances fence epoch up to `globalEpoch`.
  action gpuIdleFence: bool = all {
    gpuReadSlot == -1,
    gpuFenceEpoch < globalEpoch,
    slotState' = slotState,
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp,
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = globalEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = useAfterFree,
    abaCollision' = abaCollision,
    recycledCount' = recycledCount,
  }

  // Dual-epoch reclaim: RETIRED slot returns to FREE ONLY once BOTH
  // `cpuSafeEpoch > slotRetireEp` AND `gpuFenceEpoch > slotRetireEp`!
  // (Strict `>` guarantees no reader that entered at or before `slotRetireEp` can still hold `s`!)
  action reclaimSlot(s: int): bool = all {
    SLOTS.contains(s),
    slotState.get(s) == 2,
    cpuSafeEpoch > slotRetireEp.get(s),
    gpuFenceEpoch > slotRetireEp.get(s),
    slotState' = slotState.set(s, 0),
    slotGen' = slotGen,
    slotRetireEp' = slotRetireEp.set(s, -1),
    globalEpoch' = globalEpoch,
    cpuSafeEpoch' = cpuSafeEpoch,
    gpuFenceEpoch' = gpuFenceEpoch,
    cpuReadSlot' = cpuReadSlot,
    cpuReadGen' = cpuReadGen,
    cpuPinEpoch' = cpuPinEpoch,
    gpuReadSlot' = gpuReadSlot,
    gpuReadGen' = gpuReadGen,
    gpuPinEpoch' = gpuPinEpoch,
    nextGen' = nextGen,
    useAfterFree' = (useAfterFree or cpuReadSlot == s or gpuReadSlot == s),
    abaCollision' = abaCollision,
    recycledCount' = recycledCount + 1,
  }

  action step = any {
    allocSlot(0),
    allocSlot(1),
    retireSlot(0),
    retireSlot(1),
    cpuEnterRead(0),
    cpuEnterRead(1),
    cpuExitRead,
    cpuIdleSafepoint,
    gpuBeginWave(0),
    gpuBeginWave(1),
    gpuEndWave,
    gpuIdleFence,
    reclaimSlot(0),
    reclaimSlot(1),
  }

  // Exact safety invariants
  val invNoUafOrAba: bool = not(useAfterFree) and not(abaCollision)
  val invCpuReaderSafe: bool =
    (cpuReadSlot != -1) implies (
      slotState.get(cpuReadSlot) != 0 and
      slotGen.get(cpuReadSlot) == cpuReadGen and
      (slotState.get(cpuReadSlot) == 2 implies cpuSafeEpoch <= slotRetireEp.get(cpuReadSlot))
    )
  val invGpuReaderSafe: bool =
    (gpuReadSlot != -1) implies (
      slotState.get(gpuReadSlot) != 0 and
      slotGen.get(gpuReadSlot) == gpuReadGen and
      (slotState.get(gpuReadSlot) == 2 implies gpuFenceEpoch <= slotRetireEp.get(gpuReadSlot))
    )
  val invEpochsMonotone: bool =
    globalEpoch >= 1 and cpuSafeEpoch <= globalEpoch and gpuFenceEpoch <= globalEpoch
  val invGenMonotone: bool =
    SLOTS.forall(s => slotGen.get(s) >= 0 and slotGen.get(s) < nextGen)

  val invAll: bool =
    invNoUafOrAba and
    invCpuReaderSafe and
    invGpuReaderSafe and
    invEpochsMonotone and
    invGenMonotone
}

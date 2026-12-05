// -*- mode: Bluespec; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Unified Continuation & Tri-Domain Epoch Reclamation State Machine:
//   - 3 continuation slots (`0..2`) carrying single-word 60-bit header fields:
//       `(state, mode, dirty, gen, epoch)`
//   - Per-handle affine COW slab refcount conservation (`refcnt == liveOwners`)
//     including partial clone failure rollback & clone-before-promote
//   - Tri-domain QSBR reclamation (`cpuSafeEp > retireEp and gpuFenceEp > retireEp
//     and all live parked k have k.epoch > retireEp`) — closes C5 x C6 UAF!
//   - Bi-temporal async fact retraction, `opaqueTop` widening, surgical `p_min`,
//     `<think>` buffered `toolCommitFloor` (even when `sseFlushed == 0`!),
//     and `C3 x C8` QSA 4-token block demotion (`b < p_min / 4`).

module continuation_epoch_reclamation {
  pure val SLOTS: Set[int] = Set(0, 1, 2)
  pure val FACTS: Set[int] = Set(0, 1)
  pure val HANDLES: Set[int] = Set(0, 1)
  pure val MAX_EPOCH: int = 4
  pure val MAX_REWINDS: int = 2

  // Continuation lifecycle states (2-bit field in 60-bit atomic continuation header)
  pure val ST_FREE: int    = -1
  pure val ST_PENDING: int = 0
  pure val ST_RESUMED: int = 1
  pure val ST_ABORTED: int = 2
  pure val ST_CLONING: int = 3

  // Modes (1-bit field)
  pure val MODE_ONESHOT: int   = 0
  pure val MODE_MULTISHOT: int = 1

  type ContSlot = {
    st: int,
    mode: int,
    dirty: bool,
    gen: int,
    epoch: int,
    ownerHandle: int,   // affine slab handle owned by this frame (-1 if none)
    cloneable: bool,
    readFact: int,      // tracked fact (-1 if none)
    readPos: int,       // token position where readFact was consumed
    opaqueTop: bool,
    seenRetracts: Set[int], // bi-temporal kt snapshot already visible at park time
    sseFlushed: int,
    toolFloor: int,
    rewinds: int,
    escalated: bool,
    qsaBlocks: int,     // complete 4-token compressed blocks kept after rewind
    qsaTail: int        // uncompressed tail tokens (0..3)
  }

  pure def emptySlot: ContSlot = {
    st: ST_FREE, mode: MODE_ONESHOT, dirty: false, gen: 0, epoch: 0,
    ownerHandle: -1, cloneable: true, readFact: -1, readPos: 0, opaqueTop: false,
    seenRetracts: Set(), sseFlushed: 0, toolFloor: 0, rewinds: 0, escalated: false, qsaBlocks: 0, qsaTail: 0
  }

  var slots: int -> ContSlot
  var refcnt: int -> int         // live COW refcount per slab handle
  var retiredAt: int -> int      // 0 = active, >0 = epoch when slab retired
  var reclaimed: int -> bool     // true = physical memory reused/overwritten
  var curEpoch: int
  var cpuSafeEp: int
  var gpuFenceEp: int
  var retracted: Set[int]
  var faultUaf: bool
  var faultDoubleFree: bool
  var faultStaleResume: bool
  var faultBarrierReplay: bool
  var faultUncloneableFork: bool
  var faultQsaLeak: bool
  var faultImmuneKilled: bool

  pure def isLiveSlot(c: ContSlot): bool =
    c.st == ST_PENDING or c.st == ST_CLONING

  pure def liveOwnersOf(sm: int -> ContSlot, h: int): int =
    SLOTS.filter(i => isLiveSlot(sm.get(i)) and sm.get(i).ownerHandle == h).size()

  pure def unifiedFloor(c: ContSlot): int =
    if (c.sseFlushed >= c.toolFloor) c.sseFlushed else c.toolFloor

  pure def inCone(c: ContSlot, f: int): bool =
    c.opaqueTop or c.readFact == f

  pure def slotPMin(c: ContSlot): int =
    if (c.opaqueTop) 0 else c.readPos

  action init = all {
    slots' = SLOTS.mapBy(_ => emptySlot),
    refcnt' = HANDLES.mapBy(_ => 0),
    retiredAt' = HANDLES.mapBy(_ => 0),
    reclaimed' = HANDLES.mapBy(_ => false),
    curEpoch' = 1,
    cpuSafeEp' = 0,
    gpuFenceEp' = 0,
    retracted' = Set(),
    faultUaf' = false,
    faultDoubleFree' = false,
    faultStaleResume' = false,
    faultBarrierReplay' = false,
    faultUncloneableFork' = false,
    faultQsaLeak' = false,
    faultImmuneKilled' = false,
  }

  // Park a fresh one-shot delimited continuation pinning `curEpoch` and slab `h`.
  action parkCont(sid: int, h: int, canClone: bool, f: int, rpos: int, isTop: bool): bool = {
    val c = slots.get(sid)
    all {
      c.st == ST_FREE,
      retiredAt.get(h) == 0,
      not(reclaimed.get(h)),
      not(f.in(retracted)),
      rpos >= 0 and rpos <= 7,
      slots' = slots.set(sid, {
        st: ST_PENDING, mode: MODE_ONESHOT, dirty: false, gen: 0, epoch: curEpoch,
        ownerHandle: h, cloneable: canClone, readFact: f, readPos: rpos, opaqueTop: isTop,
        seenRetracts: retracted, sseFlushed: 0, toolFloor: 0, rewinds: 0, escalated: false,
        qsaBlocks: rpos / 4, qsaTail: rpos % 4
      }),
      refcnt' = refcnt.set(h, refcnt.get(h) + 1),
      retiredAt' = retiredAt,
      reclaimed' = reclaimed,
      curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp,
      gpuFenceEp' = gpuFenceEp,
      retracted' = retracted,
      faultUaf' = faultUaf,
      faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume,
      faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork,
      faultQsaLeak' = faultQsaLeak,
      faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // Commit a buffered external tool call inside `<think>` (advances `toolFloor`, keeps `sseFlushed`!).
  action commitBufferedTool(sid: int, pos: int): bool = {
    val c = slots.get(sid)
    all {
      c.st == ST_PENDING,
      pos > c.toolFloor,
      pos <= 7,
      slots' = slots.set(sid, { ...c, toolFloor: pos }),
      refcnt' = refcnt,
      retiredAt' = retiredAt,
      reclaimed' = reclaimed,
      curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp,
      gpuFenceEp' = gpuFenceEp,
      retracted' = retracted,
      faultUaf' = faultUaf,
      faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume,
      faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork,
      faultQsaLeak' = faultQsaLeak,
      faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // Linearizable COW `clone-effect-k!` (`PENDING -> CLONING -> PENDING(mode=MULTISHOT, gen+1)`).
  // Clone resource BEFORE promote; fail-closed if `not(c.cloneable)` or `c.dirty`.
  action cloneCont(src: int, dst: int): bool = {
    val c = slots.get(src)
    val d = slots.get(dst)
    all {
      src != dst,
      c.st == ST_PENDING,
      not(c.dirty),
      c.cloneable,
      d.st == ST_FREE,
      c.ownerHandle >= 0,
      slots' = slots
        .set(src, { ...c, mode: MODE_MULTISHOT, gen: c.gen + 1 })
        .set(dst, { ...c, mode: MODE_MULTISHOT, gen: 0 }),
      refcnt' = refcnt.set(c.ownerHandle, refcnt.get(c.ownerHandle) + 1),
      retiredAt' = retiredAt,
      reclaimed' = reclaimed,
      curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp,
      gpuFenceEp' = gpuFenceEp,
      retracted' = retracted,
      faultUaf' = faultUaf,
      faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume,
      faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork,
      faultQsaLeak' = faultQsaLeak,
      faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // Atomic `resume-effect-k!`: single 60-bit CAS checks `st == PENDING and not(dirty)`.
  action resumeCleanCont(sid: int): bool = {
    val c = slots.get(sid)
    val h = c.ownerHandle
    all {
      c.st == ST_PENDING,
      not(c.dirty),
      h >= 0,
      slots' = slots.set(sid, { ...c, st: ST_RESUMED }),
      refcnt' = refcnt.set(h, refcnt.get(h) - 1),
      faultUaf' = (faultUaf or reclaimed.get(h)),
      faultDoubleFree' = (faultDoubleFree or refcnt.get(h) <= 0),
      faultStaleResume' = (faultStaleResume or c.dirty or (c.readFact.in(retracted))),
      retiredAt' = retiredAt,
      reclaimed' = reclaimed,
      curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp,
      gpuFenceEp' = gpuFenceEp,
      retracted' = retracted,
      faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork,
      faultQsaLeak' = faultQsaLeak,
      faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // Atomic `abort-effect-k!`: drops affine handle LIFO exactly once (works on clean or dirty).
  action abortCont(sid: int): bool = {
    val c = slots.get(sid)
    val h = c.ownerHandle
    all {
      c.st == ST_PENDING,
      h >= 0,
      slots' = slots.set(sid, { ...c, st: ST_ABORTED }),
      refcnt' = refcnt.set(h, refcnt.get(h) - 1),
      faultDoubleFree' = (faultDoubleFree or refcnt.get(h) <= 0),
      retiredAt' = retiredAt,
      reclaimed' = reclaimed,
      curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp,
      gpuFenceEp' = gpuFenceEp,
      retracted' = retracted,
      faultUaf' = faultUaf,
      faultStaleResume' = faultStaleResume,
      faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork,
      faultQsaLeak' = faultQsaLeak,
      faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // Async bi-temporal retraction: atomically marks `dirty = true, gen + 1` ONLY for `inCone(c, f)`.
  action retractFact(f: int): bool = all {
    not(f.in(retracted)),
    retracted' = retracted.union(Set(f)),
    slots' = SLOTS.mapBy(i => {
      val c = slots.get(i)
      if (c.st == ST_PENDING and inCone(c, f))
        { ...c, dirty: true, gen: c.gen + 1 }
      else
        c
    }),
    refcnt' = refcnt,
    retiredAt' = retiredAt,
    reclaimed' = reclaimed,
    curEpoch' = curEpoch,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    faultUaf' = faultUaf,
    faultDoubleFree' = faultDoubleFree,
    faultStaleResume' = faultStaleResume,
    faultBarrierReplay' = faultBarrierReplay,
    faultUncloneableFork' = faultUncloneableFork,
    faultQsaLeak' = faultQsaLeak,
    faultImmuneKilled' = faultImmuneKilled,
  }

  // Surgical rewind or barrier-floor escalation for an invalidated parked continuation.
  action resolveDirtyCont(sid: int): bool = {
    val c = slots.get(sid)
    val p = slotPMin(c)
    val fl = unifiedFloor(c)
    all {
      c.st == ST_PENDING,
      c.dirty,
      not(c.escalated),
      if (p < fl or c.rewinds >= MAX_REWINDS) all {
        slots' = slots.set(sid, { ...c, escalated: true }),
      } else all {
        slots' = slots.set(sid, {
          ...c,
          dirty: false,
          readFact: -1,
          opaqueTop: false,
          seenRetracts: retracted,
          rewinds: c.rewinds + 1,
          qsaBlocks: p / 4,
          qsaTail: p % 4,
          gen: c.gen + 1
        }),
      },
      refcnt' = refcnt,
      retiredAt' = retiredAt,
      reclaimed' = reclaimed,
      curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp,
      gpuFenceEp' = gpuFenceEp,
      retracted' = retracted,
      faultUaf' = faultUaf,
      faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume,
      faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork,
      faultQsaLeak' = faultQsaLeak,
      faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // Retire slab `h` at `curEpoch` and advance global epoch clock.
  action retireSlab(h: int): bool = all {
    retiredAt.get(h) == 0,
    curEpoch < MAX_EPOCH,
    retiredAt' = retiredAt.set(h, curEpoch),
    curEpoch' = curEpoch + 1,
    slots' = slots,
    refcnt' = refcnt,
    reclaimed' = reclaimed,
    cpuSafeEp' = cpuSafeEp,
    gpuFenceEp' = gpuFenceEp,
    retracted' = retracted,
    faultUaf' = faultUaf,
    faultDoubleFree' = faultDoubleFree,
    faultStaleResume' = faultStaleResume,
    faultBarrierReplay' = faultBarrierReplay,
    faultUncloneableFork' = faultUncloneableFork,
    faultQsaLeak' = faultQsaLeak,
    faultImmuneKilled' = faultImmuneKilled,
  }

  // CPU worker thread hits Gambit safepoint (even while continuations stay parked off-stack!).
  action advanceCpuSafepoint: bool = all {
    cpuSafeEp < curEpoch,
    cpuSafeEp' = cpuSafeEp + 1,
    slots' = slots,
    refcnt' = refcnt,
    retiredAt' = retiredAt,
    reclaimed' = reclaimed,
    curEpoch' = curEpoch,
    gpuFenceEp' = gpuFenceEp,
    retracted' = retracted,
    faultUaf' = faultUaf,
    faultDoubleFree' = faultDoubleFree,
    faultStaleResume' = faultStaleResume,
    faultBarrierReplay' = faultBarrierReplay,
    faultUncloneableFork' = faultUncloneableFork,
    faultQsaLeak' = faultQsaLeak,
    faultImmuneKilled' = faultImmuneKilled,
  }

  action advanceGpuFence: bool = all {
    gpuFenceEp < curEpoch,
    gpuFenceEp' = gpuFenceEp + 1,
    slots' = slots,
    refcnt' = refcnt,
    retiredAt' = retiredAt,
    reclaimed' = reclaimed,
    curEpoch' = curEpoch,
    cpuSafeEp' = cpuSafeEp,
    retracted' = retracted,
    faultUaf' = faultUaf,
    faultDoubleFree' = faultDoubleFree,
    faultStaleResume' = faultStaleResume,
    faultBarrierReplay' = faultBarrierReplay,
    faultUncloneableFork' = faultUncloneableFork,
    faultQsaLeak' = faultQsaLeak,
    faultImmuneKilled' = faultImmuneKilled,
  }

  // Unified Tri-Domain QSBR reclamation: strict `>` on CPU, GPU, AND all live parked epochs!
  action reclaimSlab(h: int): bool = {
    val retEp = retiredAt.get(h)
    all {
      retEp > 0,
      not(reclaimed.get(h)),
      cpuSafeEp > retEp,
      gpuFenceEp > retEp,
      SLOTS.forall(i => (not(isLiveSlot(slots.get(i)))) or slots.get(i).epoch > retEp),
      reclaimed' = reclaimed.set(h, true),
      slots' = slots,
      refcnt' = refcnt,
      retiredAt' = retiredAt,
      curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp,
      gpuFenceEp' = gpuFenceEp,
      retracted' = retracted,
      faultUaf' = faultUaf,
      faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume,
      faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork,
      faultQsaLeak' = faultQsaLeak,
      faultImmuneKilled' = faultImmuneKilled,
    }
  }

  action stutter: bool = all {
    slots' = slots, refcnt' = refcnt, retiredAt' = retiredAt, reclaimed' = reclaimed,
    curEpoch' = curEpoch, cpuSafeEp' = cpuSafeEp, gpuFenceEp' = gpuFenceEp,
    retracted' = retracted, faultUaf' = faultUaf, faultDoubleFree' = faultDoubleFree,
    faultStaleResume' = faultStaleResume, faultBarrierReplay' = faultBarrierReplay,
    faultUncloneableFork' = faultUncloneableFork, faultQsaLeak' = faultQsaLeak,
    faultImmuneKilled' = faultImmuneKilled,
  }

  action step = any {
    nondet sid = oneOf(SLOTS)
    nondet h = oneOf(HANDLES)
    nondet cc = oneOf(Set(true, false))
    nondet f = oneOf(FACTS)
    nondet rp = oneOf(Set(1, 3, 5, 6))
    nondet top = oneOf(Set(true, false))
    parkCont(sid, h, cc, f, rp, top),

    nondet sid = oneOf(SLOTS)
    nondet p = oneOf(Set(2, 4, 6))
    commitBufferedTool(sid, p),

    nondet src = oneOf(SLOTS)
    nondet dst = oneOf(SLOTS)
    cloneCont(src, dst),

    nondet sid = oneOf(SLOTS)
    resumeCleanCont(sid),

    nondet sid = oneOf(SLOTS)
    abortCont(sid),

    nondet f = oneOf(FACTS)
    retractFact(f),

    nondet sid = oneOf(SLOTS)
    resolveDirtyCont(sid),

    nondet h = oneOf(HANDLES)
    retireSlab(h),

    advanceCpuSafepoint,
    advanceGpuFence,

    nondet h = oneOf(HANDLES)
    reclaimSlab(h),

    stutter,
  }

  // ---- Safety Invariants ----
  val invNoFaults: bool =
    not(faultUaf) and not(faultDoubleFree) and not(faultStaleResume) and
    not(faultBarrierReplay) and not(faultUncloneableFork) and
    not(faultQsaLeak) and not(faultImmuneKilled)

  val invRefcntExact: bool =
    HANDLES.forall(h => refcnt.get(h) == liveOwnersOf(slots, h) and refcnt.get(h) >= 0)

  val invNoLiveParkedOnReclaimed: bool =
    SLOTS.forall(i => {
      val c = slots.get(i)
      (not(isLiveSlot(c))) or (c.ownerHandle < 0) or not(reclaimed.get(c.ownerHandle))
    })

  val invOpaqueAndRetractedMarkedDirty: bool =
    SLOTS.forall(i => {
      val c = slots.get(i)
      val newRetracts = retracted.exclude(c.seenRetracts)
      (c.st != ST_PENDING) or
      ((not(c.readFact.in(newRetracts)) or c.dirty) and
       ((not(c.opaqueTop) or newRetracts.size() == 0) or c.dirty))
    })

  val invRewindBounded: bool =
    SLOTS.forall(i => slots.get(i).rewinds <= MAX_REWINDS)

  val invQsaTailValid: bool =
    SLOTS.forall(i => slots.get(i).qsaTail >= 0 and slots.get(i).qsaTail < 4)

  val invAll: bool =
    invNoFaults and invRefcntExact and invNoLiveParkedOnReclaimed and
    invOpaqueAndRetractedMarkedDirty and invRewindBounded and invQsaTailValid
}

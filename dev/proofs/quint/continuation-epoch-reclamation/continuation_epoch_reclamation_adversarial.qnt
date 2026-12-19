// -*- mode: Bluespec; -*-
// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Adversarial Transition-Rule Mutants (M1-M7) + Full Positive Lifecycle Test
// for Continuation & Tri-Domain Epoch Reclamation. Zero artificial fault injections.

module continuation_epoch_reclamation_adversarial {
  import continuation_epoch_reclamation.* from "./continuation_epoch_reclamation"

  // M1: Legacy dual-epoch QSBR skips parked-continuation epoch pin -> UAF!
  action m1ReclaimIgnoringParked(h: int): bool = {
    val retEp = retiredAt.get(h)
    all {
      retEp > 0,
      not(reclaimed.get(h)),
      cpuSafeEp > retEp,
      gpuFenceEp > retEp,
      reclaimed' = reclaimed.set(h, true),
      slots' = slots, refcnt' = refcnt, retiredAt' = retiredAt,
      curEpoch' = curEpoch, cpuSafeEp' = cpuSafeEp, gpuFenceEp' = gpuFenceEp,
      retracted' = retracted, faultUaf' = faultUaf, faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume, faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork, faultQsaLeak' = faultQsaLeak,
      faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // M2: Clone omits resource refcount increment -> double-free on abort/resume!
  action m2CloneNoRefcnt(src: int, dst: int): bool = {
    val c = slots.get(src)
    all {
      src != dst, c.st == ST_PENDING, not(c.dirty), c.cloneable, slots.get(dst).st == ST_FREE,
      slots' = slots
        .set(src, { ...c, mode: MODE_MULTISHOT, gen: c.gen + 1 })
        .set(dst, { ...c, mode: MODE_MULTISHOT, gen: 0 }),
      refcnt' = refcnt, // BUG: missing +1!
      retiredAt' = retiredAt, reclaimed' = reclaimed, curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp, gpuFenceEp' = gpuFenceEp, retracted' = retracted,
      faultUaf' = faultUaf, faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume, faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork, faultQsaLeak' = faultQsaLeak,
      faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // M3: Resume ignores atomic `dirty` bit (split TOCTOU) -> resumes invalidated k!
  action m3ResumeIgnoringDirty(sid: int): bool = {
    val c = slots.get(sid)
    val h = c.ownerHandle
    all {
      c.st == ST_PENDING, h >= 0,
      slots' = slots.set(sid, { ...c, st: ST_RESUMED }),
      refcnt' = refcnt.set(h, refcnt.get(h) - 1),
      faultStaleResume' = (faultStaleResume or c.dirty or c.readFact.in(retracted)),
      retiredAt' = retiredAt, reclaimed' = reclaimed, curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp, gpuFenceEp' = gpuFenceEp, retracted' = retracted,
      faultUaf' = faultUaf, faultDoubleFree' = faultDoubleFree,
      faultBarrierReplay' = faultBarrierReplay, faultUncloneableFork' = faultUncloneableFork,
      faultQsaLeak' = faultQsaLeak, faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // M4: Rewind checks ONLY `sseFlushed` (ignores buffered `<think>` `toolFloor`)!
  action m4RewindIgnoringToolFloor(sid: int): bool = {
    val c = slots.get(sid)
    val p = slotPMin(c)
    all {
      c.st == ST_PENDING, c.dirty, p >= c.sseFlushed,
      slots' = slots.set(sid, { ...c, dirty: false, readFact: -1, rewinds: c.rewinds + 1 }),
      faultBarrierReplay' = (faultBarrierReplay or p < c.toolFloor),
      refcnt' = refcnt, retiredAt' = retiredAt, reclaimed' = reclaimed,
      curEpoch' = curEpoch, cpuSafeEp' = cpuSafeEp, gpuFenceEp' = gpuFenceEp,
      retracted' = retracted, faultUaf' = faultUaf, faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume, faultUncloneableFork' = faultUncloneableFork,
      faultQsaLeak' = faultQsaLeak, faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // M5: Clone skips `c.cloneable` gate on strictly affine GPU slice handle!
  action m5CloneUncloneableLinear(src: int, dst: int): bool = {
    val c = slots.get(src)
    all {
      src != dst, c.st == ST_PENDING, slots.get(dst).st == ST_FREE,
      slots' = slots.set(src, { ...c, mode: MODE_MULTISHOT }).set(dst, { ...c, mode: MODE_MULTISHOT }),
      refcnt' = refcnt.set(c.ownerHandle, refcnt.get(c.ownerHandle) + 1),
      faultUncloneableFork' = (faultUncloneableFork or not(c.cloneable)),
      retiredAt' = retiredAt, reclaimed' = reclaimed, curEpoch' = curEpoch,
      cpuSafeEp' = cpuSafeEp, gpuFenceEp' = gpuFenceEp, retracted' = retracted,
      faultUaf' = faultUaf, faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume, faultBarrierReplay' = faultBarrierReplay,
      faultQsaLeak' = faultQsaLeak, faultImmuneKilled' = faultImmuneKilled,
    }
  }

  // M6: Retraction ignores `opaqueTop` frame -> leaves opaque k falsely clean!
  action m6RetractIgnoringOpaque(f: int): bool = all {
    not(f.in(retracted)),
    retracted' = retracted.union(Set(f)),
    slots' = SLOTS.mapBy(i => {
      val c = slots.get(i)
      if (c.st == ST_PENDING and c.readFact == f) // BUG: omits `c.opaqueTop`!
        { ...c, dirty: true, gen: c.gen + 1 }
      else
        c
    }),
    refcnt' = refcnt, retiredAt' = retiredAt, reclaimed' = reclaimed,
    curEpoch' = curEpoch, cpuSafeEp' = cpuSafeEp, gpuFenceEp' = gpuFenceEp,
    faultUaf' = faultUaf, faultDoubleFree' = faultDoubleFree,
    faultStaleResume' = faultStaleResume, faultBarrierReplay' = faultBarrierReplay,
    faultUncloneableFork' = faultUncloneableFork, faultQsaLeak' = faultQsaLeak,
    faultImmuneKilled' = faultImmuneKilled,
  }

  // M7: QSA rewind retains straddling 4-token block `(p / 4) + 1` -> leaks retracted tokens!
  action m7QsaKeepStraddlingBlock(sid: int): bool = {
    val c = slots.get(sid)
    val p = slotPMin(c)
    val badBlocks = (p / 4) + 1
    all {
      c.st == ST_PENDING, c.dirty, p >= unifiedFloor(c), (p % 4) > 0,
      slots' = slots.set(sid, { ...c, dirty: false, readFact: -1, qsaBlocks: badBlocks, qsaTail: 0 }),
      faultQsaLeak' = (faultQsaLeak or (4 * (badBlocks - 1) + 3 >= p)),
      refcnt' = refcnt, retiredAt' = retiredAt, reclaimed' = reclaimed,
      curEpoch' = curEpoch, cpuSafeEp' = cpuSafeEp, gpuFenceEp' = gpuFenceEp,
      retracted' = retracted, faultUaf' = faultUaf, faultDoubleFree' = faultDoubleFree,
      faultStaleResume' = faultStaleResume, faultBarrierReplay' = faultBarrierReplay,
      faultUncloneableFork' = faultUncloneableFork, faultImmuneKilled' = faultImmuneKilled,
    }
  }

  run m1DualEpochQsbrParkedUafTest =
    init
      .then(parkCont(0, 0, true, 0, 5, false))
      .then(retireSlab(0))
      .then(advanceCpuSafepoint).then(advanceCpuSafepoint)
      .then(advanceGpuFence).then(advanceGpuFence)
      .then(m1ReclaimIgnoringParked(0))
      .expect(not(invNoLiveParkedOnReclaimed))
      .then(resumeCleanCont(0))
      .expect(faultUaf and not(invAll))

  run m2CloneNoRefcntDoubleFreeTest =
    init
      .then(parkCont(0, 0, true, 0, 3, false))
      .then(m2CloneNoRefcnt(0, 1))
      .expect(not(invRefcntExact))
      .then(abortCont(0))
      .then(abortCont(1))
      .expect(faultDoubleFree and not(invAll))

  run m3ResumeIgnoringDirtyToctouTest =
    init
      .then(parkCont(0, 0, true, 0, 3, false))
      .then(retractFact(0))
      .then(m3ResumeIgnoringDirty(0))
      .expect(faultStaleResume and not(invAll))

  run m4RewindCrossesBufferedToolFloorTest =
    init
      .then(parkCont(0, 0, true, 0, 2, false))
      .then(commitBufferedTool(0, 4)) // sseFlushed stays 0!
      .then(retractFact(0))
      .then(m4RewindIgnoringToolFloor(0))
      .expect(faultBarrierReplay and not(invAll))

  run m5CloneUncloneableLinearTest =
    init
      .then(parkCont(0, 0, false, 0, 2, false))
      .then(m5CloneUncloneableLinear(0, 1))
      .expect(faultUncloneableFork and not(invAll))

  run m6RetractMissesOpaqueTopTest =
    init
      .then(parkCont(0, 0, true, 1, 3, true)) // reads 1, opaqueTop=true
      .then(m6RetractIgnoringOpaque(0))      // retract 0 MUST hit opaque frame!
      .expect(not(invOpaqueAndRetractedMarkedDirty))

  run m7QsaStraddlingBlockLeakTest =
    init
      .then(parkCont(0, 0, true, 0, 5, false))
      .then(retractFact(0))
      .then(m7QsaKeepStraddlingBlock(0))
      .expect(faultQsaLeak and not(invAll))

  // Positive full-stack lifecycle:
  //   - Park slot 0 (reads fact 0 @ pos 5, cloneable), slot 1 (immune, reads fact 1 @ pos 3)
  //   - COW clone slot 0 -> slot 2 (gen bumps 0 -> 1, rc 1 -> 2)
  //   - Commit buffered `<think>` tool on slot 2 @ pos 6 (sseFlushed remains 0!)
  //   - Retract fact 0: slots 0 & 2 marked dirty; immune slot 1 stays CLEAN!
  //   - Slot 0 rewinds to p_min=5 -> qsaBlocks=1, qsaTail=1; slot 2 escalates!
  //   - Retire slab 0, advance CPU & GPU to 2; settle slots 0, 1, 2; tri-domain QSBR reclaims!
  run validUnifiedLifecycleTest =
    init
      .then(parkCont(0, 0, true, 0, 5, false))
      .then(parkCont(1, 0, true, 1, 3, false))
      .then(cloneCont(0, 2))
      .then(commitBufferedTool(2, 6))
      .then(retractFact(0))
      .expect(slots.get(0).dirty and slots.get(2).dirty and not(slots.get(1).dirty))
      .then(resolveDirtyCont(0))
      .then(resolveDirtyCont(2))
      .expect(slots.get(0).qsaBlocks == 1 and slots.get(0).qsaTail == 1 and slots.get(2).escalated)
      .then(retireSlab(0))
      .then(advanceCpuSafepoint).then(advanceCpuSafepoint)
      .then(advanceGpuFence).then(advanceGpuFence)
      .then(resumeCleanCont(0))
      .then(resumeCleanCont(1))
      .then(abortCont(2))
      .then(reclaimSlab(0))
      .expect(reclaimed.get(0) and refcnt.get(0) == 0 and invAll)
}

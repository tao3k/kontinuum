// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
//
// Quint Responsibility (SysML v2 verification split):
//   Exhaustive concurrent interleavings and fault-injected UAF / shared-backbone
//   mutants for ASCENT Proactive Zombie-KV Reclaim in Kontinuum's slab arena
//   with in-flight Metal GPU ticket pins and shared-prefix sibling refcounts.
//   (Unbounded LRU vs Kontinuum HBM thrashing cliff theorems belong exclusively
//   to `dev/proofs/lean/GraphKvLeveragePhaseDiagram.lean`.)
module zombie_kv_hbm_reclaim {
  type Arena = {
    resident: Set[int],      // Slabs currently occupying HBM
    refcounts: int -> int,   // Logical branch refcounts per slab
    gpuPinned: Set[int],     // Slabs pinned by an in-flight Metal/GPU command ticket
    invalidated: Set[int],   // Slabs invalidated by a source write (zombie candidates)
    uafFault: bool,          // Safety flag: set if a freed slab was still pinned or referenced
    freedCount: int
  }

  pure def initArena: Arena = {
    resident: Set(0, 1, 2),
    refcounts: Map(0 -> 2, 1 -> 1, 2 -> 1), // Slab 0 shared by Sibling A & Branch B; 1 by A; 2 by B
    gpuPinned: Set(0, 2),                   // In-flight GPU ticket for Branch B pins 0 and 2
    invalidated: Set(),
    uafFault: false,
    freedCount: 0
  }

  // Event 1: Source write invalidates Branch B (slab 2 becomes zombie; B releases refs 0 & 2)
  pure def onSourceWrite(a: Arena): Arena =
    if (a.invalidated.contains(2)) a
    else {
      ...a,
      invalidated: a.invalidated.union(Set(2)),
      refcounts: a.refcounts.set(0, a.refcounts.get(0) - 1).set(2, a.refcounts.get(2) - 1)
    }

  // Event 2: In-flight GPU command ticket for Branch B retires -> drops GPU pins on 0 and 2
  pure def onGpuRetire(a: Arena): Arena =
    { ...a, gpuPinned: Set() }

  // Event 3: Sound ASCENT proactive zombie reclaim — checks BOTH refcount==0 AND not(gpuPinned)!
  pure def onProactiveReclaim(a: Arena, slab: int): Arena =
    if (a.resident.contains(slab) and a.invalidated.contains(slab) and
        a.refcounts.get(slab) == 0 and not(a.gpuPinned.contains(slab))) {
      ...a,
      resident: a.resident.exclude(Set(slab)),
      freedCount: a.freedCount + 1
    } else a

  // Event 4: Allocate new slab 3 under bounded HBM cap C = 3 (only succeeds without evicting
  // live backbone 0 or sibling 1 once zombie slab 2 has been reclaimed!).
  pure def onAllocFresh(a: Arena, cap: int, newSlab: int): { arena: Arena, admittedWithoutEvict: bool } =
    if (a.resident.size() < cap)
      {
        arena: {
          ...a,
          resident: a.resident.union(Set(newSlab)),
          refcounts: a.refcounts.put(newSlab, 1)
        },
        admittedWithoutEvict: true
      }
    else
      { arena: a, admittedWithoutEvict: false }

  pure def arenaSafe(a: Arena): bool =
    not(a.uafFault) and
      a.gpuPinned.subseteq(a.resident) and
      Set(0, 1, 2).forall(s => a.refcounts.get(s) == 0 or a.resident.contains(s))

  pure def applyOp(a: Arena, op: str): Arena =
    if (op == "write") onSourceWrite(a)
    else if (op == "retire") onGpuRetire(a)
    else onProactiveReclaim(a, 2)

  pure val orders = [
    ["write", "retire", "reclaim"],
    ["write", "reclaim", "retire"],
    ["retire", "write", "reclaim"],
    ["retire", "reclaim", "write"],
    ["reclaim", "write", "retire"],
    ["reclaim", "retire", "write"]
  ]

  // Exhaustively verify all 6 interleavings of (sourceWrite, gpuRetire, proactiveReclaim):
  //   - Zero UAF at every intermediate state
  //   - Shared backbone 0 is never freed while Sibling A holds refcount 1
  //   - Once drained, zombie slab 2 is reclaimed and fresh slab 3 fits in cap=3 WITHOUT evicting 0 or 1!
  run exhaustiveReclaimInterleavingsTest = assert(
    orders.foldl(true, (ok, seq) => {
      val s0 = initArena
      val s1 = applyOp(s0, seq.nth(0))
      val s2 = applyOp(s1, seq.nth(1))
      val s3 = applyOp(s2, seq.nth(2))
      val s4 = onProactiveReclaim(s3, 2)
      val s5 = onProactiveReclaim(s4, 0) // MUST refuse shared backbone 0
      val alloc = onAllocFresh(s5, 3, 3)
      ok and arenaSafe(s0) and arenaSafe(s1) and arenaSafe(s2) and
        arenaSafe(s3) and arenaSafe(s4) and arenaSafe(s5) and arenaSafe(alloc.arena) and
        s4.resident == Set(0, 1) and s5.resident == Set(0, 1) and
        s4.freedCount == 1 and s5.freedCount == 1 and
        alloc.admittedWithoutEvict and alloc.arena.resident == Set(0, 1, 3)
    })
  )

  // Mutant 1: Reclaim ignores in-flight GPU pin -> UAF violation caught immediately!
  pure def buggyReclaimNoGpuCheck(a: Arena, slab: int): Arena =
    if (a.resident.contains(slab) and a.invalidated.contains(slab) and a.refcounts.get(slab) == 0) {
      ...a,
      resident: a.resident.exclude(Set(slab)),
      uafFault: a.uafFault or a.gpuPinned.contains(slab)
    } else a

  // Mutant 2: Reclaim ignores shared sibling refcount on backbone 0 -> live corruption caught!
  pure def buggyReclaimSharedBackbone(a: Arena, slab: int): Arena =
    if (a.resident.contains(slab) and not(a.gpuPinned.contains(slab))) {
      ...a,
      resident: a.resident.exclude(Set(slab)),
      uafFault: a.uafFault or (a.refcounts.get(slab) > 0)
    } else a

  run uafAndSharedPrefixMutantsCaughtTest = assert({
    val afterWrite = onSourceWrite(initArena)
    val m1 = buggyReclaimNoGpuCheck(afterWrite, 2)
    val afterRetire = onGpuRetire(afterWrite)
    val m2 = buggyReclaimSharedBackbone(afterRetire, 0)
    not(arenaSafe(m1)) and m1.uafFault and
      not(arenaSafe(m2)) and m2.uafFault
  })

  // Phase 2 Single-Writer Live Scheduler Handoff Model (`kontinuum-serve`):
  //   - HTTP threads NEVER mutate `sessionSeqs` or `radix` directly; they only
  //     enqueue invalidated session IDs into `pendingReleases` under `q-mutex`.
  //   - Scheduler thread drains `pendingReleases` at the post-GPU-wave safe point:
  //     releases the idle `pinned-session` and unshared `radix` anchor while any
  //     in-flight Metal `active` request holding a COW `seq-fork` retains refcount >= 1
  //     until `finish-req!` completes (zero UAF, zero premature shared-prefix drop).
  type LiveScheduler = {
    sessionSeqs: Set[int],      // Idle pinned sessions: 1 = survivor, 2 = invalidated
    radixEntries: Set[int],     // Shared prefix hash = 0 (shared by 1 & 2), private hash = 2
    pendingReleases: Set[int],  // q-mutex handoff queue from HTTP /v1/graph-kv/reconcile
    activeForkRefs: int -> int, // In-flight Metal GPU COW fork refs on slab 0 & slab 2
    slabRefs: int -> int,       // Total C11 atomic refcounts (pinned + active + radix)
    resident: Set[int],         // Live Metal HBM slabs
    raceFault: bool
  }

  pure def initLiveScheduler: LiveScheduler = {
    sessionSeqs: Set(1, 2),
    radixEntries: Set(0, 2),
    pendingReleases: Set(),
    activeForkRefs: Map(0 -> 1, 2 -> 1), // In-flight Metal req forked from session 2!
    slabRefs: Map(0 -> 4, 2 -> 3),       // slab 0: s1+s2+radix0+active; slab 2: s2+radix2+active
    resident: Set(0, 2),
    raceFault: false
  }

  // Step 1 (HTTP thread): enqueue-only under q-mutex; zero mutation of sessionSeqs/radix!
  pure def httpEnqueueRelease(s: LiveScheduler, sid: int): LiveScheduler =
    { ...s, pendingReleases: s.pendingReleases.union(Set(sid)) }

  // Step 2 (Scheduler thread single-writer drain): removes idle session 2 + unshared radix 2;
  // slab 2 stays resident (refcount 1) because active Metal fork still holds it!
  pure def schedulerDrainPending(s: LiveScheduler): LiveScheduler =
    if (s.pendingReleases.contains(2) and s.sessionSeqs.contains(2)) {
      val nextRef0 = s.slabRefs.get(0) - 1 // session 2 drops its ref on shared slab 0; radix 0 stays!
      val nextRef2 = s.slabRefs.get(2) - 2 // session 2 + unshared radix 2 drop 2 refs on slab 2
      val nextRes = if (nextRef2 == 0) s.resident.exclude(Set(2)) else s.resident
      {
        ...s,
        sessionSeqs: s.sessionSeqs.exclude(Set(2)),
        radixEntries: s.radixEntries.exclude(Set(2)), // shared radix 0 MUST remain for session 1!
        pendingReleases: s.pendingReleases.exclude(Set(2)),
        slabRefs: s.slabRefs.set(0, nextRef0).set(2, nextRef2),
        resident: nextRes
      }
    } else { ...s, pendingReleases: Set() }

  // Step 3 (Scheduler thread finish-req! after Metal wave retires): drops active fork refs ->
  // slab 2 drops refcount 1 -> 0 and frees immediately while shared slab 0 stays live for session 1!
  pure def schedulerFinishActiveReq(s: LiveScheduler): LiveScheduler =
    if (s.activeForkRefs.get(2) > 0) {
      val nextRef0 = s.slabRefs.get(0) - 1
      val nextRef2 = s.slabRefs.get(2) - 1
      val nextRes = if (nextRef2 == 0) s.resident.exclude(Set(2)) else s.resident
      {
        ...s,
        activeForkRefs: Map(0 -> 0, 2 -> 0),
        slabRefs: s.slabRefs.set(0, nextRef0).set(2, nextRef2),
        resident: nextRes
      }
    } else s

  // Mutant: HTTP thread directly mutates sessionSeqs/radix concurrently with scheduler -> raceFault!
  pure def buggyHttpDirectMutate(s: LiveScheduler): LiveScheduler =
    { ...s, raceFault: true }

  pure def liveSafe(s: LiveScheduler): bool =
    not(s.raceFault) and
      (s.activeForkRefs.get(2) == 0 or s.resident.contains(2)) and
      (not(s.sessionSeqs.contains(1)) or (s.resident.contains(0) and s.radixEntries.contains(0)))

  run schedulerQueueSingleWriterAndCowFenceTest = assert({
    val s0 = initLiveScheduler
    // Order A: HTTP enqueue -> scheduler drain WHILE active Metal req is still running -> finish-req!
    val a1 = httpEnqueueRelease(s0, 2)
    val a2 = schedulerDrainPending(a1)
    val a3 = schedulerFinishActiveReq(a2)
    // Order B: active Metal req finishes FIRST -> HTTP enqueue -> scheduler drain frees immediately!
    val b1 = schedulerFinishActiveReq(s0)
    val b2 = httpEnqueueRelease(b1, 2)
    val b3 = schedulerDrainPending(b2)
    // Negative mutant caught:
    val mRace = buggyHttpDirectMutate(s0)
    liveSafe(s0) and liveSafe(a1) and liveSafe(a2) and liveSafe(a3) and
      a2.resident.contains(2) and a2.slabRefs.get(2) == 1 and
      not(a3.resident.contains(2)) and a3.slabRefs.get(2) == 0 and
      a3.resident.contains(0) and a3.radixEntries.contains(0) and a3.slabRefs.get(0) == 2 and
      liveSafe(b1) and liveSafe(b2) and liveSafe(b3) and
      not(b3.resident.contains(2)) and b3.slabRefs.get(2) == 0 and
      b3.resident.contains(0) and b3.radixEntries.contains(0) and
      not(liveSafe(mRace))
  })
}

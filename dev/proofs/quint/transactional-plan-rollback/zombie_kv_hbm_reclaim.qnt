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
}

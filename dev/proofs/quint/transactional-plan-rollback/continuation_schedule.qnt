// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
// Independent small-step model of the two-sibling cost example. No native time.
module continuation_schedule {
  type Input = { n: int, budget: int, orphan: Set[int], waitTicks: int,
                 dependent: bool, reject: Set[int], q: int }
  type S = { phase: str, keep: bool, todo: Set[int], group: Set[int], orphan: Set[int], drained: bool,
             work: int, saved: int, values: int -> int, journal: List[int], receipts: List[int],
             ticks: int, peak: int }
  pure val pair = { n: 2, budget: 6, orphan: Set(), waitTicks: -1,
                    dependent: false, reject: Set(), q: 4 }
  pure val empty: Set[int] = Set()
  pure def ids(c: Input): Set[int] = if (c.n == 0) empty else 0.to(c.n-1)
  pure val origin: S = { phase: "cold", keep: false, todo: empty, group: empty,
    orphan: empty, drained: false, work: 0, saved: 0, values: Map(), journal: [], receipts: [], ticks: 0, peak: 0 }
  pure def logicalPrefix(x: int): int = 2*x + 1
  // Changing Q affects only branch 1. A dependent branch reads branch 0's write.
  pure def result(c: Input, i: int, image: int, earlier: int): int =
    image + i + (if (i == 1) c.q + (if (c.dependent) earlier else 0) else 0)
  pure def reference(c: Input): List[int] = {
    val root = logicalPrefix(3)
    val a = result(c,0,root,0)
    if (c.reject.intersect(ids(c)) != empty or c.n == 0) [] else
      if (c.n == 1) [a] else [a,result(c,1,root,a)]
  }
  pure def pages(s: S, batch: Set[int]): Set[int] = {
    val root = if (s.keep) Set(0,1,2) else Set(0)
    batch.fold(root.union(s.orphan),(acc,i) => {
      val first = 10 + 4*i
      acc.union(if (s.keep) Set(first) else first.to(first+3))
    })
  }
  pure def freeToRun(c: Input, s: S, batch: Set[int]): bool =
    batch != empty and batch.subseteq(s.todo) and pages(s,batch).size() <= c.budget and
      (not(c.dependent) or not(batch.contains(1)) or s.values.keys().contains(0))

  pure def advance(c: Input, s: S): Set[S] =
    if (s.phase == "cold") {
      val coldPages = Set(0,3,4,5,6)
      if (coldPages.size() > c.budget) Set() else
        Set(false,true).map(keep => { ...s, phase: (if (keep) "save" else "ready"),
          keep: keep, todo: ids(c), orphan: c.orphan, work: logicalPrefix(3),
          receipts: s.receipts.append(71), ticks: s.ticks+10, peak: coldPages.size() })
    } else if (s.phase == "save")
      Set({ ...s, phase: "ready", saved: s.work, ticks: s.ticks+9 })
    else if (s.phase == "ready" and s.todo == empty) {
      val output = if (c.reject.intersect(ids(c)) != empty) [] else
                   [0,1].slice(0,c.n).foldl([], (out,i) => out.append(s.values.get(i)))
      Set({ ...s, phase: "end", journal: output })
    } else if (s.phase == "ready") {
      val starts = Set(Set(0),Set(1),Set(0,1)).filter(g => freeToRun(c,s,g)).map(g =>
        { ...s, phase: (if (s.keep) "load" else "rematerialize"), group: g,
          peak: if (pages(s,g).size() > s.peak) pages(s,g).size() else s.peak })
      // An optional one-time fence wait before launching this recovery window.
      if (s.todo == ids(c) and s.orphan != empty and c.waitTicks >= 0)
        starts.union(Set({ ...s, orphan: empty, drained: true, ticks: s.ticks + c.waitTicks })) else starts
    } else if (s.phase == "load")
      Set({ ...s, work: s.saved, phase: "suffix", ticks: s.ticks+2 })
    else if (s.phase == "rematerialize")
      Set({ ...s, work: logicalPrefix(3), phase: "suffix", ticks: s.ticks+6 })
    else if (s.phase == "suffix") {
      val prev = if (s.values.keys().contains(0)) s.values.get(0) else 0
      val values = s.group.fold(s.values,(acc,i) => acc.put(i,result(c,i,s.work,prev)))
      Set({ ...s, values: values, phase: "retire", ticks: s.ticks+4 })
    } else if (s.phase == "retire")
      Set({ ...s, phase: "ready", todo: s.todo.exclude(s.group), group: empty,
        ticks: s.ticks + (if (s.group.size() == 2) 1 else 0) })
    else Set()

  pure def successors(c: Input, ss: Set[S]): Set[S] =
    ss.fold(Set(),(acc,s) => acc.union(advance(c,s)))
  pure def reachable(c: Input): Set[S] =
    1.to(13).fold(Set(origin),(ss,_) => ss.union(successors(c,ss)))
  pure def terminals(c: Input): Set[S] = reachable(c).filter(s => s.phase == "end")
  pure def times(c: Input, keep: bool): Set[int] =
    terminals(c).filter(s => s.keep == keep).map(s => s.ticks)
  pure def allTimes(c: Input): Set[int] = terminals(c).map(s => s.ticks)
  pure def consistent(c: Input, s: S): bool = and {
    s.peak <= c.budget,
    s.orphan == (if (s.phase == "cold" or s.drained) empty else c.orphan),
    if (s.phase == "cold") s.receipts == [] else s.receipts == [71],
    if (s.phase == "end") s.journal == reference(c) else s.journal == [],
    s.group == empty or pages(s,s.group).size() <= s.peak,
  }
  // Evaluate every reachable prefix; check the depth bound is actually closed.
  pure def checked(c: Input): bool = {
    val ss = reachable(c)
    successors(c,ss).subseteq(ss) and ss.forall(s => consistent(c,s))
  }

  run coupledFrontierTest = assert(and {
    times(pair,false) == Set(30), times(pair,true) == Set(26,31),
    times({ ...pair, budget: 9 },false) == Set(21,30),
    allTimes({ ...pair, budget: 4 }) == empty,
    allTimes({ ...pair, n: 0 }) == Set(10,19),
    allTimes({ ...pair, n: 1 }) == Set(20,25),
    times({ ...pair, budget: 9, dependent: true },false) == Set(30),
  })
  run pinnedFrontierTest = {
    val busy = { ...pair, orphan: Set(40,41) }
    assert(and {
      times(busy,false) == empty, times(busy,true) == Set(31),
      allTimes({ ...busy, waitTicks: 2 }) == Set(28,31,32,33),
      allTimes({ ...busy, waitTicks: 5 }) == Set(31,35,36),
      allTimes({ ...busy, waitTicks: 7 }) == Set(31,33,37,38),
    })
  }
  run completeSchedulesTest = assert(
    Set(0,1,2).forall(n => Set(4,6,9).forall(b => Set(false,true).forall(alias =>
      Set(empty,Set(40,41)).forall(pin => checked({ ...pair, n: n, budget: b,
        dependent: alias, orphan: pin, waitTicks: 2 }))))))
  run rejectedAndRevisedTest = assert(
    Set(empty,Set(0),Set(1)).forall(reject => Set(4,7).forall(q =>
      Set(false,true).forall(alias => {
        val c = { ...pair, reject: reject, q: q, dependent: alias, budget: 9 }
        checked(c) and terminals(c) != Set() and terminals(c).forall(s =>
          s.values.get(0) == 7 and s.values.get(1) == 8+q+(if (alias) 7 else 0))
      }))))
  run illegalShortcutsTest = {
    val c = { ...pair, budget: 9, dependent: true }
    val busy = { ...pair, orphan: Set(40,41) }
    val blocked = { ...origin, phase: "ready", keep: true, orphan: busy.orphan, todo: ids(busy),
      receipts: [71], peak: 5 }
    assert(and {
      terminals(c) != Set() and terminals(c).forall(s => and {
        not(consistent(c,{ ...s, journal: [7,result(c,1,7,0)] })),
        not(consistent(c,{ ...s, receipts: [71,71] })),
      }),
      consistent(busy,blocked), not(freeToRun(busy,blocked,Set(0,1))),
      freeToRun(busy,{ ...blocked, orphan: empty },Set(0,1)),
      not(consistent(busy,{ ...blocked, orphan: empty })),
    })
  }
}

// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module graph_kv_early_signal {
  pure val pages = Set(0, 1, 2)
  pure val choices = pages.powerset()
  pure val active = Set(Set(0,1), Set(0,2), Set(1,2))
  pure val allFutures = active.union(Set(Set()))
  pure def legal(d: Set[int], e: Set[int], early: int, late: int, allowance: int): bool =
    e.size() <= early and e.size() <= 2 and d.size() <= 2 and
    d.exclude(e).size() <= late and e.exclude(d).size() <= allowance
  pure def tag(d: Set[int]): bool = d == Set(1,2)
  pure def fromTag(b: bool): Set[int] = if (b) Set(1) else Set(0)

  // Check every maximal matching of all 64 simple graphs on four pages.
  // Every alternative menu, including an optimal one, must cover the graph.
  pure val vertices = 0.to(3)
  pure val pairs = vertices.powerset().filter(e => e.size()==2)
  pure def coversGraph(menu: Set[int], edges: Set[Set[int]]): bool =
    edges.forall(e => e.intersect(menu).size()>0)
  run matchingTest = assert(pairs.powerset().forall(edges => edges.powerset().forall(m => {
    val ends = m.fold(Set(), (s,e) => s.union(e))
    val disjoint = ends.size()==2*m.size()
    val maximal = edges.forall(e => m.exists(f => e.intersect(f).size()>0))
    if (disjoint and maximal)
      coversGraph(ends,edges) and vertices.powerset().forall(menu =>
        if (coversGraph(menu,edges)) m.size()<=menu.size() and ends.size()<=2*menu.size() else true)
    else true
  })))

  run menuTest = assert(
    active.forall(d => active.forall(f => choices.exists(e =>
      legal(d,e,2,1,0) and legal(f,e,2,1,0)))) and
    not(choices.exists(e => active.forall(d => legal(d,e,2,1,0)))) and
    active.forall(d => legal(d,fromTag(tag(d)),1,1,0)))

  run cancellationTest = assert(
    // No two actions can cover all four worlds without waste.
    choices.forall(e => choices.forall(f => allFutures.exists(d =>
      not(legal(d,e,2,1,0) or legal(d,f,2,1,0))))) and
    allFutures.forall(d => legal(d,if (d == Set()) Set() else fromTag(tag(d)),1,1,0)) and
    tag(Set()) == tag(Set(0,1)) and
    choices.forall(e => not(legal(Set(),e,2,1,0) and legal(Set(0,1),e,2,1,0))) and
    allFutures.forall(d => legal(d,fromTag(tag(d)),1,1,1)) and
    choices.forall(e => allFutures.exists(d => not(legal(d,e,2,1,1)))))

  pure def forClass(b: bool, e: Set[int]): bool =
    active.filter(d => tag(d) == b).forall(d => legal(d,e,1,1,0))
  run fanoutTest = assert(
    active.forall(d => active.forall(f =>
      if (tag(d) == tag(f)) legal(f,fromTag(tag(d)),1,1,0) else true)) and
    choices.forall(e => not(forClass(true,e) and forClass(false,e))) and
    not(legal(Set(1,2),fromTag(false),1,1,0)) and
    6 + 3*1 == 3*3 and 6 + 4*1 < 4*3)

  run schedulingTest = assert(
    choices.filter(e => active.forall(d => legal(d,e,2,1,1))) == active and
    active.forall(d => not(legal(d,Set(),0,1,0))) and
    allFutures.forall(d => legal(d,Set(),0,2,0)) and
    active.forall(d => not(legal(d,fromTag(tag(d)),0,1,0))))

  // Reserve at issue, release a wrong completed read at reveal, consume at
  // tick 3. Peak is over distinct destinations including independent pins.
  pure def occupancy(d: Set[int], first: Set[int], second: Set[int]): List[int] = {
    val issued = first.union(second)
    [first.size(), issued.size(), issued.intersect(d).union(d.exclude(issued)).size()]
  }
  pure def area(xs: List[int]): int = xs.foldl(0,(a,x) => a+x)
  run residencyTest = assert(active.forall(d => {
    val blind = occupancy(d, Set(0), Set(1))
    val hinted = occupancy(d, Set(), fromTag(tag(d)))
    blind == [1,2,2] and hinted == [0,1,2] and area(blind) - area(hinted) == 2 and
    // An unrelated in-flight writer still occupies one destination.
    hinted.indices().exists(i => 1 + hinted.nth(i) > 2)
  }))

  pure def price(d: Set[int], e: Set[int]): int = 5 + 8*(e.size()+d.exclude(e).size())
  pure def blindTotal(e: Set[int]): int =
    6*price(Set(0,1),e) + 4*price(Set(0,2),e) + 2*price(Set(1,2),e)
  pure def taggedTotal(setup: int, fee: int): int =
    setup + 12*fee + 6*price(Set(0,1),Set(0)) +
    4*price(Set(0,2),Set(0)) + 2*price(Set(1,2),Set(1))
  run invoiceTest = assert(
    active.forall(e => blindTotal(e)>=300) and blindTotal(Set(0,1))==300 and
    blindTotal(Set(0,2))==316 and blindTotal(Set(1,2))==332 and
    taggedTotal(6,3)==294 and taggedTotal(0,1)==264 and taggedTotal(6,4)==306 and
    10*price(Set(0,1),Set(0,1))+2*price(Set(1,2),Set(0,1))==268 and
    300+12*5==360 and 294+12*3==330 and 264+12*3==300)

  // Two requests reuse a logical address. An old completion releases exactly
  // its own hold regardless of ordering. A fresh commit requires both the
  // current physical value and its original addressed tool receipt.
  type Cut = { holds: Set[int], ready: Set[int], receipts: Set[int], commits: int }
  pure val atRevision: Cut = { holds: Set(7,8), ready: Set(), receipts: Set(), commits: 0 }
  pure def finish(s: Cut, generation: int): Cut =
    if (s.holds.contains(generation))
      s.with("holds",s.holds.exclude(Set(generation))).with("ready",s.ready.union(Set(generation)))
    else s
  pure def observe(s: Cut): Cut =
    if (s.ready.contains(8) and s.receipts.contains(8) and s.commits==0)
      s.with("commits",1)
    else s
  pure def deliver(s: Cut, event: int): Cut =
    observe(if (event==0) finish(s,7) else if (event==1) finish(s,8)
      else s.with("receipts",s.receipts.union(Set(8))))
  run custodyTest = assert({
    val events = 0.to(2)
    val ok = events.forall(a => events.forall(b => events.forall(c => {
      val seq = [a,b,c]
      val cut = seq.foldl(atRevision,(s,x) => deliver(s,x))
      val seen = Set(a,b,c)
      cut.commits == (if (seen.contains(1) and seen.contains(2)) 1 else 0) and
      cut.holds.contains(7) == not(seen.contains(0)) and
      cut.holds.contains(8) == not(seen.contains(1))
    })))
    val stale = finish(atRevision,7).with("receipts",Set(7))
    ok and observe(finish(stale,8)).commits==0 and observe(stale).commits==0
  })
}

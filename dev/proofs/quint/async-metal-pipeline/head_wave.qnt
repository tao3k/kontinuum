// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module head_wave {
  import structured_batch as B from "./structured_batch"
  import head_routes as H from "./head_routes"

  pure val order1 = 1
  pure val order2 = 2
  pure val small = { binary: 41, kind: H::Gather, order: order1, rows: 1, cap: 3, packTicks: 1, deviceTicks: 4 }
  pure val pair = { ...small, binary: 42, rows: 2, packTicks: 2, deviceTicks: 5 }
  pure val alt = { ...small, binary: 51, order: order2 }
  pure val widePair = { ...pair, binary: 62, kind: H::Dense, cap: 0 }

  pure def installed(s: B::S, entries: List[H::Entry]): B::S =
    s.with("catalog",{ bound: s.activePlan,entries: entries })

  // Branch A's next reference expression is frozen before workers produce
  // the second mask. B keeps its original order and reserved cut credit.
  pure def ready(aOrder: int): B::S = {
    val a = B::tentative.rows.get(B::a)
    val changed = B::updateRow(B::tentative,B::a,a.with("ctx",a.ctx.with("order",aOrder)))
    val pool = B::startMask(B::startMask(changed,B::b),B::a)
    B::scan(B::allShards(B::allShards(pool,B::b),B::a))
  }

  run commonEntryTest = {
    val start = ready(order1)
    val exact = B::schedulePair(installed(start,[pair,widePair]),B::b,B::a)
    val dense = B::schedulePair(installed(start,[pair.with("cap",2),widePair]),B::b,B::a)
    val otherOrder = B::schedulePair(installed(start,[pair.with("order",order2),widePair]),B::b,B::a)
    val stale = installed(start,[pair])
    val obsolete = stale.with("catalog",stale.catalog.with("bound",stale.activePlan.with("weights",999)))
    val current = start.rows.get(B::a)
    val staleMask = B::updateRow(start,B::a,current.with("ctx",current.ctx.with("order",order2)))
    assert(and {
      exact.fifo.length() == 1, exact.fifo.head().entry == [pair], B::safe(exact),
      exact.fifo.head().packed[0].key.row == B::b, exact.fifo.head().packed[1].key.row == B::a,
      dense.fifo.head().entry == [widePair], otherOrder.fifo.head().entry == [widePair],
      B::schedulePair(obsolete,B::b,B::a) == obsolete,
      B::issuePacked(staleMask,[B::a],false) == staleMask,
    })
  }

  run mixedSlotsTest = {
    val start = installed(ready(order2),[pair,small,alt])
    val split = B::schedulePair(start,B::b,B::a)
    val b = split.fifo[0]
    val a = split.fifo[1]
    // Registry replacement after issue cannot change the two frozen entries.
    val retiring = installed(split,[])
    val young = B::returnPayload(retiring,(1,a.slot,a.epoch),[0])
    val bReturned = B::retire(B::returnPayload(young,(1,b.slot,b.epoch),[10]))
    val bSealed = B::writeChunk(B::accept(B::checked(bReturned,B::b),B::b),B::b)
    val both = B::retire(bSealed)
    val done = B::writeChunk(B::accept(B::checked(both,B::a),B::a),B::a)
    val onlyB = B::schedulePair(installed(ready(order2),[pair,small]),B::b,B::a)
    val noSize = installed(ready(order2),[pair])
    val existing = B::issuePacked(start,[B::a],false)
    val remaining = B::schedulePair(existing,B::b,B::a)
    assert(and {
      B::issuePacked(start,[B::b,B::a],false) == start, split.fifo.length() == 2,
      b.entry == [small], a.entry == [alt], a.slot != b.slot, b.epoch+1 == a.epoch,
      b.packed.head().key.row == B::b, a.packed.head().key.row == B::a,
      B::retire(young) == young, B::schedulePair(split,B::b,B::a) == split,
      bSealed.rows.get(B::b).sent == 2, bSealed.rows.get(B::a).committed == 0,
      done.rows.get(B::a).sent == 2, done.rows.get(B::b).lastWrite[1].value == 10,
      Set(split,young,bReturned,bSealed,both,done).forall(s => B::safe(s)),
      onlyB.fifo.length() == 1, onlyB.fifo.head().entry == [small], onlyB.rows.get(B::a).phase == B::Ready,
      B::schedulePair(noSize,B::b,B::a) == noSize,
      remaining.fifo.length() == 2, remaining.fifo[0] == existing.fifo.head(), remaining.fifo[1].entry == [small],
    })
  }

  run singletonServiceTest = {
    val split = B::schedulePair(installed(ready(order2),[pair,small,alt]),B::b,B::a)
    val older = split.fifo[0]
    val younger = split.fifo[1]
    val returned = B::retire(B::retire(B::signal(B::signal(split,younger.epoch),older.epoch)))
    val cuts = B::accept(B::accept(B::checked(B::checked(returned,B::a),B::b),B::a),B::b)
    val start = installed(B::writeChunk(cuts,B::b),[small])
    val base = start.rows.get(B::b).sent
    val following = B::nextBoundary(start)
    val unavailable = installed(start,[pair])
    val stranded = B::scan(B::allShards(B::startMask(unavailable,B::b),B::b))
    assert(and {
      B::startMask(start,B::a) == start, B::closes(start), B::closes(following),
      B::shift(start) == following,
      B::window(start).forall(s =>
        B::windowEdges(s,base).map(t => B::shift(t)) == B::windowEdges(B::shift(s),base+2)),
      stranded.rows.get(B::b).phase == B::Ready, B::events(stranded) == Set(),
      B::schedulePair(stranded,B::b,B::a) == stranded,
    })
  }

  // All subsets of the four available qualifications, both row orders and
  // both priority choices. The oracle uses physical shape and reference IDs.
  run catalogCoverageTest = {
    val entries = [pair,widePair,small,alt]
    assert(0.to(3).powerset().forall(subset => Set(order1,order2).forall(aOrder =>
      B::both.forall(first => {
        val s = installed(ready(aOrder),[0,1,2,3].foldl([], (xs,i) => if (subset.contains(i)) xs.append(entries[i]) else xs))
        val scheduled = B::schedulePair(s,first,1-first)
        val common = aOrder == order1 and (subset.contains(0) or subset.contains(1))
        val covered = scheduled.fifo.foldl(Set(), (acc,c) => acc.union(c.packed.indices().map(i => c.packed[i].key.row)))
        val singles = B::both.filter(id => if (id == B::a and aOrder == order2) subset.contains(3) else subset.contains(2))
        and {
          B::safe(scheduled), covered == (if (common) B::both else singles),
          scheduled.fifo.length() == (if (common) 1 else singles.size()),
          scheduled.fifo.length() < 2 or scheduled.fifo.head().packed.head().key.row == first
        }
      }))))
  }
}

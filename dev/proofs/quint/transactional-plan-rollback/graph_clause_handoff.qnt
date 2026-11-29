// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

module graph_clause_handoff {
  import resident_graph_selection as Graph from "./resident_graph_selection"
  import clause_checkpoint_handoff as Device from "./clause_checkpoint_handoff"

  // Precompute the actual graph selector on immutable snapshots. cold is an
  // independent all-readers oracle and supplies deterministic device output.
  type Workload = {
    readers: Set[str], lastRevision: int, dirty: (int, int) -> Set[str],
    cold: (int, str) -> int, cancelTargets: Set[str],
  }
  pure def workload(worlds: List[Graph::Snapshot], readers: Set[str]): Workload = {
    val revisions = 0.to(worlds.length() - 1)
    { readers: readers, lastRevision: worlds.length() - 1, cancelTargets: Set(),
      cold: tuples(revisions, readers).mapBy(((r, k)) => Graph::observe(worlds[r], k)),
      dirty: tuples(revisions, revisions).mapBy(((a, b)) =>
        Graph::repairs(worlds[a], worlds[b], Graph::candidates(worlds[a], worlds[b]))) }
  }
  pure val base = { left: 1, right: 1, useRight: false }
  pure val edited = { ...base, left: 2 }
  pure val bothClauses = workload([base, edited], Set("literal", "positive"))
  // r2 changes an unrelated key. A cut still certified at r0 must see the r1 edit.
  pure val skippedDelta = workload([base, edited, { ...edited, right: 2 }], Set("literal"))
  pure val rebound = { ...base, useRight: true }
  pure val equalThenChanged = workload([base, rebound, { ...rebound, right: 2 }], Set("literal"))
  pure val reverted = workload([base, edited, base], Set("literal"))
  pure val cancelWithSibling = { ...bothClauses, cancelTargets: Set("literal") }
  pure val cancelAcrossRepairs = { ...reverted, cancelTargets: Set("literal") }

  type Decision = { baseRev: int, targetRev: int, gen: int, repair: bool }
  type Receipt = { rev: int, gen: int, value: int }
  // Per logical retain on one representative shared KV slab. Independent raw
  // debit counts expose duplicate native releases even if a set erase stutters.
  type Lease = (str, int)
  pure val ownerLeases = Set(("active", 0), ("checkpoint", 0))
  type Lane = {
    certified: int, dev: Device::State, offers: Set[Decision],
    issued: List[Receipt], committed: List[Receipt],
    signalled: Set[int], cpuQuiescent: bool, hostDrained: bool, adopted: Set[int], drops: Lease -> int,
  }
  // A lane key fixes (scope, rule program, branch incarnation, cut). Ticket IDs are
  // (lane, generation), never a reusable slot number. Only head is shared.
  type System = { head: int, lanes: str -> Lane }
  pure def initial(w: Workload): System = {
    head: 0, lanes: w.readers.mapBy(k => {
      certified: 0, dev: Device::submit(Device::initialFor(0.to(w.lastRevision)), 0),
      offers: Set(), issued: [{ rev: 0, gen: 0, value: w.cold.get((0, k)) }], committed: [],
      signalled: Set(), cpuQuiescent: false, hostDrained: false, adopted: Set(),
      drops: ownerLeases.union(tuples(Set("result", "ticket"), 0.to(w.lastRevision))).mapBy(_ => 0),
    }),
  }
  pure def withLane(s: System, k: str, l: Lane): System = { ...s, lanes: s.lanes.set(k, l) }
  pure def debit(l: Lane, id: Lease): Lane =
    { ...l, drops: l.drops.set(id, l.drops.get(id) + 1) }
  pure def holdsResult(l: Lane, g: int): bool =
    not(l.hostDrained) and g == l.dev.generation and Set("ready", "consumed").contains(l.dev.phase.get(g))
  pure def dropResult(l: Lane): Lane =
    if (holdsResult(l, l.dev.generation)) debit(l, ("result", l.dev.generation)) else l
  // The nursery requests cancellation. The following action is acceptance
  // by the branch owner, serialized with permit claim, install and append.
  pure def cancelBranch(s: System, k: str): System = {
    val l = s.lanes.get(k)
    withLane(s, k, { ...l, dev: Device::cancel(l.dev) })
  }
  // A parked worker or returning runner acknowledges its last borrowed use.
  pure def acknowledgeSafePoint(s: System, k: str): System = {
    val l = s.lanes.get(k)
    if (l.dev.cancelled) withLane(s, k, { ...l, cpuQuiescent: true }) else s
  }
  pure def drainHost(s: System, k: str): System = {
    val l = s.lanes.get(k)
    if (l.dev.cancelled and l.cpuQuiescent and not(l.hostDrained)) {
      val released = ownerLeases.fold(dropResult(l), (acc, id) => debit(acc, id))
      withLane(s, k, { ...released, hostDrained: true })
    } else s
  }
  pure def advance(w: Workload, s: System): System =
    if (s.head < w.lastRevision) { ...s, head: s.head + 1 } else s

  pure def selectAtHead(w: Workload, s: System, k: str): System = {
    val l = s.lanes.get(k)
    val d = { baseRev: l.certified, targetRev: s.head, gen: l.dev.generation,
              repair: w.dirty.get((l.certified, s.head)).contains(k) }
    if (not(l.dev.cancelled) and l.certified < s.head)
      withLane(s, k, { ...l, offers: l.offers.union(Set(d)) }) else s
  }
  pure def install(s: System, k: str, d: Decision): System = {
    val l = s.lanes.get(k)
    // Offers remain deliverable, including duplicates and superseded replies.
    if (not(l.dev.cancelled) and l.offers.contains(d) and d.baseRev == l.certified and d.targetRev == s.head
        and d.gen == l.dev.generation and d.baseRev < d.targetRev) {
      val updated = if (d.repair) dropResult(l) else l
      withLane(s, k, { ...updated, certified: s.head,
                  dev: if (d.repair) Device::invalidate(l.dev) else l.dev })
    } else s
  }
  pure def dispatch(w: Workload, s: System, k: str): System = {
    val l = s.lanes.get(k)
    val g = l.dev.generation
    val dev = Device::submit(l.dev, g)
    if (l.certified == s.head and dev != l.dev)
      withLane(s, k, { ...l, dev: dev, issued: l.issued.append(
        { rev: s.head, gen: g, value: w.cold.get((s.head, k)) }) })
    else s
  }
  pure def signalFence(s: System, k: str, g: int): System = {
    val l = s.lanes.get(k)
    if (l.dev.pins.contains(g))
      withLane(s, k, { ...l, signalled: l.signalled.union(Set(g)) })
    else s
  }
  pure def retireTicket(s: System, k: str, g: int): System = {
    val l = s.lanes.get(k)
    if (l.signalled.contains(g) and l.dev.pins.contains(g)) {
      val dev = Device::finish(l.dev, g)
      val adopted = if (Device::current(l.dev, g)) l.adopted.union(Set(g)) else l.adopted
      val updated = { ...l, dev: dev, adopted: adopted, signalled: l.signalled.exclude(Set(g)) }
      withLane(s, k, debit(updated, ("ticket", g)))
    } else s
  }
  pure def fence(s: System, k: str, g: int): System = retireTicket(signalFence(s, k, g), k, g)
  pure def claim(s: System, k: str): System = {
    val l = s.lanes.get(k)
    if (l.certified == s.head)
      withLane(s, k, { ...l, dev: Device::resumeOwner(l.dev, l.dev.generation) })
    else s
  }
  // The ungated body also supplies a negative control for the commit race.
  pure def appendResult(s: System, k: str): System = {
    val l = s.lanes.get(k)
    val g = l.dev.generation
    val dev = Device::publish(l.dev, g)
    if (dev == l.dev) s else {
      val job = l.issued.select(x => x.gen == g)[0]
      withLane(s, k, { ...dropResult(l), dev: dev, committed: l.committed.append({ ...job, rev: s.head }) })
    }
  }
  pure def commit(s: System, k: str): System =
    if (s.lanes.get(k).certified == s.head) appendResult(s, k) else s

  pure def successors(w: Workload, s: System): Set[System] =
    w.readers.fold(Set(s, advance(w, s)), (acc, k) => {
      val l = s.lanes.get(k)
      val work = acc.union(Set(selectAtHead(w, s, k), dispatch(w, s, k), claim(s, k), commit(s, k)))
                    .union(l.offers.map(d => install(s, k, d)))
      if (w.cancelTargets == Set()) work.union(l.dev.phase.keys().map(g => fence(s, k, g)))
      else {
        val mayCancel = w.cancelTargets.contains(k) and s.head > 0 and
          (l.certified < s.head or l.dev.phase.get(l.dev.generation) != "published")
        work.union(Set(if (mayCancel) cancelBranch(s, k) else s, acknowledgeSafePoint(s, k), drainHost(s, k)))
            .union(l.dev.phase.keys().map(g => signalFence(s, k, g)))
            .union(l.signalled.map(g => retireTicket(s, k, g)))
      }
    })

  pure def balanced(l: Lane): bool = {
    val ids = l.dev.phase.keys()
    and {
      l.signalled.subseteq(l.dev.pins),
      ownerLeases.forall(id => l.drops.get(id) == (if (l.hostDrained) 1 else 0)),
      ids.forall(g => and {
        l.drops.get(("ticket", g)) + (if (l.dev.pins.contains(g)) 1 else 0)
          == l.issued.select(x => x.gen == g).length(),
        l.drops.get(("result", g)) + (if (holdsResult(l, g)) 1 else 0)
          == (if (l.adopted.contains(g)) 1 else 0),
      }),
    }
  }
  pure def safeState(w: Workload, s: System): bool = w.readers.forall(k => {
    val l = s.lanes.get(k)
    val ids = l.dev.phase.keys()
    and {
      balanced(l), not(l.hostDrained) or l.cpuQuiescent, not(l.cpuQuiescent) or l.dev.cancelled,
      l.dev.pins == ids.filter(g => l.dev.phase.get(g) == "inFlight"),
      ids.forall(g => and {
        l.issued.select(x => x.gen == g).length() <= 1,
        l.dev.resumes.select(x => x == g).length() <= 1,
        l.committed.select(x => x.gen == g).length() <= 1,
      }),
      l.committed.length() == l.dev.output.length() and
        l.committed.indices().forall(i => l.committed[i].gen == l.dev.output[i]),
      l.committed.indices().forall(i => {
        val x = l.committed[i]
        x.value == w.cold.get((x.rev, k))
      }),
    }
  })
  pure def safeEdge(w: Workload, s: System, t: System): bool = w.readers.forall(k => {
    val a = s.lanes.get(k)
    val b = t.lanes.get(k)
    val changed = w.cold.get((a.certified, k)) != w.cold.get((b.certified, k))
    and {
      a.dev.cancelled == b.dev.cancelled or b == { ...a, dev: Device::cancel(a.dev) },
      a.hostDrained == b.hostDrained or (a.dev.cancelled and a.cpuQuiescent and b.hostDrained),
      w.cancelTargets == Set() or a.dev.pins.exclude(b.dev.pins).subseteq(a.signalled),
      not(a.dev.cancelled) or (b.dev.cancelled and a.certified == b.certified
        and a.dev.generation == b.dev.generation and a.issued == b.issued
        and a.dev.resumes == b.dev.resumes and a.committed == b.committed and a.adopted == b.adopted),
      b.dev.generation == a.dev.generation + (if (changed) 1 else 0),
      a.certified == b.certified or (a.certified < b.certified and b.certified == s.head),
      a.dev.resumes == b.dev.resumes or a.certified == s.head,
      a.issued == b.issued or a.certified == s.head,
      a.committed == b.committed or (a.certified == s.head and
        b.committed.length() == a.committed.length() + 1 and
        b.committed[b.committed.length() - 1].rev == s.head),
    }
  })
  pure def drained(w: Workload, s: System): bool =
    s.head == w.lastRevision and w.readers.forall(k => {
      val l = s.lanes.get(k)
      if (l.dev.cancelled) l.hostDrained and l.dev.pins == Set() and balanced(l)
      else l.certified == s.head and l.dev.pins == Set() and l.committed.length() > 0 and
        l.dev.phase.get(l.dev.generation) == "published" and
        l.committed[l.committed.length() - 1].value == w.cold.get((s.head, k))
    })

  // Each successful dispatch, fence, claim or append contributes one. A head
  // publication, new offer and decision installation also increase the rank.
  pure def rank(s: System): int = s.lanes.keys().fold(s.head, (total, k) => {
    val l = s.lanes.get(k)
    total + l.certified + l.offers.size() + 3 * l.issued.length() - 2 * l.dev.pins.size()
      + l.signalled.size() + l.dev.resumes.length() + l.committed.length()
      + (if (l.dev.cancelled) 1 else 0) + (if (l.cpuQuiescent) 1 else 0) + (if (l.hostDrained) 1 else 0)
  })
  pure def explore(w: Workload): Set[System] = {
    val start = Set(initial(w))
    // At most R head updates, R offers and R installs per lane. Each generation
    // can submit, signal, retire, claim and append. Each lane can revoke,
    // acknowledge quiescence and drain once. Check closure independently.
    val bound = w.lastRevision + w.readers.size() * (2*w.lastRevision + 5*(w.lastRevision+1) + 3)
    1.to(bound).fold((start, start), (layers, _) => {
      val nextLayer = layers._2.fold(Set(), (acc, s) => acc.union(successors(w, s))).exclude(layers._1)
      (layers._1.union(nextLayer), nextLayer)
    })._1
  }
  pure def checked(w: Workload): bool = {
    val states = explore(w)
    states.forall(s => {
      val edges = successors(w, s)
      safeState(w, s) and edges.forall(t =>
        states.contains(t) and safeEdge(w, s, t) and (t == s or rank(t) > rank(s))) and
        (edges != Set(s) or drained(w, s))
    })
  }
  // Distinct states, non-stuttering edges and terminal states per workload.
  pure def coverage(w: Workload): (int, int, int) = {
    val states = explore(w)
    (states.size(),
     states.fold(0, (n, s) => n + successors(w, s).exclude(Set(s)).size()),
     states.filter(s => successors(w, s) == Set(s)).size())
  }
  run twoClausesTest = assert(checked(bothClauses))
  run skippedSelectionTest = assert(checked(skippedDelta))
  run rebindThenEditTest = assert(checked(equalThenChanged))
  run changeThenRevertTest = assert(checked(reverted))
  run cancellationWithSiblingTest = assert(checked(cancelWithSibling))
  run cancellationAcrossRepairsTest = assert(checked(cancelAcrossRepairs))

  run cancelWhileUndecidedTest = {
    val w = cancelWithSibling
    val pending = advance(w, initial(w))
    val offered = selectAtHead(w, pending, "literal")
    val signalled = signalFence(offered, "literal", 0)
    val revoked = cancelBranch(signalled, "literal")
    val cleaned = drainHost(acknowledgeSafePoint(revoked, "literal"), "literal")
    val retired = retireTicket(cleaned, "literal", 0)
    val d = { baseRev: 0, targetRev: 1, gen: 0, repair: true }
    val l = cleaned.lanes.get("literal")
    assert(and {
      cancelBranch(signalFence(offered, "literal", 0), "literal") ==
        signalFence(cancelBranch(offered, "literal"), "literal", 0),
      signalled.lanes.get("literal").drops == offered.lanes.get("literal").drops,
      drainHost(revoked, "literal") == revoked,
      l.dev.pins == Set(0), l.drops.get(("ticket", 0)) == 0, balanced(l),
      retired.lanes.get("literal").dev.pins == Set(), safeState(w, retired),
      retired.lanes.get("positive") == initial(w).lanes.get("positive"),
      install(retired, "literal", d) == retired, cancelBranch(retired, "literal") == retired,
      drainHost(retired, "literal") == retired, fence(retired, "literal", 0) == retired,
      not(balanced(debit(l, ("ticket", 0)))),                       // premature device release
      not(balanced(debit(retired.lanes.get("literal"), ("ticket", 0)))), // double retirement
      not(balanced({ ...revoked.lanes.get("literal"), hostDrained: true })), // skipped CPU releases
    })
  }
  run bufferedResultCancellationTest = {
    val w = cancelWithSibling
    val pending = advance(w, initial(w))
    val first = fence(pending, "literal", 0)
    val cancelled = cancelBranch(first, "literal")
    val done = drainHost(acknowledgeSafePoint(cancelled, "literal"), "literal")
    val l = done.lanes.get("literal")
    val early = retireTicket(signalFence(cancelBranch(pending, "literal"), "literal", 0), "literal", 0)
    val otherOrder = drainHost(acknowledgeSafePoint(early, "literal"), "literal").lanes.get("literal")
    assert(and {
      holdsResult(cancelled.lanes.get("literal"), 0),
      l.drops.get(("result", 0)) == 1, balanced(l),
      otherOrder.drops.get(("result", 0)) == 0, balanced(otherOrder),
      claim(done, "literal") == done, commit(done, "literal") == done,
      not(balanced({ ...l, drops: l.drops.set(("result", 0), 0) })),
      not(balanced(debit(l, ("checkpoint", 0)))),
    })
  }
  run cancelledAfterClaimTest = {
    val w = bothClauses
    val pending = advance(w, initial(w))
    val d = { baseRev: 0, targetRev: 1, gen: 0, repair: false }
    val keep = install(selectAtHead(w, pending, "positive"), "positive", d)
    val claimed = claim(fence(keep, "positive", 0), "positive")
    val cancelled = cancelBranch(claimed, "positive")
    val premature = commit(claimed, "positive")
    val badLane = premature.lanes.get("positive")
    val mutant = withLane(cancelled, "positive", { ...badLane, dev: Device::cancel(badLane.dev) })
    assert(and {
      claimed.lanes.get("positive").dev.resumes == [0],
      commit(cancelled, "positive") == cancelled, not(safeEdge(w, cancelled, mutant)),
      cancelBranch(premature, "positive").lanes.get("positive").committed == badLane.committed,
    })
  }

  run staleAppendControlTest = {
    val s = claim(fence(initial(bothClauses), "literal", 0), "literal")
    val ahead = advance(bothClauses, s)
    val bad = appendResult(ahead, "literal")
    val sameValue = advance(bothClauses, claim(fence(initial(bothClauses), "positive", 0), "positive"))
    val unchecked = appendResult(sameValue, "positive")
    assert(and {
      commit(ahead, "literal") == ahead,
      bad.lanes.get("literal").committed == [{ rev: 1, gen: 0, value: 1 }],
      not(safeEdge(bothClauses, ahead, bad)), not(safeState(bothClauses, bad)),
      safeState(bothClauses, unchecked), not(safeEdge(bothClauses, sameValue, unchecked)),
    })
  }
  run missingKeepControlTest = {
    val w = workload([base, edited], Set("positive"))
    val pending = advance(w, initial(w))
    val done = fence(pending, "positive", 0)
    val l = done.lanes.get("positive")
    // Fault: drop the completed payload just because a decision is pending.
    val lost = withLane(done, "positive", { ...l, dev: { ...l.dev, phase: l.dev.phase.set(0, "retired") } })
    val d = { baseRev: 0, targetRev: 1, gen: 0, repair: false }
    val stuck = install(selectAtHead(w, lost, "positive"), "positive", d)
    val kept = install(selectAtHead(w, done, "positive"), "positive", d)
    assert(and {
      stuck.lanes.get("positive").certified == 1,
      successors(w, stuck) == Set(stuck), not(drained(w, stuck)),
      drained(w, commit(claim(kept, "positive"), "positive")),
    })
  }
  run duplicateDispatchControlTest = {
    val w = workload([base, edited], Set("literal"))
    val pending = selectAtHead(w, advance(w, initial(w)), "literal")
    val d = { baseRev: 0, targetRev: 1, gen: 0, repair: true }
    val issued = dispatch(w, install(pending, "literal", d), "literal")
    val l = issued.lanes.get("literal")
    val duplicate = withLane(issued, "literal", { ...l, issued: l.issued.append(l.issued[1]) })
    val retired = fence(issued, "literal", 0)
    assert(and {
      l.dev.pins == Set(0, 1), not(safeState(w, duplicate)),
      dispatch(w, install(issued, "literal", d), "literal") == issued,
      retired.lanes.get("literal").dev.pins == Set(1),
      fence(retired, "literal", 0) == retired, claim(retired, "literal") == retired,
    })
  }
  run missedDeltaControlTest = {
    val w = skippedDelta
    val offer1 = selectAtHead(w, advance(w, initial(w)), "literal")
    val offer2 = selectAtHead(w, advance(w, offer1), "literal")
    val old = { baseRev: 0, targetRev: 1, gen: 0, repair: true }
    val latest = { ...old, targetRev: 2 }
    val accepted = install(offer2, "literal", latest)
    val l = offer2.lanes.get("literal")
    // Fault: r1->r2 has no literal edit, but this owner is still at r0.
    val omitted = withLane(offer2, "literal", { ...l, certified: 2 })
    assert(and {
      not(w.dirty.get((1, 2)).contains("literal")), not(safeEdge(w, offer2, omitted)),
      accepted.lanes.get("literal").dev.generation == 1,
      install(offer2, "literal", old) == offer2, install(accepted, "literal", old) == accepted,
    })
  }
}

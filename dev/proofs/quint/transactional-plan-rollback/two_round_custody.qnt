// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module two_round_custody {
  import continuation_schedule as P from "./continuation_schedule"

  pure val anchor = Set(0)
  pure val cut = 1.to(7)
  pure val outside = Set(8,9,10)
  pure val footprint = Set(1,2,3).union(outside)
  pure val worlds = footprint.powerset().filter(w => w.size() == 3)
  pure val modes = Set("pair","serial","replay")
  pure val revised = { ...P::pair, q: 7 }

  // Ticket key (queue incarnation, epoch); index key (allocation version, queue incarnation).
  type Key = (int,int)
  type Job = { owner: int, pages: Set[int], rows: Set[int], image: int }
  type State = {
    time: int, owner: int, roots: Set[int], saved: int, journal: List[int], receipts: List[int],
    jobs: Key -> Job, issued: int -> int, front: int -> int, marks: Key -> int,
    values: int -> int, wakes: List[Key], ok: bool,
    links: int, puts: int, clears: int, advances: int, peakMarks: int, probes: int, queries: int, observations: int,
    bitValid: bool, allOutside: bool, bitChecks: int, bitWrites: int, bitReads: int, bitDrops: int
  }
  pure val origin: State = { time: 0, owner: 1, roots: anchor, saved: 0, journal: [], receipts: [],
    jobs: Map(), issued: Map(0->0,1->0), front: Map(0->0,1->0), marks: Map(), values: Map(),
    wakes: [], ok: true, links: 0, puts: 0, clears: 0, advances: 0, peakMarks: 0,
    probes: 0, queries: 0, observations: 0,
    bitValid: false, allOutside: false, bitChecks: 0, bitWrites: 0, bitReads: 0, bitDrops: 0 }

  pure def pins(s: State): Set[int] =
    s.jobs.keys().fold(Set(),(acc,k) => acc.union(s.jobs.get(k).pages))
  // Check the derived index against independent live job records after each mutation.
  pure def checked(s: State): State = {
    val entries = s.jobs.keys().fold(Set(),(acc,k) =>
      acc.union(s.jobs.get(k).pages.map(p => (p,k._1))))
    val sound = entries == s.marks.keys() and entries.forall(i => {
      val matches = s.jobs.keys().filter(k => k._1 == i._2 and s.jobs.get(k).pages.contains(i._1))
      val last = matches.fold(0,(m,k) => if (m > k._2) m else k._2)
      s.marks.get(i) == last and s.front.get(i._2) < last
    })
    { ...s, ok: s.ok and sound and s.roots.union(pins(s)).size() <= 11,
      peakMarks: if (s.peakMarks >= entries.size()) s.peakMarks else entries.size() }
  }
  pure def issue(s: State, q: int, pages: Set[int], rows: Set[int], image: int): State = {
    val ep = s.issued.get(q)+1
    val job = { owner: s.owner, pages: pages, rows: rows, image: image }
    checked({ ...s, issued: s.issued.put(q,ep), jobs: s.jobs.put((q,ep),job),
      marks: pages.fold(s.marks,(m,p) => m.put((p,q),ep)), puts: s.puts+pages.size() })
  }
  // A completed-prefix notification. An out-of-order notification cannot advance
  // the frontier; the device must still present the cumulative prefix on retirement.
  pure def retire(s: State, k: Key): State =
    if (not(s.jobs.keys().contains(k)) or k._2 != s.front.get(k._1)+1) s else {
      val job = s.jobs.get(k)
      val gone = job.pages.map(p => (p,k._1)).filter(i => s.marks.get(i) == k._2)
      val current = job.owner == s.owner
      val vals = if (current) job.rows.fold(s.values,(m,i) =>
        m.put(i,P::result(revised,i,job.image,0))) else s.values
      checked({ ...s, jobs: s.jobs.keys().exclude(Set(k)).mapBy(j => s.jobs.get(j)),
        marks: s.marks.keys().exclude(gone).mapBy(i => s.marks.get(i)),
        front: s.front.put(k._1,k._2), advances: s.advances+1, clears: s.clears+gone.size(),
        values: vals, wakes: if (current) s.wakes.append(k) else s.wakes })
    }

  pure def handoff(late: Set[int], bit: bool): State = {
    val image = P::logicalPrefix(3)
    val checkpoint = checked({ ...origin, saved: image, roots: anchor.union(cut), links: cut.size(),
      journal: [image], receipts: [71] })
    val first = issue(checkpoint,0,footprint.exclude(late),Set(0),image)
    val second = issue(first,0,late,Set(1),image)
    // A specialized observer may classify the three holds at T2 insertion.
    // bitChecks charges a full three membership probes, including any short circuit.
    val captured = if (bit) { ...second, bitValid: true, allOutside: late.subseteq(outside),
      bitChecks: late.size(), bitWrites: 1 } else second
    checked({ ...captured, owner: 2 })
  }
  pure def until(s: State, t: int): State = {
    val at = { ...s, time: t, ok: s.ok and s.time <= t }
    val a = if (t >= 2) retire(at,(0,1)) else at
    if (t >= 16) retire(a,(0,2)) else a
  }
  pure def dropCut(s: State): State =
    checked({ ...s, roots: anchor, saved: 0, links: s.links+s.roots.exclude(anchor).size() })
  pure def temp(mode: str): Set[int] =
    if (mode == "pair") Set(11,12) else if (mode == "serial") Set(11) else 11.to(14)
  pure def room(s: State, mode: str): bool = {
    val roots = if (mode == "replay") anchor else s.roots
    roots.union(pins(s)).union(temp(mode)).size() <= 11
  }
  pure def selectMode(s: State, policy: str): (State,str) =
    if (policy == "indexed") {
      val n = outside.filter(p => s.marks.get((p,0)) == 2).size()
      ({ ...s, probes: s.probes+outside.size(), queries: s.queries+1 },
        if (n <= 1) "pair" else if (n == 2) "serial" else "replay")
    } else if (policy == "blind" or policy == "bit") {
      val early = policy == "bit" and s.allOutside
      val read = if (policy == "bit") { ...s, bitReads: 1, bitDrops: 1, bitValid: false,
        allOutside: false, ok: s.ok and s.bitValid } else s
      if (early) (read,"replay") else {
        val seen = until({ ...read, observations: read.observations+1 },2)
        (seen, if (room(seen,"pair")) "pair" else if (room(seen,"serial")) "serial" else "replay")
      }
    } else (s,policy)

  pure def admit(s: State, mode: str): State =
    if (room(s,mode)) s else {
      val a = until(s,2)
      if (room(a,mode)) a else until(a,16)
    }
  pure def wave(s: State, mode: str, rows: Set[int]): State = {
    val image = if (mode == "replay") P::logicalPrefix(3) else s.saved
    val sent = issue(s,1,s.roots.union(temp(mode)),rows,image)
    val end = until(sent,s.time+(if (mode == "pair") 7 else if (mode == "serial") 6 else 10))
    retire(end,(1,sent.issued.get(1)))
  }
  type Outcome = { state: State, mode: str, start: int, finish: int }
  pure def runPolicy(late: Set[int], policy: str): Outcome = {
    val choice = selectMode(handoff(late,policy == "bit"),policy)
    val mode = choice._2
    val kept = if (mode == "replay") dropCut(choice._1) else choice._1
    val start = admit(kept,mode)
    val a = wave(start,mode,if (mode == "pair") Set(0,1) else Set(0))
    val b = if (mode == "pair") a else wave(a,mode,Set(1))
    val commit = dropCut({ ...b, journal: b.journal.append(b.values.get(0)).append(b.values.get(1)) })
    val closed = until(commit,if (commit.time > 16) commit.time else 16)
    { state: closed, mode: mode, start: start.time, finish: commit.time }
  }

  run cancellationTest = {
    val s = handoff(Set(1,2,8),false)
    val partial = until(s,2)
    val moving = issue(partial,1,partial.roots.union(Set(11,12)),Set(0,1),partial.saved)
    val current = retire(moving,(1,1))
    val last = until(current,16)
    assert(and {
      s.jobs.keys().size() == 2 and pins(s) == footprint and s.owner == 2,
      retire(s,(0,2)) == s, retire(s,(9,1)) == s,
      partial.wakes == [] and partial.values == Map() and pins(partial) == Set(1,2,8),
      moving.marks.get((1,0)) == 2 and moving.marks.get((1,1)) == 1,
      current.marks.get((1,0)) == 2 and not(current.marks.keys().contains((1,1))),
      pins(last) == Set() and last.ok and last.wakes == [(1,1)],
      retire(last,(0,1)) == last and retire(last,(1,1)) == last,
    })
  }
  run overlappingTicketTest = {
    val a = issue(issue(origin,0,Set(8,9),Set(),0),0,Set(9,10),Set(),0)
    val b = retire(a,(0,1))
    val c = retire(b,(0,2))
    assert(a.ok and b.ok and c.ok and b.marks.get((9,0)) == 2 and
      pins(b) == Set(9,10) and c.marks.keys() == Set())
  }
  pure def completed(o: Outcome): bool = {
    val s = o.state
    s.ok and not(s.bitValid) and s.roots == anchor and s.jobs.keys() == Set() and s.marks.keys() == Set() and
      s.issued == s.front and s.journal == [P::logicalPrefix(3)].concat(P::reference(revised)) and
      s.receipts == [71] and s.wakes == (if (o.mode == "pair") [(1,1)] else [(1,1),(1,2)])
  }
  run schedulesTest = assert(worlds.size() == 20 and worlds.forall(w => {
    val table = modes.union(Set("indexed","bit","blind")).mapBy(m => runPolicy(w,m))
    val full = table.get("indexed")
    val one = table.get("bit")
    val blind = table.get("blind")
    val h = w.intersect(outside).size()
    val costs = [table.get("pair").finish,table.get("serial").finish,table.get("replay").finish]
    table.keys().forall(m => completed(table.get(m))) and
      costs == (if (h <= 1) [9,14,20] else if (h == 2) [23,14,20] else [23,28,20]) and
      one.finish == full.finish and one.mode == full.mode and
      modes.exclude(Set(full.mode)).forall(m => full.finish < table.get(m).finish) and
      blind.finish == full.finish+(if (h == 3) 2 else 0) and
      blind.state.observations == 1 and one.state.observations == (if (h == 3) 0 else 1) and
      full.state.peakMarks == (if (h <= 1) 13 else if (h == 2) 12 else 11) and
      one.state.bitChecks == 3 and one.state.bitWrites == 1 and
      one.state.bitReads == 1 and one.state.bitDrops == 1
  }))
  run accountingTest = {
    val rows = worlds.mapBy(w => runPolicy(w,"indexed"))
    val states = worlds.mapBy(w => rows.get(w).state)
    assert(and {
      worlds.fold(0,(n,w) => n+rows.get(w).finish) == 236,
      worlds.fold(0,(n,w) => n+states.get(w).links) == 280,
      worlds.fold(0,(n,w) => n+states.get(w).puts) == 392,
      worlds.fold(0,(n,w) => n+states.get(w).clears) == 392,
      worlds.fold(0,(n,w) => n+states.get(w).advances) == 70,
      worlds.fold(0,(n,w) => n+states.get(w).probes) == 60,
      worlds.fold(0,(n,w) => n+states.get(w).queries) == 20,
    })
  }
}

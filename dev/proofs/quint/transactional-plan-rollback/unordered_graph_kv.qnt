// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module unordered_graph_kv {
  import continuation_schedule as P from "./continuation_schedule"
  pure val anchor = Set(0)
  pure val cut = 1.to(7)
  pure val external = Set(8,9,10)
  pure val old = Set(1,2,3).union(external)
  pure val worlds = old.powerset().filter(x => x.size() == 3)
  pure val revised = { ...P::pair, q: 7 }
  // The first key component names a queue incarnation, the second a unique submission.
  type Key = (int,int)
  type Job = { owner: int, pages: Set[int], rows: Set[int], image: int }
  type S = { jobs: Key -> Job, counts: int -> int, owner: int, roots: Set[int], saved: int,
    clock: int, values: int -> int, journal: List[int], receipts: List[int], wakes: List[Key],
    ok: bool, addEdges: int, delEdges: int, installs: int, retires: int, links: int,
    tag: bool, valid: bool, membership: int, tagOps: int, observations: int }
  pure val origin: S = { jobs: Map(), counts: Map(), roots: anchor, owner: 1, saved: 0, clock: 0,
    values: Map(), journal: [], receipts: [], wakes: [], ok: true, addEdges: 0, delEdges: 0,
    installs: 0, retires: 0, links: 0, tag: false, valid: false, membership: 0, tagOps: 0, observations: 0 }
  pure def countOf(m: int -> int, p: int): int = if (m.keys().contains(p)) m.get(p) else 0
  pure def checked(s: S): S = {
    val pages = s.jobs.keys().fold(Set(),(ps,k) => ps.union(s.jobs.get(k).pages))
    val exact = pages == s.counts.keys() and pages.forall(p =>
      s.counts.get(p) == s.jobs.keys().filter(k => s.jobs.get(k).pages.contains(p)).size())
    { ...s, ok: s.ok and exact and s.roots.union(pages).size() <= 11 }
  }
  pure def issue(s: S,k: Key,pages: Set[int],rows: Set[int],image: int): S =
    checked({ ...s, ok: s.ok and not(s.jobs.keys().contains(k)),
      jobs: s.jobs.put(k,{ owner:s.owner, pages:pages, rows:rows, image:image }),
      counts: pages.fold(s.counts,(m,p) => m.put(p,countOf(m,p)+1)),
      addEdges:s.addEdges+pages.size(), installs:s.installs+1 })
  pure def release(s: S,k: Key): S =
    if (not(s.jobs.keys().contains(k))) s else {
      val j = s.jobs.get(k)
      val m = j.pages.fold(s.counts,(n,p) => n.put(p,n.get(p)-1))
      val adopt = s.owner == j.owner
      checked({ ...s, jobs:s.jobs.keys().exclude(Set(k)).mapBy(i => s.jobs.get(i)),
        counts:m.keys().filter(p => m.get(p)>0).mapBy(p => m.get(p)),
        values: if (adopt) j.rows.fold(s.values,(n,r) => n.put(r,P::result(revised,r,j.image,0))) else s.values,
        wakes: if (adopt) s.wakes.append(k) else s.wakes,
        delEdges:s.delEdges+j.pages.size(), retires:s.retires+1 })
    }
  pure def handoff(second: Set[int], policy: str): S = {
    val image = P::logicalPrefix(3)
    val snap = checked({ ...origin, saved:image, roots:anchor.union(cut), links:cut.size(), journal:[image], receipts:[71] })
    val s = issue(issue(snap,(0,1),old.exclude(second),Set(0),image),(0,2),second,Set(1),image)
    val tagged = policy == "robust" or policy == "fifoBit"
    val k = if (tagged) second.intersect(external).size() else 0
    { ...s, owner:2, valid:tagged, membership:if (tagged) 3 else 0, tagOps:if (tagged) 1 else 0,
      tag:if (policy == "robust") k == 0 or k == 3 else tagged and k == 3 }
  }
  // Branch and policy see only this pre-event state. Only the device has the permutation.
  pure def opening(s: S,policy: str): (S,bool) = {
    val replay = policy == "replay" or (s.valid and s.tag)
    ({ ...s, valid:false, tag:false, tagOps:s.tagOps+(if (s.valid) 2 else 0) },replay)
  }
  pure def until(s: S,secondFirst: bool,t: int): S = {
    val a = { ...s, clock:t, ok:s.ok and s.clock <= t }
    val b = if (t>=2) release(a,(0,if (secondFirst) 2 else 1)) else a
    if (t>=16) release(b,(0,if (secondFirst) 1 else 2)) else b
  }
  pure def dropCut(s: S): S = checked({ ...s, roots:anchor, saved:0, links:s.links+s.roots.exclude(anchor).size() })
  pure def scratch(mode: str): Set[int] =
    if (mode == "pair") Set(11,12) else if (mode == "serial") Set(11) else 11.to(14)
  pure def room(s: S,mode: str): bool =
    (if (mode == "replay") anchor else s.roots).union(s.counts.keys()).union(scratch(mode)).size() <= 11
  pure def wave(s: S,ord: bool,mode: str,ep: int,rows: Set[int]): S = {
    val image = if (mode == "replay") P::logicalPrefix(3) else s.saved
    val sent = issue(s,(1,ep),s.roots.union(scratch(mode)),rows,image)
    release(until(sent,ord,s.clock+(if (mode=="pair") 7 else if (mode=="serial") 6 else 10)),(1,ep))
  }
  type End = { state:S, mode:str, elapsed:int }
  pure def simulate(second: Set[int],ord: bool,policy: str): End = {
    val start = opening(handoff(second,policy),policy)
    val s = if (start._2) start._1 else until(start._1,ord,2)
    val m = if (start._2) "replay" else if (room(s,"pair")) "pair" else if (room(s,"serial")) "serial" else "replay"
    val observed = { ...s, observations:if (start._2) 0 else 1, ok:s.ok and room(s,m) }
    val ready = if (m == "replay") dropCut(observed) else observed
    val a = wave(ready,ord,m,1,if (m == "pair") Set(0,1) else Set(0))
    val b = if (m == "pair") a else wave(a,ord,m,2,Set(1))
    val commit = dropCut({ ...b, journal:b.journal.append(b.values.get(0)).append(b.values.get(1)) })
    { state:until(commit,ord,if (b.clock>16) b.clock else 16), mode:m, elapsed:b.clock }
  }

  run independentReleaseTest = {
    val a = issue(issue(origin,(0,1),Set(1,8),Set(),0),(0,2),Set(8,9),Set(),0)
    val s = { ...a, owner:2 }
    val b = release(s,(0,2))
    val c = issue(b,(1,1),Set(8),Set(0),7)
    val d = release(c,(0,1))
    assert(and {b.counts.keys()==Set(1,8), b.counts.get(8)==1, b.wakes==[], release(b,(0,2))==b,
      release(b,(7,1))==b, d.counts==Map(8->1), d.wakes==[], release(d,(1,1)).ok,
      release(b,(0,1))==release(release(s,(0,1)),(0,2))})
  }
  // Logical export with independently reordered vertex tables. Decode via
  // their application keys, then compare every edge. No file codec assumed.
  pure def edges(s: S): Set[(Key,int)] = s.jobs.keys().fold(Set(),(acc,k) =>
    acc.union(s.jobs.get(k).pages.map(p => (k,p))))
  pure def archiveCheck(w: Set[int], ord: bool): bool = {
    val atCut = handoff(w,"wait")
    val later = until(atCut,ord,2)
    val tickets = [(0,2),(0,1)]
    val pages = [10,8,1,9,3,2]
    val pairs = 0.to(1).tuples(0.to(5))
    val rows = pairs.filter(i => atCut.jobs.get(tickets.nth(i._1)).pages.contains(pages.nth(i._2)))
    def unpack(xs: Set[(int,int)]): Set[(Key,int)] = xs.map(i => (tickets.nth(i._1),pages.nth(i._2)))
    unpack(rows) == edges(atCut) and unpack(rows) != edges(later) and
      rows.forall(e => unpack(rows.exclude(Set(e))) != edges(atCut))
  }
  run archiveCutTest = assert(worlds.forall(w => Set(true,false).forall(ord => archiveCheck(w,ord))))
  run allSchedulesTest = assert(worlds.size()==20 and worlds.forall(w => Set(true,false).forall(ord =>
    Set("replay","wait","robust","fifoBit").forall(policy => {
      val e = simulate(w,ord,policy)
      val s = e.state
      val h = (if (ord) old.exclude(w) else w).intersect(external).size()
      val k = w.intersect(external).size()
      val early = policy == "replay" or (policy == "robust" and (k==0 or k==3)) or (policy == "fifoBit" and k==3)
      val tag = policy == "robust" or policy == "fifoBit"
      s.ok and s.roots == anchor and s.jobs.keys()==Set() and s.counts.keys()==Set() and
        s.receipts==[71] and s.journal==[7].concat(P::reference(revised)) and
        s.wakes==(if (e.mode=="pair") [(1,1)] else [(1,1),(1,2)]) and
        s.membership==(if (tag) 3 else 0) and s.tagOps==(if (tag) 3 else 0) and
        s.observations==(if (early) 0 else 1) and
        e.elapsed==(if (early) 20 else if (h<=1) 9 else if (h==2) 14 else 22)
    }))))
  run budgetsTest = {
    val trials = worlds.tuples(Set(false,true))
    val waits = trials.mapBy(i => simulate(i._1,i._2,"wait"))
    val robust = trials.mapBy(i => simulate(i._1,i._2,"robust").elapsed)
    assert(and {
      trials.fold(0,(n,i) => n+waits.get(i).elapsed)==476,
      trials.fold(0,(n,i) => n+robust.get(i))==494,
      trials.fold(0,(n,i) => n+waits.get(i).state.links)==560,
      trials.fold(0,(n,i) => n+waits.get(i).state.addEdges)==784,
      trials.fold(0,(n,i) => n+waits.get(i).state.delEdges)==784,
      trials.fold(0,(n,i) => n+waits.get(i).state.installs)==140,
      trials.fold(0,(n,i) => n+waits.get(i).state.retires)==140,
      trials.fold(0,(n,i) => n+waits.get(i).state.observations)==40,
    })
  }
}

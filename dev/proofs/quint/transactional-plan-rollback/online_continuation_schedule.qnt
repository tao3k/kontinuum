// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module online_continuation_schedule {
  import continuation_schedule as P from "./continuation_schedule"

  // The original wave interpreter supplies the price and output of each
  // layout/width. Force the selected width at every ready boundary.
  pure def runWave(keep: bool, width: int, n: int, pins: Set[int]): Set[P::S] = {
    val c = { ...P::pair, n: n, orphan: pins }
    1.to(13).fold(Set(P::origin),(ss,_) => ss.fold(Set(),(acc,s) =>
      if (s.phase == "end") acc.union(Set(s)) else acc.union(P::advance(c,s).filter(t =>
        t.keep == keep and
        (t.group == Set() or s.phase != "ready" or
         t.group == (if (width == 2) s.todo else if (s.todo.contains(0)) Set(0) else Set(1)))))))
  }
  pure def cost(ss: Set[P::S]): int =
    if (ss.size() == 1) ss.fold(0,(a,s) => a+s.ticks) else -1
  pure val noPins: Set[int] = Set()
  pure val both = Set(40,41)
  pure val r0 = cost(runWave(false,1,0,noPins))
  pure val k0 = cost(runWave(true,1,0,noPins))
  pure val serialR = cost(runWave(false,1,2,Set(40)))
  pure val serialK = cost(runWave(true,1,2,both))
  pure val pairedK = cost(runWave(true,2,2,Set(41)))
  pure def fits(keep: bool, pins: Set[int], batch: Set[int]): bool =
    P::freeToRun(P::pair,{ ...P::origin, keep: keep, todo: Set(0,1), orphan: pins },batch)

  type Queue = { issued: int, retired: int, jobs: int -> Set[int], ready: Set[int], live: bool, wakes: List[int] }
  pure val idle: Queue = { issued: 0, retired: 0, jobs: Map(), ready: Set(), live: true, wakes: [] }
  pure def send(q: Queue, pages: Set[int]): Queue =
    { ...q, issued: q.issued+1, jobs: q.jobs.put(q.issued+1,pages) }
  pure def cancel(q: Queue): Queue = { ...q, live: false }
  pure def signal(q: Queue, k: int): Queue =
    if (q.jobs.keys().contains(k)) { ...q, ready: q.ready.union(Set(k)) } else q
  pure def retire(q: Queue, k: int): Queue =
    if (k != q.retired+1 or not(q.ready.contains(k))) q else
      { ...q, retired: k, jobs: q.jobs.keys().exclude(Set(k)).mapBy(i => q.jobs.get(i)), ready: q.ready.exclude(Set(k)),
        wakes: if (q.live) q.wakes.append(k) else q.wakes }
  pure def pins(q: Queue): Set[int] = q.jobs.keys().fold(Set(),(ps,k) => ps.union(q.jobs.get(k)))
  pure def queued(shared: bool): Queue =
    cancel(send(send(idle,Set(40)),if (shared) both else Set(41)))
  pure def device(q: Queue, t: int, firstSignal: int, secondSignal: int): Queue = {
    val a = if (t == firstSignal) signal(q,1) else q
    val b = if (t == secondSignal) signal(a,2) else a
    retire(retire(b,1),2)
  }

  // A deadline selects serial on the first still-blocked observation at or
  // after it. Until dispatch, all blocked observations are identical except
  // elapsed time. For any deterministic stop set the first member suffices.
  pure def act(keep: bool, age: int, deadline: int, held: Set[int]): int =
    if (fits(keep,held,Set(0,1))) 2
    else if ((not(keep) or age >= deadline) and fits(keep,held,Set(0))) 1
    else 0
  type Sim = { t: int, q: Queue, start: int, width: int, atIssue: Set[int] }
  pure def runQueue(shared: bool, firstSignal: int, secondSignal: int, lane: int, keep: bool, deadline: int): Sim = {
    val initial = { t: 0, q: queued(shared), start: -1, width: 0, atIssue: noPins }
    // The fold index is deliberately unused. The state's clock advances once per transition.
    0.to(if (lane > firstSignal and lane > secondSignal) lane else if (firstSignal > secondSignal) firstSignal else secondSignal)
      .fold(initial,(s,_) => {
        val q = device(s.q,s.t,firstSignal,secondSignal)
        val width = if (s.start >= 0 or s.t < lane) 0 else act(keep,s.t-lane,deadline,pins(q))
        if (width == 0) { ...s, q: q, t: s.t+1 } else
          { ...s, q: q, t: s.t+1, start: s.t, width: width, atIssue: pins(q) }
      })
  }
  pure def elapsed(s: Sim, keep: bool): int = s.start +
    (if (s.width == 2) pairedK else if (keep) serialK else serialR)
  pure def smaller(a: int,b: int): int = if (a <= b) a else b
  pure def larger(a: int,b: int): int = if (a >= b) a else b

  run handoffTest = {
    val old = queued(true)
    val bothSignalled = signal(signal(old,2),1)
    val headOnly = retire(bothSignalled,1)
    val done = retire(headOnly,2)
    assert(and {
      pins(old) == both and pins(signal(old,2)) == both,
      retire(signal(old,2),2) == signal(old,2), pins(headOnly) == both,
      pins(retire(signal(queued(false),1),1)) == Set(41),
      done.jobs.keys() == Set() and done.wakes == [], retire(signal(done,1),1) == done,
      elapsed(runQueue(false,2,7,0,true,9),true) == 28,
      elapsed(runQueue(true,2,7,0,true,9),true) == 33,
      elapsed(runQueue(false,7,1,0,true,9),true) == 33,
      elapsed(runQueue(true,2,7,4,true,0),true) == 35,
      elapsed(runQueue(true,2,7,4,true,3),true) == 33,
    })
  }
  run inheritedActionsTest = assert(and {
    [r0,k0,serialR,serialK,pairedK] == [10,19,30,31,26],
    runWave(false,1,2,both) == Set(), runWave(true,2,2,both) == Set(),
    Set(Set(40),Set(41),noPins).forall(ps =>
      Set(true,false).forall(keep => {
        val endStates = runWave(keep,if (keep) 2 else 1,2,ps)
        endStates.size() == 1 and endStates.forall(s =>
          s.phase == "end" and s.journal == P::reference(P::pair) and s.receipts == [71])
      }))
  })
  run everyServiceOrderTest = assert(
    Set(false,true).forall(shared => 0.to(3).forall(firstSignal => 0.to(3).forall(secondSignal =>
      Set(0,2).forall(lane => Set(true,false).forall(keep => 0.to(3).forall(deadline => {
        val s = runQueue(shared,firstSignal,secondSignal,lane,keep,deadline)
        val opening = if (shared) larger(firstSignal,secondSignal) else firstSignal
        val ready = larger(lane,opening)
        val serial = keep and ready > lane+deadline
        val expected = if (serial) lane+deadline+31 else ready+(if (keep) 26 else 30)
        s.start >= lane and fits(keep,s.atIssue,if (s.width == 2) Set(0,1) else Set(0)) and
          elapsed(s,keep) == expected and s.q.jobs.keys() == Set() and s.q.wakes == []
      })))))))

  // Complete horizon game for the six-page instance. Each delay row is
  // materialized once from an actual queue trajectory, before scoring policies.
  pure def game(bound: int): bool = {
    val ds = 0.to(bound)
    val plans = Set(false,true).tuples(0.to(bound+1))
    val table = plans.mapBy(p => ds.mapBy(d => elapsed(runQueue(true,d,0,0,p._1,p._2),p._1)))
    val optimum = ds.mapBy(d => plans.fold(table.get((true,0)).get(d),(m,p) => smaller(m,table.get(p).get(d))))
    val regret = plans.mapBy(p => ds.fold(if (p._1) k0-r0 else serialR-pairedK,
      (worst,d) => larger(worst,table.get(p).get(d)-optimum.get(d))))
    val best = plans.fold(regret.get((false,0)),(m,p) => smaller(m,regret.get(p)))
    best == smaller(9,larger(4,bound-1)) and
      plans.exists(p => regret.get(p) == best) and
      ds.forall(d => optimum.get(d) == smaller(31,26+d))
  }
  run minimaxTest = assert(Set(0,4,5,6,9,10,11,12).forall(b => game(b)))

  run ownershipObservationTest = {
    val limits = 0.to(8)
    val apart = limits.mapBy(i => elapsed(runQueue(false,2,7,0,true,i),true))
    val shared = limits.mapBy(i => elapsed(runQueue(true,2,7,0,true,i),true))
    val blind = limits.fold(apart.get(0)+shared.get(0),(m,i) => smaller(m,apart.get(i)+shared.get(i)))
    val tagged = limits.fold(apart.get(0),(m,i) => smaller(m,apart.get(i))) +
                 limits.fold(shared.get(0),(m,i) => smaller(m,shared.get(i)))
    assert(blind == 61 and tagged == 59 and apart.get(2)+shared.get(0) == tagged)
  }

  run identicalMeanTest = {
    val costs = 0.to(12).mapBy(limit => 0.to(11).mapBy(d =>
      elapsed(runQueue(true,d,0,0,true,limit),true)))
    val scoreA = 0.to(12).mapBy(i => 2*costs.get(i).get(6))
    val scoreB = 0.to(12).mapBy(i => costs.get(i).get(1)+costs.get(i).get(11))
    assert(and {
      scoreA.get(0) == 62 and scoreB.get(1) == 59,
      1.to(12).forall(i => scoreA.get(i) > 62),
      0.to(12).exclude(Set(1)).forall(i => scoreB.get(i) > 59),
    })
  }
}

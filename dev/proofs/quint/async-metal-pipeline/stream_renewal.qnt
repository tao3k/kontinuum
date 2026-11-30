// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module stream_renewal {
  import mask_worker_crew as C from "./mask_worker_crew"
  import structured_batch as B from "./structured_batch"
  import structured_writer as W from "./structured_writer"
  import token_piece_wave as P from "./token_piece_wave"
  import mask_notification as M from "./mask_notification"

  type State = { cpu: C::S, writers: int -> W::Writer }
  pure val b = B::b
  pure def world(s: State): W::World = {batch:s.cpu.host.batch,writers:s.writers}
  pure def fromIO(s: State,io: W::World): State =
    { cpu:s.cpu.with("host",s.cpu.host.with("batch",io.batch)),writers:io.writers }
  pure def token(cpu: C::S,id: int): C::S = {
    val grant = C::grant(cpu,1,false)
    if (grant==cpu) cpu else {
      val built = 1.to(3).fold(grant,(s,_)=>C::store(C::claim(s,0),0))
      C::review(C::gpu(C::scan(built),id))
    }
  }
  pure val second = token(C::start,2)
  pure val start: State = {cpu:second,writers:C::socket.writers.put(b,W::attachWith(second.host.batch,b,1,11,P::frame))}
  // After publication, try the advisory hint, exit and deliver the original scope's join.
  pure def cleanup(s: State): State = if (s.cpu.crew==[]) s else {
    val c = s.cpu.crew.head()
    val cpu = match c.lanes[0] {
      | Notifying => C::tryHint(s.cpu,0)
      | Idle => C::exitLane(s.cpu,0)
      | Exited => C::joined(s.cpu,c.key)
      | Range(_) => s.cpu
    }
    s.with("cpu",cpu)
  }
  // Issue and receipt are separate turns. Split the image after its first
  // byte. A successful flush uses a fresh operation on the exhausted suffix.
  pure def writeStep(s: State): State = {
    val w = s.writers.get(b)
    val left = w.bytes.length()-w.cursor
    if (w.phase!=W::Open) s else if (not(w.pending)) fromIO(s,W::issue(world(s),b)) else
      fromIO(s,W::receipt(world(s),b,W::operation(w),
        if (left==0) W::FlushOk else W::Count(if (w.cursor==0) 1 else left)))
  }
  pure def edges(s: State): Set[State] = Set(cleanup(s),writeStep(s)).exclude(Set(s))
  pure def crewRank(s: State): int = if (s.cpu.crew==[]) 3 else {
    match s.cpu.crew.head().lanes[0] { | Notifying => 0 | Idle => 1 | Exited => 2 | Range(_) => -1 }
  }
  pure def rank(s: State): int = {
    val w = s.writers.get(b)
    crewRank(s)+2*w.cursor+(if (w.phase==W::Flushed) 2 else if (w.pending) 1 else 0)
  }
  pure def renewable(s: State): bool = C::grant(s.cpu,1,false)!=s.cpu
  pure def peerParked(s: State): bool = and {
    s.cpu.host.ring==C::start.host.ring,M::full(s.cpu.host.ring),not(M::readable(s.cpu.host.ring)),
    s.cpu.host.batch.rows.get(B::a)==C::start.host.batch.rows.get(B::a),
    s.writers.get(B::a)==C::socket.writers.get(B::a),s.writers.get(B::a).pending,
  }
  run renewalInterleavingsTest = {
    val states = 1.to(9).fold(Set(start),(ss,_)=>ss.fold(ss,(acc,s)=>acc.union(edges(s))))
    assert(and {
      states.size()==28,
      states.forall(s=>{
        val w = s.writers.get(b)
        val ready = s.cpu.crew==[] and w.phase==W::Flushed
        and { renewable(s)==ready, peerParked(s), C::charge(s.cpu)<=7,
          w.accepted==w.bytes.slice(0,w.cursor), edges(s).subseteq(states),
          edges(s).forall(u=>rank(u)>rank(s)), (edges(s)==Set())==ready }
      }),
      states.exists(s=>s.cpu.crew==[] and s.writers.get(b).pending and
        s.writers.get(b).cursor==s.writers.get(b).bytes.length() and not(renewable(s))),
      states.exists(s=>s.cpu.crew!=[] and s.writers.get(b).phase==W::Flushed and not(renewable(s))),
    })
  }
  pure def drained(s: State): State = 1.to(3).fold(s,(u,_)=>cleanup(u))
  pure def flushed(s: State): State = 1.to(6).fold(s,(u,_)=>writeStep(u))
  pure def nextPair(s: State): State = {
    val mid = drained(s.with("cpu",token(s.cpu,193)))
    val end = mid.with("cpu",token(mid.cpu,2))
    drained(flushed(fromIO(end,W::nextCutWith(world(end),b,P::frame))))
  }
  run renewalRepeatedCutsTest = {
    val first = drained(flushed(start))
    val one = first.with("cpu",token(first.cpu,193))
    val mid = drained(one)
    val sealed = mid.with("cpu",token(mid.cpu,2))
    val fresh = fromIO(sealed,W::issue(W::nextCutWith(world(sealed),b,P::frame),b))
    val prefix = W::receipt(world(fresh),b,W::operation(fresh.writers.get(b)),W::Count(1))
    val awaiting = W::issue(W::service(prefix,b,W::Count(10)),b)
    val currentFlush = W::operation(awaiting.writers.get(b))
    val staleFlush = W::operation(flushed(start).writers.get(b))
    val oldCrew = start.cpu.crew.head().key
    val exited = C::exitLane(C::tryHint(sealed.cpu,0),0)
    val cuts = 1.to(3).fold([first],(xs,_)=>xs.append(nextPair(xs[xs.length()-1])))
    assert(and {
      one.cpu.host.batch.rows.get(b).held and one.writers==first.writers and not(renewable(one)),
      renewable(mid) and C::joined(exited,oldCrew)==exited and C::joined(exited,exited.crew.head().key).crew==[],
      staleFlush.serial==currentFlush.serial and staleFlush.offset==currentFlush.offset and staleFlush.key!=currentFlush.key,
      W::receipt(awaiting,b,staleFlush,W::FlushOk)==awaiting,
      W::receipt(awaiting,b,currentFlush,W::FlushOk).batch.rows.get(b).sent==4,
      cuts.indices().forall(i=>{
        val s = cuts[i]
        val w = s.writers.get(b)
        val expected = if (i==0) [91,49,50] else [44,49,50]
        val r = s.cpu.host.batch.rows.get(b)
        and { peerParked(s), renewable(s), r.sent==2*(i+1), r.sent==r.committed,
          r.cursor==3,r.outbox==[],s.cpu.host.batch.fifo==[],
          s.cpu.host.batch.nextEpoch==first.cpu.host.batch.nextEpoch+2*i,
          w.key.cutEnd==r.sent,w.accepted==[100,97,116,97,58,32].concat(expected).concat([10,10]),
          w.phase==W::Flushed and C::charge(s.cpu)==5 }
      })
    })
  }
  // Two physical participants and six bytes of credited IO per B visit.
  // A provider may issue and reap within that visit only if the sink supplies it.
  pure def wideToken(cpu: C::S,id: int): C::S =
    C::review(C::release(C::gpu(C::scan(C::built(cpu,false)),id)))
  pure def ioVisit(s: State): State = {
    val w = s.writers.get(b)
    val left = w.bytes.length()-w.cursor
    fromIO(s,W::service(world(s),b,if (left==0) W::FlushOk else W::Count(if (left<6) left else 6)))
  }
  run renewalReservationTest = {
    val cpu = wideToken(C::start,2)
    val begin: State = {cpu:cpu,writers:C::socket.writers.put(b,W::attachWith(cpu.host.batch,b,1,11,P::frame))}
    val six = ioVisit(begin)
    val bytes = ioVisit(six)
    val first = ioVisit(bytes)
    val more = first.with("cpu",wideToken(wideToken(first.cpu,193),2))
    val nextCut = fromIO(more,W::nextCutWith(world(more),b,P::frame))
    val end = ioVisit(ioVisit(ioVisit(nextCut)))
    assert(and { peerParked(end),C::charge(C::built(C::start,false))==7,
      six.writers.get(b).cursor==6, bytes.writers.get(b).cursor==11, not(renewable(bytes)),
      renewable(first),first.writers.get(b).accepted==start.writers.get(b).bytes,
      end.writers.get(b).accepted==[100,97,116,97,58,32,44,49,50,10,10],
      renewable(end),end.cpu.host.batch.rows.get(b).sent==4,
      end.cpu.host.batch.nextEpoch==first.cpu.host.batch.nextEpoch+2 })
  }
}

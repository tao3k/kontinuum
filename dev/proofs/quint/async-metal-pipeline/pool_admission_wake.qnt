// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module pool_admission_wake {
  import two_queue_receipt_merge as T from "./two_queue_receipt_merge"
  import ordered_pool_retirement as O from "./ordered_pool_retirement"
  import pool_issuer_restart as P from "./pool_issuer_restart"
  import metal_receipt_custody as M from "./metal_receipt_custody"

  // One stable activation, one reserved home-ready entry. Stage 0=after two
  // empty scans, 1=registered, 2=asleep, 3=claimed. The saved generation is
  // bound to this activation/home. It is consumed once, including on replay.
  type S = { w:T::World, gen:int, stage:int, seq:int, baseline:int, seen:bool,
             observedWait:int, linked:bool, fifo:List[int], tick:int, hot:int, runs:int }
  pure def start(tick:int,first:int,older:List[int]): S = {
    val w=T::submit(T::initWorld(first,false),0,P::cold)
    val both=T::visit(T::visit(w,false),false)
    {w:both,gen:7,stage:0,seq:0,baseline:0,seen:false,observedWait:-1,
     linked:false,fifo:older,tick:tick,hot:0,runs:0}
  }
  pure def debt(w:T::World): bool =
    range(0,2).indices().exists(i=>w.merge.pos[i]<w.lanes[i].log.length()) or O::due(w.pool).length()>0

  pure def claim(s:S,g:int): S =
    if (s.gen==g and (s.stage==1 or s.stage==2)) s.with("stage",3) else s
  // Receiver publishes registration, rechecks retained work / event sequence,
  // then conditionally commits park. A concurrent claim wins over that commit.
  pure def receiver(s:S,e:int,recheck:bool): S =
    if (e==0) s.with("stage",1)
    else if (e==1) s.with("seen",recheck and (debt(s.w) or s.seq!=s.baseline))
    else if (s.seen) claim(s,s.gen) else if (s.stage==1) s.with("stage",2) else s
  // Producer publishes original and pool event sequence before inspecting the
  // registration. Delivery can be delayed past the receiver's park.
  pure def producer(s:S,e:int,status:int): S =
    if (e==0) s.with("w",T::nativeDrain(s.w,0,status))
    else if (e==1) s.with("seq",s.seq+1)
    else if (e==2) s.with("observedWait",if (s.stage==1 or s.stage==2) s.gen else -1)
    else claim(s,s.observedWait)
  pure def link(s:S): S =
    if (s.stage==3 and not(s.linked)) {...s,linked:true,fifo:s.fifo.append(0)} else s

  // The three recipient actions and four producer actions preserve program
  // order internally. A bit set selects recipient positions in the SC trace.
  pure def race(init:S,rx:Set[int],recheck:bool,status:int): S =
    range(0,7).foldl({s:init,r:0,p:0},(a,i)=>
      if (rx.contains(i)) {...a,s:receiver(a.s,a.r,recheck),r:a.r+1}
      else {...a,s:producer(a.s,a.p,status),p:a.p+1}).s

  // Worker park is a separate handshake. Arm remembers the parker sequence.
  // A wake between recheck and sleep defeats the sequence-conditional wait.
  type OS = { count:int, stamp:int, armed:bool, sleeping:bool, seen:bool, visible:bool, woke:bool }
  pure val osInit:OS = {count:0,stamp:0,armed:false,sleeping:false,seen:false,visible:false,woke:false}
  pure def osWorker(s:OS,e:int,conditionalSleep:bool): OS =
    if (e==0) {...s,armed:true,stamp:s.count}
    else if (e==1) s.with("seen",s.visible)
    else s.with("sleeping",not(s.seen) and (not(conditionalSleep) or s.count==s.stamp))
  pure def osEnqueue(s:OS,e:int): OS =
    if (e==0) s.with("visible",true)
    else if (s.armed) {...s,count:s.count+1,sleeping:false,woke:true} else s
  pure def osRace(rx:Set[int],conditionalSleep:bool): OS =
    range(0,5).foldl({s:osInit,r:0,p:0},(a,i)=>
      if (rx.contains(i)) {...a,s:osWorker(a.s,a.r,conditionalSleep),r:a.r+1}
      else {...a,s:osEnqueue(a.s,a.p),p:a.p+1}).s

  // Local hot work is always available. Each older hot global job also
  // renews at the tail. Global 0 is the activation, with no mailbox messages
  // ahead of its bounded merge turn. Requeue after either a remaining local
  // receipt or an already imported unpaid key, without another native signal.
  pure def dispatch(s:S,periodic:bool): S = {
    val u=s.with("tick",s.tick+1)
    if (periodic and s.tick%32==31 and s.fifo.length()>0) {
      val q=s.fifo.tail()
      if (s.fifo[0]!=0) {...u,hot:s.hot+1,fifo:q.append(s.fifo[0])}
      else {
        val w=T::turn(s.w,false,false)
        {...u,w:w,runs:s.runs+1,fifo:if (debt(w)) q.append(0) else q}
      }
    } else u.with("hot",s.hot+1)
  }
  pure def advance(s:S,n:int,periodic:bool): S = range(0,n).foldl(s,(a,_)=>dispatch(a,periodic))
  pure def ready(s:S): bool = s.stage==3 and s.linked and s.fifo.select(i=>i==0).length()==1
  pure def held(s:S): bool = T::safe(s.w) and M::ready(s.w.pool.m,P::cold) and T::countPaid(s.w)==0
  pure def paid(s:S): bool = T::safe(s.w) and T::countPaid(s.w)==1 and
    s.w.pool.m.pool.root.free.select(v=>v._1==51 or v._1==52)==[(51,5),(52,10)]

  run allParkDrainOrdersTest = {
    val cuts=0.to(6).powerset().filter(rs=>rs.size()==3)
    val osCuts=0.to(4).powerset().filter(rs=>rs.size()==3)
    assert(cuts.size()==35 and osCuts.size()==10 and osCuts.forall(rs=>not(osRace(rs,true).sleeping)) and
      cuts.forall(rs=>Set(1,2).forall(status=>{
        val u=link(race(start(31,0,[]),rs,true,status))
        val end=advance(u,1,true)
        ready(u) and held(u) and link(claim(u,u.observedWait))==u and paid(end) and
          advance(end,33,true).w==end.w
      })))
  }
  run protectedCarrierTurnsTest = assert(0.to(31).forall(phase=>{
    val u=link(race(start(phase,1,[8,9]),Set(0,1,2),true,1))
    val ticks=32*2+32-phase
    val prev=advance(u,ticks-1,true)
    val first=dispatch(prev,true)
    val last=advance(first,96,true)
    ready(u) and held(prev) and prev.runs==0 and first.runs==1 and held(first) and
      first.fifo==[8,9,0] and last.runs==2 and paid(last)
  }))
  run lostWakeAndHotCarrierTest = {
    // Producer probes before registration; the broken receiver trusts its old
    // empty scan. No subsequent producer exists to wake this sleeping actor.
    val missed=link(race(start(0,0,[]),Set(4,5,6),false,1))
    val queued=link(race(start(0,0,[]),Set(4,5,6),true,1))
    val local=advance(queued,256,false)
    val stuck=range(0,256).foldl(queued,(s,_)=>s.with("hot",s.hot+1))
    val newer=start(0,0,[]).with("gen",8).with("stage",1)
    // Arm, recheck empty, enqueue, wake, sleep. Sleeping unconditionally
    // on the old sample strands a correctly linked runnable at an idle home.
    val osLost=osRace(Set(0,1,4),false)
    assert(missed.stage==2 and not(missed.linked) and held(advance(missed,256,true)) and
      osLost.visible and osLost.woke and osLost.sleeping and not(osRace(Set(0,1,4),true).sleeping) and
      ready(queued) and ready(local) and local.runs==0 and local.tick==256 and held(local) and
      ready(stuck) and stuck.hot==256 and stuck.tick==0 and stuck.runs==0 and held(stuck) and
      held(advance(queued,31,true)) and paid(advance(queued,32,true)) and claim(newer,7)==newer)
  }
}

// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module cow_join_park {
  import cow_seal_discovery as D from "./cow_seal_discovery"
  import sealed_cow_outbox as O from "./sealed_cow_outbox"
  import descendant_cow_join as N from "./descendant_cow_join"
  import cow_dispatch_join as J from "./cow_dispatch_join"
  import pool_admission_wake as W from "./pool_admission_wake"

  type Key={scope:J::Scope, incarnation:int, home:int, generation:int}
  type Phase=Preparing | Armed | Parked | RxOwes | PubOwes | Linked | Done
  type S={w:D::S, key:Key, phase:Phase, sample:int, fifo:List[Key], acks:Set[Key], runs:int,
    committed:bool, pubStamp:int, inspected:bool, observed:List[Key]}
  pure val original:Key={scope:J::key,incarnation:2,home:3,generation:7}
  pure val start:S={w:D::start.with("linked",false),key:original,phase:Preparing,sample:0,
    fifo:[],acks:Set(),runs:0,committed:false,pubStamp:-1,inspected:false,observed:[]}
  // In this fixture both contributors are monotone and raise this stamp on
  // their first commit. The owner consumes a stamp only while servicing it.
  pure def epoch(w:D::S):int=w.slots.length()+(if (w.rowReady) 1 else 0)
  pure def backlog(w:D::S):bool=w.next<w.slots.length() or w.repair!=[]
  pure def track(s:S):bool=Set(Armed,Parked,RxOwes,PubOwes).contains(s.phase)
  pure def arm(s:S,k:Key):S=if (s.key==k and s.phase==Preparing) s.with("phase",Armed) else s
  pure def claim(s:S,k:Key,who:Phase):S=
    if (s.key==k and (s.phase==Armed or s.phase==Parked)) s.with("phase",who) else s
  pure def recheck(s:S,k:Key):S=
    if (epoch(s.w)!=s.sample or backlog(s.w)) claim(s,k,RxOwes) else s
  pure def suspend(s:S,k:Key):S=if (k==s.key and s.phase==Armed) s.with("phase",Parked) else s
  // This is completion of the reserved enqueue and its worker-parker epilogue.
  // W::osRace splits and checks the underlying enqueue, wake and sleep steps.
  pure def link(s:S,k:Key,who:Phase):S=
    if (s.key==k and s.phase==who and Set(RxOwes,PubOwes).contains(who))
      {...s,phase:Linked,fifo:s.fifo.append(k),acks:s.acks.union(Set(k))} else s

  pure def commit17(s:S):S=if (s.committed) s else {
    val w=D::record(s.w,N::a)
    if (w.slots.length()==s.w.slots.length()) s else {...s,w:w,committed:true,pubStamp:epoch(w)}
  }
  pure def inspect(s:S):S=if (not(s.committed) or s.inspected) s else
    {...s,inspected:true,observed:if (track(s) and s.sample<s.pubStamp) [s.key] else []}
  pure def offer(s:S):S=if (s.observed==[]) s else claim(s,s.observed.head(),PubOwes)
  pure def sendHome(s:S):S=if (s.observed==[]) s else link(s,s.observed.head(),PubOwes)
  pure def leave(s:S):S=if (s.committed and s.inspected and
    (s.observed==[] or s.acks.contains(s.observed.head()))) s.with("w",D::leave17(s.w)) else s
  pure def exited(s:S):bool=not(s.w.core.tree.local.keys().contains(N::a))
  pure def rx(s:S,k:Key,i:int,withRecheck:bool):S=if (i==0) arm(s,k)
    else if (i==1) { if (withRecheck) recheck(s,k) else s }
    else if (i==2) suspend(s,k) else link(s,k,RxOwes)
  pure def pub(s:S,i:int):S=if (i==0) commit17(s) else if (i==1) inspect(s)
    else if (i==2) offer(s) else if (i==3) sendHome(s) else leave(s)
  pure def wait(s:S):S=range(0,4).foldl(s,(v,i)=>rx(v,s.key,i,true))
  pure def service(s:S):S={
    if (s.phase!=Linked or s.fifo!=[s.key]) s else {
      val w=D::ownerWork(s.w,true)
      val nextKey=s.key.with("generation",s.key.generation+1)
      val more=not(D::spent(w)) and backlog(w)
      {...s,w:w,sample:epoch(s.w),key:nextKey,runs:s.runs+1,
        phase:if (D::spent(w)) Done else if (more) Linked else Preparing,
        fifo:if (more) [nextKey] else []}
    }
  }
  // Another source uses exactly the same mandatory publication-side handoff.
  // No fork packet or END notice occurs in this module.
  pure def source(s:S,w:D::S):S={
    val x=s.with("w",w)
    if (epoch(w)==epoch(s.w) or x.sample>=epoch(w) or (x.phase!=Armed and x.phase!=Parked)) x
    else link(claim(x,x.key,PubOwes),x.key,PubOwes)
  }
  pure def leaf(s:S):S=source(s,D::record(s.w,N::grand))
  pure def row(s:S):S=source(s,D::receipt(s.w))
  pure def safe(s:S):bool=D::safe(s.w) and
    (if (s.phase==Linked) s.fifo==[s.key] else s.fifo==[]) and
    (not(exited(s)) or (s.committed and s.inspected and
      (s.observed==[] or s.acks.contains(s.observed.head()))))
  pure val orders=0.to(8).powerset().filter(xs=>xs.size()==4)
  pure def race(rs:Set[int],prefix:int,checkAgain:bool):S=
    range(0,prefix).foldl({s:start,r:0,p:0},(v,i)=>if (rs.contains(i))
      {...v,s:rx(v.s,original,v.r,checkAgain),r:v.r+1}
      else {...v,s:pub(v.s,v.p),p:v.p+1}).s

  run allSealParkOrdersTest={
    assert(orders.size()==126 and orders.forall(rs=>{
      val s=leave(race(rs,9,true))
      val one=service(s)
      val finished=service(row(leaf(wait(one))))
      0.to(9).forall(i=>safe(race(rs,i,true))) and exited(s) and s.fifo==[original] and
        s.acks==Set(original) and s.runs==0 and s.w.next==0 and s.w.core.open==1 and
        one.w.core.tree.book.keys().contains(N::grand) and one.w.core.open==1 and
        safe(finished) and finished.phase==Done and finished.w.core.tree.batch.cmd.length()==1 and
        O::validSubmit(finished.w.core) and service(finished)==finished
    }))
  }
  // Inject a real dispatch at any cut where the FIFO entry is already visible.
  // The resumed owner consumes 17's seal and registers a fresh idle wait.
  run earlyServiceCutsTest=assert(orders.forall(rs=>0.to(9).forall(at=>{
    val end=range(0,9).foldl({s:start,r:0,p:0},(v,i)=>{
      val u=if (rs.contains(i)) {...v,s:rx(v.s,original,v.r,true),r:v.r+1}
        else {...v,s:pub(v.s,v.p),p:v.p+1}
      if (i+1==at and u.s.phase==Linked) u.with("s",wait(service(u.s))) else u
    }).s
    val s=leave(end)
    safe(s) and exited(s) and s.acks==Set(original) and
      (if (s.runs==1) s.phase==Parked and s.fifo==[] and s.w.next==1 and s.key!=original
       else s.phase==Linked and s.fifo==[original])
  })))

  run coalescedBacklogTest={
    val sleeping=wait(start)
    val first=leaf(sleeping)
    val together=leave(row(sendHome(offer(inspect(commit17(first))))))
    val more=service(together)
    val result=service(more)
    assert(together.acks==Set(original) and together.fifo==[original] and
      more.phase==Linked and more.fifo==[more.key] and backlog(more.w) and
      result.phase==Done and result.fifo==[] and safe(result) and O::validSubmit(result.w.core))
  }
  run idleAndLateRowTest={
    val asleep=wait(start)
    val linked=leave(sendHome(offer(inspect(commit17(asleep)))))
    val child=wait(service(linked))
    val unpaid=wait(service(leaf(child)))
    val result=service(row(unpaid))
    val staleKey=child.key.with("home",4)
    assert(asleep.phase==Parked and asleep.fifo==[] and service(asleep)==asleep and
      child.phase==Parked and child.key!=original and
      suspend(child,original)==child and claim(child,original,PubOwes)==child and
      claim(child,staleKey,PubOwes)==child and
      claim(child,child.key.with("scope",J::key.with("attempt",8)),PubOwes)==child and
      unpaid.w.core.tree.closed and unpaid.w.core.tree.batch.cmd==[] and unpaid.phase==Parked and
      unpaid.w.next==unpaid.w.slots.length() and row(unpaid).fifo==[unpaid.key] and
      result.phase==Done and result.w.core.tree.batch.cmd.length()==1 and O::validSubmit(result.w.core))
  }
  run pendingPublisherAndReplayTest={
    val s=offer(inspect(commit17(wait(start))))
    val linked=sendHome(s)
    val early=service(linked)
    val retired=leave(early)
    val again=leaf(retired)
    val caught=wait(again)
    assert(s.phase==PubOwes and s.fifo==[] and leave(s)==s and
      linked.phase==Linked and sendHome(linked)==linked and
      early.key!=original and exited(retired) and suspend(early,original)==early and
      caught.fifo==[caught.key] and service(caught).w.core.tree.closed)
  }
  pure def carrierTurn(s:S,os:W::OS):S=if (os.sleeping or not(os.visible)) s else service(s)
  run missedAndCarrierControlsTest={
    // Publisher finishes before registration. Skipping recheck strands valid KV evidence.
    val missed=race(Set(5,6,7,8),9,false)
    // Mutant lets 17 exit after root readback, before its waiter probe.
    val armed=rx(arm(start,original),original,1,true)
    val half=commit17(armed)
    val stranded=suspend(half.with("w",D::leave17(half.w)),original)
    val home=leave(race(Set(0,1,2,3),9,true))
    val osCuts=0.to(4).powerset().filter(rs=>rs.size()==3)
    val broken=W::osRace(Set(0,1,4),false)
    assert(exited(missed) and missed.w.slots.length()==1 and missed.phase==Parked and service(missed)==missed and
      not(exited(leave(half))) and exited(stranded) and not(safe(stranded)) and service(stranded)==stranded and
      osCuts.size()==10 and osCuts.forall(rs=>{
        val carrier=W::osRace(rs,true)
        not(carrier.sleeping) and home.fifo==[home.key] and carrierTurn(home,carrier).runs==1
      }) and broken.sleeping and broken.visible and broken.woke and carrierTurn(home,broken)==home)
  }
}

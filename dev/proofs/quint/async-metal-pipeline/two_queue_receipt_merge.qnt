// SPDX-FileCopyrightText: 2026 tao3k team and Contributors
// SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
module two_queue_receipt_merge {
  import ordered_pool_retirement as O from "./ordered_pool_retirement"
  import metal_receipt_custody as M from "./metal_receipt_custody"
  import pool_issuer_restart as P from "./pool_issuer_restart"

  type Lane = { id:int, epoch:int, slot:M::Slot, log:List[P::Ticket] }
  // All three merge fields, including turn, are one pool-owned descriptor.
  // The lane logs and cursor counts represent a compactable sequence.
  type Merge = { pos:List[int], turn:int, version:int }
  type World = { pool:O::World, lanes:List[Lane], merge:Merge }
  type Probe = { lane:int, pos:int, version:int, entry:List[P::Ticket], parent:P::Stamp, actor:P::Instance }
  pure def initWorld(first:int,full:bool): World = {
    val p=O::start(6,full)
    val l={id:9,epoch:40,slot:p.m.slot,log:[]}
    {pool:p,lanes:[l,l.with("id",10)],merge:{pos:[0,0],turn:first,version:0}}
  }
  pure def submit(w:World,i:int,t:P::Ticket): World = {
    val l=w.lanes[i]
    val n=(l.id,0,l.epoch+1,0,5,1)
    val m=w.pool.m
    val bound=M::register(m,t,n,m.book.keys().size()<w.pool.capacity)
    if (l.slot.submitted or bound==m) w
    else {
      val cmd=M::submit(bound.with("slot",{ticket:t,native:n,submitted:false,status:0}))
      {...w,pool:w.pool.with("m",cmd),lanes:w.lanes.replaceAt(i,{...l,slot:cmd.slot,epoch:l.epoch+1})}
    }
  }
  pure def nativeDrain(w:World,i:int,status:int): World = {
    val l=w.lanes[i]
    val t=l.slot.ticket
    val cmd=w.pool.m.with("slot",l.slot)
    val ended=M::capture(M::gpuExit(cmd,status),l.slot.native)
    val native=M::drain(ended,(l.id,l.epoch))
    // No ordinal is assigned here. The slot can be reused; the reserved
    // original-key cell stays occupied until pool settlement and collection.
    if (not(l.slot.submitted) or native.pinDrops!=cmd.pinDrops+1) w
    else {...w,pool:w.pool.with("m",native),
      lanes:w.lanes.replaceAt(i,{...l,slot:native.slot,log:l.log.append(t)})}
  }
  pure def finishNative(w:World,i:int,t:P::Ticket,status:int): World =
    nativeDrain(submit(w,i,t),i,status)

  // The priority mutant changes only the choice of lane. The peer is lane 1.
  pure def probe(w:World,priority:bool): Probe = {
    val m=w.merge
    val i=if (priority and m.pos[1]<w.lanes[1].log.length()) 1 else m.turn
    val j=m.pos[i]
    {lane:i,pos:j,version:m.version,parent:w.pool.m.pool.root.stamp,actor:w.pool.m.pool.root.active,
      entry:w.lanes[i].log.slice(j,if (j<w.lanes[i].log.length()) j+1 else j)}
  }
  pure def install(w:World,p:Probe): World = {
    val m=w.merge
    val log=w.lanes[p.lane].log
    val j=m.pos[p.lane]
    if (p.actor!=w.pool.m.pool.root.active or p.version!=m.version or p.pos!=j) w
    else if (p.entry.length()==0) {...w,merge:{...m,turn:1-p.lane,version:m.version+1}}
    else if (j>=log.length() or log[j]!=p.entry[0] or not(M::ready(w.pool.m,log[j])) or
      w.pool.m.book.get(M::key(log[j])).native._1!=w.lanes[p.lane].id) w
    else {
      val pool=w.pool.with("order",w.pool.order.append(log[j]))
      {...w,pool:pool,merge:{pos:m.pos.replaceAt(p.lane,j+1),turn:1-p.lane,version:m.version+1}}
    }
  }
  pure def visit(w:World,priority:bool): World = install(w,probe(w,priority))
  pure def book(w:World,p:O::Draft,renew:bool): World = w.with("pool",O::publish(w.pool,p,renew))
  pure def finishTurn(w:World,p:Probe,renew:bool): World = {
    val u=install(w,p)
    val root=u.pool.m.pool.root
    if (u==w or root.stamp!=p.parent or root.active!=p.actor) u
    else book(u,O::sample(u.pool),renew)
  }
  // One non-transferable visit after pinning the candidate parent, then probe
  // the pool order. Failing the parent CAS consumes that candidate.
  pure def turn(w:World,priority:bool,renew:bool): World = {
    finishTurn(w,probe(w,priority),renew)
  }
  pure def countPaid(w:World): int = w.pool.paid.select(t=>t==P::cold).length()
  pure def safe(w:World): bool = {
    val p=w.pool
    val r=p.m.pool.root
    val unread=range(0,2).foldl([], (acc,i)=>acc.concat(w.lanes[i].log.slice(w.merge.pos[i],w.lanes[i].log.length())))
    val resident=unread.concat(p.order)
    val uniqueKeys=resident.foldl(Set(),(acc,t)=>acc.union(Set(M::key(t))))
    val drained=p.m.book.keys().filter(k=>p.m.book.get(k).drained)
    val allPages=r.live.fold(r.free,(acc,t)=>acc.concat(t.pages))
    val pageIds=allPages.foldl(Set(),(acc,v)=>acc.union(Set(v._1)))
    all { resident.length()==uniqueKeys.size(), p.m.book.keys().size()<=p.capacity,
      uniqueKeys==drained,resident.indices().forall(i=>M::ready(p.m,resident[i])),pageIds.size()==allPages.length(),
      countPaid(w)<=1,r.live.contains(P::cold)==(countPaid(w)==0),
      r.done.contains(P::cold)==(countPaid(w)==1),
      r.free.select(v=>v._1==51 or v._1==52)==(if (countPaid(w)==0) [] else [(51,5),(52,10)]),
      p.m.pool.returns==p.paid.length() }
  }
  run distinctNativeAndPoolCutTest = assert(Set(1,2).forall(status=>{
    // The empty watched-lane sample precedes the native drain. Its candidate
    // retains the original pool parent even though new local entries arrive.
    val start=submit(submit(initWorld(0,false),0,P::cold),1,O::hot(0))
    val empty=probe(start,false)
    val cut=nativeDrain(nativeDrain(start,0,status),1,1)
    val old=install(cut,empty)
    val ordinary=finishTurn(cut,empty,false)
    val hotPaid=turn(ordinary,false,false)
    val imported=visit(hotPaid,false)
    val coldPaid=turn(hotPaid,false,false)
    val rev=cut.pool.m.pool.root.stamp._1
    all {cut.lanes[0].id!=cut.lanes[1].id,cut.lanes[0].epoch==cut.lanes[1].epoch,
      M::ready(cut.pool.m,P::cold),cut.pool.order==[],old.merge.pos==[0,0],
      ordinary.pool.m.pool.root.stamp._1==rev+1,hotPaid.pool.m.pool.root.stamp._1==rev+2,
      countPaid(hotPaid)==0,O::due(imported.pool)==[P::cold],
      coldPaid.pool.m.pool.root.stamp._1==rev+3,countPaid(coldPaid)==1,
      install(coldPaid,empty)==coldPaid,nativeDrain(coldPaid,0,status)==coldPaid,
      safe(cut) and safe(hotPaid) and safe(coldPaid) }
  }))
  run twoPredecessorsAndDelayedProbeTest = {
    val a=finishNative(initWorld(1,true),0,O::olderA,1)
    val b=finishNative(a,0,O::olderB,2)
    val cut=finishNative(b,0,P::cold,1)
    val scan=probe(cut,false)
    val peer=finishNative(cut,1,O::hot(0),1)
    val u=install(peer,scan)
    val firstFive=range(0,4).foldl(u,(w,_)=>visit(w,false))
    val six=visit(firstFive,false)
    assert(safe(six) and u.merge.pos==[0,0] and firstFive.merge.pos[0]==2 and
      six.merge.pos[0]==3 and six.pool.order==[O::olderA,O::hot(0),O::olderB,P::cold] and
      six.merge.version==6 and install(six,scan)==six)
  }
  run allMergeInterleavingsTest = {
    val es=P::permutations([0,1,2,3,4]).filter(xs=>xs.select(e=>e>=2)==[2,3,4])
    val start=submit(submit(initWorld(1,false),0,P::cold),1,O::hot(0))
    assert(es.size()==20 and es.forall(xs=>{
      val end=xs.foldl({w:start,p:probe(start,false),ok:true},(s,e)=>{
        val u=if (e<2) nativeDrain(s.w,e,1) else if (e==3) install(s.w,s.p)
          else if (e==4) turn(s.w,false,false) else s.w
        {w:u,p:if (e==2) probe(s.w,false) else s.p,ok:s.ok and safe(u)}
      })
      val merged=visit(visit(end.w,false),false)
      val due=O::due(merged.pool)
      val matches=range(0,due.length()).select(i=>due[i]==P::cold)
      val budget=if (matches.length()==0) 0 else matches[0]+2
      val paid=range(0,budget).foldl(merged,(w,_)=>turn(w,false,false))
      end.ok and safe(paid) and countPaid(paid)==1
    }))
  }
  pure def cycle(w:World,g:int,priority:bool): World = {
    val ready=finishNative(w,1,O::hot(g),1)
    val processed=turn(ready,priority,true)
    processed.with("pool",O::collect(processed.pool,O::hot(g)))
  }
  run priorityStarvesBeforeImportTest = {
    val w=initWorld(1,false)
    val cut=finishNative(w.with("pool",w.pool.with("capacity",2)),0,P::cold,1)
    val pos=turn(cycle(cut,0,false),false,false)
    assert(1.to(20).forall(n=>{
      val u=range(0,n).foldl(cut,(w,g)=>cycle(w,g,true))
      all {safe(u),u.pool.paid.length()==n,u.merge.version==n,u.merge.pos==[0,n],
        u.pool.m.pool.root.live==Set(P::cold,O::hot(n)),M::ready(u.pool.m,P::cold),
        u.pool.m.pool.root.stamp._1==cut.pool.m.pool.root.stamp._1+n, countPaid(u)==0 }
    }) and countPaid(pos)==1 and safe(pos))
  }
  run takeoverKeepsMergeCursorTest = {
    val start=finishNative(finishNative(initWorld(1,false),1,O::hot(0),1),0,P::cold,2)
    val hot=visit(start,false)
    val delayed=probe(hot,false)
    val p=hot.pool.m.pool
    val replaced=O::putPool(hot.pool,P::replace(p,p.root.active,p.root.stamp,72,0))
    val active=hot.with("pool",replaced)
    val helped=turn(active,false,false)
    val settled=turn(helped,false,false)
    assert(finishTurn(active,delayed,false)==active and active.merge.pos==[0,1] and
      active.merge.turn==0 and helped.pool.order==[O::hot(0),P::cold] and
      helped.merge.pos==[1,1] and countPaid(settled)==1 and safe(settled))
  }
}
